package io.github.majusss.purevideo.nativeclient.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.jsoup.Jsoup
import org.jsoup.nodes.Document
import org.jsoup.nodes.Element
import org.json.JSONObject
import java.util.Base64
import java.util.Locale

/** Filman catalogue/details adapter. Login and Cloudflare clearance are supplied by the user's WebView session. */
class FilmanRepository(private val accounts: AccountStore? = null) : NativeCatalogSource {
    override val providerId: String = "filman"
    private val cookieHeader: String? get() = accounts?.cookieHeader(providerId)

    override suspend fun loadHome(): List<MediaItem> = withContext(Dispatchers.IO) {
        val response = NativeHttp.get(BASE_URL, referer = "$BASE_URL/", cookieHeader = cookieHeader)
        val document = Jsoup.parse(response.body, response.finalUrl)
        val items = mutableListOf<MediaItem>()
        document.select("div#item-list, div[id=item-list]").forEach { list ->
            val category = list.parent()?.selectFirst("h3")?.text()?.trim().orEmpty().ifBlank { "Polecane" }
            list.children().forEach { card -> parseCard(card, category)?.let(items::add) }
        }
        if (items.isEmpty()) items += parseCards(document, "Polecane")
        items.distinctBy { it.id }.take(60)
    }

    override suspend fun search(query: String): List<MediaItem> = withContext(Dispatchers.IO) {
        val cleanQuery = query.trim()
        if (cleanQuery.isEmpty()) return@withContext emptyList()
        val url = "$BASE_URL/search?phrase=${NativeHttp.encode(cleanQuery)}"
        val response = NativeHttp.get(url, referer = "$BASE_URL/", cookieHeader = cookieHeader)
        val document = Jsoup.parse(response.body, response.finalUrl)
        val cards = parseCards(document, "Wyniki wyszukiwania")
        val needle = normalize(cleanQuery)
        cards.sortedBy { item ->
            val title = normalize(item.title)
            when {
                title == needle -> 0
                title.startsWith(needle) -> 1
                title.contains(needle) -> 2
                else -> 3
            }
        }.take(40)
    }

    override suspend fun loadDetails(source: MediaSourceRef): ProviderDetails = withContext(Dispatchers.IO) {
        val url = NativeHttp.resolveUrl(BASE_URL, source.detailUrl)
        val response = NativeHttp.get(url, referer = "$BASE_URL/", cookieHeader = cookieHeader)
        val document = Jsoup.parse(response.body, response.finalUrl)
        val titleElement = document.selectFirst("[itemprop=name]")
        val nestedName = titleElement?.children()?.firstOrNull()?.text().orEmpty()
        val title = (titleElement?.text().orEmpty().removePrefix(nestedName).trim())
            .ifBlank { titleElement?.text()?.trim().orEmpty() }
            .ifBlank { source.titleOrProvider() }
        val description = document.selectFirst(".description")?.text()?.trim().orEmpty()
        val poster = cleanImage(
            document.selectFirst("#single-poster img")?.attr("data-src"),
            document.selectFirst("#single-poster img")?.attr("src"),
        ).ifBlank { source.posterUrl }
        val episodeList = document.selectFirst("#episode-list")
        val isSeries = episodeList != null || url.contains("/serie/", ignoreCase = true)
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

        val seasons = mutableListOf<MediaSeason>()
        episodeList?.children()?.forEachIndexed { seasonIndex, seasonElement ->
            val seasonHeading = seasonElement.selectFirst("h2, h3, h4, .season-title")?.text()
                ?: seasonElement.children().firstOrNull()?.text().orEmpty()
            val seasonNumber = Regex("\\d+").find(seasonHeading)?.value?.toIntOrNull() ?: seasonIndex + 1
            val episodeElements = seasonElement.select("a[href]").filter { link ->
                val href = link.attr("href")
                href.isNotBlank() && !href.contains("#") &&
                    (link.parent()?.tagName() in setOf("li", "div", "span") || link.hasAttr("data-episode"))
            }
            val episodes = episodeElements.mapIndexedNotNull { episodeIndex, link ->
                val episodeUrl = NativeHttp.resolveUrl(response.finalUrl, link.attr("href"))
                if (episodeUrl.isBlank()) return@mapIndexedNotNull null
                val episodeTitle = link.text().trim().ifBlank { "Odcinek ${episodeIndex + 1}" }
                val number = Regex("(?:odc(?:inek)?\\.?\\s*)?(\\d+)", RegexOption.IGNORE_CASE)
                    .find(episodeTitle)?.groupValues?.getOrNull(1)?.toIntOrNull() ?: episodeIndex + 1
                MediaEpisode(number, episodeTitle, episodeUrl)
            }.distinctBy { it.url }.sortedBy { it.number }
            if (episodes.isNotEmpty()) seasons += MediaSeason(seasonNumber, episodes)
        }
        ProviderDetails(
            source = source,
            title = title,
            description = description,
            posterUrl = poster,
            isSeries = true,
            seasons = seasons.sortedBy { it.number },
        )
    }

