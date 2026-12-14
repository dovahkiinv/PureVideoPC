package io.github.majusss.purevideo.nativeclient.data

import android.text.Html
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.Normalizer
import java.util.Locale

/** Public WordPress catalog adapter for Bajeczki.org. */
class BajeczkiRepository : NativeCatalogSource {
    override val providerId: String = "bajeczki"

    override suspend fun loadHome(): List<MediaItem> = withContext(Dispatchers.IO) {
        val movies = runCatching {
            requestArray("/posts?categories=$MOVIES_CATEGORY&per_page=35&_embed=1")
        }.getOrNull()
        val recent = runCatching {
            requestArray("/posts?per_page=50&_embed=1")
        }.getOrNull()
        val categories = runCatching {
            requestArray("/categories?per_page=60&orderby=id&order=desc")
        }.getOrNull()

        val categoryMap = mutableMapOf<Int, JSONObject>()
        if (categories != null) {
            for (index in 0 until categories.length()) {
                val category = categories.optJSONObject(index) ?: continue
                val id = category.optInt("id", -1)
                if (id >= 0) categoryMap[id] = category
            }
        }

        val result = linkedMapOf<String, MediaItem>()
        val seenCategoryIds = mutableSetOf<Int>()
        if (recent != null) {
            for (index in 0 until recent.length()) {
                val post = recent.optJSONObject(index) ?: continue
                val title = cleanTitle(rendered(post, "title"))
                val categoryIds = post.optJSONArray("categories")?.toIntList().orEmpty()
                if (isTrailer(title, categoryIds)) continue
                val content = rendered(post, "content")
                if (!hasEmbed(content)) continue
                val poster = featuredPoster(post)
                if (poster.isBlank()) continue

                for (categoryId in categoryIds) {
                    if (categoryId in IGNORED_CATEGORIES || !seenCategoryIds.add(categoryId)) continue
                    val category = categoryMap[categoryId] ?: continue
                    val categoryName = decodeHtml(category.optString("name"))
                    val categorySlug = category.optString("slug").lowercase(Locale.ROOT)
                    if (categoryName.isBlank() || categorySlug.contains("zwiastun") || categorySlug.contains("artykul")) continue
                    val item = MediaItem(
                        id = "bajeczki:series:$categoryId",
                        title = categoryName,
                        posterUrl = poster,
                        detailUrl = "/bajeczki/series/$categoryId",
                        category = "Dla dzieci · Seriale",
                        isSeries = true,
                        provider = "Bajeczki.org",
                        providerId = "bajeczki",
                    )
                    result[item.id] = item
                    break
                }
            }
        }

        val seenTitles = mutableSetOf<String>()
        if (movies != null) {
            for (index in 0 until movies.length()) {
                val post = movies.optJSONObject(index) ?: continue
                val postId = post.optString("id").trim()
                if (postId.isBlank()) continue
                val rawTitle = rendered(post, "title")
                val categoryIds = post.optJSONArray("categories")?.toIntList().orEmpty()
                if (isTrailer(rawTitle, categoryIds)) continue
                val title = cleanTitle(rawTitle)
                val content = rendered(post, "content")
                val key = normalize(title)
                if (title.isBlank() || key.isBlank() || !seenTitles.add(key) || !hasEmbed(content)) continue
                val item = MediaItem(
                    id = "bajeczki:movie:$postId",
                    title = title,
                    posterUrl = featuredPoster(post),
                    detailUrl = "/bajeczki/movie/$postId",
                    category = "Familijne",
                    isSeries = false,
                    provider = "Bajeczki.org",
                        providerId = "bajeczki",
                )
                result[item.id] = item
            }
        }
        result.values.toList()
    }

