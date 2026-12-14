package io.github.majusss.purevideo.nativeclient.data

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.Locale

class LocalLibraryStore(context: Context) {
    private val preferences = context.getSharedPreferences(PREFERENCES_NAME, Context.MODE_PRIVATE)

    @Synchronized
    fun activeProfileId(): String {
        val id = preferences.getString(ACTIVE_PROFILE_KEY, "1") ?: "1"
        return id.takeIf(::isValidProfileId) ?: "1"
    }

    @Synchronized
    fun setActiveProfile(id: String) {
        if (isValidProfileId(id)) preferences.edit().putString(ACTIVE_PROFILE_KEY, id).apply()
    }

    @Synchronized
    fun profiles(): List<LocalWatchProfile> {
        val names = runCatching {
            JSONObject(preferences.getString(PROFILE_NAMES_KEY, "{}") ?: "{}")
        }.getOrDefault(JSONObject())
        return (1..PROFILE_COUNT).map { index ->
            val id = index.toString()
            LocalWatchProfile(id, names.optString(id).ifBlank { "Konto $id" })
        }
    }

    @Synchronized
    fun setProfileName(id: String, name: String) {
        if (!isValidProfileId(id) || name.isBlank()) return
        val names = runCatching { JSONObject(preferences.getString(PROFILE_NAMES_KEY, "{}") ?: "{}") }
            .getOrDefault(JSONObject())
        names.put(id, name.trim().take(32))
        preferences.edit()
            .putString(PROFILE_NAMES_KEY, names.toString())
            .putLong(profileUpdatedKey(id), nextProfileTimestamp(id))
            .apply()
    }

    @Synchronized
    fun profileSnapshot(profileId: String): LocalWatchProfileSnapshot {
        val id = profileId.takeIf(::isValidProfileId) ?: "1"
        val updatedAt = preferences.getLong(profileUpdatedKey(id), 0L)
        val watchlist = readItems(watchlistKey(id))
        val changes = readChanges(id).toMutableList()
        watchlist.forEach { item ->
            if (changes.none { sameItem(it.item, item) }) {
                changes += LocalWatchlistChange(item, updatedAt, removed = false, legacy = true)
            }
        }
        val effective = changes.filterNot { it.removed }.map { it.item }
            .fold(mutableListOf<MediaItem>()) { acc, item ->
                val existing = acc.indexOfFirst { sameItem(it, item) }
                if (existing < 0) acc.add(item) else acc[existing] = combineItems(acc[existing], item)
                acc
            }
        return LocalWatchProfileSnapshot(
            id = id,
            name = profiles().firstOrNull { it.id == id }?.name ?: "Konto $id",
            updatedAtMillis = updatedAt,
            watchlist = effective,
            watchlistChanges = changes,
            followedSeriesChanges = readFollowedSeriesChanges(id),
        )
    }

    @Synchronized
    fun applyProfileSnapshot(snapshot: LocalWatchProfileSnapshot) {
        val id = snapshot.id.takeIf(::isValidProfileId) ?: return
        val names = runCatching { JSONObject(preferences.getString(PROFILE_NAMES_KEY, "{}") ?: "{}") }
            .getOrDefault(JSONObject())
        if (snapshot.name.isNotBlank()) names.put(id, snapshot.name.trim().take(32))
        val effective = snapshot.watchlist.filterNot { item ->
            snapshot.watchlistChanges.any { it.removed && sameItem(it.item, item) }
        }
        writeItems(watchlistKey(id), effective)
        writeChanges(id, snapshot.watchlistChanges)
        writeFollowedSeriesChanges(id, snapshot.followedSeriesChanges)
        preferences.edit()
            .putString(PROFILE_NAMES_KEY, names.toString())
            .putLong(profileUpdatedKey(id), snapshot.updatedAtMillis)
            .apply()
    }

    @Synchronized
    fun loadWatchlist(profileId: String = activeProfileId()): List<MediaItem> = readItems(watchlistKey(profileId))

    @Synchronized
    fun loadHistory(profileId: String = activeProfileId()): List<MediaItem> = readItems(historyKey(profileId))

    @Synchronized
    fun toggleWatchlist(item: MediaItem, profileId: String = activeProfileId()): List<MediaItem> {
        val key = watchlistKey(profileId)
        val items = readItems(key).toMutableList()
        val existingIndex = items.indexOfFirst { sameItem(it, item) }
        val removed = existingIndex >= 0
        val changedItem = if (removed) items.removeAt(existingIndex) else item
        if (!removed) items.add(0, item)
        writeItems(key, items)
        recordChange(profileId, changedItem, removed)
        return items
    }

