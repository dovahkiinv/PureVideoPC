package io.github.majusss.purevideo.nativeclient.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import org.jsoup.Jsoup
import org.jsoup.nodes.Document
import org.jsoup.nodes.Element
import java.util.Locale

/** Ekino.ws HTML adapter. Site login/CAPTCHA is performed by the user in the embedded system WebView. */
class EkinoRepository(private val accounts: AccountStore? = null) : NativeCatalogSource {
    override val providerId: String = "ekino"

    override suspend fun loadHome(): List<MediaItem> = coroutineScope {
        val pages = listOf(
            "/" to "Polecane",
            "/serie/" to "Seriale",
            "/movie/cat/kategoria%5B2,5%5D" to "Bajki dla dzieci",
            "/movie/cat/kategoria%5B12%5D" to "Familijne",
            "/movie/cat/kategoria%5B1%5D" to "Akcja",
            "/movie/cat/kategoria%5B17%5D" to "Komedia",
            "/movie/cat/kategoria%5B15%5D" to "Horror",
            "/movie/cat/kategoria%5B31%5D" to "Thriller",
            "/movie/cat/kategoria%5B28%5D" to "Sci-Fi",
        )
        pages.map { (path, category) ->
            async(Dispatchers.IO) {
                runCatching { fetchPage(path, category) }.getOrDefault(emptyList())
            }
        }.awaitAll().flatten().distinctBy { it.id }.take(180)
    }

    override suspend fun search(query: String): List<MediaItem> = withContext(Dispatchers.IO) {
        val clean = query.trim()
        if (clean.isEmpty()) return@withContext emptyList()
        val url = "$BASE_URL/search/qf/?q=${NativeHttp.encode(clean)}"
        val response = NativeHttp.get(url, referer = "$BASE_URL/", cookieHeader = cookieHeader())
        captureCookies(response)
        val document = Jsoup.parse(response.body, response.finalUrl)
        val items = parseMovieCards(document, "Wyniki wyszukiwania")
        val queryKey = normalize(clean)
        items.sortedBy { item ->
            val title = normalize(item.title)
            when {
                title == queryKey -> 0
                title.startsWith(queryKey) -> 1
                title.contains(queryKey) -> 2
                else -> 3
            }
        }
    }

    override suspend fun loadDetails(source: MediaSourceRef): ProviderDetails = withContext(Dispatchers.IO) {
        val url = NativeHttp.resolveUrl(BASE_URL, sanitizeUrl(source.detailUrl))
        val response = NativeHttp.get(url, referer = "$BASE_URL/", cookieHeader = cookieHeader())
        captureCookies(response)
        val document = Jsoup.parse(response.body, response.finalUrl)
        val title = cleanTitle(document.selectFirst("h1.title")?.text() ?: document.selectFirst("h1")?.text().orEmpty())
            .ifBlank { source.provider }
        val description = document.selectFirst(".descriptionMovie")?.text().orEmpty()
            .lineSequence().map(String::trim).filter { it.isNotBlank() && !it.startsWith("Edit:", true) }.joinToString("\n")
        val poster = normalizeImage(document.selectFirst(".moviePoster")?.attr("src").orEmpty())
            .ifBlank { source.posterUrl }
        val seriesContainer = document.selectFirst("#list-series")
        val isSeries = seriesContainer != null || url.contains("/serie/", ignoreCase = true)
        if (!isSeries) {
            return@withContext ProviderDetails(
                source = source,
                title = title,
                description = description,
                posterUrl = poster,
                isSeries = false,
                links = extractHostLinks(document, response.finalUrl),
            )
        }

        val seasons = parseSeasons(seriesContainer)
        ProviderDetails(
            source = source,
            title = title,
            description = description,
            posterUrl = poster,
            isSeries = true,
            seasons = seasons,
        )
    }

