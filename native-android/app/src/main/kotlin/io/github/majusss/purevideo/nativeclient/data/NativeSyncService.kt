package io.github.majusss.purevideo.nativeclient.data

import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.text.Normalizer
import java.util.Locale

private const val FIREBASE_PROJECT_ID = "purevideo-sync"
private const val FIREBASE_API_KEY = "AIzaSyCqlezx_NNWwdQWINHdSL6JnNfOS6kjwKw"

/** Firebase email/password + Firestore REST sync compatible with the Flutter client's snapshots. */
class NativeSyncService(
    private val secureStore: SecureValueStore,
    private val library: LocalLibraryStore,
) {
    private var idToken: String? = secureStore.get(KEY_ID_TOKEN)
    private var refreshToken: String? = secureStore.get(KEY_REFRESH_TOKEN)
    private var userId: String? = secureStore.get(KEY_USER_ID)
    private var email: String? = secureStore.get(KEY_EMAIL)
    private var idTokenExpiresAtMs: Long = secureStore.get(KEY_TOKEN_EXPIRY)?.toLongOrNull() ?: 0L
    private var status: String = if (refreshToken.isNullOrBlank()) "signedOut" else "ready"
    private var errorMessage: String? = null
    private var lastSyncAtMs: Long = secureStore.get(KEY_LAST_SYNC)?.toLongOrNull() ?: 0L
    private val syncMutex = Mutex()

    fun state(): NativeSyncState = NativeSyncState(
        isSignedIn = !refreshToken.isNullOrBlank() && !userId.isNullOrBlank(),
        email = email,
        status = status,
        errorMessage = errorMessage,
        lastSyncAtMs = lastSyncAtMs,
    )

    suspend fun restoreAndSync(): Boolean {
        if (refreshToken.isNullOrBlank()) {
            status = "signedOut"
            return false
        }
        status = "syncing"
        errorMessage = null
        return runCatching {
            refreshIdToken()
            syncNow()
        }.getOrElse {
            status = "error"
            errorMessage = friendlyError(it)
            false
        }
    }

    suspend fun createAccount(email: String, password: String): Boolean = authenticate(email, password, create = true)

    suspend fun signIn(email: String, password: String): Boolean = authenticate(email, password, create = false)

    suspend fun createQrLoginSession(): NativeQrLoginSession {
        if (state().isSignedIn) throw IllegalStateException("To urządzenie jest już zalogowane do PureVideo Sync.")
        val response = NativeHttp.postJson(
            "$FUNCTIONS_BASE/createQrLoginSession",
            JSONObject(),
            allowHttpErrors = true,
        )
        val payload = JSONObject(response.body.ifBlank { "{}" })
        if (response.statusCode !in 200..299) throw IllegalStateException(firebaseMessage(payload))
        val sessionId = payload.optString("sessionId")
        val pollSecret = payload.optString("pollSecret")
        val confirmationCode = payload.optString("confirmationCode")
        val expiresAtMillis = payload.optLong("expiresAtMillis")
        if (sessionId.isBlank() || pollSecret.length < 40 || confirmationCode.length != 6 || expiresAtMillis <= 0L) {
            throw IllegalStateException("Firebase zwrócił nieprawidłową sesję logowania QR.")
        }
        return NativeQrLoginSession(sessionId, pollSecret, confirmationCode, expiresAtMillis)
    }

    suspend fun pollQrLoginSession(session: NativeQrLoginSession): String {
        val response = NativeHttp.postJson(
            "$FUNCTIONS_BASE/pollQrLoginSession",
            JSONObject().put("sessionId", session.sessionId).put("pollSecret", session.pollSecret),
            allowHttpErrors = true,
        )
        val payload = JSONObject(response.body.ifBlank { "{}" })
        if (response.statusCode !in 200..299) throw IllegalStateException(firebaseMessage(payload))
        val status = payload.optString("status", "pending")
        if (status != "approved") return status
        val customToken = payload.optString("customToken").takeIf(String::isNotBlank)
            ?: throw IllegalStateException("Firebase nie zwrócił jednorazowego tokenu logowania.")
        val authResponse = NativeHttp.postJson(
            "$IDENTITY_BASE/accounts:signInWithCustomToken?key=$FIREBASE_API_KEY",
            JSONObject().put("token", customToken).put("returnSecureToken", true),
            allowHttpErrors = true,
        )
        val authPayload = JSONObject(authResponse.body.ifBlank { "{}" })
        if (authResponse.statusCode !in 200..299) throw IllegalStateException(firebaseMessage(authPayload))
        acceptAuthPayload(authPayload)
        return if (syncNow()) "completed" else "completed_sync_error"
    }

    suspend fun approveQrLoginSession(sessionId: String, confirmationCode: String): Boolean {
        if (userId.isNullOrBlank() || refreshToken.isNullOrBlank()) {
            throw IllegalStateException("Zaloguj się do PureVideo Sync przed zatwierdzeniem kodu.")
        }
        if (!Regex("^[A-Za-z0-9_-]{32}$").matches(sessionId) ||
            !Regex("^\\d{6}$").matches(confirmationCode)
        ) throw IllegalArgumentException("Wpisz poprawny identyfikator sesji i sześciocyfrowy kod.")
        ensureValidToken()
        val response = NativeHttp.postJson(
            "$FUNCTIONS_BASE/approveQrLoginSession",
            JSONObject().put("sessionId", sessionId).put("confirmationCode", confirmationCode),
            headers = mapOf("Authorization" to "Bearer ${idToken.orEmpty()}"),
            allowHttpErrors = true,
        )
        val payload = JSONObject(response.body.ifBlank { "{}" })
        if (response.statusCode !in 200..299) throw IllegalStateException(firebaseMessage(payload))
        return payload.optString("status") == "approved"
    }

    suspend fun signOut() {
        listOf(KEY_ID_TOKEN, KEY_REFRESH_TOKEN, KEY_USER_ID, KEY_EMAIL, KEY_TOKEN_EXPIRY, KEY_LAST_SYNC)
            .forEach(secureStore::remove)
        idToken = null
        refreshToken = null
        userId = null
        email = null
        idTokenExpiresAtMs = 0L
        lastSyncAtMs = 0L
        status = "signedOut"
        errorMessage = null
    }

    suspend fun syncNow(): Boolean = syncMutex.withLock {
        withContext(Dispatchers.IO) {
            if (refreshToken.isNullOrBlank() || userId.isNullOrBlank()) {
                status = "signedOut"
                return@withContext false
            }
            status = "syncing"
            errorMessage = null
            try {
                ensureValidToken()
                syncProfiles()
                syncWatchHistory()
                lastSyncAtMs = System.currentTimeMillis()
                secureStore.put(KEY_LAST_SYNC, lastSyncAtMs.toString())
                status = "synced"
                true
            } catch (error: Exception) {
                status = "error"
                errorMessage = friendlyError(error)
                false
            }
        }
    }

    private suspend fun authenticate(emailValue: String, password: String, create: Boolean): Boolean {
        val normalizedEmail = emailValue.trim()
        if (!normalizedEmail.contains('@')) {
            status = "error"
            errorMessage = "Wpisz poprawny adres e-mail."
            return false
        }
        if (password.length < 6) {
            status = "error"
            errorMessage = "Hasło musi mieć co najmniej 6 znaków."
            return false
        }
        status = "syncing"
        errorMessage = null
        return try {
            val endpoint = if (create) "accounts:signUp" else "accounts:signInWithPassword"
            val response = NativeHttp.postJson(
                "$IDENTITY_BASE/$endpoint?key=$FIREBASE_API_KEY",
                JSONObject().apply {
                    put("email", normalizedEmail)
                    put("password", password)
                    put("returnSecureToken", true)
                },
                allowHttpErrors = true,
            )
            val payload = JSONObject(response.body.ifBlank { "{}" })
            if (response.statusCode !in 200..299) throw IllegalStateException(firebaseMessage(payload))
            acceptAuthPayload(payload, normalizedEmail)
            syncNow()
        } catch (error: Exception) {
            status = "error"
            errorMessage = friendlyError(error)
            false
        }
    }

    private suspend fun acceptAuthPayload(payload: JSONObject, fallbackEmail: String? = null) {
        idToken = payload.optString("idToken", payload.optString("id_token")).takeIf(String::isNotBlank)
        refreshToken = payload.optString("refreshToken", payload.optString("refresh_token")).takeIf(String::isNotBlank)
        userId = payload.optString("localId", payload.optString("user_id")).takeIf(String::isNotBlank)
        email = payload.optString("email", fallbackEmail.orEmpty()).takeIf(String::isNotBlank)
        val expiresSeconds = payload.optString("expiresIn", payload.optString("expires_in", "3600")).toLongOrNull() ?: 3600L
        idTokenExpiresAtMs = System.currentTimeMillis() + expiresSeconds * 1000L
        if (idToken.isNullOrBlank() || refreshToken.isNullOrBlank() || userId.isNullOrBlank()) {
            throw IllegalStateException("Firebase nie zwrócił kompletnych danych sesji.")
        }
        secureStore.put(KEY_ID_TOKEN, idToken!!)
        secureStore.put(KEY_REFRESH_TOKEN, refreshToken!!)
        secureStore.put(KEY_USER_ID, userId!!)
        secureStore.put(KEY_TOKEN_EXPIRY, idTokenExpiresAtMs.toString())
        email?.let { secureStore.put(KEY_EMAIL, it) }
    }

    private suspend fun ensureValidToken() {
        if (idToken.isNullOrBlank() || idTokenExpiresAtMs < System.currentTimeMillis() + 60_000L) refreshIdToken()
    }

    private suspend fun refreshIdToken() {
        val token = refreshToken?.takeIf(String::isNotBlank)
            ?: throw IllegalStateException("Brak aktywnej sesji PureVideo Sync.")
        val response = NativeHttp.postForm(
            "$SECURE_TOKEN_BASE/token?key=$FIREBASE_API_KEY",
            mapOf("grant_type" to "refresh_token", "refresh_token" to token),
            allowHttpErrors = true,
        )
        val payload = JSONObject(response.body.ifBlank { "{}" })
        if (response.statusCode !in 200..299) {
            if (firebaseMessage(payload).contains("INVALID_GRANT", true)) {
                signOut()
                throw IllegalStateException("Sesja wygasła. Zaloguj się ponownie.")
            }
            throw IllegalStateException(firebaseMessage(payload))
        }
        acceptAuthPayload(payload, email)
    }

    private suspend fun syncProfiles() {
        val uid = userId ?: throw IllegalStateException("Brak identyfikatora konta Firebase.")
        val remoteProfiles = readRemoteProfiles(uid)
        for (profileInfo in library.profiles()) {
            val local = library.profileSnapshot(profileInfo.id)
            val remote = remoteProfiles[profileInfo.id]
            if (remote == null) {
                writeRemoteProfile(uid, local)
                continue
            }
            val merged = mergeProfiles(local, remote.snapshot)
            if (!snapshotEquivalent(merged, local)) library.applyProfileSnapshot(merged)
            if (!snapshotEquivalent(merged, remote.snapshot)) writeRemoteProfile(uid, merged)
        }
    }

    private suspend fun readRemoteProfiles(uid: String): Map<String, RemoteProfile> {
        val url = "$FIRESTORE_BASE/users/${NativeHttp.encode(uid)}/profiles?pageSize=10"
        val response = authenticatedGet(url)
        val body = JSONObject(response.body)
        val documents = body.optJSONArray("documents") ?: return emptyMap()
        val profiles = linkedMapOf<String, RemoteProfile>()
        for (index in 0 until documents.length()) {
            val document = documents.optJSONObject(index) ?: continue
            val fields = document.optJSONObject("fields") ?: continue
            val profileId = fields.optJSONObject("profileId")?.optString("stringValue").orEmpty()
            val rawSnapshot = fields.optJSONObject("snapshotJson")?.optString("stringValue").orEmpty()
            if (profileId !in setOf("1", "2", "3", "4") || rawSnapshot.isBlank()) continue
            runCatching {
                val snapshot = JSONObject(rawSnapshot)
                val profile = decodeRemoteProfile(snapshot)
                if (profile != null) {
                    profiles[profileId] = RemoteProfile(profile, encodeProfile(profile))
                }
            }
        }
        return profiles
    }

    private fun decodeRemoteProfile(json: JSONObject): LocalWatchProfileSnapshot? {
        val id = json.optString("id").takeIf { it in setOf("1", "2", "3", "4") } ?: return null
        val name = json.optString("name").ifBlank { "Konto $id" }
        val updatedAt = json.optLong("updatedAtMillis").coerceAtLeast(0L)
        val changes = mutableListOf<LocalWatchlistChange>()
        val rawChanges = json.optJSONArray("watchlistChanges")
        if (rawChanges != null) {
            for (index in 0 until rawChanges.length()) {
                val entry = rawChanges.optJSONObject(index) ?: continue
                val movie = jsonMovieToMediaItem(entry.optJSONObject("movie")) ?: continue
                changes += LocalWatchlistChange(
                    item = movie,
                    updatedAtMillis = entry.optLong("updatedAtMillis").coerceAtLeast(0L),
                    removed = entry.optBoolean("removed"),
                    legacy = entry.optBoolean("legacy"),
                )
            }
        }
        val watchlist = mutableListOf<MediaItem>()
        val rawWatchlist = json.optJSONArray("watchlist")
        if (rawWatchlist != null) {
            for (index in 0 until rawWatchlist.length()) {
                val item = jsonMovieToMediaItem(rawWatchlist.optJSONObject(index)) ?: continue
                watchlist += item
                if (changes.none { sameMediaItem(it.item, item) }) {
                    changes += LocalWatchlistChange(item, updatedAt, removed = false, legacy = true)
                }
            }
        }
        val followedChanges = mutableListOf<LocalFollowedSeriesChange>()
        val rawFollowed = json.optJSONArray("followedSeriesChanges")
        if (rawFollowed != null) {
            for (index in 0 until rawFollowed.length()) {
                val entry = rawFollowed.optJSONObject(index) ?: continue
                val item = jsonMovieToMediaItem(entry.optJSONObject("movie")) ?: continue
                if (!item.isSeries) continue
                followedChanges += LocalFollowedSeriesChange(
                    item = item,
                    seenThroughSeason = entry.optInt("seenThroughSeason").coerceAtLeast(0),
                    seenThroughEpisode = entry.optInt("seenThroughEpisode").coerceAtLeast(0),
                    updatedAtMillis = entry.optLong("updatedAtMillis").coerceAtLeast(0L),
                    removed = entry.optBoolean("removed"),
                )
            }
        }
        val effective = changes.filterNot { it.removed }.map { it.item }
            .fold(mutableListOf<MediaItem>()) { list, candidate ->
                val index = list.indexOfFirst { sameMediaItem(it, candidate) }
                if (index < 0) list += candidate else list[index] = combineMediaItems(list[index], candidate)
                list
            }.sortedBy(::profileMovieSortKey)
        return LocalWatchProfileSnapshot(
            id = id,
            name = name,
            updatedAtMillis = updatedAt,
            watchlist = effective,
            watchlistChanges = changes,
            followedSeriesChanges = followedChanges,
        )
    }

    private fun mergeProfiles(
        local: LocalWatchProfileSnapshot,
        remote: LocalWatchProfileSnapshot,
    ): LocalWatchProfileSnapshot {
        val mergedChanges = mutableListOf<LocalWatchlistChange>()
        (local.watchlistChanges + remote.watchlistChanges).forEach { candidate ->
            val index = mergedChanges.indexOfFirst { sameMediaItem(it.item, candidate.item) }
            if (index < 0) {
                mergedChanges += candidate
            } else {
                val previous = mergedChanges[index]
                val candidateWins = (!candidate.legacy && previous.legacy) ||
                    (candidate.legacy == previous.legacy &&
                        (candidate.updatedAtMillis > previous.updatedAtMillis ||
                            (candidate.updatedAtMillis == previous.updatedAtMillis && candidate.removed && !previous.removed)))
                val winner = if (candidateWins) candidate else previous
                mergedChanges[index] = LocalWatchlistChange(
                    item = combineMediaItems(previous.item, candidate.item),
                    updatedAtMillis = winner.updatedAtMillis,
                    removed = winner.removed,
                    legacy = winner.legacy,
                )
            }
        }
        val preferRemoteName = local.updatedAtMillis == 0L && local.watchlist.isNotEmpty()
        val preferredName = when {
            preferRemoteName -> remote.name
            remote.updatedAtMillis > local.updatedAtMillis -> remote.name
            remote.updatedAtMillis < local.updatedAtMillis -> local.name
            remote.name > local.name -> remote.name
            else -> local.name
        }
        val fallbackName = if (preferredName == remote.name) local.name else remote.name
        val name = preferredName.trim().ifBlank { fallbackName.trim() }.ifBlank { "Konto ${local.id}" }
        val followed = mergeFollowedSeriesChanges(local.followedSeriesChanges, remote.followedSeriesChanges)
        val effective = mergedChanges.filterNot { it.removed }.map { it.item }.sortedBy(::profileMovieSortKey)
        val latestMillis = maxOf(local.updatedAtMillis, remote.updatedAtMillis)
        val merged = LocalWatchProfileSnapshot(
            id = local.id,
            name = name,
            updatedAtMillis = latestMillis,
            watchlist = effective,
            watchlistChanges = mergedChanges.sortedBy { profileMovieSortKey(it.item) },
            followedSeriesChanges = followed,
        )
        if (snapshotEquivalent(merged, local)) return local
        if (snapshotEquivalent(merged, remote)) return remote
        return merged.copy(updatedAtMillis = maxOf(System.currentTimeMillis(), latestMillis + 1L))
    }

    private fun mergeFollowedSeriesChanges(
        local: List<LocalFollowedSeriesChange>,
        remote: List<LocalFollowedSeriesChange>,
    ): List<LocalFollowedSeriesChange> {
        val merged = linkedMapOf<String, LocalFollowedSeriesChange>()
        (local + remote).forEach { candidate ->
            val key = normalizeProfileTitle(candidate.item.title)
            val previous = merged[key]
            if (previous == null) {
                merged[key] = candidate
            } else {
                val candidateWins = candidate.updatedAtMillis > previous.updatedAtMillis ||
                    (candidate.updatedAtMillis == previous.updatedAtMillis && candidate.removed && !previous.removed)
                val winner = if (candidateWins) candidate else previous
                val newestSeen = if (
                    candidate.seenThroughSeason > previous.seenThroughSeason ||
                    (candidate.seenThroughSeason == previous.seenThroughSeason &&
                        candidate.seenThroughEpisode > previous.seenThroughEpisode)
                ) candidate else previous
                merged[key] = LocalFollowedSeriesChange(
                    item = combineMediaItems(previous.item, candidate.item),
                    seenThroughSeason = newestSeen.seenThroughSeason,
                    seenThroughEpisode = newestSeen.seenThroughEpisode,
                    updatedAtMillis = winner.updatedAtMillis,
                    removed = winner.removed,
                )
            }
        }
        return merged.values.sortedBy { profileMovieSortKey(it.item) }
    }

    private fun snapshotEquivalent(left: LocalWatchProfileSnapshot, right: LocalWatchProfileSnapshot): Boolean =
        encodeProfile(left) == encodeProfile(right)

    private suspend fun writeRemoteProfile(uid: String, profile: LocalWatchProfileSnapshot) {
        val documentName = "projects/$FIREBASE_PROJECT_ID/databases/(default)/documents/users/$uid/profiles/${profile.id}"
        val fields = JSONObject().apply {
            put("profileId", JSONObject().put("stringValue", profile.id))
            put("updatedAtMillis", JSONObject().put("integerValue", profile.updatedAtMillis.toString()))
            put("snapshotJson", JSONObject().put("stringValue", encodeProfile(profile)))
        }
        val payload = JSONObject().put("writes", JSONArray().put(JSONObject().put("update", JSONObject()
            .put("name", documentName)
            .put("fields", fields))))
        val response = authenticatedPost("$FIRESTORE_BASE:commit", payload)
        if (response.statusCode !in 200..299) throw firebaseHttpError("Firestore profile save", response)
    }

    private fun encodeProfile(profile: LocalWatchProfileSnapshot): String {
        val changes = JSONArray()
        profile.watchlistChanges.sortedBy { profileMovieSortKey(it.item) }.forEach { change ->
            changes.put(JSONObject().apply {
                put("movie", mediaItemToFlutterMovie(change.item))
                put("updatedAtMillis", change.updatedAtMillis)
                put("removed", change.removed)
                put("legacy", change.legacy)
            })
        }
        val watchlist = JSONArray()
        profile.watchlist.sortedBy(::profileMovieSortKey).forEach { watchlist.put(mediaItemToFlutterMovie(it)) }
        val followed = JSONArray()
        profile.followedSeriesChanges.sortedBy { profileMovieSortKey(it.item) }.forEach { change ->
            followed.put(JSONObject().apply {
                put("movie", mediaItemToFlutterMovie(change.item))
                put("seenThroughSeason", change.seenThroughSeason)
                put("seenThroughEpisode", change.seenThroughEpisode)
                put("updatedAtMillis", change.updatedAtMillis)
                put("removed", change.removed)
            })
        }
        return JSONObject().apply {
            put("id", profile.id)
            put("name", profile.name)
            put("updatedAtMillis", profile.updatedAtMillis)
            put("watchlist", watchlist)
            put("watchlistChanges", changes)
            put("followedSeriesChanges", followed)
        }.toString()
    }

    private fun mediaItemToFlutterMovie(item: MediaItem): JSONObject = JSONObject().put(
        "services",
        JSONArray().apply {
            item.sources().sortedBy { profileSourceKey(it, item.title) }.forEach { source ->
                put(JSONObject().apply {
                    put("service", source.providerId)
                    put("url", safePageUrl(source.detailUrl, source.providerId))
                    put("title", source.title.ifBlank { item.title })
                    put("imageUrl", safePageUrl(source.posterUrl, source.providerId))
                    put("category", source.category.takeIf(String::isNotBlank) ?: JSONObject.NULL)
                    put("isSeries", source.isSeries)
                })
            }
        },
    )

    private fun jsonMovieToMediaItem(json: JSONObject?): MediaItem? {
        val services = json?.optJSONArray("services") ?: return null
        val refs = mutableListOf<MediaSourceRef>()
        var title = ""
        for (index in 0 until services.length()) {
            val service = services.optJSONObject(index) ?: continue
            val serviceId = service.optString("service").trim()
            val url = safePageUrl(service.optString("url"), serviceId)
            if (serviceId.isBlank() || url.isBlank()) continue
            title = title.ifBlank { service.optString("title").trim() }
            val provider = providerName(serviceId)
            refs += MediaSourceRef(
                id = "$serviceId:$url",
                providerId = serviceId,
                provider = provider,
                detailUrl = url,
                posterUrl = safePageUrl(service.optString("imageUrl")),
                category = service.optString("category").takeUnless { it == "null" }.orEmpty(),
                isSeries = service.optBoolean("isSeries"),
                title = service.optString("title").ifBlank { title },

            )
        }
        if (refs.isEmpty() || title.isBlank()) return null
        val primary = refs.first()
        return MediaItem(
            id = "sync:${stableHash(normalizeTitle(title))}",
            title = title,
            posterUrl = refs.firstOrNull { it.posterUrl.isNotBlank() }?.posterUrl.orEmpty(),
            detailUrl = primary.detailUrl,
            category = refs.map { it.category }.filter(String::isNotBlank).distinct().joinToString(" · "),
            isSeries = refs.any { it.isSeries },
            provider = refs.map { it.provider }.distinct().joinToString(" · "),
            providerId = primary.providerId,
            sourceEntries = refs.distinctBy { "${it.providerId}:${it.detailUrl.lowercase()}" },
        )
    }

    private fun combineMediaItems(left: MediaItem, right: MediaItem): MediaItem {
        val byKey = linkedMapOf<String, MediaSourceRef>()
        val candidates = left.sources().map { it to left.title } + right.sources().map { it to right.title }
        candidates.forEach { (source, fallbackTitle) ->
            val withTitle = source.copy(title = source.title.ifBlank { fallbackTitle })
            val url = withTitle.detailUrl.trim().lowercase(Locale.ROOT)
            val key = url.ifBlank { "${withTitle.providerId}:${normalizeProfileTitle(withTitle.title)}" }
            val previous = byKey[key]
            if (previous == null || sourceTieBreak(withTitle) > sourceTieBreak(previous)) byKey[key] = withTitle
        }
        val sources = byKey.toSortedMap().values.toList()
        val primary = sources.firstOrNull() ?: left.sources().first()
        val title = primary.title.ifBlank { minOf(left.title, right.title) }
        return left.copy(
            id = "sync:${stableHash(normalizeTitle(title))}",
            title = title,
            posterUrl = sources.firstOrNull { it.posterUrl.isNotBlank() }?.posterUrl.orEmpty(),
            detailUrl = primary.detailUrl,
            category = sources.map { it.category }.filter(String::isNotBlank).distinct().joinToString(" · "),
            isSeries = sources.any { it.isSeries },
            provider = sources.map { it.provider }.distinct().joinToString(" · "),
            providerId = primary.providerId,
            sourceEntries = sources,
        )
    }

    private fun sourceTieBreak(source: MediaSourceRef): String = JSONArray()
        .put(source.providerId)
        .put(source.detailUrl)
        .put(source.title)
        .put(source.posterUrl)
        .put(source.category.takeIf(String::isNotBlank) ?: JSONObject.NULL)
        .put(source.isSeries)
        .toString()

    private fun sameMediaItem(left: MediaItem, right: MediaItem): Boolean {
        val rightUrls = right.sources().map { it.detailUrl.trim().lowercase(Locale.ROOT) }
            .filter(String::isNotBlank).toSet()
        if (left.sources().any { it.detailUrl.trim().lowercase(Locale.ROOT) in rightUrls }) return true
        return normalizeProfileTitle(left.title) == normalizeProfileTitle(right.title)
    }

    private fun profileSourceKey(source: MediaSourceRef, fallbackTitle: String): String {
        val url = source.detailUrl.trim().lowercase(Locale.ROOT)
        return url.ifBlank { "${source.providerId}:${normalizeProfileTitle(source.title.ifBlank { fallbackTitle })}" }
    }

    private fun profileMovieSortKey(item: MediaItem): String {
        val urls = item.sources().map { it.detailUrl.trim().lowercase(Locale.ROOT) }
            .filter(String::isNotBlank).distinct().sorted()
        return if (urls.isNotEmpty()) "url:${urls.joinToString("|")}" else "title:${normalizeProfileTitle(item.title)}"
    }

    private fun normalizeProfileTitle(title: String): String = title.trim()
        .lowercase(Locale.ROOT)
        .replace(Regex("\\s+"), " ")

    private suspend fun syncWatchHistory() {
        val uid = userId ?: return
        val remote = readRemoteProgress(uid)
        val merged = mergeProgress(localProgressRecords(), remote)
        merged.sortedWith(compareBy<JSONObject>({ it.optLong("updatedAtMillis") }, { it.optString("id") }))
            .forEach(::applyProgressToLibrary)
        val changed = merged.filter { record ->
            val previous = remote[record.optString("id")]
            previous == null || previous.toString() != record.toString()
        }
        changed.chunked(FIRESTORE_WRITE_BATCH_SIZE).forEach { batch -> writeRemoteProgressBatch(uid, batch) }
    }

    private fun localProgressRecords(): List<JSONObject> {
        val profileId = library.activeProfileId()
        val result = linkedMapOf<String, JSONObject>()
        library.loadHistory(profileId).forEach { item ->
            val progress = library.loadProgressRecordsFor(item, profileId).sortedBy { it.updatedAtMs }
            val latestProgress = progress.lastOrNull()
            val timestamp = maxOf(library.watchedAtMillis(item, profileId), latestProgress?.updatedAtMs ?: 0L)
            val id = watchProgressId(item.title, item.isSeries)
            val sources = JSONArray().apply {
                item.sources().sortedBy { profileSourceKey(it, item.title) }.forEach { source ->
                    val sourceUrl = safeProgressPageUrl(source.detailUrl, source.providerId)
                    if (sourceUrl.isBlank()) return@forEach
                    put(JSONObject().apply {
                        put("service", source.providerId)
                        put("url", sourceUrl)
                        put("title", source.title.ifBlank { item.title })
                        put("imageUrl", safeProgressPageUrl(source.posterUrl, source.providerId))
                        put("isSeries", source.isSeries)
                    })
                }
            }
            if (sources.length() == 0) return@forEach
            val episodes = JSONArray()
            progress.filter { it.seasonNumber != null && it.episodeNumber != null && it.episodeUrl.isNotBlank() }
                .sortedWith(compareBy<PlaybackProgress>({ it.seasonNumber }, { it.episodeNumber }))
                .forEach { episodeProgress ->
                    val providerId = episodeProgress.sourceId.substringBefore(':').takeIf(String::isNotBlank)
                    episodes.put(JSONObject().apply {
                        put("seasonNumber", episodeProgress.seasonNumber)
                        put("episodeNumber", episodeProgress.episodeNumber)
                        put("title", "Odcinek ${episodeProgress.episodeNumber}")
                        put("pageUrl", safeProgressPageUrl(episodeProgress.episodeUrl, providerId))
                        put("watchedSeconds", (episodeProgress.positionMs / 1000).toInt().coerceIn(0, 7 * 24 * 60 * 60))
                        put("updatedAtMillis", episodeProgress.updatedAtMs)
                    })
                }
            result[id] = JSONObject().apply {
                put("id", id)
                put("title", item.title)
                put("isSeries", item.isSeries)
                put("sources", sources)
                put("watchedSeconds", ((latestProgress?.positionMs ?: 0L) / 1000).toInt().coerceIn(0, 7 * 24 * 60 * 60))
                put("updatedAtMillis", timestamp)
                put("episodesResetAtMillis", 0)
                put("episodes", episodes)
            }
        }
        return result.values.toList()
    }

    private suspend fun readRemoteProgress(uid: String): Map<String, JSONObject> {
        val result = linkedMapOf<String, JSONObject>()
        var pageToken: String? = null
        var pageCount = 0
        do {
            val query = buildString {
                append("pageSize=1000")
                pageToken?.takeIf(String::isNotBlank)?.let { append("&pageToken=").append(NativeHttp.encode(it)) }
            }
            val url = "$FIRESTORE_BASE/users/${NativeHttp.encode(uid)}/watchHistory?$query"
            val body = JSONObject(authenticatedGet(url).body.ifBlank { "{}" })
            val docs = body.optJSONArray("documents")
            if (docs != null) {
                for (index in 0 until docs.length()) {
                    val fields = docs.optJSONObject(index)?.optJSONObject("fields") ?: continue
                    val raw = fields.optJSONObject("snapshotJson")?.optString("stringValue").orEmpty()
                    if (raw.isBlank()) continue
                    runCatching {
                        val record = JSONObject(raw)
                        val id = record.optString("id")
                        val title = record.optString("title")
                        val series = record.optBoolean("isSeries")
                        if (id.isNotBlank() && title.isNotBlank() && id == watchProgressId(title, series)) {
                            sanitizeProgressRecord(record)?.let { result[id] = it }
                        }
                    }
                }
            }
            pageToken = body.optString("nextPageToken").takeIf(String::isNotBlank)
            pageCount++
        } while (pageToken != null && pageCount < MAX_PROGRESS_PAGES)
        return result
    }

    private fun sanitizeProgressRecord(record: JSONObject): JSONObject? {
        val title = record.optString("title").trim()
        val isSeries = record.optBoolean("isSeries")
        if (title.isBlank() || record.optString("id") != watchProgressId(title, isSeries)) return null
        val sources = JSONArray()
        val rawSources = record.optJSONArray("sources") ?: return null
        for (index in 0 until rawSources.length()) {
            val source = rawSources.optJSONObject(index) ?: continue
            val providerId = source.optString("service").trim()
            if (providerId !in SUPPORTED_PROVIDER_IDS) continue
            val url = safeProgressPageUrl(source.optString("url"), providerId)
            if (url.isBlank()) continue
            sources.put(JSONObject().apply {
                put("service", providerId)
                put("url", url)
                put("title", source.optString("title").ifBlank { title })
                put("imageUrl", safeProgressPageUrl(source.optString("imageUrl"), providerId))
                put("isSeries", source.optBoolean("isSeries", isSeries))
            })
        }
        if (sources.length() == 0) return null
        val episodes = JSONArray()
        val rawEpisodes = record.optJSONArray("episodes") ?: JSONArray()
        val sanitizedEpisodes = mutableListOf<JSONObject>()
        for (index in 0 until rawEpisodes.length()) {
            val episode = rawEpisodes.optJSONObject(index) ?: continue
            sanitizedEpisodes += JSONObject().apply {
                put("seasonNumber", episode.optInt("seasonNumber", 1).coerceAtLeast(1))
                put("episodeNumber", episode.optInt("episodeNumber", 1).coerceAtLeast(1))
                put("title", episode.optString("title"))
                put("pageUrl", safeProgressPageUrl(episode.optString("pageUrl")))
                put("watchedSeconds", episode.optInt("watchedSeconds").coerceIn(0, MAX_WATCHED_SECONDS))
                put("updatedAtMillis", episode.optLong("updatedAtMillis").coerceIn(-MAX_TIMESTAMP_MILLIS, MAX_TIMESTAMP_MILLIS))
            }
        }
        sanitizedEpisodes.sortedWith(compareBy<JSONObject>({ it.optInt("seasonNumber") }, { it.optInt("episodeNumber") }))
            .forEach { episodes.put(it) }
        return JSONObject().apply {
            put("id", watchProgressId(title, isSeries))
            put("title", title)
            put("isSeries", isSeries)
            put("sources", sources)
            put("watchedSeconds", record.optInt("watchedSeconds").coerceIn(0, MAX_WATCHED_SECONDS))
            put("updatedAtMillis", record.optLong("updatedAtMillis").coerceIn(-MAX_TIMESTAMP_MILLIS, MAX_TIMESTAMP_MILLIS))
            put("episodesResetAtMillis", record.optLong("episodesResetAtMillis").coerceIn(0, MAX_TIMESTAMP_MILLIS))
            put("episodes", episodes)
        }
    }

    private fun mergeProgress(local: List<JSONObject>, remote: Map<String, JSONObject>): List<JSONObject> {
        val merged = linkedMapOf<String, JSONObject>()
        (local + remote.values).forEach { candidate ->
            val id = candidate.optString("id")
            if (id.isBlank()) return@forEach
            val previous = merged[id]
            merged[id] = if (previous == null) mergeProgressRecord(candidate, candidate) else mergeProgressRecord(previous, candidate)
        }
        return merged.values.sortedBy { it.optString("id") }
    }

    private fun mergeProgressRecord(left: JSONObject, right: JSONObject): JSONObject {
        val reset = maxOf(left.optLong("episodesResetAtMillis"), right.optLong("episodesResetAtMillis"))
        val rightCarriesNewerReset = right.optLong("episodesResetAtMillis") > left.optLong("updatedAtMillis")
        val leftCarriesNewerReset = left.optLong("episodesResetAtMillis") > right.optLong("updatedAtMillis")
        val rightWins = (rightCarriesNewerReset &&
            (!leftCarriesNewerReset || right.optLong("episodesResetAtMillis") > left.optLong("episodesResetAtMillis"))) ||
            (!leftCarriesNewerReset && !rightCarriesNewerReset &&
                (right.optLong("updatedAtMillis") > left.optLong("updatedAtMillis") ||
                    (right.optLong("updatedAtMillis") == left.optLong("updatedAtMillis") &&
                        progressRecordTieBreak(right) > progressRecordTieBreak(left))))
        val progressWinner = if (rightWins) right else left
        val sources = linkedMapOf<String, JSONObject>()
        listOf(left, right).forEach { record ->
            val array = record.optJSONArray("sources") ?: return@forEach
            for (index in 0 until array.length()) {
                val source = array.optJSONObject(index) ?: continue
                val key = "${source.optString("service")}:${source.optString("url").trim().lowercase(Locale.ROOT)}"
                val previous = sources[key]
                if (previous == null || progressSourceTieBreak(source) > progressSourceTieBreak(previous)) sources[key] = source
            }
        }
        val episodes = linkedMapOf<String, JSONObject>()
        listOf(left, right).forEach { record ->
            val array = record.optJSONArray("episodes") ?: return@forEach
            for (index in 0 until array.length()) {
                val episode = array.optJSONObject(index) ?: continue
                val key = "${episode.optInt("seasonNumber")}:${episode.optInt("episodeNumber")}"
                val previous = episodes[key]
                if (previous == null || progressEpisodeWins(episode, previous)) episodes[key] = episode
            }
        }
        return JSONObject().apply {
            put("id", left.optString("id"))
            put("title", minOf(left.optString("title"), right.optString("title")))
            put("isSeries", left.optBoolean("isSeries") || right.optBoolean("isSeries"))
            put("sources", JSONArray().apply { sources.toSortedMap().values.forEach { put(it) } })
            put("watchedSeconds", progressWinner.optInt("watchedSeconds"))
            put("updatedAtMillis", progressWinner.optLong("updatedAtMillis"))
            put("episodesResetAtMillis", reset)
            put("episodes", JSONArray().apply {
                episodes.values.filter { reset == 0L || it.optLong("updatedAtMillis") > reset }
                    .sortedWith(compareBy<JSONObject>({ it.optInt("seasonNumber") }, { it.optInt("episodeNumber") }))
                    .forEach { put(it) }
            })
        }
    }

    private fun progressEpisodeWins(candidate: JSONObject, previous: JSONObject): Boolean {
        val candidateTime = candidate.optLong("updatedAtMillis")
        val previousTime = previous.optLong("updatedAtMillis")
        if (candidateTime != previousTime) return candidateTime > previousTime
        return progressEpisodeTieBreak(candidate) > progressEpisodeTieBreak(previous)
    }

    private fun progressEpisodeTieBreak(episode: JSONObject): String = JSONObject().apply {
        put("seasonNumber", episode.optInt("seasonNumber"))
        put("episodeNumber", episode.optInt("episodeNumber"))
        put("title", episode.optString("title"))
        put("pageUrl", safeProgressPageUrl(episode.optString("pageUrl")))
        put("watchedSeconds", episode.optInt("watchedSeconds"))
        put("updatedAtMillis", episode.optLong("updatedAtMillis"))
    }.toString()

    private fun progressSourceTieBreak(source: JSONObject): String {
        val providerId = source.optString("service")
        return JSONArray()
            .put(providerId)
            .put(safeProgressPageUrl(source.optString("url"), providerId))
            .put(source.optString("title"))
            .put(safeProgressPageUrl(source.optString("imageUrl"), providerId))
            .put(JSONObject.NULL)
            .put(source.optBoolean("isSeries"))
            .toString()
    }

    private fun progressRecordTieBreak(record: JSONObject): String {
        val sources = JSONArray()
        val rawSources = record.optJSONArray("sources") ?: JSONArray()
        for (index in 0 until rawSources.length()) {
            val source = rawSources.optJSONObject(index) ?: continue
            sources.put(JSONArray().put(source.optString("service")).put(safeProgressPageUrl(source.optString("url"), source.optString("service"))))
        }
        return JSONArray()
            .put(record.optLong("episodesResetAtMillis"))
            .put(record.optInt("watchedSeconds"))
            .put(record.optString("title"))
            .put(sources)
            .toString()
    }

    private fun applyProgressToLibrary(record: JSONObject) {
        val item = jsonProgressToMediaItem(record) ?: return
        val profileId = library.activeProfileId()
        val updatedAt = record.optLong("updatedAtMillis", System.currentTimeMillis()).coerceAtLeast(1L)
        val sourceId = item.sources().firstOrNull()?.providerId.orEmpty()
        library.applyImportedWatched(item, updatedAt, profileId)
        library.saveProgress(
            PlaybackProgress(
                itemId = item.id,
                sourceId = sourceId,
                episodeUrl = "",
                seasonNumber = null,
                episodeNumber = null,
                positionMs = record.optLong("watchedSeconds").coerceAtLeast(0L) * 1000L,
                durationMs = 0L,
                updatedAtMs = updatedAt,
            ),
            profileId,
        )
        val episodes = record.optJSONArray("episodes") ?: return
        for (index in 0 until episodes.length()) {
            val episode = episodes.optJSONObject(index) ?: continue
            val seasonNumber = episode.optInt("seasonNumber").takeIf { it > 0 } ?: continue
            val episodeNumber = episode.optInt("episodeNumber").takeIf { it > 0 } ?: continue
            library.saveProgress(
                PlaybackProgress(
                    itemId = item.id,
                    sourceId = sourceId,
                    episodeUrl = safeProgressPageUrl(episode.optString("pageUrl")),
                    seasonNumber = seasonNumber,
                    episodeNumber = episodeNumber,
                    positionMs = episode.optLong("watchedSeconds").coerceIn(0, 7 * 24 * 60 * 60) * 1000L,
                    durationMs = 0L,
                    updatedAtMs = episode.optLong("updatedAtMillis", updatedAt).coerceAtLeast(1L),
                ),
                profileId,
            )
        }
    }

    private fun jsonProgressToMediaItem(record: JSONObject): MediaItem? {
        val sources = record.optJSONArray("sources") ?: return null
        val refs = mutableListOf<MediaSourceRef>()
        for (index in 0 until sources.length()) {
            val source = sources.optJSONObject(index) ?: continue
            val providerId = source.optString("service").trim()
            val url = safeProgressPageUrl(source.optString("url"), providerId)
            if (providerId.isBlank() || url.isBlank()) continue
            refs += MediaSourceRef(
                id = "$providerId:$url",
                providerId = providerId,
                provider = providerName(providerId),
                detailUrl = url,
                posterUrl = safeProgressPageUrl(source.optString("imageUrl"), providerId),
                category = "",
                isSeries = source.optBoolean("isSeries", record.optBoolean("isSeries")),
                title = source.optString("title").ifBlank { record.optString("title") },
            )
        }
        if (refs.isEmpty()) return null
        val title = record.optString("title").trim().ifBlank { return null }
        return MediaItem(
            id = "sync:${stableHash(normalizeTitle(title))}",
            title = title,
            posterUrl = refs.firstOrNull { it.posterUrl.isNotBlank() }?.posterUrl.orEmpty(),
            detailUrl = refs.first().detailUrl,
            category = "",
            isSeries = record.optBoolean("isSeries"),
            provider = refs.map { it.provider }.distinct().joinToString(" · "),
            providerId = refs.first().providerId,
            sourceEntries = refs,
        )
    }

    private suspend fun writeRemoteProgressBatch(uid: String, records: List<JSONObject>) {
        if (records.isEmpty()) return
        val writes = JSONArray()
        records.forEach { record ->
            val id = record.optString("id")
            if (id.isBlank() || id.contains('/')) return@forEach
            val documentName = "projects/$FIREBASE_PROJECT_ID/databases/(default)/documents/users/$uid/watchHistory/$id"
            val fields = JSONObject().apply {
                put("progressId", JSONObject().put("stringValue", id))
                put("updatedAtMillis", JSONObject().put("integerValue", record.optLong("updatedAtMillis").toString()))
                put("snapshotJson", JSONObject().put("stringValue", record.toString()))
            }
            writes.put(JSONObject().put("update", JSONObject().put("name", documentName).put("fields", fields)))
        }
        if (writes.length() == 0) return
        val response = authenticatedPost("$FIRESTORE_BASE:commit", JSONObject().put("writes", writes))
        if (response.statusCode !in 200..299) throw firebaseHttpError("Firestore history save", response)
    }

    private suspend fun authenticatedGet(url: String): NativeHttp.Response {
        ensureValidToken()
        val headers = mapOf("Authorization" to "Bearer ${idToken.orEmpty()}")
        var response = NativeHttp.get(url, headers = headers, allowHttpErrors = true)
        if (response.statusCode == 401) {
            refreshIdToken()
            response = NativeHttp.get(url, headers = mapOf("Authorization" to "Bearer ${idToken.orEmpty()}"), allowHttpErrors = true)
        }
        if (response.statusCode !in 200..299) throw firebaseHttpError("Firebase request", response)
        return response
    }

    private suspend fun authenticatedPost(url: String, payload: JSONObject): NativeHttp.Response {
        ensureValidToken()
        var response = NativeHttp.postJson(
            url,
            payload,
            headers = mapOf("Authorization" to "Bearer ${idToken.orEmpty()}"),
            allowHttpErrors = true,
        )
        if (response.statusCode == 401) {
            refreshIdToken()
            response = NativeHttp.postJson(
                url,
                payload,
                headers = mapOf("Authorization" to "Bearer ${idToken.orEmpty()}"),
                allowHttpErrors = true,
            )
        }
        return response
    }

    private fun firebaseHttpError(action: String, response: NativeHttp.Response): IllegalStateException {
        val detail = runCatching { firebaseMessage(JSONObject(response.body)) }.getOrNull()
            ?.takeUnless { it == "Nieznany błąd Firebase." }
        return IllegalStateException("$action failed (HTTP ${response.statusCode})${detail?.let { ": $it" }.orEmpty()}")
    }

    private fun firebaseMessage(payload: JSONObject): String {
        val error = payload.optJSONObject("error")
        return error?.optString("message")?.takeIf(String::isNotBlank) ?: "Nieznany błąd Firebase."
    }

    private fun friendlyError(error: Throwable): String {
        val message = error.message.orEmpty()
        return when {
            "EMAIL_EXISTS" in message -> "Konto z tym adresem już istnieje."
            "INVALID_LOGIN_CREDENTIALS" in message || "INVALID_PASSWORD" in message || "EMAIL_NOT_FOUND" in message -> "Nieprawidłowy adres e-mail lub hasło."
            "WEAK_PASSWORD" in message -> "Hasło musi mieć co najmniej 6 znaków."
            "OPERATION_NOT_ALLOWED" in message -> "Logowanie e-mail/hasło nie jest włączone w Firebase."
            "INVALID_GRANT" in message -> "Sesja wygasła. Zaloguj się ponownie."
            "HTTP 403" in message -> "Firestore odrzucił dostęp. Sprawdź reguły bazy."
            "HTTP 404" in message -> "Nie znaleziono projektu lub bazy Firestore."
            message.isNotBlank() -> message.take(240)
            else -> "Nie udało się połączyć z Firebase. Dane lokalne są zachowane."
        }
    }

    private fun normalizeTitle(title: String): String = Normalizer
        .normalize(title.trim().lowercase(Locale.ROOT), Normalizer.Form.NFD)
        .replace(Regex("\\p{Mn}+"), "")
        .replace(Regex("\\s*\\((?:19|20)\\d{2}\\)\\s*$"), "")
        .replace(Regex("[^a-z0-9]+"), " ")
        .replace(Regex("\\s+"), " ")
        .trim()

    private fun watchProgressId(title: String, isSeries: Boolean): String {
        val key = "${if (isSeries) "series" else "movie"}:${normalizeTitle(title).ifBlank { "bez-tytulu" }}"
        return Base64.encodeToString(key.toByteArray(Charsets.UTF_8), Base64.URL_SAFE or Base64.NO_WRAP or Base64.NO_PADDING)
    }

    private fun stableHash(value: String) = value.hashCode().toUInt().toString(16)

    private fun safePageUrl(raw: String, providerId: String? = null): String {
        val value = raw.trim()
        if (value.length > 8192 || value.contains('\n') || value.contains('\r')) return ""
        if (value.startsWith("custom://")) {
            val payload = value.removePrefix("custom://")
            val separator = payload.indexOf('|')
            if (separator !in 1 until payload.lastIndex) return ""
            val kind = payload.substring(0, separator)
            if (!kind.matches(Regex("[A-Za-z0-9_.-]{1,100}"))) return ""
            val target = payload.substring(separator + 1)
            val safeTarget = when {
                target.startsWith("https://") || target.startsWith("http://") -> safeHttpPageUrl(target)
                kind == "episode" && target.matches(Regex("[A-Za-z0-9_.-]{1,120}\\|\\d{1,5}\\|\\d{1,5}")) -> target
                else -> target.takeIf { it.isNotBlank() && it.length <= 4096 && !it.contains('|') }.orEmpty()
            }
            return safeTarget.takeIf(String::isNotBlank)?.let { "custom://$kind|$it" }.orEmpty()
        }
        val base = providerBaseUrl(providerId)
        val resolved = when {
            value.startsWith("//") -> "https:$value"
            value.startsWith("https://", true) || value.startsWith("http://", true) -> value
            base.isNotBlank() -> NativeHttp.resolveUrl(base, value)
            else -> ""
        }
        return safeHttpPageUrl(resolved)
    }

    private fun safeProgressPageUrl(raw: String, providerId: String? = null): String =
        safePageUrl(raw, providerId).takeUnless { it.startsWith("custom://") }.orEmpty()

    private fun safeHttpPageUrl(raw: String): String {
        val uri = runCatching { java.net.URI(raw.trim()) }.getOrNull() ?: return ""
        if (uri.scheme !in setOf("https", "http") || uri.host.isNullOrBlank() || uri.userInfo != null) return ""
        val sensitive = Regex("(?:token|auth|session|secret|signature|apikey|(^|[_-])key($|[_-])|jwt|password|cookie|expires)", RegexOption.IGNORE_CASE)
        val query = uri.rawQuery?.split('&')?.filter { part ->
            val rawKey = part.substringBefore('=')
            val rawValue = part.substringAfter('=', "")
            val key = runCatching { java.net.URLDecoder.decode(rawKey, Charsets.UTF_8.name()) }.getOrDefault(rawKey)
            val decodedValue = runCatching { java.net.URLDecoder.decode(rawValue, Charsets.UTF_8.name()) }.getOrDefault(rawValue)
            val nestedUri = runCatching { java.net.URI(decodedValue) }.getOrNull()
            !sensitive.containsMatchIn(key) && !decodedValue.contains("://") && nestedUri?.scheme.isNullOrBlank()
        }?.joinToString("&")?.takeIf(String::isNotBlank)
        val safe = buildString {
            append(uri.scheme).append("://").append(uri.rawAuthority).append(uri.rawPath.orEmpty())
            if (!query.isNullOrBlank()) append('?').append(query)
        }
        return runCatching { java.net.URI(safe).toASCIIString() }.getOrDefault("")
    }

    private fun providerBaseUrl(providerId: String?): String = when (providerId) {
        "docchi" -> "https://docchi.pl"
        "bajeczki" -> "https://bajeczki.org"
        "obejrzyjto" -> "https://obejrzyj.to"
        "filman" -> "https://filman.cc"
        "ekino" -> "https://ekino.ws"
        else -> ""
    }

    private fun providerName(id: String) = when (id) {
        "obejrzyjto" -> "Obejrzyj.to"
        "ekino" -> "Ekino.ws"
        "filman" -> "Filman.cc"
        "bajeczki" -> "Bajeczki.org"
        "docchi" -> "Docchi.pl"
        "custom" -> "Źródła dodatkowe"
        else -> id
    }

    private data class RemoteProfile(
        val snapshot: LocalWatchProfileSnapshot,
        val canonicalSnapshot: String,
    )

    private companion object {
        const val IDENTITY_BASE = "https://identitytoolkit.googleapis.com/v1"
        const val SECURE_TOKEN_BASE = "https://securetoken.googleapis.com/v1"
        const val FIRESTORE_BASE = "https://firestore.googleapis.com/v1/projects/$FIREBASE_PROJECT_ID/databases/(default)/documents"
        const val FUNCTIONS_BASE = "https://us-central1-purevideo-sync.cloudfunctions.net"
        const val FIRESTORE_WRITE_BATCH_SIZE = 25
        const val MAX_PROGRESS_PAGES = 10
        const val MAX_WATCHED_SECONDS = 7 * 24 * 60 * 60
        const val MAX_TIMESTAMP_MILLIS = 8_640_000_000_000_000L
        val SUPPORTED_PROVIDER_IDS = setOf("filman", "obejrzyjto", "ekino", "docchi", "bajeczki", "custom")
        const val KEY_ID_TOKEN = "pv_native_sync_id_token"
        const val KEY_REFRESH_TOKEN = "pv_native_sync_refresh_token"
        const val KEY_USER_ID = "pv_native_sync_user_id"
        const val KEY_EMAIL = "pv_native_sync_email"
        const val KEY_TOKEN_EXPIRY = "pv_native_sync_expiry"
        const val KEY_LAST_SYNC = "pv_native_sync_last_at"
    }
}

data class NativeQrLoginSession(
    val sessionId: String,
    val pollSecret: String,
    val confirmationCode: String,
    val expiresAtMillis: Long,
) {
    val qrPayload: String get() = "purevideo-sync://qr-login/$sessionId"
}

data class NativeSyncState(
    val isSignedIn: Boolean,
    val email: String?,
    val status: String,
    val errorMessage: String?,
    val lastSyncAtMs: Long,
)
