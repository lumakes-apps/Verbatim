package com.lumakes.verbatim.ui

import android.content.pm.ActivityInfo
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.ui.platform.LocalConfiguration
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.ExperimentalSharedTransitionApi
import androidx.compose.animation.SharedTransitionLayout
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.media3.common.Player
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import com.lumakes.verbatim.data.LibraryFilter
import com.lumakes.verbatim.data.LyricsRepository
import com.lumakes.verbatim.data.MacClient
import com.lumakes.verbatim.data.MacServer
import com.lumakes.verbatim.data.NavidromeLibrary
import com.lumakes.verbatim.data.RemoteMacLibrary
import com.lumakes.verbatim.data.ServerConfig
import com.lumakes.verbatim.data.SessionStore
import com.lumakes.verbatim.data.SubsonicClient
import com.lumakes.verbatim.playback.PlayerHolder
import com.lumakes.verbatim.playback.RemoteMacPlayer
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.hazeSource
import kotlinx.coroutines.delay

@Composable
fun VerbatimApp(session: SessionStore) {
    val config by session.config.collectAsStateWithLifecycle()
    val macs by session.macs.collectAsStateWithLifecycle()
    val activeMacId by session.activeMacId.collectAsStateWithLifecycle()
    val mac = macs.firstOrNull { it.id == activeMacId }
    val navidrome = config
    when {
        mac != null -> key(mac.id) { MainScreen(session, navidrome, mac) }
        navidrome != null -> key(navidrome) { MainScreen(session, navidrome, null) }
        else -> AddServerScreen(session, onDone = {}, onCancel = null)
    }
}

private const val COVER_KEY = "now-playing-cover"

/** 只有直向版的頁面（設定類）。 */
private val PORTRAIT_ONLY = listOf("settings", "diagnostics", "downloads", "downloads/queue", "settings/playback", "settings/storage", "settings/cache")

/** 橫向左側導覽佔的寬度：左邊距 16 ＋ 導覽 64 ＋ 間距 20。 */
private val RAIL_SPACE = 100.dp

private val TABS = listOf(
    TabItem("home", "首頁", Sym.home),
    TabItem("albums", "專輯", Sym.album),
    TabItem("artists", "藝人", Sym.artist),
    TabItem("playlists", "播放清單", Sym.playlist),
)

