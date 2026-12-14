package io.github.majusss.purevideo.nativeclient.ui

import android.graphics.Color as AndroidColor
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.weight
import androidx.compose.material3.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.MediaItem as PlayerMediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.ui.PlayerView
import io.github.majusss.purevideo.nativeclient.data.LocalLibraryStore
import io.github.majusss.purevideo.nativeclient.data.MediaEpisode
import io.github.majusss.purevideo.nativeclient.data.MediaItem
import io.github.majusss.purevideo.nativeclient.data.NativeHttp
import io.github.majusss.purevideo.nativeclient.data.PlaybackProgress
import io.github.majusss.purevideo.nativeclient.data.StreamLink
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive

@Composable
fun NativePlaybackDialog(
    item: MediaItem,
    link: StreamLink,
    episode: MediaEpisode?,
    seasonNumber: Int?,
    sourceId: String,
    profileId: String,
    library: LocalLibraryStore,
    onClose: () -> Unit,
) {
    val context = LocalContext.current
    val useWebPlayer = link.webFallback || !looksLikeDirectMedia(link.url)
    var errorMessage by remember(link.id) { mutableStateOf<String?>(null) }

    val exoPlayer = remember(link.id, context) {
        val userAgent = link.headers.entries.firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }?.value
            ?: NativeHttp.USER_AGENT
        val requestHeaders = link.headers.filterKeys { !it.equals("User-Agent", ignoreCase = true) }
        val httpFactory = DefaultHttpDataSource.Factory()
            .setUserAgent(userAgent)
            .setDefaultRequestProperties(requestHeaders)
        ExoPlayer.Builder(context)
            .setMediaSourceFactory(DefaultMediaSourceFactory(context).setDataSourceFactory(httpFactory))
            .build()
    }

    fun saveProgress(positionMs: Long, durationMs: Long) {
        val now = System.currentTimeMillis()
        library.markWatched(item, profileId, now)
        if (episode != null && library.isFollowingSeries(item, profileId)) {
            library.markFollowedEpisode(item, seasonNumber ?: 1, episode.number, profileId)
        }
        library.saveProgress(
            PlaybackProgress(
                itemId = item.id,
                sourceId = sourceId,
                episodeUrl = episode?.url.orEmpty(),
                seasonNumber = seasonNumber,
                episodeNumber = episode?.number,
                positionMs = positionMs.coerceAtLeast(0L),
                durationMs = durationMs.coerceAtLeast(0L),
                updatedAtMs = now,
            ),
            profileId,
        )
    }

    LaunchedEffect(item.id, link.id, profileId) {
        library.markWatched(item, profileId)
        if (useWebPlayer) return@LaunchedEffect
        val previous = library.loadProgressFor(item, profileId, episode?.url)
        exoPlayer.setMediaItem(PlayerMediaItem.fromUri(link.url))
        exoPlayer.prepare()
        if (previous != null && previous.positionMs > 3_000L) exoPlayer.seekTo(previous.positionMs)
        exoPlayer.playWhenReady = true
    }

    LaunchedEffect(exoPlayer, link.id, episode?.url) {
        while (isActive) {
            delay(10_000L)
            if (!useWebPlayer && exoPlayer.currentPosition >= 0L && exoPlayer.playbackState != Player.STATE_IDLE) {
                saveProgress(exoPlayer.currentPosition, exoPlayer.duration.takeIf { it > 0L } ?: 0L)
            }
        }
    }

    DisposableEffect(exoPlayer, link.id) {
        val listener = object : Player.Listener {
            override fun onPlayerError(error: PlaybackException) {
                errorMessage = error.message ?: "Nie udało się odtworzyć tego źródła."
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_ENDED) {
                    saveProgress(exoPlayer.currentPosition, exoPlayer.duration.takeIf { it > 0L } ?: 0L)
                }
            }
        }
        if (!useWebPlayer) exoPlayer.addListener(listener)
        onDispose {
            if (!useWebPlayer && exoPlayer.currentPosition >= 0L) {
                saveProgress(exoPlayer.currentPosition, exoPlayer.duration.takeIf { it > 0L } ?: 0L)
            }
            exoPlayer.removeListener(listener)
            exoPlayer.release()
        }
    }

    Dialog(
        onDismissRequest = onClose,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Surface(modifier = Modifier.fillMaxSize(), color = Color.Black) {
            Column(modifier = Modifier.fillMaxSize()) {
                Row(
                    modifier = Modifier.fillMaxWidth().background(Color(0xFF11141B)).padding(horizontal = 18.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(item.title, color = Color.White, fontSize = 16.sp, maxLines = 1)
                        Text(
                            buildString {
                                episode?.let { append("${it.title} · ") }
                                append(link.host).append(" · ").append(link.quality)
                            },
                            color = Color(0xFFB9C0CE),
                            fontSize = 12.sp,
                            maxLines = 1,
                        )
                    }
                    TextButton(onClick = onClose) { Text("Zamknij") }
                }
                if (errorMessage != null) {
                    Text(
                        text = errorMessage.orEmpty(),
                        color = Color(0xFFFFB4AB),
                        modifier = Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 8.dp),
                    )
                }
                Box(modifier = Modifier.fillMaxSize().weight(1f), contentAlignment = Alignment.Center) {
                    if (useWebPlayer) {
                        WebEmbedPlayer(link = link)
                    } else {
                        AndroidView(
                            modifier = Modifier.fillMaxSize(),
                            factory = { viewContext ->
                                PlayerView(viewContext).apply {
                                    player = exoPlayer
                                    useController = true
                                    keepScreenOn = true
                                    layoutParams = ViewGroup.LayoutParams(
                                        ViewGroup.LayoutParams.MATCH_PARENT,
                                        ViewGroup.LayoutParams.MATCH_PARENT,
                                    )
                                }
                            },
                            update = { it.player = exoPlayer },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun WebEmbedPlayer(link: StreamLink) {
    var webView by remember(link.url) { mutableStateOf<WebView?>(null) }

    AndroidView(
        modifier = Modifier.fillMaxSize(),
        factory = { viewContext ->
            WebView(viewContext).apply {
                setBackgroundColor(AndroidColor.BLACK)
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                settings.mediaPlaybackRequiresUserGesture = false
                settings.mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
                settings.loadsImagesAutomatically = true
                settings.javaScriptCanOpenWindowsAutomatically = false
                CookieManager.getInstance().setAcceptCookie(true)
                CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
                webViewClient = WebViewClient()
                webChromeClient = WebChromeClient()
                val headers = link.headers.toMutableMap().apply {
                    putIfAbsent("User-Agent", NativeHttp.USER_AGENT)
                }
                loadUrl(link.url, headers)
                webView = this
            }
        },
        update = { view ->
            if (view.url != link.url) {
                val headers = link.headers.toMutableMap().apply { putIfAbsent("User-Agent", NativeHttp.USER_AGENT) }
                view.loadUrl(link.url, headers)
            }
        },
    )

    DisposableEffect(webView, link.url) {
        onDispose {
            webView?.stopLoading()
            webView?.loadUrl("about:blank")
            webView?.destroy()
        }
    }
}

private fun looksLikeDirectMedia(raw: String): Boolean {
    val path = runCatching { java.net.URI(raw).path.orEmpty().lowercase() }.getOrDefault("")
    return listOf(".m3u8", ".mp4", ".mpd", ".webm", ".m4v", ".mov").any(path::endsWith)
}
