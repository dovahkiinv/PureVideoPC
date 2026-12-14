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
class BajeczkiRepository {
    suspend fun loadHome(): List<MediaItem> = withContext(Dispatchers.IO) {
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
                )
                result[item.id] = item
            }
        }
        result.values.toList()
    }

    suspend fun search(query: String): List<MediaItem> = withContext(Dispatchers.IO) {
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
                    ),
                )
            }
        }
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
