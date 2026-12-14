package io.github.majusss.purevideo.nativeclient.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import org.jsoup.Jsoup
import org.jsoup.nodes.Document
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

/** Optional user/owner-supplied website sources and curated CDA/Vider media entries. */
class CustomSourceRepository(private val store: CustomSourceStore) : NativeCatalogSource {
    override val providerId: String = "custom"

    override suspend fun loadHome(): List<MediaItem> = coroutineScope {
        store.syncRemote()
        val curated = store.allCustomMedia().mapNotNull(::parseCuratedItem)
        val sources = store.allSources()
        val websiteLists = sources.map { source ->
            async(Dispatchers.IO) { runCatching { loadSource(source, null) }.getOrDefault(emptyList()) }
        }.awaitAll().flatten()
        (curated + websiteLists).distinctBy { it.id }.take(200)
    }

    override suspend fun search(query: String): List<MediaItem> = coroutineScope {
        val clean = query.trim()
        if (clean.isEmpty()) return@coroutineScope emptyList()
        store.syncRemote()
        val normalizedQuery = normalize(clean)
        val curated = store.allCustomMedia().mapNotNull(::parseCuratedItem)
            .filter { normalize(it.title).contains(normalizedQuery) }
        val websiteLists = store.allSources().map { source ->
            async(Dispatchers.IO) { runCatching { loadSource(source, clean) }.getOrDefault(emptyList()) }
        }.awaitAll().flatten()
        (curated + websiteLists).distinctBy { it.id }.take(100)
    }

    override suspend fun loadDetails(source: MediaSourceRef): ProviderDetails = withContext(Dispatchers.IO) {
        val parsed = parseCustomUrl(source.detailUrl)
            ?: throw IllegalArgumentException("Nieprawidłowy adres źródła dodatkowego.")
        val (kind, target) = parsed
        if (kind == "media_film" || kind == "media_serial" || kind == "media") {
            val entry = store.findCustomMedia(target)
                ?: throw IllegalStateException("Nie znaleziono wpisu w źródłach dodatkowych.")
            return@withContext parseCuratedDetails(source, entry)
        }

        val config = store.findSource(kind)
        val baseUrl = config?.baseUrl ?: runCatching { java.net.URI(target).let { "${it.scheme}://${it.authority}" } }.getOrDefault("")
        if (baseUrl.isBlank()) throw IllegalStateException("Brak adresu strony źródła dodatkowego.")

        if (config?.type == ExtraSourceType.WORDPRESS && target.contains("/wp-json/wp/v2/posts/")) {
            val post = NativeHttp.getJsonObject("$target?_embed=1", referer = "$baseUrl/")
            return@withContext parseWordPressDetails(source, post, baseUrl)
        }

        val response = NativeHttp.get(target, referer = "$baseUrl/")
        val document = Jsoup.parse(response.body, response.finalUrl)
        val title = document.selectFirst("meta[property=og:title]")?.attr("content")
            .orEmpty().ifBlank { document.selectFirst("h1")?.text().orEmpty() }
            .ifBlank { document.title() }.trim()
        val description = document.selectFirst("meta[property=og:description]")?.attr("content")
            .orEmpty().ifBlank { document.selectFirst("meta[name=description]")?.attr("content").orEmpty() }
        val poster = NativeHttp.resolveUrl(baseUrl, document.selectFirst("meta[property=og:image]")?.attr("content").orEmpty())
            .ifBlank { source.posterUrl }
        val links = if (config?.type == ExtraSourceType.EKINO_MIRROR) {
            resolveMirrorLinks(document, response.finalUrl, baseUrl)
        } else extractEmbeds(document, response.finalUrl, baseUrl)
        ProviderDetails(
            source = source,
            title = Jsoup.parse(title).text().ifBlank { source.provider },
            description = Jsoup.parse(description).text(),
            posterUrl = poster,
            isSeries = false,
            links = links,
        )
    }

