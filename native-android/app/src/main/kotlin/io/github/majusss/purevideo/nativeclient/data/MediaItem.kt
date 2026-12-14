package io.github.majusss.purevideo.nativeclient.data

import org.json.JSONObject

data class MediaItem(
    val id: String,
    val title: String,
    val posterUrl: String,
    val detailUrl: String,
    val category: String,
    val isSeries: Boolean,
    val provider: String = "Docchi.pl",
    val year: Int? = null,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        put("title", title)
        put("posterUrl", posterUrl)
        put("detailUrl", detailUrl)
        put("category", category)
        put("isSeries", isSeries)
        put("provider", provider)
        put("year", year ?: JSONObject.NULL)
    }

    companion object {
        fun fromJson(json: JSONObject): MediaItem? {
            val id = json.optString("id").trim()
            val title = json.optString("title").trim()
            if (id.isEmpty() || title.isEmpty()) return null
            val yearValue = json.opt("year")
            return MediaItem(
                id = id,
                title = title,
                posterUrl = json.optString("posterUrl"),
                detailUrl = json.optString("detailUrl"),
                category = json.optString("category"),
                isSeries = json.optBoolean("isSeries"),
                provider = json.optString("provider", "Docchi.pl"),
                year = if (yearValue is Number) yearValue.toInt() else null,
            )
        }
    }
}
