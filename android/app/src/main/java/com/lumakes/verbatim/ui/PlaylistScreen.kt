package com.lumakes.verbatim.ui

import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.layout.padding
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.lumakes.verbatim.data.Library
import com.lumakes.verbatim.data.NavidromeLibrary
import com.lumakes.verbatim.data.PlaylistDetail
import com.lumakes.verbatim.data.Song
import com.lumakes.verbatim.download.DownloadStore
import com.lumakes.verbatim.ui.theme.VerbatimTheme

/** 播放清單內頁（設計稿 11）。 */
@Composable
fun PlaylistScreen(
    playlistId: String,
    lib: Library,
    playing: PlayerUiState,
    bottomInset: Dp,
    onBack: () -> Unit,
) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    val urls = (lib as? NavidromeLibrary)?.urls
    val downloads by DownloadStore.downloads.collectAsStateWithLifecycle()
    val downloadedPlaylists by DownloadStore.playlists.collectAsStateWithLifecycle()
    val storageReady by DownloadStore.available.collectAsStateWithLifecycle()
    var offline by remember { mutableStateOf(false) }
    // 連不上伺服器時改用下載紀錄（離線模式）
    val result by produceState<Result<PlaylistDetail>?>(null, playlistId) {
        value = runCatching { lib.playlist(playlistId) }.recoverCatching { e -> (if (lib.isRemote) null else DownloadStore.offlinePlaylist(playlistId))?.also { offline = true } ?: throw e }
    }
    var confirmDownload by remember { mutableStateOf(false) }
    var confirmRemove by remember { mutableStateOf(false) }
    val detail = result?.getOrNull()

    SongListPage(
        lib = lib, playing = playing, bottomInset = bottomInset, onBack = onBack,
        loading = result == null, error = result?.exceptionOrNull()?.message,
        art = { size -> CoverArt(lib.coverUrl(detail?.playlist?.coverArt, 600), Modifier.size(size), corner = 18.dp, elevation = 14.dp) },
        title = detail?.playlist?.name.orEmpty(),
        stats = detail?.let { d -> listOfNotNull("${d.songs.size} 首", d.playlist.durationSec?.let { formatLongDuration(it) }).joinToString(" · ") }.orEmpty(),
        note = if (offline) "離線模式：只顯示已下載的曲目" else null,
        songs = detail?.songs.orEmpty(), source = "playlist:$playlistId",
        actions = {
            if (detail != null && urls != null) {
                val pinned = playlistId in downloadedPlaylists
                val tracks = detail.songs.mapNotNull { downloads[it.id] }
                val done = tracks.count { it.completed }
                val active = tracks.any { it.inProgress }
                GlassActions(emptyList()) {
                    Box(Modifier.size(44.dp).clip(CircleShape).quietClickable {
                        when {
                            pinned && done == detail.songs.size -> confirmRemove = true
                            !active && !offline && storageReady -> confirmDownload = true
                        }
                    }, contentAlignment = Alignment.Center) {
                        when {
                            pinned && done == detail.songs.size -> Symbol(Sym.downloadDone, 22.dp, tint = c.accent, contentDescription = "已下載")
                            pinned && active -> CircularProgressIndicator(progress = { done.toFloat() / detail.songs.size.coerceAtLeast(1) },
                                modifier = Modifier.size(20.dp), strokeWidth = 2.dp, color = c.accent, trackColor = c.separator)
                            else -> Symbol(Sym.download, 22.dp, tint = if (storageReady && !offline) c.textPrimary else c.textTertiary, contentDescription = "下載播放清單")
                        }
                    }
                }
            }
        },
    )

    if (confirmDownload && detail != null) {
        val need = remember(detail, downloads) { DownloadStore.bytesToDownload(detail.songs) }
        val free = remember { DownloadStore.freeBytes() ?: 0L }
        val enough = need < free * 0.95
        AlertDialog(
            onDismissRequest = { confirmDownload = false },
            title = { Text("下載整個播放清單？") },
            text = {
                Text(
                    "《${detail.playlist.name}》共 ${detail.songs.size} 首，還需要下載約 ${formatBytes(need)}（已下載的歌不重複計算）。\n" +
                        "目前可用空間 ${formatBytes(free)}。" + if (enough) "" else "\n空間不足，請先清出空間。",
                )
            },
            confirmButton = {
                TextButton(enabled = enough, onClick = { urls?.let { DownloadStore.downloadPlaylist(context, it, detail) }; confirmDownload = false }) { Text("下載") }
            },
            dismissButton = { TextButton(onClick = { confirmDownload = false }) { Text("取消") } },
        )
    }
    if (confirmRemove && detail != null) AlertDialog(
        onDismissRequest = { confirmRemove = false },
        title = { Text("移除下載？") },
        text = { Text("會移除《${detail.playlist.name}》的下載。已下載的專輯或其他清單也有的歌會保留。") },
        confirmButton = { TextButton(onClick = { DownloadStore.removePlaylist(context, playlistId); confirmRemove = false }) { Text("移除") } },
        dismissButton = { TextButton(onClick = { confirmRemove = false }) { Text("取消") } },
    )
}

