package io.github.majusss.purevideo.nativeclient.data

import android.text.Html
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.text.Normalizer
import java.util.Locale

/** Public/guest catalog adapter. Account cookies will be added in the account-migration stage. */
class ObejrzyjtoRepository(private val accounts: AccountStore? = null) : NativeCatalogSource {
    override val providerId: String = "obejrzyjto"

    override suspend fun loadHome(): List<MediaItem> = coroutineScope {
        val requests = listOf(
            "/" to null,
            "/genre/animacja" to "Bajki dla dzieci",
            "/genre/familijny" to "Familijne",
            "/movies" to "Popularne filmy",
            "/movies?page=2" to "Popularne filmy",
            "/series" to "Popularne seriale",
            "/genre/akcja" to "Akcja",
            "/genre/komedia" to "Komedia",
            "/genre/horror" to "Horror",
            "/genre/thriller" to "Thriller",
            "/genre/sci-fi" to "Sci-Fi",
            "/genre/dramat" to "Dramat",
        )
        val results = requests.map { (path, category) ->
            async(Dispatchers.IO) {
                runCatching {
                    val bootstrap = requestBootstrap(path) ?: return@runCatching emptyList()
                    if (category == null) parseHomeLoaders(bootstrap)
                    else parseChannel(bootstrap, category, filterAdult = category == "Bajki dla dzieci" || category == "Familijne")
                }.getOrDefault(emptyList())
            }
        }.awaitAll()

        val items = results.flatten().distinctBy { it.id }
        if (items.isEmpty()) throw IllegalStateException("Obejrzyj.to nie zwróciło dostępnych tytułów.")
        items
    }

    override suspend fun search(query: String): List<MediaItem> = withContext(Dispatchers.IO) {
        val trimmed = query.trim()
        if (trimmed.isEmpty()) return@withContext emptyList()
        val encoded = URLEncoder.encode(trimmed, Charsets.UTF_8.name()).replace("+", "%20")
        val response = requestJson("/api/v1/search/$encoded?limit=12")
        val results = response.optJSONArray("results") ?: return@withContext emptyList()
        val seen = mutableSetOf<String>()
        buildList {
            for (index in 0 until results.length()) {
                val item = results.optJSONObject(index) ?: continue
                val modelType = item.optString("model_type")
                if (modelType.isNotBlank() && modelType != "title") continue
                val isSeries = item.optBoolean("is_series")
                val title = item.optString("name").trim()
                val poster = normalizePoster(item.optString("poster"))
                val id = item.optString("id").trim()
                if (title.isBlank() || poster.isBlank() || id.isBlank()) continue
                val key = normalize(title)
                if (!seen.add(key)) continue

                val primaryVideo = item.optJSONObject("primary_video")
                val primaryId = primaryVideo?.optString("id")?.takeIf(String::isNotBlank)
                if (primaryId == null && !isSeries) continue
                val detailPath = primaryId?.let { "/watch/$it" } ?: "/titles/$id/${slugify(title)}"
                add(
                    MediaItem(
                        id = "obejrzyjto:$id",
                        title = title,
                        posterUrl = poster,
                        detailUrl = detailPath,
                        category = if (isSeries) "Seriale" else "Filmy",
                        isSeries = isSeries,
                        provider = "Obejrzyj.to",
                        providerId = "obejrzyjto",
                    ),
                )
            }
        }
    }

    private fun parseHomeLoaders(root: JSONObject): List<MediaItem> {
        val channel = root.optJSONObject("loaders")
            ?.optJSONObject("channelPage")
            ?.optJSONObject("channel")
            ?.optJSONObject("content")
            ?.optJSONArray("data") ?: return emptyList()
        val items = mutableListOf<MediaItem>()
        for (index in 0 until channel.length()) {
            val loader = channel.optJSONObject(index) ?: continue
            val loaderName = loader.optString("name").trim()
            val lower = loaderName.lowercase(Locale.ROOT)
            if (listOf("wkrótce", "wkrotce", "zapowied", "upcoming").any { lower.contains(it) }) continue
            val content = loader.optJSONObject("content")?.optJSONArray("data") ?: continue
            for (movieIndex in 0 until content.length()) {
                val item = content.optJSONObject(movieIndex) ?: continue
                parseMovie(item, loaderName)?.let(items::add)
            }
        }
        return items
    }