    @Synchronized
    fun isInWatchlist(item: MediaItem, profileId: String = activeProfileId()): Boolean =
        loadWatchlist(profileId).any { sameItem(it, item) }

    @Synchronized
    fun isFollowingSeries(item: MediaItem, profileId: String = activeProfileId()): Boolean =
        readFollowedSeriesChanges(profileId).any { !it.removed && sameItem(it.item, item) }

    @Synchronized
    fun toggleFollowedSeries(item: MediaItem, profileId: String = activeProfileId()): List<LocalFollowedSeriesChange> {
        if (!item.isSeries) return readFollowedSeriesChanges(profileId)
        val changes = readFollowedSeriesChanges(profileId).toMutableList()
        val index = changes.indexOfFirst { sameItem(it.item, item) }
        val removed = index >= 0 && !changes[index].removed
        val previous = changes.getOrNull(index)
        if (index >= 0) changes.removeAt(index)
        val updatedAt = nextProfileTimestamp(profileId)
        changes += LocalFollowedSeriesChange(
            item = if (previous == null) item else combineItems(previous.item, item),
            seenThroughSeason = previous?.seenThroughSeason ?: 0,
            seenThroughEpisode = previous?.seenThroughEpisode ?: 0,
            updatedAtMillis = updatedAt,
            removed = removed,
        )
        writeFollowedSeriesChanges(profileId, changes)
        preferences.edit().putLong(profileUpdatedKey(profileId), updatedAt).apply()
        return changes
    }

    @Synchronized
    fun markFollowedEpisode(
        item: MediaItem,
        seasonNumber: Int,
        episodeNumber: Int,
        profileId: String = activeProfileId(),
    ): List<LocalFollowedSeriesChange> {
        if (!item.isSeries || seasonNumber < 1 || episodeNumber < 1) return readFollowedSeriesChanges(profileId)
        val changes = readFollowedSeriesChanges(profileId).toMutableList()
        val index = changes.indexOfFirst { sameItem(it.item, item) }
        val previous = changes.getOrNull(index)
        if (previous?.removed == true) return changes
        val advances = previous == null || seasonNumber > previous.seenThroughSeason ||
            (seasonNumber == previous.seenThroughSeason && episodeNumber > previous.seenThroughEpisode)
        val saved = LocalFollowedSeriesChange(
            item = if (previous == null) item else combineItems(previous.item, item),
            seenThroughSeason = if (advances) seasonNumber else previous!!.seenThroughSeason,
            seenThroughEpisode = if (advances) episodeNumber else previous!!.seenThroughEpisode,
            updatedAtMillis = if (advances || previous == null) nextProfileTimestamp(profileId) else previous.updatedAtMillis,
            removed = false,
        )
        if (index >= 0) changes.removeAt(index)
        changes += saved
        writeFollowedSeriesChanges(profileId, changes)
        if (advances || previous == null) {
            preferences.edit().putLong(profileUpdatedKey(profileId), saved.updatedAtMillis).apply()
        }
        return changes
    }

    @Synchronized
    fun markWatched(
        item: MediaItem,
        profileId: String = activeProfileId(),
        updatedAtMs: Long = System.currentTimeMillis(),
    ): List<MediaItem> {
        val key = historyKey(profileId)
        val items = readItems(key).toMutableList()
        items.removeAll { sameItem(it, item) }
        items.add(0, item)
        writeItems(key, items.take(MAX_HISTORY_ITEMS))
        val timestamps = readTimestamps(profileId)
        timestamps.put(historyIdentity(item), updatedAtMs.coerceAtLeast(1L))
        preferences.edit().putString(historyTimestampsKey(profileId), timestamps.toString()).apply()
        return readItems(key)
    }

    @Synchronized
    fun watchedAtMillis(item: MediaItem, profileId: String = activeProfileId()): Long {
        val timestamps = readTimestamps(profileId)
        val stableKey = historyIdentity(item)
        val saved = timestamps.optLong(stableKey, 0L).takeIf { it > 0 }
            ?: timestamps.optLong(item.id, 0L).takeIf { it > 0 }
        if (saved != null) {
            if (timestamps.optLong(stableKey, 0L) <= 0L) {
                timestamps.put(stableKey, saved)
                preferences.edit().putString(historyTimestampsKey(profileId), timestamps.toString()).apply()
            }
            return saved
        }
        val migrated = System.currentTimeMillis()
        timestamps.put(stableKey, migrated)
        preferences.edit().putString(historyTimestampsKey(profileId), timestamps.toString()).apply()
        return migrated
    }

