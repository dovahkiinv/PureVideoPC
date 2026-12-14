package io.github.majusss.purevideo.nativeclient.ui

import android.graphics.BitmapFactory
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.weight
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.majusss.purevideo.nativeclient.data.AccountStore
import io.github.majusss.purevideo.nativeclient.data.CustomSourceStore
import io.github.majusss.purevideo.nativeclient.data.LocalLibraryStore
import io.github.majusss.purevideo.nativeclient.data.MediaEpisode
import io.github.majusss.purevideo.nativeclient.data.MediaItem
import io.github.majusss.purevideo.nativeclient.data.NativeCatalogRepository
import io.github.majusss.purevideo.nativeclient.data.NativeSyncService
import io.github.majusss.purevideo.nativeclient.data.SecureValueStore
import io.github.majusss.purevideo.nativeclient.data.StreamLink
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.net.HttpURLConnection
import java.net.URL

private val pageBackground = Color(0xFF090B10)
private val panelBackground = Color(0xFF151923)
private val accentColor = Color(0xFFB79CFF)

private data class NavigationDestination(
    val id: String,
    val title: String,
    val phoneLabel: String,
    val symbol: String,
)

private val destinations = listOf(
    NavigationDestination("home", "Główna", "Start", "⌂"),
    NavigationDestination("search", "Szukaj", "Szukaj", "⌕"),
    NavigationDestination("list", "Moja lista", "Lista", "▣"),
    NavigationDestination("watched", "Obejrzane", "Historia", "✓"),
    NavigationDestination("settings", "Ustawienia", "Ustaw.", "⚙"),
)