    override suspend fun loadEpisodeLinks(source: MediaSourceRef, episode: MediaEpisode): List<StreamLink> =
        withContext(Dispatchers.IO) {
            if (episode.links.isNotEmpty()) return@withContext episode.links
            val response = NativeHttp.get(
                NativeHttp.resolveUrl(BASE_URL, sanitizeUrl(episode.url)),
                referer = "$BASE_URL/",
                cookieHeader = cookieHeader(),
            )
            captureCookies(response)
            extractHostLinks(Jsoup.parse(response.body, response.finalUrl), response.finalUrl)
        }

    private suspend fun fetchPage(path: String, category: String): List<MediaItem> {
        val normalizedPath = path.replace("[", "%5B").replace("]", "%5D")
        val response = NativeHttp.get(
            "$BASE_URL$normalizedPath",
            referer = "$BASE_URL/",
            cookieHeader = cookieHeader(),
        )
        captureCookies(response)
        val document = Jsoup.parse(response.body, response.finalUrl)
        val items = if (path == "/serie/") parseSeriesPage(document) else parseMovieCards(document, category)
        if (items.isNotEmpty()) return items
        // Some category pages use the same card containers as search.
        return parseMovieCards(document, category)
    }

    private fun parseMovieCards(document: Document, category: String): List<MediaItem> = buildList {
        document.select(".movies-list-item").forEach { card ->
            val link = card.selectFirst(".cover-list a[href]") ?: return@forEach
            val url = normalizeDetailUrl(link.attr("href"))
            if (url.isBlank()) return@forEach
            val image = link.selectFirst("img")?.attr("src").orEmpty()
            val poster = normalizeImage(image)
            val title = cleanTitle(
                card.selectFirst(".opis-list .title a")?.text()
                    ?: card.selectFirst(".title a")?.text()
                    ?: link.attr("title").ifBlank { link.selectFirst("img")?.attr("alt").orEmpty() },
            )
            if (title.isBlank() || poster.isBlank()) return@forEach
            add(createItem(title, poster, url, category))
        }
    }

    private fun parseSeriesPage(document: Document): List<MediaItem> {
        val results = linkedMapOf<String, MediaItem>()
        document.select("#posters a[href]").forEach { link ->
            val target = normalizeDetailUrl(link.attr("href"))
            if (!target.contains("/serie/show/")) return@forEach
            val poster = normalizeImage(link.selectFirst("img")?.attr("src").orEmpty())
            val title = cleanTitle(link.attr("title").removePrefix("Oglądaj:").ifBlank { link.text() })
            if (target.isBlank() || title.isBlank() || poster.isBlank()) return@forEach
            results.putIfAbsent(target, createItem(title, poster, target, "Popularne seriale", true))
        }
        parseMovieCards(document, "Seriale").forEach { item -> results.putIfAbsent(item.detailUrl, item.copy(isSeries = true)) }
        return results.values.toList()
    }

    private fun parseSeasons(container: Element?): List<MediaSeason> {
        if (container == null) return emptyList()
        val sections = container.children()
        val results = mutableListOf<MediaSeason>()
        var index = 0
        while (index < sections.size) {
            val heading = sections[index]
            if (heading.tagName() != "p" && heading.selectFirst("p") == null) {
                index++
                continue
            }
            val headingText = heading.text()
            val seasonNumber = Regex("\\d+").find(headingText)?.value?.toIntOrNull() ?: (results.size + 1)
            var list: Element? = null
            var searchIndex = index + 1
            while (searchIndex < sections.size && sections[searchIndex].tagName() != "p") {
                if (sections[searchIndex].tagName() == "ul") {
                    list = sections[searchIndex]
                    index = searchIndex
                    break
                }
                searchIndex++
            }
            val episodes = list?.select("li a[href]")?.mapIndexedNotNull { episodeIndex, link ->
                parseEpisode(link, episodeIndex + 1)
            }.orEmpty()
            if (episodes.isNotEmpty()) results += MediaSeason(seasonNumber, episodes.sortedBy { it.number })
            index++
        }

        if (results.isEmpty()) {
            container.select("ul.list-series").forEachIndexed { seasonIndex, list ->
                val episodes = list.select("li a[href]").mapIndexedNotNull { episodeIndex, link ->
                    parseEpisode(link, episodeIndex + 1)
                }.sortedBy { it.number }
                if (episodes.isNotEmpty()) results += MediaSeason(seasonIndex + 1, episodes)
            }
        }
        return results.sortedBy { it.number }
    }