    @Synchronized
    fun applyImportedWatched(item: MediaItem, updatedAtMs: Long, profileId: String = activeProfileId()) {
        markWatched(item, profileId, updatedAtMs)
    }

    @Synchronized
    fun removeFromHistory(item: MediaItem, profileId: String = activeProfileId()): List<MediaItem> {
        val key = historyKey(profileId)
        val previous = readItems(key)
        val items = previous.filterNot { sameItem(it, item) }
        writeItems(key, items)
        val timestamps = readTimestamps(profileId)
        timestamps.remove(historyIdentity(item))
        timestamps.remove(item.id)
        previous.filter { sameItem(it, item) }.forEach { timestamps.remove(it.id) }
        preferences.edit().putString(historyTimestampsKey(profileId), timestamps.toString()).apply()
        return items
    }

    @Synchronized
    fun clearHistory(profileId: String = activeProfileId()) {
        preferences.edit().remove(historyKey(profileId)).remove(historyTimestampsKey(profileId)).apply()
    }

    @Synchronized
    fun saveProgress(progress: PlaybackProgress, profileId: String = activeProfileId()) {
        val all = runCatching { JSONObject(preferences.getString(progressKey(profileId), "{}") ?: "{}") }
            .getOrDefault(JSONObject())
        all.put(progressStorageKey(progress), progress.toJson())
        preferences.edit().putString(progressKey(profileId), all.toString()).apply()
    }

    @Synchronized
    fun loadProgress(itemId: String, profileId: String = activeProfileId()): PlaybackProgress? {
        val direct = readProgressObject(profileId).optJSONObject(itemId)?.let(PlaybackProgress::fromJson)
        return direct ?: loadAllProgress(profileId).filter { it.itemId == itemId }.maxByOrNull { it.updatedAtMs }
    }

    @Synchronized
    fun loadProgressFor(
        item: MediaItem,
        profileId: String = activeProfileId(),
        episodeUrl: String? = null,
    ): PlaybackProgress? = loadProgressRecordsFor(item, profileId)
        .filter {
            episodeUrl.isNullOrBlank() ||
                normalizedEpisodeUrl(it.episodeUrl, item.providerId) == normalizedEpisodeUrl(episodeUrl, item.providerId)
        }
        .maxByOrNull { it.updatedAtMs }

    @Synchronized
    fun loadProgressRecordsFor(item: MediaItem, profileId: String = activeProfileId()): List<PlaybackProgress> {
        val candidates = loadHistory(profileId).filter { sameItem(it, item) }.map { it.id }.toSet() + item.id
        return loadAllProgress(profileId).filter { it.itemId in candidates }
    }

    @Synchronized
    fun loadAllProgress(profileId: String = activeProfileId()): List<PlaybackProgress> {
        val all = readProgressObject(profileId)
        return buildList {
            val keys = all.keys()
            while (keys.hasNext()) {
                val key = keys.next()
                all.optJSONObject(key)?.let(PlaybackProgress::fromJson)?.let(::add)
            }
        }
    }