    override suspend fun loadEpisodeLinks(source: MediaSourceRef, episode: MediaEpisode): List<StreamLink> = withContext(Dispatchers.IO) {
        if (episode.links.isNotEmpty()) return@withContext episode.links
        val parsedEpisode = parseEpisodeUrl(episode.url)
        if (parsedEpisode != null) {
            val (mediaId, seasonNumber, episodeNumber) = parsedEpisode
            val entry = store.findCustomMedia(mediaId) ?: return@withContext emptyList()
            val seasons = entry.optJSONArray("seasons") ?: return@withContext emptyList()
            for (index in 0 until seasons.length()) {
                val season = seasons.optJSONObject(index) ?: continue
                if (season.optInt("number", 1) != seasonNumber) continue
                val episodes = season.optJSONArray("episodes") ?: continue
                for (episodeIndex in 0 until episodes.length()) {
                    val current = episodes.optJSONObject(episodeIndex) ?: continue
                    if (current.optInt("number", 1) == episodeNumber) return@withContext parseLinks(current.optJSONArray("links"))
                }
            }
            return@withContext emptyList()
        }
        runCatching {
            val parsed = parseCustomUrl(episode.url) ?: return@runCatching emptyList()
            val response = NativeHttp.get(parsed.second)
            extractEmbeds(Jsoup.parse(response.body, response.finalUrl), response.finalUrl, runCatching { java.net.URI(parsed.second).let { "${it.scheme}://${it.authority}" } }.getOrDefault(""))
        }.getOrDefault(emptyList())
    }

    fun addLocalSource(name: String, baseUrl: String, type: ExtraSourceType, category: String = "Popularne filmy") {
        val normalizedBase = baseUrl.trim().trimEnd('/')
        val uri = runCatching { java.net.URI(normalizedBase) }.getOrNull()
        require(uri != null && uri.scheme in setOf("http", "https") && !uri.host.isNullOrBlank()) {
            "Wprowadź poprawny adres strony (http lub https)."
        }
        val id = normalizedBase.lowercase(Locale.ROOT).replace(Regex("^https?://"), "")
            .replace(Regex("[^a-z0-9]+"), "-").trim('-').take(80)
        store.saveLocalSource(ExtraSourceConfig(id, name.trim().ifBlank { uri.host }, normalizedBase, type, category))
    }

    fun removeLocalSource(id: String) = store.removeLocalSource(id)

    private suspend fun loadSource(config: ExtraSourceConfig, query: String?): List<MediaItem> = when (config.type) {
        ExtraSourceType.WORDPRESS -> loadWordPress(config, query)
        ExtraSourceType.EKINO_MIRROR -> loadEkinoMirror(config, query)
        ExtraSourceType.HTML_AUTO -> loadHtmlAuto(config, query)
    }

    private suspend fun loadWordPress(config: ExtraSourceConfig, query: String?): List<MediaItem> {
        val endpoint = StringBuilder("${config.baseUrl}/wp-json/wp/v2/posts?")
            .append(if (query.isNullOrBlank()) "per_page=24" else "search=${NativeHttp.encode(query)}&per_page=20")
            .append("&_embed=1")
        val posts = NativeHttp.getJsonArray(endpoint.toString(), referer = "${config.baseUrl}/")
        return buildList {
            for (index in 0 until posts.length()) {
                val post = posts.optJSONObject(index) ?: continue
                val rawTitle = post.optJSONObject("title")?.optString("rendered").orEmpty()
                if (isPromo(rawTitle)) continue
                val content = post.optJSONObject("content")?.optString("rendered").orEmpty()
                if (extractEmbeds(Jsoup.parseBodyFragment(content), config.baseUrl, config.baseUrl).isEmpty()) continue
                val id = post.optString("id")
                if (id.isBlank()) continue
                val title = cleanDisplayTitle(rawTitle)
                if (title.isBlank()) continue
                val target = "${config.baseUrl}/wp-json/wp/v2/posts/$id"
                add(
                    MediaItem(
                        id = "custom:${config.id}|$target",
                        title = title,
                        posterUrl = featuredPoster(post),
                        detailUrl = "custom://${config.id}|$target",
                        category = config.category.ifBlank { config.name },
                        isSeries = false,
                        provider = config.name,
                        providerId = providerId,
                    ),
                )
            }
        }
    }