    private fun parseEpisode(link: Element, fallback: Int): MediaEpisode? {
        val url = NativeHttp.resolveUrl(BASE_URL, link.attr("href"))
        if (url.isBlank()) return null
        val title = link.text().trim().ifBlank { "Odcinek $fallback" }
        val numberText = link.parent()?.selectFirst("div")?.text().orEmpty().ifBlank { title }
        val number = Regex("\\d+").find(numberText)?.value?.toIntOrNull() ?: fallback
        return MediaEpisode(number, title, sanitizeUrl(url))
    }

    private suspend fun extractHostLinks(document: Document, pageUrl: String): List<StreamLink> {
        val candidates = mutableListOf<Pair<String, String>>()
        val seen = mutableSetOf<String>()
        document.select(".tab-content .tab-pane[role=tabpanel] a[onclick]").forEach { anchor ->
            val onclick = anchor.attr("onclick")
            val match = SHOW_PLAYER.find(onclick) ?: return@forEach
            val host = match.groupValues[1].trim()
            val id = match.groupValues[2].trim()
            if (host.isBlank() || id.isBlank() || isDeadHost(host)) return@forEach
            val gate = "$BASE_URL/watch/f/${NativeHttp.encode(host)}/${NativeHttp.encode(id)}"
            if (seen.add(gate)) candidates += host to gate
        }
        // If markup exposes a working embed directly, prefer that over a gate page.
        document.select("iframe[src], video source[src]").forEach { iframe ->
            val url = NativeHttp.resolveUrl(pageUrl, iframe.attr("src"))
            if (url.startsWith("http") && seen.add(url)) candidates += NativeHttp.hostOf(url) to url
        }

        val result = mutableListOf<StreamLink>()
        for ((host, gateUrl) in candidates.take(4)) {
            val resolved = runCatching {
                val gateResponse = NativeHttp.get(gateUrl, referer = pageUrl, cookieHeader = cookieHeader())
                captureCookies(gateResponse)
                val gateDoc = Jsoup.parse(gateResponse.body, gateResponse.finalUrl)
                var playable = gateDoc.selectFirst("a.buttonprch[href]")?.attr("href")
                    ?: gateDoc.selectFirst("a[href*=play.ekino]")?.attr("href")
                    ?: gateDoc.selectFirst("iframe[src]")?.attr("src")
                if (playable.isNullOrBlank()) return@runCatching gateUrl
                playable = NativeHttp.resolveUrl(gateResponse.finalUrl, playable)
                if (playable.contains("ekino.link") || playable.contains("play.ekino")) {
                    val playerResponse = NativeHttp.get(playable, referer = gateUrl, cookieHeader = cookieHeader(), allowHttpErrors = true)
                    captureCookies(playerResponse)
                    val playerDoc = Jsoup.parse(playerResponse.body, playerResponse.finalUrl)
                    val iframe = playerDoc.selectFirst("iframe[src]")?.attr("src")
                    if (!iframe.isNullOrBlank()) playable = NativeHttp.resolveUrl(playerResponse.finalUrl, iframe)
                }
                playable
            }.getOrDefault(gateUrl)
            if (result.any { it.url == resolved }) continue
            result += StreamLink(
                id = "ekino:${resolved.hashCode()}",
                url = resolved,
                host = host,
                language = "PL",
                quality = "HD",
                headers = mapOf("Referer" to pageUrl, "User-Agent" to NativeHttp.USER_AGENT),
                webFallback = true,
            )
            if (result.size >= 3) break
        }
        return result
    }

