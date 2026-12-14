package io.github.majusss.purevideo.nativeclient.data

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

private const val REMOTE_SOURCES_URL =
    "https://raw.githubusercontent.com/xxXigmatXxx/purevideo/master/remote_sources.json"

enum class ExtraSourceType(val wireValue: String) {
    WORDPRESS("wordpress"),
    EKINO_MIRROR("ekino_mirror"),
    HTML_AUTO("html_auto");

    companion object {
        fun fromWire(value: String): ExtraSourceType = when (value.lowercase()) {
            "wordpress" -> WORDPRESS
            "ekino_mirror" -> EKINO_MIRROR
            else -> HTML_AUTO
        }
    }
}

data class ExtraSourceConfig(
    val id: String,
    val name: String,
    val baseUrl: String,
    val type: ExtraSourceType,
    val category: String = "Popularne filmy",
    val logoUrl: String = "",
    val enabled: Boolean = true,
    val remote: Boolean = false,
) {
    fun toJson() = JSONObject().apply {
        put("id", id)
        put("name", name)
        put("baseUrl", baseUrl.trimEnd('/'))
        put("type", type.wireValue)
        put("category", category)
        put("logoUrl", logoUrl)
        put("enabled", enabled)
    }

    companion object {
        fun fromJson(json: JSONObject, remote: Boolean = false): ExtraSourceConfig? {
            val id = json.optString("id").trim()
            val base = json.optString("baseUrl").trim().trimEnd('/')
            val uri = runCatching { java.net.URI(base) }.getOrNull()
            if (id.isBlank() || base.isBlank() || uri == null || uri.scheme !in setOf("http", "https") || uri.host.isNullOrBlank()) return null
            return ExtraSourceConfig(
                id = id,
                name = json.optString("name").trim().ifBlank { uri.host },
                baseUrl = base,
                type = ExtraSourceType.fromWire(json.optString("type")),
                category = json.optString("category", "Popularne filmy"),
                logoUrl = json.optString("logoUrl"),
                enabled = json.optBoolean("enabled", true),
                remote = remote,
            )
        }
    }
}

/** Stores per-device custom providers and a cached public remote manifest. */
class CustomSourceStore(context: Context) {
    private val preferences = context.applicationContext
        .getSharedPreferences("purevideo_native_custom_sources", Context.MODE_PRIVATE)

    @Volatile private var remoteManifest: JSONObject? = null
    @Volatile private var lastFetchMs: Long = preferences.getLong(KEY_FETCHED_AT, 0L)

    fun localSources(): List<ExtraSourceConfig> = readArray(KEY_LOCAL_SOURCES)
        .mapNotNull { ExtraSourceConfig.fromJson(it) }

    fun allSources(): List<ExtraSourceConfig> {
        val merged = linkedMapOf<String, ExtraSourceConfig>()
        readRemoteArray("sources").mapNotNull { ExtraSourceConfig.fromJson(it, remote = true) }
            .forEach { merged[it.id] = it }
        localSources().forEach { merged[it.id] = it }
        return merged.values.filter { it.enabled }
    }

    fun findSource(id: String): ExtraSourceConfig? = allSources().firstOrNull { it.id == id }

    fun saveLocalSource(source: ExtraSourceConfig) {
        require(source.id.isNotBlank() && source.baseUrl.startsWith("http"))
        val entries = localSources().filterNot { it.id == source.id }.toMutableList()
        entries += source.copy(remote = false)
        writeArray(KEY_LOCAL_SOURCES, JSONArray().apply { entries.forEach { put(it.toJson()) } })
    }

    fun removeLocalSource(id: String) {
        val entries = localSources().filterNot { it.id == id }
        writeArray(KEY_LOCAL_SOURCES, JSONArray().apply { entries.forEach { put(it.toJson()) } })
    }

    suspend fun syncRemote(force: Boolean = false): Boolean {
        if (!force && System.currentTimeMillis() - lastFetchMs < CACHE_MS && remoteManifest != null) return true
        return runCatching {
            val response = NativeHttp.get(
                "$REMOTE_SOURCES_URL?t=${System.currentTimeMillis()}",
                accept = "application/json",
            )
            val parsed = JSONObject(response.body)
            require(parsed.has("sources") || parsed.has("media"))
            remoteManifest = parsed
            lastFetchMs = System.currentTimeMillis()
            preferences.edit()
                .putString(KEY_REMOTE_MANIFEST, parsed.toString())
                .putLong(KEY_FETCHED_AT, lastFetchMs)
                .apply()
            true
        }.getOrElse { false }
    }

    fun localMedia(): List<JSONObject> = allLocalMedia()

    fun allCustomMedia(): List<JSONObject> {
        val merged = linkedMapOf<String, JSONObject>()
        readRemoteArray("media").forEach { entry ->
            val id = entry.optString("id").trim()
            if (id.isNotBlank()) merged[id] = entry
        }
        readArray(KEY_LOCAL_MEDIA).forEach { entry ->
            val id = entry.optString("id").trim()
            if (id.isNotBlank()) merged[id] = entry
        }
        return merged.values.toList()
    }

    fun findCustomMedia(id: String): JSONObject? = allCustomMedia().firstOrNull { it.optString("id") == id }

    fun saveLocalMedia(media: JSONObject) {
        val id = media.optString("id").trim()
        require(id.isNotBlank())
        val entries = allLocalMedia().filterNot { it.optString("id") == id }.toMutableList()
        entries += media
        writeArray(KEY_LOCAL_MEDIA, JSONArray().apply { entries.forEach { put(it) } })
    }

    fun removeLocalMedia(id: String) {
        val entries = allLocalMedia().filterNot { it.optString("id") == id }
        writeArray(KEY_LOCAL_MEDIA, JSONArray().apply { entries.forEach { put(it) } })
    }

    private fun allLocalMedia(): List<JSONObject> = readArray(KEY_LOCAL_MEDIA)

    private fun readRemoteArray(key: String): List<JSONObject> {
        val manifest = remoteManifest ?: runCatching {
            preferences.getString(KEY_REMOTE_MANIFEST, null)?.let(::JSONObject)
        }.getOrNull()?.also { remoteManifest = it } ?: return emptyList()
        val array = manifest.optJSONArray(key) ?: return emptyList()
        return buildList {
            for (index in 0 until array.length()) array.optJSONObject(index)?.let { add(it) }
        }
    }

    private fun readArray(key: String): List<JSONObject> {
        val array = runCatching { preferences.getString(key, null)?.let(::JSONArray) }.getOrNull() ?: return emptyList()
        return buildList {
            for (index in 0 until array.length()) array.optJSONObject(index)?.let { add(it) }
        }
    }

    private fun writeArray(key: String, array: JSONArray) {
        preferences.edit().putString(key, array.toString()).apply()
    }

    private companion object {
        const val KEY_LOCAL_SOURCES = "local_sources_json"
        const val KEY_LOCAL_MEDIA = "local_media_json"
        const val KEY_REMOTE_MANIFEST = "remote_manifest_json"
        const val KEY_FETCHED_AT = "remote_manifest_fetched_at"
        const val CACHE_MS = 12 * 60 * 60 * 1000L
    }
}
