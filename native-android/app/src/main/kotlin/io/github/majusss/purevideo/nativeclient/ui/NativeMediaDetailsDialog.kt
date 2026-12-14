package io.github.majusss.purevideo.nativeclient.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.majusss.purevideo.nativeclient.data.MediaDetails
import io.github.majusss.purevideo.nativeclient.data.MediaEpisode
import io.github.majusss.purevideo.nativeclient.data.MediaItem
import io.github.majusss.purevideo.nativeclient.data.MediaSeason
import io.github.majusss.purevideo.nativeclient.data.NativeCatalogRepository
import io.github.majusss.purevideo.nativeclient.data.ProviderDetails
import io.github.majusss.purevideo.nativeclient.data.StreamLink
import kotlinx.coroutines.launch

private val detailsPanel = Color(0xFF1A1A20)
private val detailsAccent = Color(0xFFE50914)

@Composable
fun NativeMediaDetailsDialog(
    item: MediaItem,
    isTelevision: Boolean,
    repository: NativeCatalogRepository,
    isInWatchlist: Boolean,
    isFollowingSeries: Boolean,
    onToggleWatchlist: () -> Unit,
    onToggleFollow: () -> Unit,
    onMarkWatched: () -> Unit,
    onPlay: (MediaItem, String, MediaEpisode?, Int?, StreamLink) -> Unit,
    onDismiss: () -> Unit,
) {
    var details by remember(item.id) { mutableStateOf<MediaDetails?>(null) }
    var isLoading by remember(item.id) { mutableStateOf(true) }
    var errorMessage by remember(item.id) { mutableStateOf<String?>(null) }
    var loadingEpisode by remember(item.id) { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()

    LaunchedEffect(item.id) {
        isLoading = true
        errorMessage = null
        try {
            details = repository.loadDetails(item)
        } catch (error: Exception) {
            errorMessage = error.message ?: "Nie udało się pobrać szczegółów tytułu."
        } finally {
            isLoading = false
        }
    }

    fun startEpisode(provider: ProviderDetails, season: MediaSeason?, episode: MediaEpisode) {
        val key = "${provider.source.providerId}:${season?.number ?: 0}:${episode.number}:${episode.url}"
        scope.launch {
            loadingEpisode = key
            errorMessage = null
            try {
                val links = episode.links.ifEmpty { repository.loadEpisodeLinks(provider, episode) }
                val selected = links.firstOrNull()
                if (selected == null) {
                    errorMessage = "Nie znaleziono działającego odtwarzacza dla ${episode.title}."
                } else {
                    onPlay(item, provider.source.providerId, episode, season?.number, selected)
                }
            } catch (error: Exception) {
                errorMessage = error.message ?: "Nie udało się rozwiązać linków odcinka."
            } finally {
                loadingEpisode = null
            }
        }
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Surface(modifier = Modifier.fillMaxSize(), color = Color(0xFF121212)) {
            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = if (isTelevision) 28.dp else 16.dp, vertical = 14.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(modifier = Modifier.weight(1f)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text("P", color = detailsAccent, fontSize = 22.sp, fontWeight = FontWeight.Black)
                            Text("PUREVIDEO  ·  ${if (item.isSeries) "SERIAL" else "FILM"}", color = Color.White.copy(alpha = 0.72f), fontSize = 11.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.5.sp)
                        }
                        Text(item.title, color = Color.White, fontSize = if (isTelevision) 28.sp else 24.sp, fontWeight = FontWeight.Black, maxLines = 2)
                        Text(
                            buildString {
                                append(item.provider)
                                if (item.category.isNotBlank()) append(" · ").append(item.category)
                                item.year?.let { append(" · ").append(it) }
                                append(if (item.isSeries) " · Serial" else " · Film")
                            },
                            color = Color(0xFFB9C0CE),
                            fontSize = 13.sp,
                        )
                    }
                    TextButton(onClick = onDismiss) { Text("Zamknij") }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(if (isTelevision) 24.dp else 14.dp)) {
                    NativeDetailPoster(
                        item.posterUrl,
                        item.title,
                        Modifier
                            .width(if (isTelevision) 175.dp else 132.dp)
                            .height(if (isTelevision) 262.dp else 198.dp)
                            .clip(RoundedCornerShape(10.dp)),
                    )
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        val firstProvider = details?.providers?.firstOrNull()
                        val firstSeason = firstProvider?.seasons?.firstOrNull()
                        val firstEpisode = firstSeason?.episodes?.firstOrNull()
                        val firstLink = firstProvider?.let { provider ->
                            provider.links.firstOrNull() ?: provider.source.detailUrl.takeIf { it.startsWith("http") }?.let { url ->
                                StreamLink(
                                    id = "page:${provider.source.id}",
                                    url = url,
                                    host = provider.source.provider,
                                    quality = "Strona źródła",
                                    webFallback = true,
                                )
                            }
                        }
                        Text("98% trafności   ·   HD", color = Color(0xFF46D369), fontSize = 13.sp, fontWeight = FontWeight.Bold)
                        Button(
                            onClick = {
                                val provider = firstProvider
                                if (provider != null) {
                                    if (provider.isSeries && firstSeason != null && firstEpisode != null) {
                                        startEpisode(provider, firstSeason, firstEpisode)
                                    } else if (firstLink != null) {
                                        onPlay(item, provider.source.providerId, null, null, firstLink)
                                    }
                                }
                            },
                            enabled = firstProvider != null && (firstProvider.isSeries && firstEpisode != null || firstLink != null),
                            colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Color.Black),
                        ) {
                            Text("▶  Odtwórz", fontWeight = FontWeight.Bold)
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedButton(onClick = onToggleWatchlist) {
                                Text(if (isInWatchlist) "✓ Na liście" else "+ Moja lista")
                            }
                            Button(onClick = onMarkWatched) { Text("Obejrzane") }
                        }
                        if (item.isSeries) {
                            OutlinedButton(onClick = onToggleFollow) {
                                Text(if (isFollowingSeries) "Przestań obserwować" else "Obserwuj serial")
                            }
                        }
                        val description = details?.description.orEmpty()
                        if (description.isNotBlank()) {
                            Text(description, color = Color(0xFFE0E3E9), fontSize = 14.sp, lineHeight = 20.sp, maxLines = if (isTelevision) 5 else 6, overflow = TextOverflow.Ellipsis)
                        }
                        if (isLoading) {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                                CircularProgressIndicator(modifier = Modifier.size(22.dp), color = detailsAccent, strokeWidth = 2.dp)
                                Text("Pobieram szczegóły i odtwarzacze…", color = Color(0xFFB9C0CE))
                            }
                        }
                    }
                }
                if (errorMessage != null) {
                    Surface(color = Color(0xFF351A1D), shape = RoundedCornerShape(10.dp)) {
                        Text(errorMessage.orEmpty(), color = Color(0xFFFFB4AB), modifier = Modifier.fillMaxWidth().padding(12.dp))
                    }
                }
                details?.providers?.forEach { provider ->
                    ProviderDetailsSection(
                        item = item,
                        provider = provider,
                        loadingEpisode = loadingEpisode,
                        onPlayLink = { link -> onPlay(item, provider.source.providerId, null, null, link) },
                        onPlayEpisode = { season, episode -> startEpisode(provider, season, episode) },
                    )
                }
                if (!isLoading && details?.providers.isNullOrEmpty()) {
                    Text("Szczegóły nie są dostępne dla tego tytułu.", color = Color(0xFFB9C0CE))
                }
            }
        }
    }
}