    override suspend fun loadEpisodeLinks(source: MediaSourceRef, episode: MediaEpisode): List<StreamLink> =
        withContext(Dispatchers.IO) {
            if (episode.links.isNotEmpty()) return@withContext episode.links
            val response = NativeHttp.get(
                NativeHttp.resolveUrl(BASE_URL, episode.url),
                referer = "$BASE_URL/",
                cookieHeader = cookieHeader,
            )
            extractHostLinks(Jsoup.parse(response.body, response.finalUrl), response.finalUrl)
        }

    private fun parseCards(document: Document, category: String): List<MediaItem> = buildList {
        document.select(".col-xs-6.col-sm-3.col-lg-2, #item-list > *, .movies-list-item").forEach { card ->
            parseCard(card, category)?.let(::add)
        }
    }

    private fun parseCard(card: Element, category: String): MediaItem? {
        val poster = card.selectFirst(".poster") ?: card
        val anchor = poster.selectFirst("a[href]") ?: return null
        val title = (anchor.attr("title").ifBlank { card.selectFirst(".film_title")?.text().orEmpty() })
            .trim().substringBefore('/').trim()
        val image = poster.selectFirst("img")
        val posterUrl = cleanImage(image?.attr("data-src"), image?.attr("src"))
        val target = NativeHttp.resolveUrl(BASE_URL, anchor.attr("href"))
        if (title.isBlank() || title.equals("Brak danych", true) || posterUrl.isBlank() ||
            target.isBlank() || !target.startsWith("http") || target == BASE_URL
        ) return null
        val series = target.contains("/serie/", ignoreCase = true)
        return MediaItem(
            id = "filman:$target",
            title = title,
            posterUrl = posterUrl,
            detailUrl = target,
            category = category,
            isSeries = series,
            provider = "Filman.cc",
            providerId = providerId,
        )
    }

    private fun extractHostLinks(document: Document, pageUrl: String): List<StreamLink> {
        val seen = mutableSetOf<String>()
        return document.select("tbody tr").mapNotNull { row ->
            val encoded = row.selectFirst("a[data-iframe]")?.attr("data-iframe")?.trim().orEmpty()
            if (encoded.isBlank()) return@mapNotNull null
            val decoded = runCatching {
                String(Base64.getMimeDecoder().decode(encoded), Charsets.UTF_8).trim()
            }.getOrElse { return@mapNotNull null }
            val target = if (decoded.startsWith("{")) {
                runCatching {
                    val json = JSONObject(decoded)
                    json.optString("src").ifBlank { json.optString("url") }
                }.getOrDefault(decoded)
            } else decoded
            val url = NativeHttp.resolveUrl(pageUrl, target)
            if (!url.startsWith("http") || !seen.add(url)) return@mapNotNull null
            val columns = row.select("td")
            val language = columns.getOrNull(1)?.text()?.trim().orEmpty().ifBlank { "PL" }
            val quality = columns.getOrNull(2)?.text()?.trim().orEmpty().ifBlank { "HD" }
            StreamLink(
                id = "filman:${url.hashCode()}",
                url = url,
                host = NativeHttp.hostOf(url),
                language = language,
                quality = quality,
                headers = mapOf("Referer" to pageUrl, "User-Agent" to NativeHttp.USER_AGENT),
                webFallback = true,
            )
        }
    }

    private fun cleanImage(dataSrc: String?, src: String?): String {
        for (candidate in listOf(dataSrc, src)) {
            val raw = candidate?.trim().orEmpty()
            if (raw.isBlank() || raw.startsWith("data:") || raw.contains("blank.")) continue
            val resolved = NativeHttp.resolveUrl(BASE_URL, raw)
            if (resolved.startsWith("http")) return resolved
        }
        return ""
    }

    private fun normalize(value: String): String = value.lowercase(Locale.ROOT)
        .replace(Regex("\\p{Mn}+"), "")
        .replace(Regex("[^\\p{L}\\p{N}\\s]"), " ")
        .replace(Regex("\\s+"), " ")
        .trim()

    private fun MediaSourceRef.titleOrProvider(): String = provider.ifBlank { "Filman.cc" }

    private companion object {
        const val BASE_URL = "https://filman.cc"
    }
}
