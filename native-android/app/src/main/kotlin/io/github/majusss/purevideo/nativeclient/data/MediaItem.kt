package io.github.majusss.purevideo.nativeclient.data

import org.json.JSONArray
import org.json.JSONObject

data class MediaSourceRef(
    val id: String,
    val providerId: String,
    val provider: String,
    val detailUrl: String,
    val posterUrl: String,
    val category: String,
    val isSeries: Boolean,
    val year: Int? = null,
    val title: String = "",
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("providerId", providerId)
        put("provider", provider)
        put("detailUrl", detailUrl)
        put("posterUrl", posterUrl)
        put("category", category)
        put("isSeries", isSeries)
        put("year", year ?: JSONObject.NULL)
        put("title", title)
    }

    companion object {
        fun fromJson(json: JSONObject): MediaSourceRef? {
            val id = json.optString("id").trim()
            val detailUrl = json.optString("detailUrl").trim()
            val providerId = json.optString("providerId").trim()
            if (id.isEmpty() || detailUrl.isEmpty() || providerId.isEmpty()) return null
            val year = json.opt("year")
            return MediaSourceRef(
                id = id,
                providerId = providerId,
                provider = json.optString("provider", providerId),
                detailUrl = detailUrl,
                posterUrl = json.optString("posterUrl"),
                category = json.optString("category"),
                isSeries = json.optBoolean("isSeries"),
                year = if (year is Number) year.toInt() else null,
                title = json.optString("title"),
            )
        }
    }
}

data class MediaItem(
    val id: String,
    val title: String,
    val posterUrl: String,
    val detailUrl: String,
    val category: String,
    val isSeries: Boolean,
    val provider: String = "Docchi.pl",
    val providerId: String = "docchi",
    val year: Int? = null,
    /** Provider variants matched to this title; empty on a single provider result. */
    val sourceEntries: List<MediaSourceRef> = emptyList(),
) {
    fun sources(): List<MediaSourceRef> = if (sourceEntries.isNotEmpty()) {
        sourceEntries
    } else {
        listOf(
            MediaSourceRef(
                id = id,
                providerId = providerId,
                provider = provider,
                detailUrl = detailUrl,
                posterUrl = posterUrl,
                category = category,
                isSeries = isSeries,
                year = year,
                title = title,
            ),
        )
    }

    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("title", title)
        put("posterUrl", posterUrl)
        put("detailUrl", detailUrl)
        put("category", category)
        put("isSeries", isSeries)
        put("provider", provider)
        put("providerId", providerId)
        put("year", year ?: JSONObject.NULL)
        put("sources", JSONArray().also { array -> sourceEntries.forEach { array.put(it.toJson()) } })
    }

    companion object {
        fun fromJson(json: JSONObject): MediaItem? {
            val id = json.optString("id").trim()
            val title = json.optString("title").trim()
            if (id.isEmpty() || title.isEmpty()) return null
            val yearValue = json.opt("year")
            val provider = json.optString("provider", "Docchi.pl")
            val providerId = json.optString("providerId").ifBlank { inferProviderId(provider, id) }
            val sourceArray = json.optJSONArray("sources")
            val sources = if (sourceArray == null) emptyList() else buildList {
                for (index in 0 until sourceArray.length()) {
                    val source = sourceArray.optJSONObject(index)?.let(MediaSourceRef::fromJson)
                    if (source != null) add(source)
                }
            }
            return MediaItem(
                id = id,
                title = title,
                posterUrl = json.optString("posterUrl"),
                detailUrl = json.optString("detailUrl"),
                category = json.optString("category"),
                isSeries = json.optBoolean("isSeries"),
                provider = provider,
                providerId = providerId,
                year = if (yearValue is Number) yearValue.toInt() else null,
                sourceEntries = sources,
            )
        }

        private fun inferProviderId(provider: String, id: String): String {
            if (id.contains(':')) return id.substringBefore(':')
            return when {
                provider.contains("Bajeczki", ignoreCase = true) -> "bajeczki"
                provider.contains("Obejrzyj", ignoreCase = true) -> "obejrzyjto"
                provider.contains("Ekino", ignoreCase = true) -> "ekino"
                provider.contains("Filman", ignoreCase = true) -> "filman"
                provider.contains("Custom", ignoreCase = true) -> "custom"
                else -> "docchi"
            }
        }
    }
}
