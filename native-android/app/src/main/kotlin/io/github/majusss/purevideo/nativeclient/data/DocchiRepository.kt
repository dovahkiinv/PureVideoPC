package io.github.majusss.purevideo.nativeclient.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.text.Normalizer
import java.util.Locale

/** First live source adapter; the other Flutter providers will be migrated next. */
class DocchiRepository : NativeCatalogSource {
    override val providerId: String = "docchi"
    private var catalogCache: List<MediaItem> = emptyList()
    private var catalogFetchedAtMs: Long = 0L

    override suspend fun loadHome(): List<MediaItem> = withContext(Dispatchers.IO) {
        val result = linkedMapOf<String, MediaItem>()

        runCatching { requestArray("/episodes/latest") }
            .getOrNull()
            ?.let { latest ->
                for (index in 0 until latest.length()) {
                    val item = latest.optJSONObject(index) ?: continue
                    val slug = item.optString("anime_id").trim()
                    val title = displayTitle(item)
                    val cover = normalizeCover(item.optString("cover"))
                    if (slug.isBlank() || title.isBlank()) continue
                    val movie = MediaItem(
                        id = "docchi:$slug",
                        title = title,
                        posterUrl = cover,
                        detailUrl = "/docchi/series/$slug",
                        category = "Anime · Seriale",
                        isSeries = true,
                    )
                    result.putIfAbsent(movie.id, movie)
                    if (result.size >= 28) break
                }
            }

        val catalog = loadCatalogOnIo()
        var moviesAdded = 0
        var seriesAdded = 0
        for (item in catalog.sortedByDescending { it.year ?: 0 }) {
            if (result.containsKey(item.id)) continue
            if (item.isSeries && seriesAdded < 14) {
                result[item.id] = item
                seriesAdded++
            } else if (!item.isSeries && moviesAdded < 18) {
                result[item.id] = item
                moviesAdded++
            }
            if (moviesAdded >= 18 && seriesAdded >= 14) break
        }
        result.values.toList()
    }

    override suspend fun search(query: String): List<MediaItem> = withContext(Dispatchers.IO) {
        val tokens = normalize(query).split(' ').filter(String::isNotBlank)
        if (tokens.isEmpty()) return@withContext emptyList()

        loadCatalogOnIo()
            .mapNotNull { item ->
                val normalizedTitle = normalize(item.title)
                if (!tokens.all { token -> normalizedTitle.contains(token) }) return@mapNotNull null
                val score = when {
                    normalizedTitle == normalize(query) -> 100_000
                    normalizedTitle.startsWith(normalize(query)) -> 20_000
                    else -> 0
                } + (item.year ?: 0)
                score to item
            }
            .sortedByDescending { it.first }
            .take(25)
            .map { it.second }
    }

    private fun loadCatalogOnIo(): List<MediaItem> {
        val now = System.currentTimeMillis()
        if (catalogCache.isNotEmpty() && now - catalogFetchedAtMs < CACHE_DURATION_MS) {
            return catalogCache
        }

        val response = requestArray("/series/list")
        val seen = mutableSetOf<String>()
        val catalog = buildList {
            for (index in 0 until response.length()) {
                val item = response.optJSONObject(index) ?: continue
                if (item.optBoolean("adult_content") ||
                    item.optString("adult_content").equals("true", ignoreCase = true)
                ) continue

                val slug = item.optString("slug").trim()
                val title = displayTitle(item)
                val cover = normalizeCover(item.optString("cover"))
                if (slug.isBlank() || title.isBlank() || !seen.add(slug)) continue

                val seriesType = item.optString("series_type").uppercase(Locale.ROOT)
                val episodeCount = item.optString("episodes").toIntOrNull() ?: 0
                val isMovie = seriesType == "MOVIE" && episodeCount <= 1
                val year = item.optString("season_year").toIntOrNull()
                add(
                    MediaItem(
                        id = "docchi:$slug",
                        title = title,
                        posterUrl = cover,
                        detailUrl = if (isMovie) "/docchi/movie/$slug" else "/docchi/series/$slug",
                        category = if (isMovie) "Anime" else "Anime · Seriale",
                        isSeries = !isMovie,
                        year = year,
                    ),
                )
            }
        }
        catalogCache = catalog
        catalogFetchedAtMs = now
        return catalog
    }

