package com.lumakes.verbatim.ui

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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.QueueMusic
import androidx.compose.material.icons.outlined.Album
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.Mic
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

private val TABS = listOf(
    TabItem("home", "首頁", Icons.Outlined.Home),
    TabItem("albums", "專輯", Icons.Outlined.Album),
    TabItem("artists", "藝人", Icons.Outlined.Mic),
    TabItem("playlists", "播放清單", Icons.AutoMirrored.Outlined.QueueMusic),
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
        remotePlayer?.let { p -> RemoteMacLibrary(p.mac) { songs, index, shuffle, source -> p.playSongs(songs, index, shuffle, source) } }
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
    // 底部迷你播放器＋導覽列的高度，讓各頁內容捲到底時不會被蓋住
    val bottomInset = if (playerState.item != null) 170.dp else 96.dp

    fun go(target: String) {
        // 再點一次目前的分頁：回到這個分頁的最上層
        if (target == currentTab && route != target) {
            nav.popBackStack(target, inclusive = false)
            return
        }
        nav.navigate(target) {
            popUpTo(nav.graph.findStartDestination().id) { saveState = true }
            launchSingleTop = true
            restoreState = true
        }
    }

    CompositionLocalProvider(LocalServerIndicator provides ServerIndicator(status) { nav.navigate("settings") }) {
    // 封面共享轉場：迷你播放器的小封面放大成 Now Playing 的大封面
    SharedTransitionLayout(Modifier.fillMaxSize()) {
    Box(Modifier.fillMaxSize().background(VerbatimTheme.colors.bg)) {
        NavHost(nav, startDestination = "home", modifier = Modifier.fillMaxSize().hazeSource(hazeState)) {
            composable("home") { HomeScreen(lib, bottomInset, onAlbum = { nav.navigate("album/$it") }) }
            composable("albums") {
                AlbumsScreen(lib, bottomInset, onAlbum = { nav.navigate("album/$it") },
                    onDownloads = if (lib.isRemote) null else ({ nav.navigate("downloads") }))
            }
            composable("artists") { ArtistsScreen(lib, bottomInset, onArtist = { nav.navigate("artist/$it") }) }
            composable("playlists") { PlaylistsScreen(lib, bottomInset, onPlaylist = { nav.navigate("playlist/$it") }) }
            composable("search") { SearchScreen(lib, bottomInset) }
            composable("album/{id}") { entry ->
                AlbumScreen(entry.arguments?.getString("id").orEmpty(), lib, playerState, bottomInset, onBack = { nav.popBackStack() })
            }
            composable("artist/{id}") { entry ->
                ArtistScreen(entry.arguments?.getString("id").orEmpty(), lib, bottomInset, onAlbum = { nav.navigate("album/$it") }, onBack = { nav.popBackStack() })
            }
            composable("playlist/{id}") { entry ->
                PlaylistScreen(entry.arguments?.getString("id").orEmpty(), lib, playerState, bottomInset, onBack = { nav.popBackStack() })
            }
            composable("downloads") {
                val urls = (lib as? NavidromeLibrary)?.urls
                if (urls != null) DownloadsScreen(urls, bottomInset, onAlbum = { nav.navigate("album/$it") }, onPlaylist = { nav.navigate("playlist/$it") }, onBack = { nav.popBackStack() })
            }
            composable("settings") {
                SettingsScreen(
                    session, config, mac, bottomInset,
                    onAdd = { nav.navigate("settings/add") },
                    onDownloads = { nav.navigate("downloads") },
                    onDiagnostics = { nav.navigate("diagnostics") },
                    onBack = { nav.popBackStack() },
                )
            }
            composable("settings/add") { AddServerScreen(session, onDone = { nav.popBackStack() }, onCancel = { nav.popBackStack() }) }
            composable("diagnostics") { ProbeScreen(onBack = { nav.popBackStack() }) }
        }

        // 底部淡出，讓懸浮的播放列和分頁列浮在內容上
        Box(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().height(bottomInset + 20.dp)
                .background(Brush.verticalGradient(listOf(VerbatimTheme.colors.bg.copy(alpha = 0f), VerbatimTheme.colors.bg.copy(alpha = 0.85f)))),
        )
        Column(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().navigationBarsPadding().padding(start = 14.dp, end = 14.dp, bottom = 10.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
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

        AnimatedVisibility(
            nowPlayingOpen,
            enter = fadeIn(tween(320)) + slideInVertically(tween(380)) { it / 10 },
            exit = fadeOut(tween(260)) + slideOutVertically(tween(320)) { it / 10 },
        ) {
            NowPlayingScreen(
                playerState, player,
                loadLyrics = { id ->
                    if (remotePlayer != null) remotePlayer.mac.lyrics().takeIf { it.first == id }?.second
                    else client?.let { LyricsRepository.load(it, id) }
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