    private fun parseChannel(root: JSONObject, category: String, filterAdult: Boolean): List<MediaItem> {
        val content = root.optJSONObject("loaders")
            ?.optJSONObject("channelPage")
            ?.optJSONObject("channel")
            ?.optJSONObject("content")
            ?.optJSONArray("data") ?: return emptyList()
        return buildList {
            for (index in 0 until content.length()) {
                val item = content.optJSONObject(index) ?: continue
                if (filterAdult && isAdult(item)) continue
                parseMovie(item, category)?.let(::add)
            }
        }
    }

    private fun parseMovie(item: JSONObject, category: String?): MediaItem? {
        val title = item.optString("name").trim()
        val poster = normalizePoster(item.optString("poster"))
        val id = item.optString("id").trim()
        if (title.isBlank() || poster.isBlank() || id.isBlank()) return null

        val isSeries = item.optBoolean("is_series")
        val primaryVideo = item.optJSONObject("primary_video")
        val primaryId = primaryVideo?.optString("id")?.takeIf(String::isNotBlank)
        val detailUrl = when {
            !isSeries && primaryId != null && !isTrailer(primaryVideo) -> "/watch/$primaryId"
            !isSeries -> return null
            primaryId != null && !isTrailer(primaryVideo) -> "/watch/$primaryId"
            item.optJSONObject("latest_episode_video")?.optString("id")?.isNotBlank() == true ->
                "/watch/${item.optJSONObject("latest_episode_video")!!.optString("id")}"
            else -> "/titles/$id/${slugify(title)}"
        }

        val categories = mutableSetOf<String>()
        category?.takeIf(String::isNotBlank)?.let(categories::add)
        val genres = item.optJSONArray("genres")
        if (genres != null) {
            for (index in 0 until genres.length()) {
                val genre = genres.optJSONObject(index) ?: continue
                val name = genre.optString("name").lowercase(Locale.ROOT).trim()
                when (name) {
                    "animacja" -> if (!isAdult(item)) categories.add("Bajki dla dzieci")
                    "familijny" -> if (!isAdult(item)) categories.add("Familijne")
                    "akcja" -> categories.add("Akcja")
                    "komedia" -> categories.add("Komedia")
                    "horror" -> categories.add("Horror")
                    "thriller" -> categories.add("Thriller")
                    "dramat" -> categories.add("Dramat")
                    else -> if (name.contains("sci-fi") || name.contains("scifi")) categories.add("Sci-Fi")
                }
            }
        }

        return MediaItem(
            id = "obejrzyjto:$id",
            title = title,
            posterUrl = poster,
            detailUrl = detailUrl,
            category = categories.joinToString(" · ").ifBlank { if (isSeries) "Seriale" else "Filmy" },
            isSeries = isSeries,
            provider = "Obejrzyj.to",
                        providerId = "obejrzyjto",
        )
    }