    override suspend fun loadDetails(source: MediaSourceRef): ProviderDetails = withContext(Dispatchers.IO) {
        val slug = source.detailUrl.substringAfterLast('/').trim()
        if (slug.isBlank()) throw IllegalArgumentException("Brak identyfikatora tytułu Docchi.")
        val seriesData = runCatching { requestObject("/series/find/$slug") }.getOrNull()
        val countData = runCatching { requestArray("/episodes/count/$slug") }.getOrNull()
        val title = seriesData?.let(::displayTitle).orEmpty().ifBlank { source.provider }
        val description = seriesData?.optString("description").orEmpty().trim()
        val poster = normalizeCover(seriesData?.optString("cover").orEmpty()).ifBlank { source.posterUrl }
        val seriesType = seriesData?.optString("series_type").orEmpty().uppercase(Locale.ROOT)
        val totalEpisodes = seriesData?.optString("episodes")?.toIntOrNull() ?: 0
        val availableEpisodes = linkedSetOf<Int>()
        if (countData != null) {
            for (index in 0 until countData.length()) {
                val value = countData.optJSONObject(index)?.optString("anime_episode_number")?.toIntOrNull()
                if (value != null && value > 0) availableEpisodes += value
            }
        }
        if (availableEpisodes.isEmpty() && totalEpisodes > 0) {
            (1..totalEpisodes.coerceAtMost(500)).forEach { availableEpisodes.add(it) }
        }
        if (availableEpisodes.isEmpty()) availableEpisodes += 1

        val treatAsMovie = (source.detailUrl.contains("/docchi/movie/") || seriesType == "MOVIE") &&
            availableEpisodes.size <= 1
        if (treatAsMovie) {
            val episode = availableEpisodes.first()
            val links = runCatching { parseEpisodePlayers(requestArray("/episodes/find/$slug/$episode")) }
                .getOrDefault(emptyList())
            ProviderDetails(
                source = source,
                title = title,
                description = description,
                posterUrl = poster,
                isSeries = false,
                links = links,
            )
        } else {
            val episodes = availableEpisodes.sorted().map { number ->
                MediaEpisode(
                    number = number,
                    title = "Odcinek $number",
                    url = "/docchi/ep/$slug/$number",
                )
            }
            ProviderDetails(
                source = source,
                title = title,
                description = description,
                posterUrl = poster,
                isSeries = true,
                seasons = listOf(MediaSeason(number = 1, episodes = episodes)),
            )
        }
    }

    override suspend fun loadEpisodeLinks(source: MediaSourceRef, episode: MediaEpisode): List<StreamLink> =
        withContext(Dispatchers.IO) {
            val parts = episode.url.split('/').filter(String::isNotBlank)
            if (parts.size < 4) return@withContext episode.links
            val slug = parts[parts.lastIndex - 1]
            val number = parts.last()
            parseEpisodePlayers(requestArray("/episodes/find/$slug/$number"))
        }

