package io.github.majusss.purevideo.nativeclient.ui

import android.graphics.Color as AndroidColor
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.webkit.ConsoleMessage
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.SslErrorHandler
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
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
import io.github.majusss.purevideo.nativeclient.data.MediaUrlClassifier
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
    var directMediaUrl by remember(link.id) {
        mutableStateOf(link.url.takeIf { !link.webFallback && looksLikeDirectMedia(it) })
    }
    var forceWebFallback by remember(link.id) { mutableStateOf(false) }
    val activeMediaUrl = directMediaUrl.takeUnless { forceWebFallback }
    val useWebPlayer = activeMediaUrl == null
    var errorMessage by remember(link.id) { mutableStateOf<String?>(null) }
    var webError by remember(link.id) { mutableStateOf<String?>(null) }
    var webLoading by remember(link.id) { mutableStateOf(useWebPlayer) }
    var webProgress by remember(link.id) { mutableStateOf(0) }
    var webHintVisible by remember(link.id) { mutableStateOf(false) }
    var webRetryToken by remember(link.id) { mutableStateOf(0) }

    val userAgent = link.headers.entries.firstOrNull { it.key.equals("User-Agent", ignoreCase = true) }?.value
        ?: NativeHttp.USER_AGENT
    val requestHeaders = link.headers.filterKeys { !it.equals("User-Agent", ignoreCase = true) }
    val exoPlayer = remember(link.id, context) {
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
    }

    LaunchedEffect(exoPlayer, activeMediaUrl, profileId) {
        val mediaUrl = activeMediaUrl ?: return@LaunchedEffect
        errorMessage = null
        val previous = library.loadProgressFor(item, profileId, episode?.url)
        exoPlayer.setMediaItem(PlayerMediaItem.fromUri(mediaUrl))
        exoPlayer.prepare()
        if (previous != null && previous.positionMs > 3_000L) exoPlayer.seekTo(previous.positionMs)
        exoPlayer.playWhenReady = true
    }

    LaunchedEffect(exoPlayer, activeMediaUrl, episode?.url) {
        while (isActive) {
            delay(10_000L)
            if (activeMediaUrl != null && exoPlayer.currentPosition >= 0L && exoPlayer.playbackState != Player.STATE_IDLE) {
                saveProgress(exoPlayer.currentPosition, exoPlayer.duration.takeIf { it > 0L } ?: 0L)
            }
        }
    }

    LaunchedEffect(link.id, useWebPlayer, webLoading, webRetryToken, webError) {
        if (useWebPlayer && !webLoading) {
            delay(15_000L)
            if (useWebPlayer && !webLoading && webError == null) webHintVisible = true
        }
    }

    DisposableEffect(exoPlayer, activeMediaUrl) {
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
        if (activeMediaUrl != null) exoPlayer.addListener(listener)
        onDispose {
            if (activeMediaUrl != null) exoPlayer.removeListener(listener)
        }
    }

    DisposableEffect(exoPlayer) {
        onDispose {
            if (exoPlayer.currentPosition >= 0L && exoPlayer.playbackState != Player.STATE_IDLE) {
                saveProgress(exoPlayer.currentPosition, exoPlayer.duration.takeIf { it > 0L } ?: 0L)
            }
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
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(Color(0xFF121212))
                        .padding(horizontal = 18.dp, vertical = 10.dp),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(item.title, color = Color.White, fontSize = 16.sp, maxLines = 1)
                        Text(
                            buildString {
                                episode?.let { append("${it.title} · ") }
                                append(link.host).append(" · ").append(link.quality)
                                if (useWebPlayer) append(" · Odtwarzacz osadzony")
                            },
                            color = Color(0xFFB9B9BF),
                            fontSize = 12.sp,
                            maxLines = 1,
                        )
                    }
                    TextButton(onClick = onClose) { Text("Zamknij") }
                }
                if (errorMessage != null) {
                    Surface(color = Color(0xFF351A1D)) {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(errorMessage.orEmpty(), color = Color(0xFFFFB4AB), modifier = Modifier.weight(1f))
                            TextButton(onClick = { forceWebFallback = true; errorMessage = null; webLoading = true }) {
                                Text("Otwórz stronę źródła", color = Color.White)
                            }
                        }
                    }
                }
                if (webError != null && useWebPlayer) {
                    Surface(color = Color(0xFF351A1D)) {
                        Row(
                            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(webError.orEmpty(), color = Color(0xFFFFB4AB), modifier = Modifier.weight(1f))
                            TextButton(onClick = {
                                webError = null
                                webLoading = true
                                webProgress = 0
                                webRetryToken++
                            }) { Text("Ponów", color = Color.White) }
                        }
                    }
                }
                Box(
                    modifier = Modifier.fillMaxSize().weight(1f).background(Color.Black),
                    contentAlignment = Alignment.Center,
                ) {
                    if (useWebPlayer) {
                        WebEmbedPlayer(
                            link = link,
                            retryToken = webRetryToken,
                            ignoreInitialMediaUrl = forceWebFallback,
                            onPageState = { loading, progress, error ->
                                webLoading = loading
                                webProgress = progress
                                if (error != null) {
                                    webError = error
                                    webHintVisible = false
                                }
                            },
                            onDirectMediaFound = { url ->
                                if (url != link.url) {
                                    directMediaUrl = url
                                    forceWebFallback = false
                                    errorMessage = null
                                    webError = null
                                    webHintVisible = false
                                }
                            },
                        )
                        if (webLoading) {
                            Column(
                                modifier = Modifier
                                    .align(Alignment.Center)
                                    .background(Color.Black.copy(alpha = 0.72f), RoundedCornerShape(14.dp))
                                    .padding(horizontal = 22.dp, vertical = 16.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                CircularProgressIndicator(color = Color(0xFFE50914))
                                Text("Ładowanie odtwarzacza… $webProgress%", color = Color.White)
                            }
                        } else if (webHintVisible && webError == null) {
                            Surface(
                                modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(14.dp),
                                color = Color.Black.copy(alpha = 0.82f),
                                shape = RoundedCornerShape(12.dp),
                            ) {
                                Row(
                                    modifier = Modifier.padding(start = 14.dp, end = 4.dp, top = 6.dp, bottom = 6.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text(
                                        "Źródło nie zgłosiło strumienia. Uruchom odtwarzacz na stronie lub wybierz inny serwer.",
                                        color = Color.White,
                                        fontSize = 12.sp,
                                        modifier = Modifier.weight(1f),
                                    )
                                    TextButton(onClick = {
                                        webHintVisible = false
                                        webLoading = true
                                        webProgress = 0
                                        webRetryToken++
                                    }) { Text("Odśwież", color = Color.White) }
                                }
                            }
                        }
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
private fun WebEmbedPlayer(
    link: StreamLink,
    retryToken: Int,
    ignoreInitialMediaUrl: Boolean,
    onPageState: (Boolean, Int, String?) -> Unit,
    onDirectMediaFound: (String) -> Unit,
) {
    var webView by remember(link.url) { mutableStateOf<WebView?>(null) }
    var fullscreenView by remember(link.url) { mutableStateOf<View?>(null) }
    var fullscreenCallback by remember(link.url) { mutableStateOf<WebChromeClient.CustomViewCallback?>(null) }
    fun hideFullscreenView() {
        val callback = fullscreenCallback
        fullscreenCallback = null
        fullscreenView = null
        callback?.onCustomViewHidden()
    }
    BackHandler(enabled = fullscreenView != null) { hideFullscreenView() }
    val headers = remember(link.id) {
        link.headers.toMutableMap().apply { putIfAbsent("User-Agent", NativeHttp.USER_AGENT) }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        AndroidView(
            modifier = Modifier.fillMaxSize(),
            factory = { viewContext ->
            WebView(viewContext).apply {
                setBackgroundColor(AndroidColor.BLACK)
                setLayerType(View.LAYER_TYPE_HARDWARE, null)
                settings.javaScriptEnabled = true
                settings.domStorageEnabled = true
                settings.databaseEnabled = true
                settings.mediaPlaybackRequiresUserGesture = false
                settings.mixedContentMode = WebSettings.MIXED_CONTENT_ALWAYS_ALLOW
                settings.loadsImagesAutomatically = true
                settings.javaScriptCanOpenWindowsAutomatically = true
                settings.setSupportMultipleWindows(false)
                settings.useWideViewPort = true
                settings.loadWithOverviewMode = true
                settings.cacheMode = WebSettings.LOAD_DEFAULT
                CookieManager.getInstance().setAcceptCookie(true)
                CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
                webViewClient = object : WebViewClient() {
                    override fun onPageStarted(view: WebView, url: String?, favicon: android.graphics.Bitmap?) {
                        onPageState(true, 0, null)
                    }

                    override fun onPageFinished(view: WebView, url: String?) {
                        onPageState(false, 100, null)
                        view.evaluateJavascript(
                            """
                            (function() {
                              document.querySelectorAll('video').forEach(function(v) {
                                v.setAttribute('playsinline', '');
                                v.setAttribute('webkit-playsinline', '');
                                v.muted = false;
                                var p = v.play();
                                if (p && p.catch) p.catch(function() {});
                              });
                              document.querySelectorAll('a[target="_blank"]').forEach(function(a) {
                                a.removeAttribute('target');
                              });
                            })();
                            """.trimIndent(),
                            null,
                        )
                    }

                    override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                        val url = request.url.toString()
                        if (looksLikeDirectMedia(url) && !isAdvertisementUrl(url) && !(ignoreInitialMediaUrl && url == link.url)) {
                            onDirectMediaFound(url)
                            return true
                        }
                        return !url.startsWith("https://") && !url.startsWith("http://")
                    }

                    override fun onLoadResource(view: WebView, url: String) {
                        if (looksLikeDirectMedia(url) && !isAdvertisementUrl(url) && !(ignoreInitialMediaUrl && url == link.url)) {
                            onDirectMediaFound(url)
                        }
                    }

                    override fun onReceivedError(
                        view: WebView,
                        request: WebResourceRequest,
                        error: android.webkit.WebResourceError,
                    ) {
                        if (request.isForMainFrame) {
                            onPageState(false, 0, "Nie udało się otworzyć strony odtwarzacza: ${error.description}")
                        }
                    }

                    override fun onReceivedHttpError(
                        view: WebView,
                        request: WebResourceRequest,
                        errorResponse: android.webkit.WebResourceResponse,
                    ) {
                        if (request.isForMainFrame && errorResponse.statusCode >= 400) {
                            onPageState(
                                false,
                                0,
                                "Serwis odtwarzacza zwrócił błąd HTTP ${errorResponse.statusCode}.",
                            )
                        }
                    }

                    override fun onReceivedSslError(
                        view: WebView,
                        handler: SslErrorHandler,
                        error: android.net.http.SslError,
                    ) {
                        handler.cancel()
                        onPageState(false, 0, "Nie można zweryfikować certyfikatu strony odtwarzacza.")
                    }
                }
                webChromeClient = object : WebChromeClient() {
                    override fun onProgressChanged(view: WebView, newProgress: Int) {
                        onPageState(newProgress < 100, newProgress, null)
                    }

                    override fun onShowCustomView(view: View, callback: WebChromeClient.CustomViewCallback) {
                        if (fullscreenView != null) {
                            callback.onCustomViewHidden()
                        } else {
                            fullscreenView = view
                            fullscreenCallback = callback
                        }
                    }

                    override fun onHideCustomView() {
                        hideFullscreenView()
                    }

                    override fun onConsoleMessage(consoleMessage: ConsoleMessage): Boolean {
                        Log.d("PureVideoWebPlayer", "${consoleMessage.message()} (${consoleMessage.sourceId()}:${consoleMessage.lineNumber()})")
                        return true
                    }
                }
                loadUrl(link.url, headers)
                webView = this
            }
        },
        update = { view ->
            if (view.url != link.url) view.loadUrl(link.url, headers)
        },
    )
        fullscreenView?.let { customView ->
            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { _ ->
                    (customView.parent as? ViewGroup)?.removeView(customView)
                    customView
                },
            )
        }
    }

    LaunchedEffect(retryToken, webView) {
        if (retryToken > 0) {
            webView?.stopLoading()
            webView?.loadUrl(link.url, headers)
        }
    }

    DisposableEffect(webView, link.url) {
        onDispose {
            hideFullscreenView()
            webView?.stopLoading()
            webView?.loadUrl("about:blank")
            webView?.destroy()
        }
    }
}

private fun isAdvertisementUrl(url: String): Boolean {
    val lower = url.lowercase()
    return listOf("vast", "preroll", "doubleclick", "adserver", "advertisement", "/ads/").any { it in lower }
}

private fun looksLikeDirectMedia(raw: String): Boolean = MediaUrlClassifier.isDirectMediaUrl(raw)