/** 喜愛的歌曲：版面同播放清單，封面換成愛心方塊。 */
@Composable
fun StarredScreen(lib: Library, playing: PlayerUiState, bottomInset: Dp, onBack: () -> Unit) {
    val c = VerbatimTheme.colors
    var reload by remember { mutableIntStateOf(0) }
    val result by produceState<Result<List<Song>>?>(null, lib, reload) { value = runCatching { lib.starredSongs() } }
    val songs = result?.getOrNull().orEmpty()
    SongListPage(
        lib = lib, playing = playing, bottomInset = bottomInset, onBack = onBack,
        loading = result == null, error = result?.exceptionOrNull()?.message,
        art = { size ->
            Box(Modifier.size(size).clip(RoundedCornerShape(18.dp)).background(c.primaryFill), contentAlignment = Alignment.Center) {
                Symbol(Sym.favorite, 72.dp, tint = c.onPrimary, filled = true)
            }
        },
        title = "喜愛",
        stats = listOfNotNull("${songs.size} 首", songs.sumOf { it.durationSec ?: 0 }.takeIf { it > 0 }?.let { formatLongDuration(it) }).joinToString(" · "),
        songs = songs, source = "starred",
    )
}

/** 播放清單類頁面的共用版面：置中的大封面、標題、統計、播放／隨機按鈕，下面是歌曲列。 */
@Composable
private fun SongListPage(
    lib: Library, playing: PlayerUiState, bottomInset: Dp, onBack: () -> Unit,
    loading: Boolean, error: String?,
    art: @Composable (Dp) -> Unit, title: String, stats: String, songs: List<Song>, source: String,
    note: String? = null,
    actions: @Composable () -> Unit = {},
) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    val buttons: @Composable (Modifier) -> Unit = { modifier ->
        Row(modifier, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            PlayButton("播放", Sym.playArrow, Modifier.weight(1f), primary = true, height = 46.dp) { if (songs.isNotEmpty()) lib.play(context, songs, 0, source = source) }
            PlayButton("隨機", Sym.shuffle, Modifier.weight(1f), height = 46.dp) {
                if (songs.isNotEmpty()) lib.play(context, songs, songs.indices.random(), shuffle = true, source = source)
            }
        }
    }
    if (LocalWide.current) {
        // 橫向：跟專輯內頁一樣，左欄大封面＋首數時長＋播放鈕，標題在右邊歌曲的最上方
        Row(Modifier.fillMaxSize().background(c.bg).padding(end = 24.dp), horizontalArrangement = Arrangement.spacedBy(28.dp)) {
            Column(
                Modifier.width(WIDE_COVER).fillMaxHeight().verticalScroll(rememberScrollState()).padding(top = statusBarTop() + 12.dp, bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                if (loading) Loading() else {
                    art(WIDE_COVER)
                    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(stats, style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = c.textSecondary)
                        note?.let { Text(it, style = VerbatimTheme.type.caption, color = c.accent) }
                    }
                    buttons(Modifier)
                }
            }
            Column(Modifier.weight(1f).fillMaxHeight()) {
                WideTitleBar(title, onBack) { actions() }
                when {
                    loading -> {}
                    error != null && songs.isEmpty() -> LoadError(error) {}
                    else -> LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(bottom = bottomInset + 16.dp)) {
                        itemsIndexed(songs, key = { i, s -> "$i-${s.id}" }) { index, song ->
                            SongRow(
                                song, lib.coverUrl(song.coverArt, 120) ?: DownloadStore.localAlbumCover(song.albumId)?.toURI()?.toString(),
                                current = playing.item?.mediaId == song.id,
                            ) { lib.play(context, songs, index, source = source) }
                        }
                    }
                }
            }
        }
        return
    }
    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 16.dp),
    ) {
        // 歌曲列之間沒有間距，所以頁首各區塊自己留 14 的下邊距
        item { SubpageBar(onBack, Modifier.padding(bottom = 14.dp)) { actions() } }
        when {
            loading -> item { Loading() }
            error != null && songs.isEmpty() -> item { LoadError(error) {} }
            else -> {
                item {
                    Column(Modifier.fillMaxWidth().padding(bottom = 14.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        art(176.dp)
                        Text(title, style = VerbatimTheme.type.title, color = c.textPrimary, textAlign = TextAlign.Center)
                        Text(stats, style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = c.textSecondary)
                        note?.let { Text(it, style = VerbatimTheme.type.caption, color = c.accent) }
                    }
                }
                item { buttons(Modifier.padding(bottom = 14.dp)) }
                itemsIndexed(songs, key = { i, s -> "$i-${s.id}" }) { index, song ->
                    SongRow(
                        song, lib.coverUrl(song.coverArt, 120) ?: DownloadStore.localAlbumCover(song.albumId)?.toURI()?.toString(),
                        current = playing.item?.mediaId == song.id,
                    ) { lib.play(context, songs, index, source = source) }
                }
            }
        }
    }
}