    @Synchronized
    fun removeProgress(itemId: String, profileId: String = activeProfileId()) {
        val all = readProgressObject(profileId)
        all.remove(itemId)
        val keys = all.keys().asSequence().toList()
        keys.forEach { key ->
            if (all.optJSONObject(key)?.let(PlaybackProgress::fromJson)?.itemId == itemId) all.remove(key)
        }
        preferences.edit().putString(progressKey(profileId), all.toString()).apply()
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

    private fun watchlistKey(profileId: String): String =
        if (profileId == "1") WATCHLIST_KEY else "watchlist_profile_$profileId"

    private fun historyKey(profileId: String): String =
        if (profileId == "1") HISTORY_KEY else "history_profile_$profileId"

    private fun changesKey(profileId: String) = "watchlist_changes_$profileId"
    private fun followedSeriesChangesKey(profileId: String) = "followed_series_changes_$profileId"
    private fun profileUpdatedKey(profileId: String) = "watch_profile_updated_$profileId"
    private fun historyIdentity(item: MediaItem) = "${if (item.isSeries) "series" else "movie"}:${normalizeTitle(item.title)}"

    private fun recordChange(profileId: String, item: MediaItem, removed: Boolean) {
        val changes = readChanges(profileId).toMutableList()
        val index = changes.indexOfFirst { sameItem(it.item, item) }
        val savedItem = if (index >= 0) combineItems(changes[index].item, item) else item
        if (index >= 0) changes.removeAt(index)
        val updatedAt = nextProfileTimestamp(profileId)
        changes += LocalWatchlistChange(savedItem, updatedAt, removed, legacy = false)
        writeChanges(profileId, changes)
        preferences.edit().putLong(profileUpdatedKey(profileId), updatedAt).apply()
    }

    private fun readChanges(profileId: String): List<LocalWatchlistChange> {
        val raw = preferences.getString(changesKey(profileId), null) ?: return emptyList()
        return runCatching {
            val array = JSONArray(raw)
            buildList {
                for (index in 0 until array.length()) {
                    val entry = array.optJSONObject(index) ?: continue
                    val item = entry.optJSONObject("item")?.let(MediaItem::fromJson) ?: continue
                    add(
                        LocalWatchlistChange(
                            item = item,
                            updatedAtMillis = entry.optLong("updatedAtMillis"),
                            removed = entry.optBoolean("removed"),
                            legacy = entry.optBoolean("legacy"),
                        ),
                    )
                }
            }
        }.getOrDefault(emptyList())
    }

    private fun writeChanges(profileId: String, changes: List<LocalWatchlistChange>) {
        val array = JSONArray()
        changes.forEach { change ->
            array.put(JSONObject().apply {
                put("item", change.item.toJson())
                put("updatedAtMillis", change.updatedAtMillis)
                put("removed", change.removed)
                put("legacy", change.legacy)
            })
        }
        preferences.edit().putString(changesKey(profileId), array.toString()).apply()
    }

    private fun readFollowedSeriesChanges(profileId: String): List<LocalFollowedSeriesChange> {
        val raw = preferences.getString(followedSeriesChangesKey(profileId), null) ?: return emptyList()
        return runCatching {
            val array = JSONArray(raw)
            buildList {
                for (index in 0 until array.length()) {
                    val entry = array.optJSONObject(index) ?: continue
                    val item = entry.optJSONObject("item")?.let(MediaItem::fromJson) ?: continue
                    if (!item.isSeries) continue
                    add(
                        LocalFollowedSeriesChange(
                            item = item,
                            seenThroughSeason = entry.optInt("seenThroughSeason").coerceAtLeast(0),
                            seenThroughEpisode = entry.optInt("seenThroughEpisode").coerceAtLeast(0),
                            updatedAtMillis = entry.optLong("updatedAtMillis").coerceAtLeast(0L),
                            removed = entry.optBoolean("removed"),
                        ),
                    )
                }
            }
        }.getOrDefault(emptyList())
    }

    private fun writeFollowedSeriesChanges(profileId: String, changes: List<LocalFollowedSeriesChange>) {
        val array = JSONArray()
        changes.forEach { change ->
            array.put(JSONObject().apply {
                put("item", change.item.toJson())
                put("seenThroughSeason", change.seenThroughSeason)
                put("seenThroughEpisode", change.seenThroughEpisode)
                put("updatedAtMillis", change.updatedAtMillis)
                put("removed", change.removed)
            })
        }
        preferences.edit().putString(followedSeriesChangesKey(profileId), array.toString()).apply()
    }

    private fun nextProfileTimestamp(profileId: String): Long {
        val now = System.currentTimeMillis()
        val previous = preferences.getLong(profileUpdatedKey(profileId), 0L)
        return if (now > previous) now else previous + 1
    }

    private fun sameItem(left: MediaItem, right: MediaItem): Boolean {
        val rightUrls = right.sources().map { it.detailUrl.trim().lowercase(Locale.ROOT) }
            .filter(String::isNotBlank).toSet()
        if (left.sources().any { it.detailUrl.trim().lowercase(Locale.ROOT) in rightUrls }) return true
        return normalizeTitle(left.title) == normalizeTitle(right.title)
    }

    private fun normalizeTitle(title: String): String = title.trim()
        .lowercase(Locale.ROOT)
        .replace(Regex("\\s+"), " ")

    private fun normalizedEpisodeUrl(raw: String, providerId: String): String {
        val value = raw.trim()
        if (value.isBlank() || value.startsWith("custom://")) return value
        val base = when (providerId) {
            "docchi" -> "https://docchi.pl"
            "bajeczki" -> "https://bajeczki.org"
            "obejrzyjto" -> "https://obejrzyj.to"
            "filman" -> "https://filman.cc"
            "ekino" -> "https://ekino.ws"
            else -> ""
        }
        return (if (base.isBlank()) value else NativeHttp.resolveUrl(base, value)).lowercase(Locale.ROOT)
    }

    private fun combineItems(left: MediaItem, right: MediaItem): MediaItem {
        val sources = (left.sources() + right.sources()).distinctBy { "${it.providerId}:${it.detailUrl.lowercase()}" }
        return left.copy(
            provider = sources.joinToString(" · ") { it.provider }.split(" · ").distinct().joinToString(" · "),
            sourceEntries = sources,
        )
    }

    private fun progressKey(profileId: String): String = "progress_profile_$profileId"
    private fun progressStorageKey(progress: PlaybackProgress): String =
        if (progress.seasonNumber != null && progress.episodeNumber != null) {
            "${progress.itemId}::S${progress.seasonNumber}E${progress.episodeNumber}"
        } else progress.itemId
    private fun historyTimestampsKey(profileId: String): String = "history_timestamps_$profileId"

    private fun readTimestamps(profileId: String): JSONObject = runCatching {
        JSONObject(preferences.getString(historyTimestampsKey(profileId), "{}") ?: "{}")
    }.getOrDefault(JSONObject())

    private fun readProgressObject(profileId: String): JSONObject = runCatching {
        JSONObject(preferences.getString(progressKey(profileId), "{}") ?: "{}")
    }.getOrDefault(JSONObject())

    private fun isValidProfileId(id: String) = id.toIntOrNull()?.let { it in 1..PROFILE_COUNT } == true

    private companion object {
        const val PREFERENCES_NAME = "purevideo_native_library"
        const val WATCHLIST_KEY = "watchlist_json"
        const val HISTORY_KEY = "history_json"
        const val ACTIVE_PROFILE_KEY = "active_profile_id"
        const val PROFILE_NAMES_KEY = "profile_names_json"
        const val PROFILE_COUNT = 4
        const val MAX_HISTORY_ITEMS = 500
    }
}

data class LocalWatchProfile(val id: String, val name: String)

data class PlaybackProgress(
    val itemId: String,
    val sourceId: String,
    val episodeUrl: String,
    val seasonNumber: Int?,
    val episodeNumber: Int?,
    val positionMs: Long,
    val durationMs: Long,
    val updatedAtMs: Long,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("itemId", itemId)
        put("sourceId", sourceId)
        put("episodeUrl", episodeUrl)
        put("seasonNumber", seasonNumber ?: JSONObject.NULL)
        put("episodeNumber", episodeNumber ?: JSONObject.NULL)
        put("positionMs", positionMs)
        put("durationMs", durationMs)
        put("updatedAtMs", updatedAtMs)
    }