    private suspend fun loadEkinoMirror(config: ExtraSourceConfig, query: String?): List<MediaItem> {
        val response = if (query.isNullOrBlank()) {
            NativeHttp.get("${config.baseUrl}/", referer = "${config.baseUrl}/")
        } else {
            NativeHttp.postForm(
                "${config.baseUrl}/search/",
                mapOf("search_field" to query),
                referer = "${config.baseUrl}/",
            )
        }
        val document = Jsoup.parse(response.body, response.finalUrl)
        val results = linkedMapOf<String, MediaItem>()
        document.select("a[href]").forEach { anchor ->
            val href = anchor.attr("href")
            val isSeries = href.contains("/serie/show/")
            if (!isSeries && !href.contains("/movie/show/")) return@forEach
            val target = NativeHttp.resolveUrl(config.baseUrl, href)
            if (target.isBlank() || results.containsKey(target)) return@forEach
            val image = anchor.selectFirst("img")
            val poster = NativeHttp.resolveUrl(config.baseUrl, image?.attr("src").orEmpty().ifBlank { image?.attr("data-src").orEmpty() })
                .replace("/static/thumb/", "/static/normal/")
            val title = cleanDisplayTitle(anchor.attr("title").ifBlank { image?.attr("alt").orEmpty().ifBlank { anchor.text() } })
            if (title.isBlank()) return@forEach
            results[target] = createCustomItem(config, target, title, poster, isSeries, if (isSeries) "Popularne seriale" else config.category)
        }
        return results.values.take(30)
    }

    private suspend fun loadHtmlAuto(config: ExtraSourceConfig, query: String?): List<MediaItem> {
        val url = if (query.isNullOrBlank()) "${config.baseUrl}/" else "${config.baseUrl}/?s=${NativeHttp.encode(query)}"
        val response = NativeHttp.get(url, referer = "${config.baseUrl}/")
        return parseHtmlCards(Jsoup.parse(response.body, response.finalUrl), config, 30)
    }

    private fun parseHtmlCards(document: Document, config: ExtraSourceConfig, limit: Int): List<MediaItem> {
        val results = linkedMapOf<String, MediaItem>()
        document.select("a[href]").forEach { anchor ->
            if (results.size >= limit) return@forEach
            val rawHref = anchor.attr("href").trim()
            if (rawHref.isBlank() || rawHref == "#" || rawHref.startsWith("javascript:") ||
                listOf("/tag/", "/page/", "/login", "/rejestracja", "zwiastun").any { rawHref.contains(it, true) }
            ) return@forEach
            val image = anchor.selectFirst("img") ?: return@forEach
            val rawPoster = image.attr("data-src").ifBlank { image.attr("data-lazy-src") }.ifBlank { image.attr("src") }
            val poster = NativeHttp.resolveUrl(config.baseUrl, rawPoster)
            if (poster.isBlank() || poster.startsWith("data:") || listOf("logo", "avatar").any { poster.contains(it, true) }) return@forEach
            val title = cleanDisplayTitle(anchor.attr("title").ifBlank { image.attr("alt").ifBlank { anchor.text() } })
            if (title.length !in 2..120 || isPromo(title)) return@forEach
            val target = NativeHttp.resolveUrl(config.baseUrl, rawHref)
            if (!target.startsWith("http")) return@forEach
            results.putIfAbsent(target, createCustomItem(config, target, title, poster, false, config.category))
        }
        return results.values.toList()
    }

    private fun createCustomItem(
        config: ExtraSourceConfig,
        target: String,
        title: String,
        poster: String,
        isSeries: Boolean,
        category: String,
    ) = MediaItem(
        id = "custom:${config.id}|$target",
        title = title,
        posterUrl = poster,
        detailUrl = "custom://${config.id}|$target",
        category = category.ifBlank { config.name },
        isSeries = isSeries,
        provider = config.name,
        providerId = providerId,
    )

    private fun parseWordPressDetails(source: MediaSourceRef, post: JSONObject, baseUrl: String): ProviderDetails {
        val rawTitle = post.optJSONObject("title")?.optString("rendered").orEmpty()
        val content = post.optJSONObject("content")?.optString("rendered").orEmpty()
        val excerpt = post.optJSONObject("excerpt")?.optString("rendered").orEmpty()
        return ProviderDetails(
            source = source,
            title = cleanDisplayTitle(rawTitle).ifBlank { "Wideo" },
            description = Jsoup.parse(excerpt.ifBlank { content }).text().replace(Regex("\\s+"), " ").trim(),
            posterUrl = featuredPoster(post).ifBlank { source.posterUrl },
            isSeries = false,
            links = extractEmbeds(Jsoup.parseBodyFragment(content), baseUrl, baseUrl),
        )
    }