    private fun parseEpisodePlayers(data: JSONArray): List<StreamLink> {
        val entries = buildList<JSONObject> {
            for (index in 0 until data.length()) data.optJSONObject(index)?.let { add(it) }
        }.sortedBy { hostingPriority(it.optString("player_hosting")) }
        val seen = mutableSetOf<String>()
        return entries.mapNotNull { entry ->
            val url = entry.optString("player").trim()
            if (!url.startsWith("http") || !seen.add(url)) return@mapNotNull null
            val hosting = entry.optString("player_hosting").trim()
            val lower = hosting.lowercase(Locale.ROOT)
            if (listOf("mega", "google drive", "gdrive", "lycoris").any { lower.contains(it) }) return@mapNotNull null
            val translator = entry.optString("translator_title").trim()
            val label = if (translator.isNotBlank() && hosting.isNotBlank()) {
                "Napisy PL · $translator ($hosting)"
            } else if (hosting.isNotBlank()) "Napisy PL ($hosting)" else "Napisy PL"
            StreamLink(
                id = "docchi:${url.hashCode()}",
                url = url,
                host = hosting.ifBlank { NativeHttp.hostOf(url) },
                language = label,
                quality = "HD",
                webFallback = true,
            )
        }
    }

    private fun hostingPriority(hosting: String): Int {
        val host = hosting.lowercase(Locale.ROOT)
        return when {
            "cda" in host -> 0
            "byse" in host || "filemoon" in host -> 1
            "vidara" in host -> 2
            "lulustream" in host || "luluvdo" in host -> 3
            "earnvids" in host || "vidhide" in host || "filelions" in host -> 4
            "dood" in host || "playmogo" in host -> 5
            "mp4upload" in host -> 6
            "vidmoly" in host -> 8
            else -> 15
        }
    }

    private fun requestObject(path: String): JSONObject {
        val connection = URL("$API_BASE$path").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "GET"
            connection.connectTimeout = CONNECT_TIMEOUT_MS
            connection.readTimeout = READ_TIMEOUT_MS
            connection.setRequestProperty("User-Agent", USER_AGENT)
            connection.setRequestProperty("Referer", "https://docchi.pl/")
            connection.setRequestProperty("Origin", "https://docchi.pl")
            connection.setRequestProperty("Accept", "application/json")
            val status = connection.responseCode
            val stream = if (status in 200..299) connection.inputStream else connection.errorStream
            val body = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
            if (status !in 200..299) throw IllegalStateException("Docchi API returned HTTP $status")
            return JSONObject(body)
        } finally {
            connection.disconnect()
        }
    }

    private fun requestArray(path: String): JSONArray {
        val connection = URL("$API_BASE$path").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "GET"
            connection.connectTimeout = CONNECT_TIMEOUT_MS
            connection.readTimeout = READ_TIMEOUT_MS
            connection.setRequestProperty("User-Agent", USER_AGENT)
            connection.setRequestProperty("Referer", "https://docchi.pl/")
            connection.setRequestProperty("Origin", "https://docchi.pl")
            connection.setRequestProperty("Accept", "application/json")
            val status = connection.responseCode
            val stream = if (status in 200..299) connection.inputStream else connection.errorStream
            val body = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
            if (status !in 200..299) {
                throw IllegalStateException("Docchi API returned HTTP $status")
            }
            return JSONArray(body)
        } finally {
            connection.disconnect()
        }
    }

    private fun displayTitle(item: JSONObject): String {
        val english = item.optString("title_en").trim()
        val main = item.optString("title").trim()
        return english.ifBlank { main }
    }

    private fun normalizeCover(raw: String): String {
        val value = raw.trim()
        return when {
            value.startsWith("//") -> "https:$value"
            value.startsWith("http://") -> value.replaceFirst("http://", "https://")
            else -> value
        }
    }

    private fun normalize(raw: String): String = Normalizer
        .normalize(raw.trim().lowercase(Locale.ROOT), Normalizer.Form.NFD)
        .replace(Regex("\\p{Mn}+"), "")
        .replace(Regex("\\s+"), " ")
        .trim()

    private companion object {
        const val API_BASE = "https://api.docchi.pl/v1"
        const val CACHE_DURATION_MS = 20 * 60 * 1000L
        const val CONNECT_TIMEOUT_MS = 12_000
        const val READ_TIMEOUT_MS = 15_000
        const val USER_AGENT = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
    }
}