@Composable
private fun ProviderDetailsSection(
    item: MediaItem,
    provider: ProviderDetails,
    loadingEpisode: String?,
    onPlayLink: (StreamLink) -> Unit,
    onPlayEpisode: (MediaSeason?, MediaEpisode) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(provider.source.provider, color = detailsAccent, fontSize = 17.sp, modifier = Modifier.weight(1f))
            Text(if (provider.isSeries) "Serial" else "Film", color = Color(0xFFB9C0CE), fontSize = 12.sp)
        }
        if (provider.isSeries) {
            if (provider.seasons.isEmpty()) {
                Text("Brak listy odcinków.", color = Color(0xFFB9C0CE))
            }
            provider.seasons.forEach { season ->
                Text("Sezon ${season.number}", color = Color.White, fontSize = 15.sp)
                season.episodes.forEach { episode ->
                    val key = "${provider.source.providerId}:${season.number}:${episode.number}:${episode.url}"
                    Surface(color = detailsPanel, shape = RoundedCornerShape(10.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text("${episode.number}. ${episode.title}", color = Color.White, maxLines = 2)
                            }
                            if (loadingEpisode == key) {
                                CircularProgressIndicator(modifier = Modifier.size(22.dp), color = detailsAccent, strokeWidth = 2.dp)
                            } else {
                                TextButton(onClick = { onPlayEpisode(season, episode) }) { Text("Odtwórz") }
                            }
                        }
                    }
                }
            }
        } else {
            val links = provider.links.ifEmpty {
                listOfNotNull(
                    provider.source.detailUrl.takeIf { it.startsWith("http") }?.let { url ->
                        StreamLink(
                            id = "page:${provider.source.id}",
                            url = url,
                            host = provider.source.provider,
                            quality = "Strona źródła",
                            webFallback = true,
                        )
                    },
                )
            }
            if (links.isEmpty()) Text("Brak linków wideo dla tego źródła.", color = Color(0xFFB9C0CE))
            links.forEach { link ->
                Surface(color = detailsPanel, shape = RoundedCornerShape(10.dp), border = BorderStroke(1.dp, Color(0xFF303644))) {
                    Row(
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(link.host, color = Color.White)
                            Text("${link.language} · ${link.quality}", color = Color(0xFFB9C0CE), fontSize = 12.sp)
                        }
                        TextButton(onClick = { onPlayLink(link) }) { Text("Odtwórz") }
                    }
                }
            }
        }
    }
}

@Composable
private fun NativeDetailPoster(url: String, title: String, modifier: Modifier = Modifier) {
    var loaded by remember(url) { mutableStateOf(false) }
    var bitmap by remember(url) { mutableStateOf<android.graphics.Bitmap?>(null) }
    LaunchedEffect(url) {
        if (url.isBlank()) return@LaunchedEffect
        bitmap = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            runCatching {
                val connection = java.net.URL(url).openConnection() as java.net.HttpURLConnection
                try {
                    connection.connectTimeout = 8_000
                    connection.readTimeout = 10_000
                    connection.setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36 Chrome/131.0 Safari/537.36")
                    connection.inputStream.use { input -> android.graphics.BitmapFactory.decodeStream(input) }
                } finally {
                    connection.disconnect()
                }
            }.getOrNull()
        }
        loaded = true
    }
    if (bitmap != null) {
        androidx.compose.foundation.Image(
            bitmap = bitmap!!.asImageBitmap(),
            contentDescription = title,
            modifier = modifier,
            contentScale = androidx.compose.ui.layout.ContentScale.Crop,
        )
    } else {
        Box(modifier = modifier.background(Color(0xFF252A35)), contentAlignment = Alignment.Center) {
            Text(if (loaded) "Brak plakatu" else "PV", color = detailsAccent)
        }
    }
}