    private fun parseCuratedItem(json: JSONObject): MediaItem? {
        val id = json.optString("id").trim()
        val title = json.optString("title").trim()
        if (id.isBlank() || title.isBlank()) return null
        val isSeries = json.optBoolean("isSeries")
        val kind = if (isSeries) "media_serial" else "media_film"
        return MediaItem(
            id = "custom:$kind|$id",
            title = title,
            posterUrl = json.optString("posterUrl"),
            detailUrl = "custom://$kind|$id",
            category = json.optString("category").ifBlank { if (isSeries) "Popularne seriale" else "Popularne filmy" },
            isSeries = isSeries,
            provider = "Źródła dodatkowe",
            providerId = providerId,
        )
    }

    private fun parseCuratedDetails(source: MediaSourceRef, entry: JSONObject): ProviderDetails {
        val title = entry.optString("title").ifBlank { "Wideo" }
        val description = entry.optString("description")
        val poster = entry.optString("posterUrl").ifBlank { source.posterUrl }
        val isSeries = entry.optBoolean("isSeries")
        if (!isSeries) {
            return ProviderDetails(source, title, description, poster, false, links = parseLinks(entry.optJSONArray("links")))
        }
        val seasonsArray = entry.optJSONArray("seasons") ?: JSONArray()
        val seasons = buildList {
            for (index in 0 until seasonsArray.length()) {
                val season = seasonsArray.optJSONObject(index) ?: continue
                val seasonNumber = season.optInt("number", index + 1)
                val episodesJson = season.optJSONArray("episodes") ?: continue
                val episodes = buildList {
                    for (episodeIndex in 0 until episodesJson.length()) {
                        val episode = episodesJson.optJSONObject(episodeIndex) ?: continue
                        val number = episode.optInt("number", episodeIndex + 1)
                        add(
                            MediaEpisode(
                                number = number,
                                title = episode.optString("title").ifBlank { "Odcinek $number" },
                                url = "custom://episode|${entry.optString("id")}|$seasonNumber|$number",
                                links = parseLinks(episode.optJSONArray("links")),
                            ),
                        )
                    }
                }
                if (episodes.isNotEmpty()) add(MediaSeason(seasonNumber, episodes.sortedBy { it.number }))
            }
        }
        return ProviderDetails(source, title, description, poster, true, seasons = seasons)
    }

    private fun parseLinks(array: JSONArray?): List<StreamLink> {
        if (array == null) return emptyList()
        return buildList {
            for (index in 0 until array.length()) {
                val link = array.optJSONObject(index) ?: continue
                val url = link.optString("url").trim()
                if (!url.startsWith("http")) continue
                add(
                    StreamLink(
                        id = "custom:${url.hashCode()}",
                        url = url,
                        host = NativeHttp.hostOf(url),
                        language = link.optString("lang").ifBlank { "Lektor PL" },
                        quality = link.optString("quality").ifBlank { "HD" },
                        webFallback = !isDirectMediaUrl(url),
                    ),
                )
            }
        }
    }

    private fun extractEmbeds(document: Document, pageUrl: String, baseUrl: String): List<StreamLink> {
        val rawUrls = mutableListOf<String>()
        document.select("iframe, source, video[src]").forEach { element ->
            val raw = element.attr("src").ifBlank { element.attr("data-src") }
            if (raw.isNotBlank()) rawUrls += raw
        }
        if (rawUrls.isEmpty()) {
            val html = document.html()
            EMBED_REGEX.findAll(html).forEach { rawUrls += it.value }
        }
        val seen = mutableSetOf<String>()
        return rawUrls.mapNotNull { raw ->
            val url = NativeHttp.resolveUrl(pageUrl.ifBlank { baseUrl }, raw)
            val lower = url.lowercase(Locale.ROOT)
            if (!url.startsWith("http") || !seen.add(url) || listOf(
                    "youtube.com", "youtu.be", "facebook.com", "doubleclick", "googletagmanager",
                    "youtube-nocookie.com", "javascript:",
                ).any { lower.contains(it) } || listOf(".jpg", ".jpeg", ".png", ".webp", ".css", ".js").any { lower.substringBefore('?').endsWith(it) }
            ) return@mapNotNull null
            StreamLink(
                id = "custom:${url.hashCode()}",
                url = url,
                host = NativeHttp.hostOf(url),
                language = "PL",
                quality = "HD",
                headers = mapOf("Referer" to pageUrl),
                webFallback = !isDirectMediaUrl(url),
            )
        }
    }