    override suspend fun loadDetails(source: MediaSourceRef): ProviderDetails = withContext(Dispatchers.IO) {
        val parts = source.detailUrl.split('/').filter(String::isNotBlank)
        val isSeries = parts.getOrNull(1) == "series"
        val id = parts.lastOrNull()?.toIntOrNull()
            ?: throw IllegalArgumentException("Nieprawidłowy adres Bajeczki.org.")

        if (!isSeries) {
            val post = requestObject("/posts/$id?_embed=1")
            val rawTitle = rendered(post, "title")
            val content = rendered(post, "content")
            val title = cleanTitle(rawTitle).ifBlank { "Film" }
            val excerpt = decodeHtml(rendered(post, "excerpt"))
            return@withContext ProviderDetails(
                source = source,
                title = title,
                description = excerpt,
                posterUrl = featuredPoster(post).ifBlank { source.posterUrl },
                isSeries = false,
                links = extractLinks(content, languageFromTitle(rawTitle)),
            )
        }

        val category = runCatching { requestObject("/categories/$id") }.getOrNull()
        val posts = requestArray("/posts?categories=$id&per_page=100&orderby=date&order=asc&_embed=1")
        val title = category?.let { decodeHtml(it.optString("name")) }.orEmpty().ifBlank { source.provider }
        val description = category?.let { decodeHtml(it.optString("description")) }.orEmpty()
        val episodes = mutableListOf<MediaEpisode>()
        var poster = ""
        var fallbackNumber = 1
        for (index in 0 until posts.length()) {
            val post = posts.optJSONObject(index) ?: continue
            val rawTitle = rendered(post, "title")
            val categories = post.optJSONArray("categories")?.toIntList().orEmpty()
            if (isTrailer(rawTitle, categories)) continue
            val content = rendered(post, "content")
            val links = extractLinks(content, languageFromTitle(rawTitle))
            if (links.isEmpty()) continue
            if (poster.isBlank()) poster = featuredPoster(post)
            val postId = post.optString("id").trim()
            if (postId.isBlank()) continue
            val episodeTitle = decodeHtml(rawTitle).ifBlank { "Odcinek $fallbackNumber" }
            val number = parseEpisodeNumber(episodeTitle, fallbackNumber)
            episodes += MediaEpisode(number, episodeTitle, "/bajeczki/post/$postId", links)
            fallbackNumber++
        }
        ProviderDetails(
            source = source,
            title = title,
            description = description,
            posterUrl = poster.ifBlank { source.posterUrl },
            isSeries = true,
            seasons = if (episodes.isEmpty()) emptyList() else listOf(
                MediaSeason(1, episodes.sortedBy { it.number }),
            ),
        )
    }

    override suspend fun loadEpisodeLinks(source: MediaSourceRef, episode: MediaEpisode): List<StreamLink> =
        withContext(Dispatchers.IO) {
            if (episode.links.isNotEmpty()) return@withContext episode.links
            val postId = episode.url.substringAfterLast('/').toIntOrNull() ?: return@withContext emptyList()
            val post = requestObject("/posts/$postId")
            extractLinks(rendered(post, "content"), languageFromTitle(rendered(post, "title")))
        }

    override suspend fun search(query: String): List<MediaItem> = withContext(Dispatchers.IO) {
        val normalizedQuery = normalize(query)
        if (normalizedQuery.isBlank()) return@withContext emptyList()
        val encodedQuery = java.net.URLEncoder.encode(query.trim(), Charsets.UTF_8.name())
        val posts = requestArray("/posts?search=$encodedQuery&per_page=30&_embed=1")
        val seen = mutableSetOf<String>()
        buildList {
            for (index in 0 until posts.length()) {
                val post = posts.optJSONObject(index) ?: continue
                val rawTitle = rendered(post, "title")
                val title = cleanTitle(rawTitle)
                val titleKey = normalize(title)
                if (titleKey.isBlank() || !titleKey.contains(normalizedQuery) || !seen.add(titleKey)) continue
                val categories = post.optJSONArray("categories")?.toIntList().orEmpty()
                if (isTrailer(rawTitle, categories) || !hasEmbed(rendered(post, "content"))) continue
                val id = post.optString("id").trim()
                if (id.isBlank()) continue
                add(
                    MediaItem(
                        id = "bajeczki:movie:$id",
                        title = title,
                        posterUrl = featuredPoster(post),
                        detailUrl = "/bajeczki/movie/$id",
                        category = "Familijne",
                        isSeries = false,
                        provider = "Bajeczki.org",
                        providerId = "bajeczki",
                    ),
                )
            }
        }
    }

