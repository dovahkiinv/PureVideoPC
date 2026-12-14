package io.github.majusss.purevideo.nativeclient.ui

import android.graphics.Bitmap
import android.graphics.Color as AndroidColor
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.weight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import io.github.majusss.purevideo.nativeclient.data.AccountStore
import io.github.majusss.purevideo.nativeclient.data.CustomSourceStore
import io.github.majusss.purevideo.nativeclient.data.ExtraSourceConfig
import io.github.majusss.purevideo.nativeclient.data.ExtraSourceType
import io.github.majusss.purevideo.nativeclient.data.LocalWatchProfile
import io.github.majusss.purevideo.nativeclient.data.NativeQrLoginSession
import io.github.majusss.purevideo.nativeclient.data.NativeSyncService
import io.github.majusss.purevideo.nativeclient.data.NativeSyncState
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.UUID

private val settingsPanel = Color(0xFF151923)
private val settingsAccent = Color(0xFFB79CFF)

@Composable
fun NativeSettingsPage(
    profiles: List<LocalWatchProfile>,
    activeProfileId: String,
    syncService: NativeSyncService,
    syncState: NativeSyncState,
    accountStore: AccountStore,
    customSourceStore: CustomSourceStore,
    onSelectProfile: (String) -> Unit,
    onRenameProfile: (String, String) -> Unit,
    onSyncStateChanged: (NativeSyncState) -> Unit,
    onLibraryChanged: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var selectedProvider by rememberSaveable { mutableStateOf<String?>(null) }
    var accountRevision by remember { mutableIntStateOf(0) }
    var qrSession by remember { mutableStateOf<NativeQrLoginSession?>(null) }
    var qrMessage by remember { mutableStateOf<String?>(null) }

    Column(
        modifier = Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        ProfileSettingsCard(
            profiles = profiles,
            activeProfileId = activeProfileId,
            onSelectProfile = onSelectProfile,
            onRenameProfile = onRenameProfile,
        )
        SyncSettingsCard(
            service = syncService,
            state = syncState,
            qrSession = qrSession,
            qrMessage = qrMessage,
            onQrSessionChanged = { qrSession = it },
            onQrMessageChanged = { qrMessage = it },
            onStateChanged = onSyncStateChanged,
            onLibraryChanged = onLibraryChanged,
        )
        AccountSettingsCard(
            accountStore = accountStore,
            revision = accountRevision,
            onSignIn = { selectedProvider = it },
            onSignOut = { providerId ->
                accountStore.signOut(providerId)
                accountRevision++
                onLibraryChanged()
            },
        )
        ExtraSourceSettingsCard(
            store = customSourceStore,
            onCatalogChanged = onLibraryChanged,
        )
    }

    selectedProvider?.let { providerId ->
        NativeProviderLoginDialog(
            providerId = providerId,
            accountStore = accountStore,
            onSaved = {
                selectedProvider = null
                accountRevision++
                onLibraryChanged()
            },
            onDismiss = { selectedProvider = null },
        )
    }
}