@OptIn(ExperimentalSharedTransitionApi::class)
@Composable
private fun MainScreen(session: SessionStore, config: ServerConfig?, mac: MacServer?) {
    val context = LocalContext.current
    val remotePlayer = remember(mac) { mac?.let { RemoteMacPlayer(MacClient(it)) } }
    DisposableEffect(remotePlayer) { onDispose { remotePlayer?.release() } }
    // 改成遙控 Mac 時，手機自己的播放先停下來
    LaunchedEffect(remotePlayer) { if (remotePlayer != null) PlayerHolder.get(context).pause() }
    val player: Player = remotePlayer ?: PlayerHolder.get(context)
    val playerState by rememberPlayerUiState(player)

    // 媒體庫開關：載入這台伺服器的媒體庫清單與設定；變更時媒體庫頁會重新載入
    val client = remember(config) { config?.let { SubsonicClient(it) } }
    LaunchedEffect(config) {
        if (config == null || client == null) return@LaunchedEffect
        LibraryFilter.bind(config)
        runCatching { client.musicFolders() }.onSuccess(LibraryFilter::setFolders)
    }
    val folders by LibraryFilter.folders.collectAsStateWithLifecycle()
    val disabled by LibraryFilter.disabled.collectAsStateWithLifecycle()
    val folderIds = remember(folders, disabled) { LibraryFilter.effective(folders, disabled) ?: emptyList() }
    val lib = remember(remotePlayer, client, folderIds) {
        remotePlayer?.let { p -> RemoteMacLibrary(p.mac) { songs, index, mode, source -> p.playSongs(songs, index, mode, source) } }
            ?: NavidromeLibrary(client!!, folderIds)
    }

    // 右上角燈號：遙控 Mac 看輪詢結果，Navidrome 每 30 秒 ping 一次
    val macConnected by (remotePlayer?.connected ?: remember { kotlinx.coroutines.flow.MutableStateFlow<Boolean?>(null) }).collectAsStateWithLifecycle()
    var navidromeOk by remember(client) { mutableStateOf(true) }
    LaunchedEffect(client, remotePlayer) {
        if (remotePlayer != null || client == null) return@LaunchedEffect
        while (true) {
            navidromeOk = runCatching { client.ping() }.isSuccess
            delay(30_000)
        }
    }
    val status = when {
        remotePlayer != null -> if (macConnected == false) ServerStatus.OFFLINE else ServerStatus.MAC
        navidromeOk -> ServerStatus.NAVIDROME
        else -> ServerStatus.OFFLINE
    }

    val nav = rememberNavController()
    val route = nav.currentBackStackEntryAsState().value?.destination?.route
    // 進到專輯頁、清單頁這類子頁面時，導覽列維持在原本的分頁上
    var currentTab by rememberSaveable { mutableStateOf("home") }
    LaunchedEffect(route) { if (route == "search" || TABS.any { it.route == route }) currentTab = route!! }
    val hazeState = remember { HazeState() }
    var nowPlayingOpen by rememberSaveable { mutableStateOf(false) }
    // 手機橫放：導覽改到左側直欄，迷你播放器縮到右下角
    val screen = LocalConfiguration.current
    val wide = screen.screenHeightDp < 480 && screen.screenWidthDp > screen.screenHeightDp
    // 底部迷你播放器＋導覽列的高度，讓各頁內容捲到底時不會被蓋住
    val bottomInset = when {
        wide -> if (playerState.item != null) 84.dp else 16.dp
        playerState.item != null -> 160.dp
        else -> 90.dp
    }
    // 設定這類頁面只有直向版：進去時鎖直向，離開後交還給系統（照使用者的自動旋轉設定）
    val activity = LocalActivity.current
    val portraitOnly = route != null && PORTRAIT_ONLY.any { route.startsWith(it) }
    LaunchedEffect(portraitOnly) {
        activity?.requestedOrientation = if (portraitOnly) ActivityInfo.SCREEN_ORIENTATION_PORTRAIT else ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
    }

    fun go(target: String) {
        // 分頁還原到子頁面（例如首頁底下開著的清單）時，導覽列也要亮在這個分頁上
        val from = currentTab
        currentTab = target
        // 再點一次目前的分頁：回到這個分頁的最上層
        if (target == from && route != target) {
            nav.popBackStack(target, inclusive = false)
            return
        }
        nav.navigate(target) {
            popUpTo(nav.graph.findStartDestination().id) { saveState = true }
            launchSingleTop = true
            restoreState = true
        }
    }

    val libraryNav = remember(nav, lib) {
        LibraryNav(
            album = { nav.navigate("album/$it") },
            artist = { nav.navigate("artist/$it") },
            playlist = { nav.navigate("playlist/$it") },
            starred = { nav.navigate("starred") },
            downloads = if (lib.isRemote) null else ({ nav.navigate("downloads") }),
            settings = { nav.navigate("settings") },
            albumsTab = { sort -> AlbumsRequest.sort = sort; go("albums") },
            playlistsTab = { go("playlists") },
        )
    }
    CompositionLocalProvider(
        LocalServerIndicator provides ServerIndicator(status) { nav.navigate("settings/servers") },
        LocalLibraryNav provides libraryNav,
        LocalWide provides wide,
    ) {
    // 封面共享轉場：迷你播放器的小封面放大成 Now Playing 的大封面
    SharedTransitionLayout(Modifier.fillMaxSize()) {
    Box(Modifier.fillMaxSize().background(VerbatimTheme.colors.bg)) {
        // 橫向時內容讓出左側導覽的寬度（左右的瀏海、相機挖孔也一起避開）
        val contentModifier = if (wide) Modifier.fillMaxSize()
            .windowInsetsPadding(WindowInsets.displayCutout.union(WindowInsets.navigationBars).only(WindowInsetsSides.Horizontal))
            .padding(start = RAIL_SPACE) else Modifier.fillMaxSize()
        NavHost(nav, startDestination = "home", modifier = Modifier.fillMaxSize().hazeSource(hazeState).then(contentModifier)) {
            composable("home") { HomeScreen(lib, bottomInset) }
            composable("albums") { AlbumsScreen(lib, bottomInset) }
            composable("artists") { ArtistsScreen(lib, bottomInset) }
            composable("playlists") { PlaylistsScreen(lib, bottomInset) }
            composable("search") { SearchScreen(lib, bottomInset, onCancel = { go("home") }) }
            composable("starred") { StarredScreen(lib, playerState, bottomInset, onBack = { nav.popBackStack() }) }
            composable("album/{id}") { entry ->
                AlbumScreen(entry.arguments?.getString("id").orEmpty(), lib, playerState, bottomInset, onBack = { nav.popBackStack() })
            }
            composable("artist/{id}") { entry ->
                ArtistScreen(entry.arguments?.getString("id").orEmpty(), lib, playerState, bottomInset, onBack = { nav.popBackStack() })
            }
            composable("playlist/{id}") { entry ->
                PlaylistScreen(entry.arguments?.getString("id").orEmpty(), lib, playerState, bottomInset, onBack = { nav.popBackStack() })
            }
            composable("downloads") {
                val urls = (lib as? NavidromeLibrary)?.urls
                if (urls != null) DownloadsScreen(urls, bottomInset, onAlbum = { nav.navigate("album/$it") }, onPlaylist = { nav.navigate("playlist/$it") }, onQueue = { nav.navigate("downloads/queue") }, onBack = { nav.popBackStack() })
            }
            composable("downloads/queue") {
                val urls = (lib as? NavidromeLibrary)?.urls
                if (urls != null) DownloadQueueScreen(urls, bottomInset, onBack = { nav.popBackStack() })
            }
            composable("settings") {
                SettingsScreen(
                    session, config, mac, lib, bottomInset,
                    onServers = { nav.navigate("settings/servers") },
                    onPlayback = { nav.navigate("settings/playback") },
                    onStorage = { nav.navigate("settings/storage") },
                    onDiagnostics = { nav.navigate("diagnostics") },
                    onBack = { nav.popBackStack() },
                )
            }
            composable("settings/playback") { PlaybackSettingsScreen(bottomInset, onBack = { nav.popBackStack() }) }
            composable("settings/storage") {
                StorageSettingsScreen(bottomInset, onDownloads = { nav.navigate("downloads") }, onCache = { nav.navigate("settings/cache") }, onBack = { nav.popBackStack() })
            }
            composable("settings/cache") { CacheScreen(bottomInset, onBack = { nav.popBackStack() }) }
            composable("settings/servers") {
                ServersScreen(session, config, mac, lib, bottomInset, onAdd = { nav.navigate("settings/add") }, onBack = { nav.popBackStack() })
            }
            composable("settings/add") { AddServerScreen(session, onDone = { nav.popBackStack() }, onCancel = { nav.popBackStack() }) }
            composable("diagnostics") { ProbeScreen(bottomInset, onBack = { nav.popBackStack() }) }
        }

        if (wide) {
            // 左側導覽（設計稿 L4–L6）
            Box(
                Modifier.align(Alignment.CenterStart)
                    .windowInsetsPadding(WindowInsets.displayCutout.union(WindowInsets.navigationBars).only(WindowInsetsSides.Horizontal))
                    .padding(start = 16.dp),
            ) {
                NavRail(TABS, current = currentTab, hazeState, searchSelected = currentTab == "search", onSearch = { go("search") }) { go(it) }
            }
            // 迷你播放器浮在右下角
            AnimatedVisibility(
                !nowPlayingOpen && playerState.item != null,
                Modifier.align(Alignment.BottomEnd).navigationBarsPadding()
                    .windowInsetsPadding(WindowInsets.displayCutout.only(WindowInsetsSides.Horizontal))
                    .padding(end = 16.dp, bottom = 8.dp).width(380.dp),
                enter = fadeIn(), exit = fadeOut(),
            ) {
                MiniPlayer(
                    playerState, player, hazeState,
                    coverModifier = Modifier.sharedElement(rememberSharedContentState(COVER_KEY), animatedVisibilityScope = this),
                    onOpen = { nowPlayingOpen = true },
                )
            }
        } else {
            // 底部淡出（設計稿 Navigation Bar：上方 24 漸層），讓懸浮的播放列和分頁列浮在內容上
            val bg = VerbatimTheme.colors.bg
            Box(
                Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(bottomInset + 24.dp)
                    .background(Brush.verticalGradient(0f to bg.copy(alpha = 0f), 0.75f to bg.copy(alpha = 0.92f), 1f to bg)),
            )
            Column(
                Modifier.align(Alignment.BottomCenter).fillMaxWidth().navigationBarsPadding().padding(start = 16.dp, end = 16.dp, bottom = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                AnimatedVisibility(!nowPlayingOpen && playerState.item != null, enter = fadeIn(), exit = fadeOut()) {
                    MiniPlayer(
                        playerState, player, hazeState,
                        coverModifier = Modifier.sharedElement(rememberSharedContentState(COVER_KEY), animatedVisibilityScope = this),
                        onOpen = { nowPlayingOpen = true },
                    )
                }
                TabBar(TABS, current = currentTab, hazeState, searchSelected = currentTab == "search", onSearch = { go("search") }) { go(it) }
            }

        }

        AnimatedVisibility(
            nowPlayingOpen,
            enter = fadeIn(tween(320)) + slideInVertically(tween(380)) { it / 10 },
            exit = fadeOut(tween(260)) + slideOutVertically(tween(320)) { it / 10 },
        ) {
            NowPlayingScreen(
                playerState, player, lib,
                loadLyrics = { id, artist, title ->
                    if (remotePlayer != null) remotePlayer.mac.lyrics().takeIf { it.first == id }?.second
                    else client?.let { LyricsRepository.load(it, id, artist, title) }
                },
                refreshArtwork = client?.takeIf { remotePlayer == null }?.let { c ->
                    { id, coverId, artist, title ->
                        coverId?.let { CoverCache.refresh(context, c.urls, it) }
                        LyricsRepository.refresh(c, id, artist, title)
                    }
                },
                remoteName = mac?.name,
                coverModifier = Modifier.sharedElement(rememberSharedContentState(COVER_KEY), animatedVisibilityScope = this),
                onClose = { nowPlayingOpen = false },
            )
        }
        BackHandler(nowPlayingOpen) { nowPlayingOpen = false }
    }
    }
    }
}