@Composable
fun PureVideoNativeApp(isTelevision: Boolean) {
    val context = LocalContext.current.applicationContext
    val library = remember { LocalLibraryStore(context) }
    val accountStore = remember { AccountStore(context) }
    val customSourceStore = remember { CustomSourceStore(context) }
    val secureStore = remember { SecureValueStore(context) }
    val repository = remember(accountStore, customSourceStore) {
        NativeCatalogRepository(accountStore, customSourceStore)
    }
    val syncService = remember(secureStore, library) { NativeSyncService(secureStore, library) }
    val scope = rememberCoroutineScope()

    var selectedId by rememberSaveable { mutableStateOf("home") }
    var activeProfileId by rememberSaveable { mutableStateOf(library.activeProfileId()) }
    var profiles by remember { mutableStateOf(library.profiles()) }
    var homeItems by remember { mutableStateOf<List<MediaItem>>(emptyList()) }
    var searchItems by remember { mutableStateOf<List<MediaItem>>(emptyList()) }
    var watchlist by remember { mutableStateOf(library.loadWatchlist(activeProfileId)) }
    var history by remember { mutableStateOf(library.loadHistory(activeProfileId)) }
    var searchQuery by rememberSaveable { mutableStateOf("") }
    var selectedItem by remember { mutableStateOf<MediaItem?>(null) }
    var playback by remember { mutableStateOf<PlaybackSelection?>(null) }
    var syncState by remember { mutableStateOf(syncService.state()) }
    var isLoadingHome by remember { mutableStateOf(false) }
    var isSearching by remember { mutableStateOf(false) }
    var homeError by remember { mutableStateOf<String?>(null) }
    var searchError by remember { mutableStateOf<String?>(null) }
    var refreshToken by remember { mutableStateOf(0) }

    fun refreshLibraryState() {
        profiles = library.profiles()
        activeProfileId = library.activeProfileId()
        watchlist = library.loadWatchlist(activeProfileId)
        history = library.loadHistory(activeProfileId)
    }

    fun syncLibrary() {
        if (!syncService.state().isSignedIn) return
        scope.launch {
            syncService.syncNow()
            syncState = syncService.state()
            refreshLibraryState()
        }
    }

    LaunchedEffect(syncService) {
        syncService.restoreAndSync()
        syncState = syncService.state()
        refreshLibraryState()
    }

    LaunchedEffect(syncService, syncState.isSignedIn) {
        if (!syncState.isSignedIn) return@LaunchedEffect
        while (true) {
            kotlinx.coroutines.delay(120_000L)
            syncService.syncNow()
            syncState = syncService.state()
            refreshLibraryState()
        }
    }

    LaunchedEffect(refreshToken) {
        isLoadingHome = true
        homeError = null
        try {
            homeItems = repository.loadHome()
        } catch (error: Exception) {
            homeError = error.message ?: "Nie udało się pobrać katalogu."
        } finally {
            isLoadingHome = false
        }
    }

    val selectedDestination = destinations.firstOrNull { it.id == selectedId } ?: destinations.first()
    val onSearch = {
        val query = searchQuery.trim()
        if (query.isNotEmpty()) {
            scope.launch {
                isSearching = true
                searchError = null
                try {
                    searchItems = repository.search(query)
                } catch (error: Exception) {
                    searchError = error.message ?: "Nie udało się wyszukać tytułów."
                } finally {
                    isSearching = false
                }
            }
        }
    }

    val onToggleWatchlist: (MediaItem) -> Unit = { item ->
        watchlist = library.toggleWatchlist(item, activeProfileId)
        syncLibrary()
    }
    val onMarkWatched: (MediaItem) -> Unit = { item ->
        history = library.markWatched(item, activeProfileId)
        syncLibrary()
    }
    val onToggleFollow: (MediaItem) -> Unit = { item ->
        library.toggleFollowedSeries(item, activeProfileId)
        syncLibrary()
    }
    val settingsContent: @Composable () -> Unit = {
        NativeSettingsPage(
            profiles = profiles,
            activeProfileId = activeProfileId,
            syncService = syncService,
            syncState = syncState,
            accountStore = accountStore,
            customSourceStore = customSourceStore,
            onSelectProfile = { profileId ->
                library.setActiveProfile(profileId)
                refreshLibraryState()
            },
            onRenameProfile = { profileId, name ->
                library.setProfileName(profileId, name)
                refreshLibraryState()
                syncLibrary()
            },
            onSyncStateChanged = { syncState = it },
            onLibraryChanged = {
                refreshLibraryState()
                refreshToken++
            },
        )
    }

    Surface(modifier = Modifier.fillMaxSize(), color = pageBackground) {
        if (isTelevision) {
            TelevisionLayout(
                selectedDestination = selectedDestination,
                onDestinationSelected = { selectedId = it },
            ) {
                AppPage(
                    destinationId = selectedId,
                    homeItems = homeItems,
                    searchItems = searchItems,
                    watchlist = watchlist,
                    history = history,
                    searchQuery = searchQuery,
                    onSearchQueryChanged = { searchQuery = it },
                    onSearch = onSearch,
                    isLoadingHome = isLoadingHome,
                    isSearching = isSearching,
                    homeError = homeError,
                    searchError = searchError,
                    onRefresh = { refreshToken++ },
                    onMovieSelected = { selectedItem = it },
                    settingsContent = settingsContent,
                )
            }
        } else {
            PhoneLayout(
                selectedDestination = selectedDestination,
                onDestinationSelected = { selectedId = it },
            ) {
                AppPage(
                    destinationId = selectedId,
                    homeItems = homeItems,
                    searchItems = searchItems,
                    watchlist = watchlist,
                    history = history,
                    searchQuery = searchQuery,
                    onSearchQueryChanged = { searchQuery = it },
                    onSearch = onSearch,
                    isLoadingHome = isLoadingHome,
                    isSearching = isSearching,
                    homeError = homeError,
                    searchError = searchError,
                    onRefresh = { refreshToken++ },
                    onMovieSelected = { selectedItem = it },
                    settingsContent = settingsContent,
                )
            }
        }

        selectedItem?.let { item ->
            NativeMediaDetailsDialog(
                item = item,
                repository = repository,
                isInWatchlist = library.isInWatchlist(item, activeProfileId),
                isFollowingSeries = library.isFollowingSeries(item, activeProfileId),
                onToggleWatchlist = { onToggleWatchlist(item); refreshLibraryState() },
                onToggleFollow = { onToggleFollow(item); refreshLibraryState() },
                onMarkWatched = { onMarkWatched(item); refreshLibraryState() },
                onPlay = { media, sourceId, episode, seasonNumber, link ->
                    playback = PlaybackSelection(media, sourceId, episode, seasonNumber, link)
                    selectedItem = null
                },
                onDismiss = { selectedItem = null },
            )
        }

        playback?.let { selection ->
            NativePlaybackDialog(
                item = selection.item,
                link = selection.link,
                episode = selection.episode,
                seasonNumber = selection.seasonNumber,
                sourceId = selection.sourceId,
                profileId = activeProfileId,
                library = library,
                onClose = {
                    playback = null
                    refreshLibraryState()
                    syncLibrary()
                },
            )
        }
    }
}

private data class PlaybackSelection(
    val item: MediaItem,
    val sourceId: String,
    val episode: MediaEpisode?,
    val seasonNumber: Int?,
    val link: StreamLink,
)