@Composable
private fun ProfileSettingsCard(
    profiles: List<LocalWatchProfile>,
    activeProfileId: String,
    onSelectProfile: (String) -> Unit,
    onRenameProfile: (String, String) -> Unit,
) {
    var menuExpanded by remember { mutableStateOf(false) }
    val active = profiles.firstOrNull { it.id == activeProfileId }
    var name by remember(active?.id, active?.name) { mutableStateOf(active?.name.orEmpty()) }
    SettingsPanel {
        Text("Profile", color = Color.White, fontSize = 18.sp)
        Box {
            OutlinedButton(onClick = { menuExpanded = true }) {
                Text("${active?.name ?: "Konto $activeProfileId"}  ▾")
            }
            DropdownMenu(expanded = menuExpanded, onDismissRequest = { menuExpanded = false }) {
                profiles.forEach { profile ->
                    DropdownMenuItem(
                        text = { Text(profile.name) },
                        onClick = {
                            menuExpanded = false
                            onSelectProfile(profile.id)
                        },
                    )
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(
                value = name,
                onValueChange = { name = it.take(32) },
                modifier = Modifier.weight(1f),
                singleLine = true,
                label = { Text("Nazwa profilu") },
            )
            Button(onClick = { active?.let { onRenameProfile(it.id, name) } }, enabled = name.isNotBlank()) {
                Text("Zapisz")
            }
        }
        Text("Każdy profil ma własną listę, historię, postęp i obserwowane seriale.", color = Color(0xFFB9C0CE), fontSize = 12.sp)
    }
}

@Composable
private fun SyncSettingsCard(
    service: NativeSyncService,
    state: NativeSyncState,
    qrSession: NativeQrLoginSession?,
    qrMessage: String?,
    onQrSessionChanged: (NativeQrLoginSession?) -> Unit,
    onQrMessageChanged: (String?) -> Unit,
    onStateChanged: (NativeSyncState) -> Unit,
    onLibraryChanged: () -> Unit,
) {
    val scope = rememberCoroutineScope()
    var email by rememberSaveable { mutableStateOf("") }
    var password by rememberSaveable { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var manualSessionId by rememberSaveable { mutableStateOf("") }
    var manualCode by rememberSaveable { mutableStateOf("") }
    var actionError by remember { mutableStateOf<String?>(null) }

    fun submitAuth(create: Boolean) {
        scope.launch {
            busy = true
            actionError = null
            try {
                val success = if (create) service.createAccount(email, password) else service.signIn(email, password)
                val latest = service.state()
                onStateChanged(latest)
                if (latest.isSignedIn) {
                    password = ""
                    onLibraryChanged()
                }
                if (!success) actionError = latest.errorMessage ?: "Nie udało się zalogować."
            } catch (error: Exception) {
                actionError = error.message ?: "Nie udało się połączyć z PureVideo Sync."
                onStateChanged(service.state())
            } finally {
                busy = false
            }
        }
    }

    LaunchedEffect(qrSession?.sessionId) {
        val session = qrSession ?: return@LaunchedEffect
        onQrMessageChanged(null)
        while (System.currentTimeMillis() < session.expiresAtMillis) {
            delay(2_500L)
            val result = runCatching { service.pollQrLoginSession(session) }
            if (result.isFailure) {
                onQrMessageChanged(result.exceptionOrNull()?.message ?: "Nie udało się sprawdzić kodu QR.")
                break
            }
            when (result.getOrNull()) {
                "completed", "completed_sync_error" -> {
                    val latest = service.state()
                    onQrMessageChanged(
                        if (result.getOrNull() == "completed") {
                            "Urządzenie zostało zalogowane i zsynchronizowane."
                        } else {
                            "Urządzenie zostało zalogowane, ale synchronizacja nie powiodła się: " +
                                (latest.errorMessage ?: "spróbuj ponownie później.")
                        },
                    )
                    onQrSessionChanged(null)
                    onStateChanged(latest)
                    onLibraryChanged()
                    break
                }
                "expired", "locked", "completed_elsewhere" -> {
                    onQrMessageChanged("Sesja QR wygasła lub została użyta na innym urządzeniu.")
                    onQrSessionChanged(null)
                    break
                }
            }
        }
        if (System.currentTimeMillis() >= session.expiresAtMillis && qrSession?.sessionId == session.sessionId) {
            onQrMessageChanged("Kod QR wygasł. Wygeneruj nowy.")
            onQrSessionChanged(null)
        }
    }

    SettingsPanel {
        Text("Synchronizacja PureVideo", color = Color.White, fontSize = 18.sp)
        Text(
            when (state.status) {
                "syncing" -> "Synchronizowanie listy, historii i obserwowanych seriali…"
                "synced" -> if (state.lastSyncAtMs > 0L) "Zsynchronizowano: ${java.text.SimpleDateFormat("yyyy-MM-dd HH:mm", java.util.Locale.getDefault()).format(java.util.Date(state.lastSyncAtMs))}" else "Synchronizacja zakończona."
                "error" -> state.errorMessage ?: "Synchronizacja nie powiodła się."
                "signedOut" -> "Nie zalogowano — dane pozostają lokalnie na tym urządzeniu."
                else -> state.errorMessage ?: "Lista działa lokalnie i może synchronizować się z innymi urządzeniami."
            },
            color = if (state.status == "error") Color(0xFFFFB4AB) else Color(0xFFB9C0CE),
            fontSize = 13.sp,
        )
        if (state.isSignedIn) {
            Text("Konto: ${state.email ?: "PureVideo Sync"}", color = settingsAccent)
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Button(enabled = !busy, onClick = {
                    scope.launch {
                        busy = true
                        service.syncNow()
                        onStateChanged(service.state())
                        onLibraryChanged()
                        busy = false
                    }
                }) { Text(if (busy) "Synchronizuję…" else "Synchronizuj teraz") }
                OutlinedButton(enabled = !busy, onClick = {
                    scope.launch {
                        busy = true
                        service.signOut()
                        onStateChanged(service.state())
                        onQrSessionChanged(null)
                        busy = false
                    }
                }) { Text("Wyloguj") }
            }
            Spacer(Modifier.height(2.dp))
            Text("Zatwierdzanie logowania QR na innym urządzeniu", color = Color.White, fontSize = 15.sp)
            OutlinedTextField(
                value = manualSessionId,
                onValueChange = { manualSessionId = it.filter { ch -> ch.isLetterOrDigit() || ch == '_' || ch == '-' }.take(32) },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                label = { Text("Identyfikator sesji z telewizora") },
            )
            OutlinedTextField(
                value = manualCode,
                onValueChange = { manualCode = it.filter(Char::isDigit).take(6) },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                label = { Text("Kod potwierdzający") },
            )
            Button(enabled = !busy && manualSessionId.length == 32 && manualCode.length == 6, onClick = {
                scope.launch {
                    busy = true
                    actionError = null
                    runCatching { service.approveQrLoginSession(manualSessionId, manualCode) }
                        .onSuccess { actionError = if (it) "Logowanie QR zatwierdzone." else "Sesja nie została zatwierdzona." }
                        .onFailure { actionError = it.message ?: "Nie udało się zatwierdzić logowania." }
                    busy = false
                }
            }) { Text("Zatwierdź sesję") }
        } else {
            OutlinedTextField(
                value = email,
                onValueChange = { email = it },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                label = { Text("Adres e-mail") },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Email),
            )
            OutlinedTextField(
                value = password,
                onValueChange = { password = it },
                modifier = Modifier.fillMaxWidth(),
                singleLine = true,
                label = { Text("Hasło (min. 6 znaków)") },
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
            )
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Button(enabled = !busy, onClick = { submitAuth(create = false) }) {
                    Text("Zaloguj się")
                }
                OutlinedButton(enabled = !busy, onClick = { submitAuth(create = true) }) {
                    Text("Utwórz konto")
                }
            }
            OutlinedButton(enabled = !busy, onClick = {
                scope.launch {
                    busy = true
                    actionError = null
                    try {
                        onQrSessionChanged(service.createQrLoginSession())
                    } catch (error: Exception) {
                        actionError = error.message ?: "Nie udało się utworzyć sesji QR."
                    } finally {
                        busy = false
                    }
                }
            }) { Text("Zaloguj telewizor kodem QR") }
            qrSession?.let { session ->
                val qrBitmap = remember(session.qrPayload) { createQrBitmap(session.qrPayload) }
                Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (qrBitmap != null) {
                        Image(
                            bitmap = qrBitmap.asImageBitmap(),
                            contentDescription = "Kod QR PureVideo Sync",
                            modifier = Modifier.size(165.dp).background(Color.White, RoundedCornerShape(8.dp)).padding(8.dp),
                            contentScale = ContentScale.Fit,
                        )
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("Zeskanuj w PureVideo na zalogowanym telefonie.", color = Color.White)
                        Text("Kod: ${session.confirmationCode}", color = settingsAccent, fontSize = 22.sp)
                        Text("Id sesji: ${session.sessionId}", color = Color(0xFFB9C0CE), fontSize = 11.sp)
                        TextButton(onClick = { onQrSessionChanged(null); onQrMessageChanged("Sesja QR anulowana.") }) { Text("Anuluj kod") }
                    }
                }
            }
        }
        actionError?.let { Text(it, color = Color(0xFFFFB4AB), fontSize = 12.sp) }
        qrMessage?.let { Text(it, color = settingsAccent, fontSize = 12.sp) }
    }
}