    private fun requestObject(path: String): JSONObject {
        val connection = URL("$API_BASE$path").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "GET"
            connection.connectTimeout = CONNECT_TIMEOUT_MS
            connection.readTimeout = READ_TIMEOUT_MS
            connection.setRequestProperty("User-Agent", USER_AGENT)
            connection.setRequestProperty("Referer", "https://bajeczki.org/")
            connection.setRequestProperty("Accept", "application/json")
            val status = connection.responseCode
            val stream = if (status in 200..299) connection.inputStream else connection.errorStream
            val body = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
            if (status !in 200..299) throw IllegalStateException("Bajeczki API returned HTTP $status")
            return JSONObject(body)
        } finally {
            connection.disconnect()
        }
    }

    private fun extractLinks(content: String, language: String): List<StreamLink> {
        if (content.isBlank()) return emptyList()
        val document = org.jsoup.Jsoup.parseBodyFragment(content, "https://bajeczki.org/")
        val candidates = buildList {
            document.select("iframe, source, video[src]").forEach { element ->
                val raw = element.attr("src").ifBlank { element.attr("data-src") }
                if (raw.isNotBlank()) add(raw)
            }
        }.ifEmpty {
            Regex("""https?://(?:ebd\.cda\.pl|goodstream\.vip|voe\.sx|dood\.[^\s"'<>]+|lulustream\.[^\s"'<>]+|vidmoly\.[^\s"'<>]+|streamtape\.[^\s"'<>]+|mixdrop\.[^\s"'<>]+)[^\s"'<>]*""", RegexOption.IGNORE_CASE)
                .findAll(content).map { it.value }.toList()
        }
        val seen = mutableSetOf<String>()
        return candidates.mapNotNull { raw ->
            val url = NativeHttp.resolveUrl("https://bajeczki.org/", raw)
            val lower = url.lowercase(Locale.ROOT)
            if (!url.startsWith("http") || lower.contains("youtube.com") || lower.contains("youtu.be") ||
                lower.contains("doubleclick") || lower.contains("bajeczki.org") ||
                listOf(".jpg", ".jpeg", ".png", ".webp", ".gif", ".js", ".css").any { lower.endsWith(it) } ||
                !seen.add(url)
            ) return@mapNotNull null
            StreamLink(
                id = "bajeczki:${url.hashCode()}",
                url = url,
                host = NativeHttp.hostOf(url),
                language = language,
                quality = "HD",
                headers = mapOf("Referer" to "https://bajeczki.org/"),
                webFallback = true,
            )
        }
    }

    private fun languageFromTitle(raw: String): String {
        val lower = raw.lowercase(Locale.ROOT)
        return when {
            "dubbing" in lower -> "Dubbing PL"
            "lektor" in lower -> "Lektor PL"
            "napisy" in lower || "plsub" in lower -> "Napisy PL"
            else -> "PL"
        }
    }

    private fun parseEpisodeNumber(title: String, fallback: Int): Int {
        val seasonEpisode = Regex("""S\d+E(\d+)""", RegexOption.IGNORE_CASE).find(title)
        val episode = Regex("""(?:^|\s)(?:E|Odcinek|Odc\.?)\s*0*(\d+)""", RegexOption.IGNORE_CASE).find(title)
        return (seasonEpisode?.groupValues?.getOrNull(1) ?: episode?.groupValues?.getOrNull(1))?.toIntOrNull() ?: fallback
    }

    private fun requestArray(path: String): JSONArray {
        val connection = URL("$API_BASE$path").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "GET"
            connection.connectTimeout = CONNECT_TIMEOUT_MS
            connection.readTimeout = READ_TIMEOUT_MS
            connection.setRequestProperty("User-Agent", USER_AGENT)
            connection.setRequestProperty("Referer", "https://bajeczki.org/")
            connection.setRequestProperty("Accept", "application/json")
            val status = connection.responseCode
            val stream = if (status in 200..299) connection.inputStream else connection.errorStream
            val body = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
            if (status !in 200..299) throw IllegalStateException("Bajeczki API returned HTTP $status")
            return JSONArray(body)
        } finally {
            connection.disconnect()
        }
    }

    private fun rendered(post: JSONObject, key: String): String =
        post.optJSONObject(key)?.optString("rendered").orEmpty()

    private fun featuredPoster(post: JSONObject): String {
        val media = post.optJSONObject("_embedded")
            ?.optJSONArray("wp:featuredmedia")
            ?.optJSONObject(0)
        val poster = media?.optString("source_url")?.trim().orEmpty()
        return when {
            poster.startsWith("//") -> "https:$poster"
            poster.startsWith("http://") -> poster.replaceFirst("http://", "https://")
            else -> poster
        }
    }

    private fun hasEmbed(content: String): Boolean =
        Regex("<(?:iframe|source)\\b", RegexOption.IGNORE_CASE).containsMatchIn(content) ||
            Regex("https?://(?:ebd\\.cda\\.pl|goodstream\\.vip|voe\\.sx|dood\\.)", RegexOption.IGNORE_CASE)
                .containsMatchIn(content)

    private fun cleanTitle(raw: String): String = decodeHtml(raw)
        .replace(Regex("\\[(?:lektor|dubbing|napisy|pl|plsub|hd|fhd|cam)[^\\]]*\\]", RegexOption.IGNORE_CASE), "")
        .replace(Regex("\\s+PLSUB\\b", RegexOption.IGNORE_CASE), "")
        .replace(Regex("\\s+"), " ")
        .trim()
        .substringBefore(" / ")
        .substringBefore(" – ")
        .trim()

    private fun decodeHtml(raw: String): String =
        Html.fromHtml(raw, Html.FROM_HTML_MODE_LEGACY).toString()
            .replace('\u00a0', ' ')
            .replace(Regex("\\s+"), " ")
            .trim()

    private fun isTrailer(title: String, categories: List<Int>): Boolean {
        if (categories.any { it == TRAILER_CATEGORY || it == ARTICLE_CATEGORY }) return true
        val lower = title.lowercase(Locale.ROOT)
        return listOf("zwiastun", "trailer", "zapowied", "teaser", "wraca!!!").any { lower.contains(it) }
    }

    private fun normalize(raw: String): String = Normalizer
        .normalize(raw.lowercase(Locale.ROOT), Normalizer.Form.NFD)
        .replace(Regex("\\p{Mn}+"), "")
        .replace(Regex("[^\\p{L}\\p{N}\\s]"), "")
        .replace(Regex("\\s+"), " ")
        .trim()

    private fun JSONArray.toIntList(): List<Int> = buildList {
        for (index in 0 until length()) {
            val value = opt(index)
            when (value) {
                is Number -> add(value.toInt())
                is String -> value.toIntOrNull()?.let(::add)
            }
        }
    }

    private companion object {
        const val API_BASE = "https://bajeczki.org/wp-json/wp/v2"
        const val MOVIES_CATEGORY = 1924
        const val TRAILER_CATEGORY = 6143
        const val ARTICLE_CATEGORY = 6947
        const val CONNECT_TIMEOUT_MS = 12_000
        const val READ_TIMEOUT_MS = 15_000
        const val USER_AGENT = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36"
        val IGNORED_CATEGORIES = setOf(1, MOVIES_CATEGORY, TRAILER_CATEGORY, ARTICLE_CATEGORY, 6954)
    }
}
