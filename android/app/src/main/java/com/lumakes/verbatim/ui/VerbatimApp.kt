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
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.DownloadDone
import androidx.compose.material.icons.rounded.LibraryMusic
import androidx.compose.material.icons.rounded.Search
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import com.lumakes.verbatim.data.LibraryFilter
import com.lumakes.verbatim.data.LyricsRepository
import com.lumakes.verbatim.data.ServerConfig
import com.lumakes.verbatim.data.SessionStore
import com.lumakes.verbatim.data.SubsonicClient
import com.lumakes.verbatim.data.SubsonicUrls
import com.lumakes.verbatim.playback.PlayerHolder
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.hazeSource

@Composable
fun VerbatimApp(session: SessionStore) {
    val config by session.config.collectAsStateWithLifecycle()
    val current = config
    if (current == null) LoginScreen(onLogin = session::login) else MainScreen(current, onLogout = session::logout)
}

private const val COVER_KEY = "now-playing-cover"

private val TABS = listOf(
    TabItem("library", "媒體庫", Icons.Rounded.LibraryMusic),
    TabItem("playlists", "播放清單", Icons.AutoMirrored.Rounded.QueueMusic),
    TabItem("downloads", "已下載", Icons.Rounded.DownloadDone),
    TabItem("search", "搜尋", Icons.Rounded.Search),
)

@OptIn(ExperimentalSharedTransitionApi::class)
@Composable
private fun MainScreen(config: ServerConfig, onLogout: () -> Unit) {
    val context = LocalContext.current
    val client = remember(config) { SubsonicClient(config) }
    val urls = client.urls
    val player = remember { PlayerHolder.get(context) }
    val playerState by rememberPlayerUiState(player)
    val nav = rememberNavController()
    val route = nav.currentBackStackEntryAsState().value?.destination?.route
    // 進到專輯頁、清單頁這類子頁面時，導覽列維持在原本的分頁上
    var currentTab by rememberSaveable { mutableStateOf("library") }
    LaunchedEffect(route) { if (TABS.any { it.route == route }) currentTab = route!! }
    val hazeState = remember { HazeState() }
    var nowPlayingOpen by rememberSaveable { mutableStateOf(false) }
    // 底部迷你播放器＋導覽列的高度，讓各頁內容捲到底時不會被蓋住
    val bottomInset = if (playerState.item != null) 150.dp else 82.dp

    // 媒體庫開關：載入這台伺服器的媒體庫清單與設定；變更時媒體庫頁會重新載入
    LaunchedEffect(config) {
        LibraryFilter.bind(config)
        runCatching { client.musicFolders() }.onSuccess(LibraryFilter::setFolders)
    }
    val folders by LibraryFilter.folders.collectAsStateWithLifecycle()
    val disabled by LibraryFilter.disabled.collectAsStateWithLifecycle()
    val folderIds = remember(folders, disabled) { LibraryFilter.effective(folders, disabled) ?: emptyList() }

    // 封面共享轉場：迷你播放器的小封面放大成 Now Playing 的大封面
    SharedTransitionLayout(Modifier.fillMaxSize()) {
    Box(Modifier.fillMaxSize().background(VerbatimTheme.colors.bg)) {
        NavHost(nav, startDestination = "library", modifier = Modifier.fillMaxSize().hazeSource(hazeState)) {
            composable("library") {
                key(folderIds) {
                    LibraryScreen(client, urls, config.user, folderIds, bottomInset, onAlbum = { nav.navigate("album/$it") }, onSettings = { nav.navigate("settings") })
                }
            }
            composable("album/{id}") { entry ->
                AlbumScreen(entry.arguments?.getString("id").orEmpty(), client, urls, playerState, bottomInset, onBack = { nav.popBackStack() })
            }
            composable("search") { SearchScreen(client, urls, folderIds, bottomInset) }
            composable("playlists") { PlaylistsScreen(client, urls, bottomInset, onPlaylist = { nav.navigate("playlist/$it") }) }
            composable("playlist/{id}") { entry ->
                PlaylistScreen(entry.arguments?.getString("id").orEmpty(), client, urls, playerState, bottomInset, onBack = { nav.popBackStack() })
            }
            composable("downloads") {
                DownloadsScreen(urls, bottomInset, onAlbum = { nav.navigate("album/$it") }, onPlaylist = { nav.navigate("playlist/$it") })
            }
            composable("settings") { ProbeScreen(serverUrl = config.baseUrl, onLogout = onLogout) }
        }

        Column(
            Modifier.align(Alignment.BottomCenter).fillMaxWidth().navigationBarsPadding().padding(start = 8.dp, end = 8.dp, bottom = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            AnimatedVisibility(!nowPlayingOpen && playerState.item != null, enter = fadeIn(), exit = fadeOut()) {
                MiniPlayer(
                    playerState, player, hazeState,
                    coverModifier = Modifier.sharedElement(rememberSharedContentState(COVER_KEY), animatedVisibilityScope = this),
                    onOpen = { nowPlayingOpen = true },
                )
            }
            Box(Modifier.padding(horizontal = 8.dp)) {
                TabBar(TABS, current = currentTab, hazeState) { target ->
                    // 再點一次目前的分頁：回到這個分頁的最上層
                    if (target == currentTab && route != target) {
                        nav.popBackStack(target, inclusive = false)
                        return@TabBar
                    }
                    nav.navigate(target) {
                        popUpTo(nav.graph.findStartDestination().id) { saveState = true }
                        launchSingleTop = true
                        restoreState = true
                    }
                }
            }
        }

        AnimatedVisibility(
            nowPlayingOpen,
            enter = fadeIn(tween(320)) + slideInVertically(tween(380)) { it / 10 },
            exit = fadeOut(tween(260)) + slideOutVertically(tween(320)) { it / 10 },
        ) {
            NowPlayingScreen(
                playerState, player,
                loadLyrics = { LyricsRepository.load(client, it) },
                coverModifier = Modifier.sharedElement(rememberSharedContentState(COVER_KEY), animatedVisibilityScope = this),
                onClose = { nowPlayingOpen = false },
            )
        }
        BackHandler(nowPlayingOpen) { nowPlayingOpen = false }
    }
    }
}