@Composable
private fun AccountSettingsCard(
    accountStore: AccountStore,
    revision: Int,
    onSignIn: (String) -> Unit,
    onSignOut: (String) -> Unit,
) {
    val providers = listOf(
        "filman" to "Filman.cc",
        "obejrzyjto" to "Obejrzyj.to",
        "ekino" to "Ekino.ws",
    )
    SettingsPanel {
        Text("Konta źródeł", color = Color.White, fontSize = 18.sp)
        Text("Filman, Ekino i Obejrzyj.to mogą wymagać cookies sesji. Hasła są wpisywane wyłącznie na stronie źródła; importowane cookies są szyfrowane lokalnie.", color = Color(0xFFB9C0CE), fontSize = 12.sp)
        providers.forEach { (id, name) ->
            val account = remember(id, revision) { accountStore.get(id) }
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(name, color = Color.White)
                    Text(account?.login?.ifBlank { "Sesja zapisana" } ?: "Bez konta", color = Color(0xFFB9C0CE), fontSize = 12.sp)
                }
                if (account == null) {
                    Button(onClick = { onSignIn(id) }) { Text("Zaloguj") }
                } else {
                    OutlinedButton(onClick = { onSignOut(id) }) { Text("Wyloguj") }
                }
            }
        }
        Text("Docchi.pl i Bajeczki.org działają publicznie bez logowania.", color = Color(0xFFB9C0CE), fontSize = 12.sp)
    }
}