    override suspend fun loadDetails(source: MediaSourceRef): ProviderDetails = withContext(Dispatchers.IO) {
        val bootstrap = requestBootstrap(source.detailUrl)
            ?: throw IllegalStateException("Obejrzyj.to nie udostępniło danych tytułu.")
        val loaders = bootstrap.optJSONObject("loaders")
        val page = loaders?.optJSONObject("watchPage")
            ?: loaders?.optJSONObject("titlePage")
            ?: throw IllegalStateException("Brak szczegółów tytułu Obejrzyj.to.")
        val details = page.optJSONObject("title") ?: page
        val title = details.optString("name").trim().ifBlank { source.provider }
        val description = Html.fromHtml(
            details.optString("description"),
            Html.FROM_HTML_MODE_LEGACY,
        ).toString().trim()
        val poster = normalizePoster(details.optString("poster")).ifBlank { source.posterUrl }
        val isSeries = details.optBoolean("is_series", source.isSeries)
        val videoObjects = collectVideos(page, details)
        val links = toStreamLinks(videoObjects)

        if (!isSeries) {
            return@withContext ProviderDetails(
                source = source,
                title = title,
                description = description,
                posterUrl = poster,
                isSeries = false,
                links = links,
            )
        }

        val titleId = details.optString("id").toLongOrNull()
            ?: source.id.substringAfter(':').toLongOrNull()
            ?: throw IllegalStateException("Brak ID serialu Obejrzyj.to.")
        val seasonPayload = runCatching { requestJson("/api/v1/titles/$titleId/seasons") }.getOrNull()
        val seasonArray = seasonPayload?.optJSONObject("pagination")?.optJSONArray("data")
            ?: seasonPayload?.optJSONArray("data")
        val seasonCount = seasonArray?.length() ?: details.optInt("seasons_count", 0)
        val slug = slugify(title)
        val seasons = mutableListOf<MediaSeason>()
        for (seasonIndex in 1..seasonCount.coerceAtMost(50)) {
            val endpoint = "/api/v1/titles/$titleId/seasons/$seasonIndex/episodes" +
                "?perPage=999&excludeDescription=true&query=&orderBy=episode_number&orderDir=asc&page=1"
            val episodePayload = runCatching { requestJson(endpoint) }.getOrNull() ?: continue
            val episodesJson = episodePayload.optJSONObject("pagination")?.optJSONArray("data")
                ?: episodePayload.optJSONArray("data") ?: continue
            val episodes = mutableListOf<MediaEpisode>()
            for (index in 0 until episodesJson.length()) {
                val entry = episodesJson.optJSONObject(index) ?: continue
                val episodeTitle = entry.optString("name").trim()
                if (episodeTitle.isBlank()) continue
                val number = entry.optInt("episode_number", index + 1).coerceAtLeast(1)
                episodes += MediaEpisode(
                    number = number,
                    title = episodeTitle,
                    url = "/titles/$titleId/$slug/season/$seasonIndex/episode/$number",
                )
            }
            if (episodes.isNotEmpty()) seasons += MediaSeason(seasonIndex, episodes.sortedBy { it.number })
        }
        ProviderDetails(
            source = source,
            title = title,
            description = description,
            posterUrl = poster,
            isSeries = true,
            seasons = seasons,
            links = links,
        )
    }

    override suspend fun loadEpisodeLinks(source: MediaSourceRef, episode: MediaEpisode): List<StreamLink> =
        withContext(Dispatchers.IO) {
            if (episode.links.isNotEmpty()) return@withContext episode.links
            val bootstrap = requestBootstrap(episode.url) ?: return@withContext emptyList()
            val loaders = bootstrap.optJSONObject("loaders")
            val page = loaders?.optJSONObject("episodePage")
                ?: loaders?.optJSONObject("watchPage") ?: return@withContext emptyList()
            val details = page.optJSONObject("episode") ?: page
            toStreamLinks(collectVideos(page, details))
        }

    private fun collectVideos(page: JSONObject, details: JSONObject): List<JSONObject> {
        val seen = mutableSetOf<String>()
        return buildList {
            fun addVideo(video: JSONObject?) {
                if (video == null) return
                val key = video.optString("id") + "|" + video.optString("src")
                if (seen.add(key)) add(video)
            }
            fun addArray(array: JSONArray?) {
                if (array == null) return
                for (index in 0 until array.length()) addVideo(array.optJSONObject(index))
            }
            addArray(page.optJSONObject("episode")?.optJSONArray("videos"))
            addVideo(page.optJSONObject("video"))
            addArray(page.optJSONArray("alternative_videos"))
            addArray(details.optJSONArray("videos"))
        }
    }

    private fun toStreamLinks(videos: List<JSONObject>): List<StreamLink> {
        val seen = mutableSetOf<String>()
        return videos.mapNotNull { video ->
            if (isTrailer(video)) return@mapNotNull null
            val url = video.optString("src").trim().substringBefore("?autoplay=1")
            if (!url.startsWith("http") || !seen.add(url)) return@mapNotNull null
            val languageType = video.optString("language_type").lowercase(Locale.ROOT)
            val language = when {
                "lektor" in languageType && "napisy" in languageType -> "Lektor/Napisy"
                "lektor" in languageType -> "Lektor PL"
                "dubbing" in languageType -> "Dubbing PL"
                "napisy" in languageType -> "Napisy PL"
                video.optString("language").isNotBlank() -> video.optString("language").uppercase(Locale.ROOT)
                else -> "PL"
            }
            val direct = url.substringBefore('?').lowercase(Locale.ROOT).let {
                it.endsWith(".m3u8") || it.endsWith(".mp4") || it.endsWith(".webm")
            }
            StreamLink(
                id = "obejrzyjto:${video.optString("id", url.hashCode().toString())}",
                url = url,
                host = NativeHttp.hostOf(url),
                language = language,
                quality = video.optString("quality").ifBlank { "HD" }.uppercase(Locale.ROOT),
                headers = mapOf("Referer" to "$BASE_URL/"),
                webFallback = !direct,
            )
        }
    }