@Composable
private fun TelevisionLayout(
    selectedDestination: NavigationDestination,
    onDestinationSelected: (String) -> Unit,
    content: @Composable () -> Unit,
) {
    Row(
        modifier = Modifier.fillMaxSize().padding(28.dp),
        horizontalArrangement = Arrangement.spacedBy(26.dp),
    ) {
        Column(
            modifier = Modifier.width(230.dp).fillMaxHeight(),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = "PUREVIDEO",
                color = Color.White,
                fontSize = 24.sp,
                modifier = Modifier.padding(start = 12.dp, top = 8.dp, bottom = 16.dp),
            )
            destinations.forEach { destination ->
                var isFocused by remember(destination.id) { mutableStateOf(false) }
                val isSelected = destination.id == selectedDestination.id
                Button(
                    onClick = { onDestinationSelected(destination.id) },
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(56.dp)
                        .onFocusChanged { isFocused = it.isFocused },
                    contentPadding = PaddingValues(horizontal = 18.dp),
                    border = if (isFocused) BorderStroke(2.dp, Color.White) else null,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (isSelected) Color(0xFF3D315A) else panelBackground,
                        contentColor = Color.White,
                    ),
                ) {
                    Text(destination.title, modifier = Modifier.fillMaxWidth())
                }
            }
        }

        Spacer(
            modifier = Modifier
                .width(1.dp)
                .fillMaxHeight()
                .background(Color(0xFF262B36)),
        )
        Box(modifier = Modifier.weight(1f).fillMaxHeight()) { content() }
    }
}

@Composable
private fun PhoneLayout(
    selectedDestination: NavigationDestination,
    onDestinationSelected: (String) -> Unit,
    content: @Composable () -> Unit,
) {
    Scaffold(
        containerColor = pageBackground,
        bottomBar = {
            NavigationBar(containerColor = Color(0xFF11141B)) {
                destinations.forEach { destination ->
                    NavigationBarItem(
                        selected = destination.id == selectedDestination.id,
                        onClick = { onDestinationSelected(destination.id) },
                        icon = { Text(destination.symbol) },
                        label = { Text(destination.phoneLabel, maxLines = 1) },
                    )
                }
            }
        },
    ) { contentPadding ->
        Box(modifier = Modifier.fillMaxSize().padding(contentPadding)) { content() }
    }
}

@Composable
private fun AppPage(
    destinationId: String,
    homeItems: List<MediaItem>,
    searchItems: List<MediaItem>,
    watchlist: List<MediaItem>,
    history: List<MediaItem>,
    searchQuery: String,
    onSearchQueryChanged: (String) -> Unit,
    onSearch: () -> Unit,
    isLoadingHome: Boolean,
    isSearching: Boolean,
    homeError: String?,
    searchError: String?,
    onRefresh: () -> Unit,
    onMovieSelected: (MediaItem) -> Unit,
    settingsContent: @Composable () -> Unit,
) {
    Column(modifier = Modifier.fillMaxSize().padding(horizontal = 18.dp)) {
        when (destinationId) {
            "home" -> {
                PageHeading("Główna", "Nowości z dostępnych źródeł", onRefresh)
                when {
                    isLoadingHome && homeItems.isEmpty() -> LoadingState()
                    homeError != null && homeItems.isEmpty() -> ErrorState(homeError, onRefresh)
                    homeItems.isEmpty() -> EmptyState("Katalog jest pusty.")
                    else -> MediaGrid(homeItems, onMovieSelected)
                }
            }
            "search" -> {
                PageHeading("Szukaj", "Wyszukiwanie w dostępnych źródłach")
                Row(
                    modifier = Modifier.fillMaxWidth().padding(bottom = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    OutlinedTextField(
                        value = searchQuery,
                        onValueChange = onSearchQueryChanged,
                        modifier = Modifier.weight(1f),
                        singleLine = true,
                        label = { Text("Tytuł") },
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                        keyboardActions = KeyboardActions(onSearch = { onSearch() }),
                    )
                    Button(onClick = onSearch, enabled = !isSearching) {
                        Text(if (isSearching) "Szukam…" else "Szukaj")
                    }
                }
                when {
                    isSearching -> LoadingState()
                    searchError != null -> ErrorState(searchError, onSearch)
                    searchQuery.isBlank() -> EmptyState("Wpisz tytuł, aby rozpocząć wyszukiwanie.")
                    searchItems.isEmpty() -> EmptyState("Nie znaleziono tytułów.")
                    else -> MediaGrid(searchItems, onMovieSelected)
                }
            }
            "list" -> {
                PageHeading("Moja lista", "Zapisane lokalnie na tym urządzeniu")
                if (watchlist.isEmpty()) EmptyState("Nie dodano jeszcze żadnego tytułu.")
                else MediaGrid(watchlist, onMovieSelected)
            }
            "watched" -> {
                PageHeading("Obejrzane", "Lokalna historia oglądania")
                if (history.isEmpty()) EmptyState("Historia jest pusta.")
                else MediaGrid(history, onMovieSelected)
            }
            else -> {
                PageHeading("Ustawienia", "Profile, synchronizacja, konta i źródła")
                Box(modifier = Modifier.weight(1f)) { settingsContent() }
            }
        }
    }
}

@Composable
private fun PageHeading(title: String, subtitle: String, onRefresh: (() -> Unit)? = null) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(top = 18.dp, bottom = 10.dp),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(title, color = Color.White, fontSize = 27.sp)
            Text(subtitle, color = Color(0xFFABB2C0), fontSize = 14.sp)
        }
        if (onRefresh != null) {
            TextButton(onClick = onRefresh) { Text("Odśwież") }
        }
    }
}