@Composable
private fun ExtraSourceSettingsCard(store: CustomSourceStore, onCatalogChanged: () -> Unit) {
    var sourceName by rememberSaveable { mutableStateOf("") }
    var sourceUrl by rememberSaveable { mutableStateOf("") }
    var sourceType by remember { mutableStateOf(ExtraSourceType.HTML_AUTO) }
    var customTitle by rememberSaveable { mutableStateOf("") }
    var customPoster by rememberSaveable { mutableStateOf("") }
    var customStream by rememberSaveable { mutableStateOf("") }
    var revision by remember { mutableIntStateOf(0) }
    var isSyncing by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val localSources = remember(revision) { store.localSources() }
    val remoteSources = remember(revision) { store.allSources().filter { it.remote } }
    val localMedia = remember(revision) { store.localMedia() }

    LaunchedEffect(store) {
        store.syncRemote()
        revision++
    }

    SettingsPanel {
        Text("Źródła dodatkowe", color = Color.White, fontSize = 18.sp)
        Text("Dodaj lokalny serwis WordPress, mirror Ekino lub stronę HTML. Publiczny manifest źródeł jest pobierany z cache.", color = Color(0xFFB9C0CE), fontSize = 12.sp)
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(value = sourceName, onValueChange = { sourceName = it }, modifier = Modifier.weight(1f), singleLine = true, label = { Text("Nazwa źródła") })
            OutlinedButton(onClick = {
                val values = ExtraSourceType.values()
                sourceType = values[(values.indexOf(sourceType) + 1) % values.size]
            }) { Text(sourceType.displayName()) }
        }
        OutlinedTextField(value = sourceUrl, onValueChange = { sourceUrl = it }, modifier = Modifier.fillMaxWidth(), singleLine = true, label = { Text("Adres strony HTTPS") })
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Button(onClick = {
                val parsed = runCatching { URI(sourceUrl.trim()) }.getOrNull()
                if (parsed == null || parsed.scheme !in setOf("http", "https") || parsed.host.isNullOrBlank() || parsed.userInfo != null) {
                    message = "Wpisz poprawny adres strony z http:// lub https://."
                } else {
                    val hostId = parsed.host.lowercase().removePrefix("www.").replace(Regex("[^a-z0-9]+"), "-").trim('-')
                    val source = ExtraSourceConfig(
                        id = "local-$hostId-${UUID.randomUUID().toString().take(6)}",
                        name = sourceName.trim().ifBlank { parsed.host },
                        baseUrl = "${parsed.scheme}://${parsed.rawAuthority}${parsed.rawPath.orEmpty()}".trimEnd('/'),
                        type = sourceType,
                        remote = false,
                    )
                    runCatching { store.saveLocalSource(source) }
                        .onSuccess { sourceName = ""; sourceUrl = ""; message = "Dodano źródło ${source.name}."; revision++; onCatalogChanged() }
                        .onFailure { message = it.message ?: "Nie udało się zapisać źródła." }
                }
            }, enabled = sourceUrl.isNotBlank()) { Text("Dodaj") }
            OutlinedButton(enabled = !isSyncing, onClick = {
                scope.launch {
                    isSyncing = true
                    val ok = store.syncRemote(force = true)
                    message = if (ok) "Odświeżono listę źródeł." else "Nie udało się pobrać manifestu. Zostawiam zapisany cache."
                    revision++
                    isSyncing = false
                    onCatalogChanged()
                }
            }) { Text(if (isSyncing) "Pobieram…" else "Odśwież manifest") }
        }
        if (remoteSources.isNotEmpty()) {
            Text("Manifest publiczny (${remoteSources.size})", color = settingsAccent, fontSize = 14.sp)
            remoteSources.take(12).forEach { Text("• ${it.name} · ${it.type.displayName()}", color = Color(0xFFB9C0CE), fontSize = 12.sp) }
        }
        if (localSources.isNotEmpty()) {
            Text("Źródła lokalne (${localSources.size})", color = settingsAccent, fontSize = 14.sp)
            localSources.forEach { source ->
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("${source.name} · ${source.baseUrl}", color = Color(0xFFB9C0CE), modifier = Modifier.weight(1f), fontSize = 12.sp, maxLines = 2)
                    TextButton(onClick = { store.removeLocalSource(source.id); revision++; onCatalogChanged() }) { Text("Usuń") }
                }
            }
        }
        Spacer(Modifier.height(3.dp))
        Text("Dodaj własny film", color = Color.White, fontSize = 15.sp)
        OutlinedTextField(value = customTitle, onValueChange = { customTitle = it }, modifier = Modifier.fillMaxWidth(), singleLine = true, label = { Text("Tytuł") })
        OutlinedTextField(value = customStream, onValueChange = { customStream = it }, modifier = Modifier.fillMaxWidth(), singleLine = true, label = { Text("Link do filmu / odtwarzacza") })
        OutlinedTextField(value = customPoster, onValueChange = { customPoster = it }, modifier = Modifier.fillMaxWidth(), singleLine = true, label = { Text("Plakat (opcjonalnie)") })
        Button(onClick = {
            val stream = customStream.trim()
            if (!stream.startsWith("https://") && !stream.startsWith("http://")) {
                message = "Link filmu musi zaczynać się od http:// lub https://."
            } else if (customTitle.isBlank()) {
                message = "Podaj tytuł filmu."
            } else {
                val entry = JSONObject().apply {
                    put("id", "local-${UUID.randomUUID()}")
                    put("title", customTitle.trim().take(160))
                    put("posterUrl", customPoster.trim())
                    put("description", "")
                    put("category", "Moje filmy")
                    put("isSeries", false)
                    put("links", JSONArray().put(JSONObject().put("url", stream).put("lang", "PL").put("quality", "HD")))
                }
                runCatching { store.saveLocalMedia(entry) }
                    .onSuccess { customTitle = ""; customPoster = ""; customStream = ""; message = "Dodano film do źródeł dodatkowych."; revision++; onCatalogChanged() }
                    .onFailure { message = it.message ?: "Nie udało się zapisać filmu." }
            }
        }, enabled = customTitle.isNotBlank() && customStream.isNotBlank()) { Text("Dodaj film") }
        if (localMedia.isNotEmpty()) {
            Text("Własne filmy (${localMedia.size})", color = settingsAccent, fontSize = 14.sp)
            localMedia.forEach { media ->
                Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(media.optString("title"), color = Color(0xFFB9C0CE), modifier = Modifier.weight(1f))
                    TextButton(onClick = { store.removeLocalMedia(media.optString("id")); revision++; onCatalogChanged() }) { Text("Usuń") }
                }
            }
        }
        message?.let { Text(it, color = settingsAccent, fontSize = 12.sp) }
    }
}

@Composable
private fun SettingsPanel(content: @Composable ColumnScope.() -> Unit) {
    Surface(color = settingsPanel, shape = RoundedCornerShape(14.dp)) {
        Column(
            modifier = Modifier.fillMaxWidth().padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
            content = content,
        )
    }
}

private fun ExtraSourceType.displayName(): String = when (this) {
    ExtraSourceType.WORDPRESS -> "WordPress"
    ExtraSourceType.EKINO_MIRROR -> "Ekino mirror"
    ExtraSourceType.HTML_AUTO -> "Auto HTML"
}

private fun createQrBitmap(payload: String): Bitmap? = runCatching {
    val size = 420
    val matrix = QRCodeWriter().encode(
        payload,
        BarcodeFormat.QR_CODE,
        size,
        size,
        mapOf(EncodeHintType.MARGIN to 1),
    )
    Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888).apply {
        for (x in 0 until size) for (y in 0 until size) {
            setPixel(x, y, if (matrix[x, y]) AndroidColor.BLACK else AndroidColor.WHITE)
        }
    }
}.getOrNull()
