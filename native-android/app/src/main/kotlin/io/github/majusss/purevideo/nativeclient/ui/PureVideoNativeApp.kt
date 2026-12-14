package io.github.majusss.purevideo.nativeclient.ui

import android.graphics.BitmapFactory
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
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
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items as gridItems
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.majusss.purevideo.nativeclient.data.AccountStore
import io.github.majusss.purevideo.nativeclient.data.CustomSourceStore
import io.github.majusss.purevideo.nativeclient.data.LocalLibraryStore
import io.github.majusss.purevideo.nativeclient.data.LocalWatchProfile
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

private val pageBackground = Color(0xFF121212)
private val panelBackground = Color(0xFF1A1A20)
private val accentColor = Color(0xFFE50914)
private val deepAccentColor = Color(0xFFB1060F)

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
    var homeFilter by rememberSaveable { mutableStateOf("all") }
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
        val page: @Composable () -> Unit = {
            AppPage(
                destinationId = selectedId,
                homeFilter = homeFilter,
                isTelevision = isTelevision,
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
                onToggleWatchlist = onToggleWatchlist,
                settingsContent = settingsContent,
            )
        }
        val onDestinationSelected: (String, String?) -> Unit = { id, filter ->
            selectedId = id
            if (id == "home") homeFilter = filter ?: "all"
        }
        val onProfileSelected: (String) -> Unit = { profileId ->
            library.setActiveProfile(profileId)
            refreshLibraryState()
        }

        if (isTelevision) {
            TelevisionLayout(
                selectedDestination = selectedDestination,
                homeFilter = homeFilter,
                profiles = profiles,
                activeProfileId = activeProfileId,
                onDestinationSelected = onDestinationSelected,
                onProfileSelected = onProfileSelected,
                content = page,
            )
        } else {
            PhoneLayout(
                selectedDestination = selectedDestination,
                profiles = profiles,
                activeProfileId = activeProfileId,
                onDestinationSelected = { id -> onDestinationSelected(id, null) },
                onProfileSelected = onProfileSelected,
                content = page,
            )
        }

        selectedItem?.let { item ->
            NativeMediaDetailsDialog(
                item = item,
                isTelevision = isTelevision,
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
    homeFilter: String,
    profiles: List<LocalWatchProfile>,
    activeProfileId: String,
    onDestinationSelected: (String, String?) -> Unit,
    onProfileSelected: (String) -> Unit,
    content: @Composable () -> Unit,
) {
    Column(modifier = Modifier.fillMaxSize().background(pageBackground)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(72.dp)
                .background(
                    Brush.verticalGradient(
                        listOf(pageBackground, pageBackground.copy(alpha = 0.96f), Color(0xDD121212)),
                    ),
                )
                .padding(horizontal = 28.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.CenterStart) {
                NativeWordmark(height = 27.dp)
            }
            Row(
                modifier = Modifier
                    .background(Color.Black.copy(alpha = 0.72f), RoundedCornerShape(999.dp))
                    .padding(4.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                WideNavPill("Szukaj", selectedDestination.id == "search") {
                    onDestinationSelected("search", null)
                }
                WideNavPill("Główna", selectedDestination.id == "home" && homeFilter == "all") {
                    onDestinationSelected("home", "all")
                }
                WideNavPill("Seriale", selectedDestination.id == "home" && homeFilter == "series") {
                    onDestinationSelected("home", "series")
                }
                WideNavPill("Filmy", selectedDestination.id == "home" && homeFilter == "movies") {
                    onDestinationSelected("home", "movies")
                }
                WideNavPill("Moja lista", selectedDestination.id == "list") {
                    onDestinationSelected("list", null)
                }
                WideNavPill("Obejrzane", selectedDestination.id == "watched") {
                    onDestinationSelected("watched", null)
                }
                WideNavPill("Ustawienia", selectedDestination.id == "settings") {
                    onDestinationSelected("settings", null)
                }
            }
            Box(modifier = Modifier.weight(1f), contentAlignment = Alignment.CenterEnd) {
                ProfileSwitcher(
                    profiles = profiles,
                    activeProfileId = activeProfileId,
                    onProfileSelected = onProfileSelected,
                )
            }
        }
        Box(modifier = Modifier.weight(1f).fillMaxWidth()) { content() }
    }
}

@Composable
private fun PhoneLayout(
    selectedDestination: NavigationDestination,
    profiles: List<LocalWatchProfile>,
    activeProfileId: String,
    onDestinationSelected: (String) -> Unit,
    onProfileSelected: (String) -> Unit,
    content: @Composable () -> Unit,
) {
    Scaffold(
        containerColor = pageBackground,
        topBar = {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(58.dp)
                    .background(pageBackground)
                    .padding(horizontal = 16.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                NativeWordmark(height = 24.dp)
                Spacer(modifier = Modifier.weight(1f))
                ProfileSwitcher(
                    profiles = profiles,
                    activeProfileId = activeProfileId,
                    onProfileSelected = onProfileSelected,
                    compact = true,
                )
            }
        },
        bottomBar = {
            NavigationBar(containerColor = pageBackground) {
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
private fun WideNavPill(label: String, selected: Boolean, onClick: () -> Unit) {
    var focused by remember(label) { mutableStateOf(false) }
    Surface(
        onClick = onClick,
        modifier = Modifier.onFocusChanged { focused = it.isFocused },
        shape = RoundedCornerShape(999.dp),
        color = when {
            focused -> Color.White.copy(alpha = 0.22f)
            selected -> Color.White.copy(alpha = 0.16f)
            else -> Color.Transparent
        },
        border = if (focused) BorderStroke(2.dp, Color.White) else null,
        tonalElevation = 0.dp,
    ) {
        Text(
            label,
            color = Color.White,
            modifier = Modifier.padding(horizontal = 15.dp, vertical = 8.dp),
            fontSize = 13.sp,
            fontWeight = if (selected || focused) FontWeight.Bold else FontWeight.Medium,
            maxLines = 1,
        )
    }
}

@Composable
private fun ProfileSwitcher(
    profiles: List<LocalWatchProfile>,
    activeProfileId: String,
    onProfileSelected: (String) -> Unit,
    compact: Boolean = false,
) {
    var expanded by remember { mutableStateOf(false) }
    val active = profiles.firstOrNull { it.id == activeProfileId }
    Box {
        Surface(
            onClick = { expanded = true },
            shape = RoundedCornerShape(999.dp),
            color = if (compact) Color.Transparent else Color.Black.copy(alpha = 0.62f),
            border = if (compact) null else BorderStroke(1.dp, Color.White.copy(alpha = 0.12f)),
        ) {
            Row(
                modifier = Modifier.padding(horizontal = if (compact) 5.dp else 9.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(30.dp)
                        .background(
                            Brush.linearGradient(listOf(accentColor, deepAccentColor)),
                            RoundedCornerShape(50),
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(activeProfileId, color = Color.White, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                }
                if (!compact) {
                    Text(active?.name.orEmpty(), color = Color.White, fontSize = 12.sp, maxLines = 1)
                    Text("⌄", color = Color.White.copy(alpha = 0.75f), fontSize = 17.sp)
                }
            }
        }
        DropdownMenu(expanded = expanded, onDismissRequest = { expanded = false }) {
            profiles.forEach { profile ->
                DropdownMenuItem(
                    text = {
                        Text(
                            text = if (profile.id == activeProfileId) "✓  ${profile.name}" else profile.name,
                            color = Color.White,
                        )
                    },
                    onClick = {
                        expanded = false
                        onProfileSelected(profile.id)
                    },
                )
            }
        }
    }
}

@Composable
private fun NativeWordmark(height: Dp) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        PureVideoMark(Modifier.size(height))
        Spacer(modifier = Modifier.width(7.dp))
        Row {
            Text("Pure", color = Color.White, fontSize = (height.value * 0.72f).sp, fontWeight = FontWeight.Black)
            Text("Video", color = accentColor, fontSize = (height.value * 0.72f).sp, fontWeight = FontWeight.Black)
        }
    }
}

@Composable
private fun PureVideoMark(modifier: Modifier = Modifier) {
    Canvas(modifier = modifier) {
        val scaleFactor = minOf(size.width / 62f, size.height / 72f)
        val left = (size.width - 62f * scaleFactor) / 2f - 27f * scaleFactor
        val top = (size.height - 72f * scaleFactor) / 2f - 18f * scaleFactor
        val stem = Path().apply {
            moveTo(31f, 21f); lineTo(46f, 21f); lineTo(46f, 87f); lineTo(31f, 87f); close()
        }
        val loop = Path().apply {
            moveTo(31f, 21f); lineTo(60f, 21f)
            cubicTo(75f, 21f, 83f, 30.5f, 83f, 42.5f)
            cubicTo(83f, 54.5f, 75f, 64f, 60f, 64f)
            lineTo(46f, 64f); lineTo(46f, 52f); lineTo(58.5f, 52f)
            cubicTo(65.5f, 52f, 69.5f, 48f, 69.5f, 42.5f)
            cubicTo(69.5f, 37f, 65.5f, 33f, 58.5f, 33f)
            lineTo(31f, 33f); close()
        }
        val play = Path().apply {
            moveTo(50f, 35.5f); lineTo(64.5f, 42.5f); lineTo(50f, 49.5f); close()
        }
        withTransform({
            translate(left, top)
            scale(scaleFactor, scaleFactor, pivot = Offset.Zero)
        }) {
            drawPath(stem, deepAccentColor)
            drawPath(loop, accentColor)
            drawPath(play, Color.White)
        }
    }
}

@Composable
private fun AppPage(
    destinationId: String,
    homeFilter: String,
    isTelevision: Boolean,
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
    onToggleWatchlist: (MediaItem) -> Unit,
    settingsContent: @Composable () -> Unit,
) {
    var mediaTypeFilter by rememberSaveable { mutableStateOf("all") }
    var providerFilter by rememberSaveable { mutableStateOf("") }
    val visibleSearchItems = remember(searchItems, mediaTypeFilter, providerFilter) {
        searchItems.filter { item ->
            val typeMatches = mediaTypeFilter == "all" ||
                (mediaTypeFilter == "series") == item.isSeries
            val providers = item.sources().map { it.provider }
            typeMatches && (providerFilter.isBlank() || providerFilter in providers)
        }
    }
    val providers = remember(searchItems) {
        searchItems.flatMap { it.sources() }.map { it.provider }.distinct().sorted()
    }
    val visibleHomeItems = remember(homeItems, homeFilter) {
        when (homeFilter) {
            "series" -> homeItems.filter { it.isSeries }
            "movies" -> homeItems.filterNot { it.isSeries }
            else -> homeItems
        }
    }
    val horizontalPadding = if (isTelevision) 28.dp else 16.dp

    Column(modifier = Modifier.fillMaxSize().padding(horizontal = horizontalPadding)) {
        when (destinationId) {
            "home" -> when {
                isLoadingHome && homeItems.isEmpty() -> LoadingState()
                homeError != null && homeItems.isEmpty() -> ErrorState(homeError, onRefresh)
                visibleHomeItems.isEmpty() -> EmptyState("Nie znaleziono tytułów w tej kategorii.")
                else -> NativeHomePage(
                    items = visibleHomeItems,
                    watchlist = watchlist,
                    history = history,
                    isTelevision = isTelevision,
                    onRefresh = onRefresh,
                    onMovieSelected = onMovieSelected,
                    onToggleWatchlist = onToggleWatchlist,
                )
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
                if (searchItems.isNotEmpty()) {
                    Row(
                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(bottom = 8.dp),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        SearchFilterChip("Wszystko", mediaTypeFilter == "all") { mediaTypeFilter = "all" }
                        SearchFilterChip("Filmy", mediaTypeFilter == "movies") { mediaTypeFilter = "movies" }
                        SearchFilterChip("Seriale", mediaTypeFilter == "series") { mediaTypeFilter = "series" }
                        providers.take(6).forEach { provider ->
                            SearchFilterChip(provider, providerFilter == provider) {
                                providerFilter = if (providerFilter == provider) "" else provider
                            }
                        }
                    }
                }
                when {
                    isSearching -> LoadingState()
                    searchError != null -> ErrorState(searchError, onSearch)
                    searchQuery.isBlank() -> EmptyState("Wpisz tytuł, aby rozpocząć wyszukiwanie.")
                    visibleSearchItems.isEmpty() -> EmptyState("Nie znaleziono tytułów z wybranym filtrem.")
                    else -> MediaGrid(visibleSearchItems, onMovieSelected)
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
private fun SearchFilterChip(label: String, selected: Boolean, onClick: () -> Unit) {
    FilterChip(
        selected = selected,
        onClick = onClick,
        label = { Text(label, maxLines = 1) },
        colors = FilterChipDefaults.filterChipColors(
            selectedContainerColor = accentColor,
            selectedLabelColor = Color.White,
            containerColor = panelBackground,
            labelColor = Color.White.copy(alpha = 0.82f),
        ),
    )
}

@Composable
private fun NativeHomePage(
    items: List<MediaItem>,
    watchlist: List<MediaItem>,
    history: List<MediaItem>,
    isTelevision: Boolean,
    onRefresh: () -> Unit,
    onMovieSelected: (MediaItem) -> Unit,
    onToggleWatchlist: (MediaItem) -> Unit,
) {
    val hero = items.first()
    val categoryRows = remember(items) {
        items.groupBy { it.category.ifBlank { "Polecane dla Ciebie" } }
            .filterValues { it.size > 1 }
            .entries
            .take(8)
    }
    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(top = 6.dp, bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        item(key = "hero") {
            HomeHero(
                item = hero,
                isInWatchlist = watchlist.any { it.id == hero.id },
                height = if (isTelevision) 284.dp else 318.dp,
                onPlay = { onMovieSelected(hero) },
                onToggleWatchlist = { onToggleWatchlist(hero) },
                onRefresh = onRefresh,
            )
        }
        if (history.isNotEmpty()) {
            item(key = "history-row") {
                MovieCarousel("Kontynuuj oglądanie", history.take(12), onMovieSelected)
            }
        }
        if (watchlist.isNotEmpty()) {
            item(key = "watchlist-row") {
                MovieCarousel("Moja lista", watchlist.take(12), onMovieSelected)
            }
        }
        item(key = "popular-row") {
            MovieCarousel("Popularne w PureVideo", items.take(14), onMovieSelected)
        }
        categoryRows.forEach { (category, categoryItems) ->
            item(key = "category-$category") {
                MovieCarousel(category, categoryItems.take(18), onMovieSelected)
            }
        }
    }
}

@Composable
private fun HomeHero(
    item: MediaItem,
    isInWatchlist: Boolean,
    height: Dp,
    onPlay: () -> Unit,
    onToggleWatchlist: () -> Unit,
    onRefresh: () -> Unit,
) {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(height)
            .clip(RoundedCornerShape(18.dp))
            .background(Color(0xFF16161B)),
    ) {
        NetworkPoster(
            url = item.posterUrl,
            title = item.title,
            modifier = Modifier.fillMaxWidth(0.72f).fillMaxHeight().align(Alignment.CenterEnd),
        )
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(
                    Brush.horizontalGradient(
                        0f to pageBackground,
                        0.38f to pageBackground.copy(alpha = 0.94f),
                        0.7f to pageBackground.copy(alpha = 0.36f),
                        1f to Color.Transparent,
                    ),
                ),
        )
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Brush.verticalGradient(listOf(Color.Transparent, Color(0xD8121212)))),
        )
        Column(
            modifier = Modifier
                .align(Alignment.BottomStart)
                .fillMaxWidth(0.66f)
                .padding(start = 24.dp, end = 10.dp, top = 18.dp, bottom = 22.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Surface(color = Color.Black.copy(alpha = 0.62f), shape = RoundedCornerShape(5.dp)) {
                    Text(
                        if (item.isSeries) "SERIAL" else "FILM",
                        modifier = Modifier.padding(horizontal = 9.dp, vertical = 4.dp),
                        color = Color.White,
                        fontSize = 10.sp,
                        fontWeight = FontWeight.Black,
                        letterSpacing = 1.2.sp,
                    )
                }
                Surface(color = Color(0xFF00B3C8), shape = RoundedCornerShape(5.dp)) {
                    Text("HD", modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp), color = Color(0xFF071316), fontSize = 10.sp, fontWeight = FontWeight.Black)
                }
            }
            Text(
                item.title,
                color = Color.White,
                fontSize = if (height >= 300.dp) 29.sp else 25.sp,
                fontWeight = FontWeight.Black,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                lineHeight = if (height >= 300.dp) 32.sp else 28.sp,
            )
            Text(
                buildString {
                    append(item.category.ifBlank { if (item.isSeries) "Serial" else "Film" })
                    item.year?.let { append("  •  ").append(it) }
                    append("  •  ").append(item.provider)
                },
                color = Color.White.copy(alpha = 0.83f),
                fontSize = 12.sp,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                "Polecany tytuł z aktywnymi źródłami wideo. Otwórz szczegóły, aby wybrać odtwarzacz.",
                color = Color.White.copy(alpha = 0.72f),
                fontSize = 12.sp,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Button(
                    onClick = onPlay,
                    colors = ButtonDefaults.buttonColors(containerColor = Color.White, contentColor = Color.Black),
                    contentPadding = PaddingValues(horizontal = 18.dp, vertical = 5.dp),
                ) {
                    Text("▶  Odtwórz", fontWeight = FontWeight.Bold)
                }
                Button(
                    onClick = onToggleWatchlist,
                    colors = ButtonDefaults.buttonColors(
                        containerColor = Color.White.copy(alpha = 0.18f),
                        contentColor = Color.White,
                    ),
                    contentPadding = PaddingValues(horizontal = 16.dp, vertical = 5.dp),
                ) {
                    Text(if (isInWatchlist) "✓  Na mojej liście" else "+  Moja lista")
                }
                TextButton(onClick = onRefresh) { Text("Odśwież", color = Color.White) }
            }
        }
    }
}

@Composable
private fun MovieCarousel(title: String, items: List<MediaItem>, onMovieSelected: (MediaItem) -> Unit) {
    if (items.isEmpty()) return
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, color = Color.White, fontSize = 17.sp, fontWeight = FontWeight.Bold)
        LazyRow(
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            contentPadding = PaddingValues(end = 8.dp),
        ) {
            items(items, key = { it.id }) { item ->
                MovieCard(
                    item = item,
                    modifier = Modifier.width(142.dp).height(212.dp),
                    onClick = { onMovieSelected(item) },
                )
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
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        gridItems(items, key = { it.id }) { item ->
            MovieCard(
                item = item,
                modifier = Modifier.fillMaxWidth().aspectRatio(0.67f),
                onClick = { onMovieSelected(item) },
            )
        }
    }
}

@Composable
private fun MovieCard(
    item: MediaItem,
    modifier: Modifier = Modifier.fillMaxWidth().aspectRatio(0.67f),
    onClick: () -> Unit,
) {
    var isFocused by remember(item.id) { mutableStateOf(false) }
    Surface(
        modifier = modifier
            .onFocusChanged { isFocused = it.isFocused }
            .clickable(onClick = onClick)
            .focusable(),
        color = panelBackground,
        shape = RoundedCornerShape(10.dp),
        border = if (isFocused) BorderStroke(2.dp, accentColor) else BorderStroke(1.dp, Color.White.copy(alpha = 0.1f)),
        tonalElevation = if (isFocused) 4.dp else 0.dp,
    ) {
        Box(modifier = Modifier.fillMaxSize()) {
            NetworkPoster(url = item.posterUrl, title = item.title, modifier = Modifier.fillMaxSize())
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(92.dp)
                    .align(Alignment.BottomCenter)
                    .background(
                        Brush.verticalGradient(colors = listOf(Color.Transparent, Color(0xEB0E0E11))),
                    ),
            )
            Box(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(6.dp)
                    .background(Color.Black.copy(alpha = 0.72f), RoundedCornerShape(4.dp))
                    .padding(3.dp),
            ) {
                PureVideoMark(Modifier.size(14.dp))
            }
            Surface(
                modifier = Modifier.align(Alignment.TopEnd).padding(6.dp),
                color = Color.Black.copy(alpha = 0.72f),
                shape = RoundedCornerShape(4.dp),
            ) {
                Text(
                    ageRating(item),
                    modifier = Modifier.padding(horizontal = 5.dp, vertical = 2.dp),
                    color = Color.White,
                    fontSize = 9.sp,
                    fontWeight = FontWeight.Bold,
                )
            }
            Column(
                modifier = Modifier.align(Alignment.BottomStart).fillMaxWidth().padding(horizontal = 8.dp, vertical = 7.dp),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    item.title,
                    color = Color.White,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Bold,
                )
                Text(
                    buildString {
                        append(item.year ?: if (item.isSeries) "Serial" else "Film")
                        if (item.provider.isNotBlank()) append("  •  ").append(item.provider)
                    },
                    color = Color.White.copy(alpha = 0.76f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    fontSize = 9.sp,
                )
            }
        }
    }
}

private fun ageRating(item: MediaItem): String {
    val combined = "${item.category} ${item.title}".lowercase()
    return when {
        listOf("horror", "erot", "18+").any { it in combined } -> "18+"
        listOf("thriller", "krymin", "sci-fi", "akcj", "wojen", "dramat").any { it in combined } -> "16+"
        listOf("bajk", "familijn", "animacj").any { it in combined } -> "7+"
        else -> "12+"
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
            modifier = modifier.background(Color(0xFF1B1B1F)),
            contentAlignment = Alignment.Center,
        ) {
            PureVideoMark(Modifier.size(38.dp))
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
