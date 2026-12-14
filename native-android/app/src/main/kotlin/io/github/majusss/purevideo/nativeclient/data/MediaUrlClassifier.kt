package io.github.majusss.purevideo.nativeclient.data

import java.net.URI
import java.net.URLDecoder
import java.nio.charset.StandardCharsets
import java.util.Locale

/** Identifies actual media resources so they are sent to Media3 instead of a blank embed page. */
object MediaUrlClassifier {
    private val mediaExtensions = setOf(".m3u8", ".mp4", ".mpd", ".webm", ".m4v", ".mov")
    private val mediaQueryKeys = setOf("url", "src", "file", "source", "video", "path")

    fun isDirectMediaUrl(raw: String): Boolean {
        val value = raw.trim()
        if (value.isEmpty()) return false
        val uri = runCatching { URI(value) }.getOrNull()
        val path = uri?.path.orEmpty().lowercase(Locale.ROOT)
        if (mediaExtensions.any { path.endsWith(it) }) return true

        if (uri == null) {
            val noQuery = value.substringBefore('?').lowercase(Locale.ROOT)
            if (mediaExtensions.any { noQuery.endsWith(it) }) return true
        }

        val query = uri?.rawQuery ?: return false
        return query.split('&').any { entry ->
            val key = entry.substringBefore('=').lowercase(Locale.ROOT)
            if (key !in mediaQueryKeys) return@any false
            val encodedValue = entry.substringAfter('=', "")
            val decodedValue = runCatching {
                URLDecoder.decode(encodedValue, StandardCharsets.UTF_8.name())
            }.getOrDefault(encodedValue).lowercase(Locale.ROOT)
            val queryPath = runCatching { URI(decodedValue).path.orEmpty() }
                .getOrDefault(decodedValue.substringBefore('?').substringBefore('#'))
            mediaExtensions.any { queryPath.endsWith(it) }
        }
    }
}