@Composable
private fun MediaGrid(items: List<MediaItem>, onMovieSelected: (MediaItem) -> Unit) {
    LazyVerticalGrid(
        columns = GridCells.Adaptive(minSize = 145.dp),
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(top = 8.dp, bottom = 20.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        items(items, key = { it.id }) { item ->
            MovieCard(item = item, onClick = { onMovieSelected(item) })
        }
    }
}

@Composable
private fun MovieCard(item: MediaItem, onClick: () -> Unit) {
    var isFocused by remember(item.id) { mutableStateOf(false) }
    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .height(250.dp)
            .onFocusChanged { isFocused = it.isFocused }
            .clickable(onClick = onClick)
            .focusable(),
        color = panelBackground,
        shape = RoundedCornerShape(14.dp),
        border = if (isFocused) BorderStroke(3.dp, accentColor) else null,
        tonalElevation = if (isFocused) 5.dp else 0.dp,
    ) {
        Box(modifier = Modifier.fillMaxSize()) {
            NetworkPoster(
                url = item.posterUrl,
                title = item.title,
                modifier = Modifier.fillMaxSize(),
            )
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(112.dp)
                    .align(Alignment.BottomCenter)
                    .background(
                        Brush.verticalGradient(
                            colors = listOf(Color.Transparent, Color(0xF5000000)),
                        ),
                    ),
            )
            Column(
                modifier = Modifier.align(Alignment.BottomStart).padding(12.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    item.title,
                    color = Color.White,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    fontSize = 14.sp,
                )
                Text(
                    buildString {
                        append(item.provider)
                        item.year?.let { append(" · ").append(it) }
                        append(if (item.isSeries) " · Serial" else " · Film")
                    },
                    color = Color(0xFFD0D3DC),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    fontSize = 11.sp,
                )
            }
        }
    }
}

@Composable
private fun NetworkPoster(url: String, title: String, modifier: Modifier = Modifier) {
    var image by remember(url) { mutableStateOf<ImageBitmap?>(null) }
    LaunchedEffect(url) {
        if (url.isBlank()) return@LaunchedEffect
        image = withContext(Dispatchers.IO) {
            runCatching {
                val connection = URL(url).openConnection() as HttpURLConnection
                try {
                    connection.connectTimeout = 10_000
                    connection.readTimeout = 12_000
                    connection.setRequestProperty(
                        "User-Agent",
                        "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 Chrome/131.0.0.0 Mobile Safari/537.36",
                    )
                    connection.setRequestProperty("Referer", "https://docchi.pl/")
                    connection.inputStream.use { BitmapFactory.decodeStream(it)?.asImageBitmap() }
                } finally {
                    connection.disconnect()
                }
            }.getOrNull()
        }
    }

    if (image != null) {
        Image(
            bitmap = image!!,
            contentDescription = title,
            modifier = modifier,
            contentScale = ContentScale.Crop,
        )
    } else {
        Box(
            modifier = modifier.background(Color(0xFF252A35)),
            contentAlignment = Alignment.Center,
        ) {
            Text("PV", color = accentColor, fontSize = 24.sp)
        }
    }
}

@Composable
private fun LoadingState() {
    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        CircularProgressIndicator(color = accentColor)
    }
}

@Composable
private fun EmptyState(message: String) {
    Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
        Text(message, color = Color(0xFFB9C0CE))
    }
}

@Composable
private fun ErrorState(message: String, onRetry: () -> Unit) {
    Column(
        modifier = Modifier.fillMaxSize().padding(24.dp),
        verticalArrangement = Arrangement.Center,
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(message, color = Color(0xFFFFB4AB))
        Spacer(Modifier.height(12.dp))
        Button(onClick = onRetry) { Text("Spróbuj ponownie") }
    }
}