    private fun createItem(title: String, poster: String, url: String, category: String, series: Boolean? = null): MediaItem {
        val isSeries = series ?: url.contains("/serie/", ignoreCase = true) || category.contains("serial", ignoreCase = true)
        return MediaItem(
            id = "ekino:$url",
            title = title,
            posterUrl = poster,
            detailUrl = url,
            category = category,
            isSeries = isSeries,
            provider = "Ekino.ws",
            providerId = providerId,
        )
    }

    private fun normalizeDetailUrl(raw: String): String {
        val url = NativeHttp.resolveUrl(BASE_URL, raw)
        return if (url.contains("/serie/", ignoreCase = true) && !url.endsWith('/')) "$url/" else url
    }

    private fun normalizeImage(raw: String): String {
        var url = raw.trim().replace("/static/thumb/", "/static/normal/")
        if (url.isBlank()) return ""
        url = NativeHttp.resolveUrl(BASE_URL, url)
        return url.takeIf { it.startsWith("http") }.orEmpty()
    }

    private fun cleanTitle(raw: String): String {
        val title = Jsoup.parse(raw).text().replace('\u00a0', ' ').trim()
            .substringBefore(" / ").replace(
                Regex("\\s*-\\s*(?:HD|CAM|4K|FHD|AI|PL|Dubbing|Lektor|Napisy)(?:\\s+.*)?$", RegexOption.IGNORE_CASE),
                "",
            ).trim()
        return title
    }

    private fun sanitizeUrl(url: String) = url.trim().replace("[", "%5B").replace("]", "%5D")

    private fun normalize(raw: String): String {
        val decomposed = java.text.Normalizer.normalize(raw.lowercase(Locale.ROOT), java.text.Normalizer.Form.NFD)
        return decomposed.replace(Regex("\\p{Mn}+"), "").replace(Regex("[^\\p{L}\\p{N}\\s]"), " ")
            .replace(Regex("\\s+"), " ").trim()
    }

    private fun cookieHeader(): String? = accounts?.cookieHeader(providerId)

    private fun captureCookies(response: NativeHttp.Response) {
        val accountStore = accounts ?: return
        val allCookies = linkedMapOf<String, String>()
        accountStore.get(providerId)?.cookies?.let(allCookies::putAll)
        response.headers.entries.filter { it.key.equals("Set-Cookie", ignoreCase = true) }
            .flatMap { it.value }
            .forEach { header ->
                val first = header.substringBefore(';')
                val separator = first.indexOf('=')
                if (separator <= 0) return@forEach
                val name = first.substring(0, separator).trim()
                val value = first.substring(separator + 1).trim()
                if (value == "deleted" || header.contains("Max-Age=0", true)) allCookies.remove(name)
                else if (name.isNotBlank() && value.isNotBlank()) allCookies[name] = value
            }
        if (allCookies.isNotEmpty()) {
            val login = accountStore.get(providerId)?.login ?: "Gość"
            runCatching { accountStore.save(providerId, login, allCookies.entries.joinToString("; ") { "${it.key}=${it.value}" }) }
        }
    }

    private companion object {
        const val BASE_URL = "https://ekino.ws"
        val SHOW_PLAYER = Regex("ShowPlayer\\s*\\(\\s*'([^']+)'\\s*,\\s*'([^']+)'\\s*\\)")
        val DEAD_HOSTS = setOf(
            "playtube", "upzone", "hqq", "flashx", "bit", "rload", "clip", "playerbox", "openload",
            "vidtodo", "streamango", "vshare", "ssb", "streamsb", "userload", "abc", "goo", "upvid", "just",
        )

        fun isDeadHost(host: String) = DEAD_HOSTS.any { host.contains(it, ignoreCase = true) }
    }
}