    companion object {
        fun fromJson(json: JSONObject): PlaybackProgress? {
            val itemId = json.optString("itemId").takeIf(String::isNotBlank) ?: return null
            val season = json.opt("seasonNumber")
            val episode = json.opt("episodeNumber")
            return PlaybackProgress(
                itemId = itemId,
                sourceId = json.optString("sourceId"),
                episodeUrl = json.optString("episodeUrl"),
                seasonNumber = (season as? Number)?.toInt(),
                episodeNumber = (episode as? Number)?.toInt(),
                positionMs = json.optLong("positionMs"),
                durationMs = json.optLong("durationMs"),
                updatedAtMs = json.optLong("updatedAtMs"),
            )
        }
    }
}


data class LocalWatchlistChange(
    val item: MediaItem,
    val updatedAtMillis: Long,
    val removed: Boolean,
    val legacy: Boolean = false,
)

data class LocalFollowedSeriesChange(
    val item: MediaItem,
    val seenThroughSeason: Int,
    val seenThroughEpisode: Int,
    val updatedAtMillis: Long,
    val removed: Boolean,
)

data class LocalWatchProfileSnapshot(
    val id: String,
    val name: String,
    val updatedAtMillis: Long,
    val watchlist: List<MediaItem>,
    val watchlistChanges: List<LocalWatchlistChange>,
    val followedSeriesChanges: List<LocalFollowedSeriesChange> = emptyList(),
)