    private suspend fun resolveMirrorLinks(document: Document, pageUrl: String, baseUrl: String): List<StreamLink> {
        val links = mutableListOf<StreamLink>()
        val pattern = Regex("ShowPlayer\\s*\\(\\s*'([^']+)'\\s*,\\s*'([^']+)'\\s*\\)")
        val body = document.html()
        for (match in pattern.findAll(body).take(4)) {
            val host = match.groupValues[1]
            val id = match.groupValues[2]
            if (host.contains("upzone", true)) continue
            val gateUrl = "$baseUrl/watch/f/${NativeHttp.encode(host)}/${NativeHttp.encode(id)}"
            val resolved = runCatching {
                val gate = NativeHttp.get(gateUrl, referer = pageUrl, allowHttpErrors = true)
                val gateDoc = Jsoup.parse(gate.body, gate.finalUrl)
                val target = gateDoc.selectFirst("a.buttonprch[href]")?.attr("href")
                    ?: gateDoc.selectFirst("a[href*=play.ekino]")?.attr("href")
                    ?: gateUrl
                NativeHttp.resolveUrl(gate.finalUrl, target)
            }.getOrDefault(gateUrl)
            if (links.none { it.url == resolved }) {
                links += StreamLink(
                    id = "custom:${resolved.hashCode()}",
                    url = resolved,
                    host = host,
                    headers = mapOf("Referer" to pageUrl),
                    webFallback = true,
                )
            }
        }
        return links.ifEmpty { extractEmbeds(document, pageUrl, baseUrl) }
    }

    private fun featuredPoster(post: JSONObject): String {
        val media = post.optJSONObject("_embedded")?.optJSONArray("wp:featuredmedia")?.optJSONObject(0)
        return media?.optString("source_url")?.trim().orEmpty()
    }

    private fun parseCustomUrl(value: String): Pair<String, String>? {
        if (!value.startsWith("custom://")) return null
        val remainder = value.removePrefix("custom://")
        val separator = remainder.indexOf('|')
        if (separator <= 0) return null
        return remainder.substring(0, separator) to remainder.substring(separator + 1)
    }

    private fun parseEpisodeUrl(value: String): Triple<String, Int, Int>? {
        if (!value.startsWith("custom://episode|")) return null
        val parts = value.removePrefix("custom://episode|").split('|')
        if (parts.size < 3) return null
        return Triple(parts[0], parts[1].toIntOrNull() ?: 1, parts[2].toIntOrNull() ?: 1)
    }

    private fun cleanDisplayTitle(raw: String): String = Jsoup.parse(raw).text()
        .replace(Regex("\\[(?:lektor|dubbing|napisy|pl|plsub|hd|fhd|cam)[^\\]]*\\]", RegexOption.IGNORE_CASE), "")
        .replace(Regex("\\s+PLSUB\\b", RegexOption.IGNORE_CASE), "")
        .replace(Regex("\\s+"), " ")
        .trim().substringBefore(" / ").substringBefore(" – ").trim()

    private fun isPromo(title: String): Boolean = listOf("zwiastun", "trailer", "zapowied", "teaser").any { title.contains(it, true) }

    private fun normalize(value: String): String = java.text.Normalizer
        .normalize(value.lowercase(Locale.ROOT), java.text.Normalizer.Form.NFD)
        .replace(Regex("\\p{Mn}+"), "")
        .replace(Regex("[^\\p{L}\\p{N}\\s]"), " ")
        .replace(Regex("\\s+"), " ").trim()

    private fun isDirectMediaUrl(url: String): Boolean = url.substringBefore('?').lowercase(Locale.ROOT)
        .let { it.endsWith(".m3u8") || it.endsWith(".mp4") || it.endsWith(".webm") }

    private companion object {
        val EMBED_REGEX = Regex(
            """https?://(?:ebd\\.cda\\.pl|(?:www\\.)?cda\\.pl/video/|vider\\.(?:info|pl)/|goodstream\\.vip|voe\\.sx|dood\\.[^\\s"'<>]+|lulustream\\.[^\\s"'<>]+|vidmoly\\.[^\\s"'<>]+|streamtape\\.[^\\s"'<>]+|mixdrop\\.[^\\s"'<>]+|mp4upload\\.[^\\s"'<>]+|ok\\.ru)[^\\s"'<>]*""",
            RegexOption.IGNORE_CASE,
        )
    }
}
