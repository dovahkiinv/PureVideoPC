package io.github.majusss.purevideo.nativeclient.data

import android.content.Context
import org.json.JSONArray

class LocalLibraryStore(context: Context) {
    private val preferences = context.getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)

    @Synchronized
    fun loadWatchlist(): List<MediaItem> = readItems(WATCHLIST_KEY)

    @Synchronized
    fun loadHistory(): List<MediaItem> = readItems(HISTORY_KEY)

    @Synchronized
    fun toggleWatchlist(item: MediaItem): List<MediaItem> {
        val items = readItems(WATCHLIST_KEY).toMutableList()
        val existingIndex = items.indexOfFirst { it.id == item.id }
        if (existingIndex >= 0) items.removeAt(existingIndex) else items.add(0, item)
        writeItems(WATCHLIST_KEY, items)
        return items
    }

    @Synchronized
    fun markWatched(item: MediaItem): List<MediaItem> {
        val items = readItems(HISTORY_KEY).toMutableList()
        items.removeAll { it.id == item.id }
        items.add(0, item)
        writeItems(HISTORY_KEY, items.take(MAX_HISTORY_ITEMS))
        return readItems(HISTORY_KEY)
    }

    private fun readItems(key: String): List<MediaItem> {
        val raw = preferences.getString(key, null) ?: return emptyList()
        return runCatching {
            val array = JSONArray(raw)
            buildList {
                for (index in 0 until array.length()) {
                    val item = array.optJSONObject(index)?.let(MediaItem::fromJson)
                    if (item != null) add(item)
                }
            }
        }.getOrDefault(emptyList())
    }

    private fun writeItems(key: String, items: List<MediaItem>) {
        val array = JSONArray()
        items.forEach { array.put(it.toJson()) }
        preferences.edit().putString(key, array.toString()).apply()
    }

    private companion object {
        const val PREFERENCES_NAME = "purevideo_native_library"
        const val WATCHLIST_KEY = "watchlist_json"
        const val HISTORY_KEY = "history_json"
        const val MAX_HISTORY_ITEMS = 500
    }
}