    private fun requestBootstrap(path: String): JSONObject? = parseBootstrap(requestText(path))

    private fun requestText(path: String): String = request(path, accept = "text/html,application/xhtml+xml")

    private fun requestJson(path: String): JSONObject = JSONObject(request(path, accept = "application/json"))

    private fun request(path: String, accept: String): String {
        val connection = URL("$BASE_URL$path").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "GET"
            connection.connectTimeout = CONNECT_TIMEOUT_MS
            connection.readTimeout = READ_TIMEOUT_MS
            connection.instanceFollowRedirects = true
            connection.setRequestProperty("User-Agent", USER_AGENT)
            connection.setRequestProperty("Referer", "$BASE_URL/")
            accounts?.cookieHeader(providerId)?.let { connection.setRequestProperty("Cookie", it) }
            connection.setRequestProperty("Accept", accept)
            val status = connection.responseCode
            val stream = if (status in 200..299) connection.inputStream else connection.errorStream
            val body = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
            if (status !in 200..299) throw IllegalStateException("Obejrzyj.to returned HTTP $status")
            if (body.contains("cf-wrapper", ignoreCase = true)) {
                throw IllegalStateException("Obejrzyj.to zwróciło stronę ochrony Cloudflare.")
            }
            return body
        } finally {
            connection.disconnect()
        }
    }

    private fun parseBootstrap(body: String): JSONObject? {
        val marker = body.indexOf("window.bootstrapData")
        if (marker < 0) return null
        val start = body.indexOf('{', marker)
        if (start < 0) return null
        val scriptEnd = body.indexOf("</script>", start).let { if (it < 0) body.length else it }

        var depth = 0
        var inString = false
        var escaped = false
        for (index in start until scriptEnd) {
            val char = body[index]
            if (inString) {
                if (escaped) escaped = false
                else if (char == '\\') escaped = true
                else if (char == '"') inString = false
                continue
            }
            when (char) {
                '"' -> inString = true
                '{' -> depth++
                '}' -> {
                    depth--
                    if (depth == 0) return runCatching { JSONObject(body.substring(start, index + 1)) }.getOrNull()
                }
            }
        }
        return null
    }

    private fun isAdult(item: JSONObject): Boolean {
        val certification = item.optString("certification").lowercase(Locale.ROOT).trim()
        return certification in setOf("ma", "r", "18", "nc-17")
    }

    private fun isTrailer(video: JSONObject?): Boolean {
        if (video == null) return true
        val category = video.optString("category").lowercase(Locale.ROOT)
        val name = video.optString("name").lowercase(Locale.ROOT)
        val source = video.optString("src").lowercase(Locale.ROOT)
        return category in setOf("trailer", "teaser", "clip") ||
            listOf("zwiastun", "trailer", "youtube").any { name.contains(it) } ||
            source.contains("youtube.com") || source.contains("youtu.be")
    }

    private fun normalizePoster(raw: String): String = when {
        raw.startsWith("//") -> "https:$raw"
        raw.startsWith("/") -> "$BASE_URL$raw"
        raw.startsWith("http://") -> raw.replaceFirst("http://", "https://")
        else -> raw.trim()
    }

    private fun normalize(raw: String): String = Normalizer
        .normalize(raw.lowercase(Locale.ROOT), Normalizer.Form.NFD)
        .replace(Regex("\\p{Mn}+"), "")
        .replace(Regex("[^\\p{L}\\p{N}\\s]"), "")
        .replace(Regex("\\s+"), " ")
        .trim()

    private fun slugify(raw: String): String = Normalizer
        .normalize(raw.lowercase(Locale.ROOT), Normalizer.Form.NFD)
        .replace(Regex("\\p{Mn}+"), "")
        .replace(Regex("[^a-z0-9\\s-]"), " ")
        .trim()
        .replace(Regex("\\s+"), "-")
        .replace(Regex("-+"), "-")

    private companion object {
        const val BASE_URL = "https://obejrzyj.to"
        const val CONNECT_TIMEOUT_MS = 12_000
        const val READ_TIMEOUT_MS = 15_000
        const val USER_AGENT = "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
    }
}
