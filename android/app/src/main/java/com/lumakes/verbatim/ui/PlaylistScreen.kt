package com.lumakes.verbatim.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBackIos
import androidx.compose.material.icons.rounded.ArrowCircleDown
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.TextButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.foundation.layout.width
import com.lumakes.verbatim.download.DownloadStore
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.lumakes.verbatim.data.PlaylistDetail
import com.lumakes.verbatim.data.Library
import com.lumakes.verbatim.data.NavidromeLibrary
import com.lumakes.verbatim.playback.Queue
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.weight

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

    Column(Modifier.fillMaxSize().background(c.bg).statusBarsPadding()) {
        val detail = result?.getOrNull()
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
            GlassIconButton(Icons.AutoMirrored.Rounded.ArrowBackIos, "返回", onClick = onBack)
            Spacer(Modifier.weight(1f))
            if (detail != null && urls != null) {
                val pinned = playlistId in downloadedPlaylists
                val tracks = detail.songs.mapNotNull { downloads[it.id] }
                val done = tracks.count { it.completed }
                val active = tracks.any { it.inProgress }
                when {
                    pinned && done == detail.songs.size -> IconButton(onClick = { confirmRemove = true }) { Icon(Icons.Rounded.CheckCircle, "已下載", tint = c.accent) }
                    pinned && active -> Row(Modifier.padding(end = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        CircularProgressIndicator(progress = { done.toFloat() / detail.songs.size.coerceAtLeast(1) }, modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(6.dp))
                        Text("$done/${detail.songs.size}", style = VerbatimTheme.type.caption, color = c.accent)
                    }
                    !offline -> IconButton(enabled = storageReady, onClick = { confirmDownload = true }) {
                        Icon(Icons.Rounded.ArrowCircleDown, "下載播放清單", tint = if (storageReady) c.accent else c.textTertiary)
                    }
                }
            }
        }
        if (offline) Text("離線模式：只顯示已下載的曲目", style = VerbatimTheme.type.caption, color = c.accent, modifier = Modifier.padding(horizontal = 16.dp))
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
        when {
            result == null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            detail == null -> Text("載入失敗：${result?.exceptionOrNull()?.message}", color = c.textSecondary, modifier = Modifier.padding(16.dp))
            else -> LazyColumn(contentPadding = PaddingValues(start = 20.dp, end = 20.dp, bottom = bottomInset + 16.dp)) {
                item {
                    val p = detail.playlist
                    Column(Modifier.fillMaxWidth().padding(top = 4.dp, bottom = 14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                        CoverArt(lib.coverUrl(p.coverArt, 800), Modifier.size(230.dp), corner = 20.dp, elevation = 22.dp)
                        Spacer(Modifier.height(18.dp))
                        Text(p.name, style = VerbatimTheme.type.title, color = c.textPrimary, textAlign = TextAlign.Center)
                        Text(
                            listOfNotNull(p.owner, "${detail.songs.size} 首", p.durationSec?.let { formatLongDuration(it) }).joinToString(" · "),
                            style = VerbatimTheme.type.caption, color = c.textSecondary, modifier = Modifier.padding(top = 4.dp),
                        )
                        Row(Modifier.padding(top = 18.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            PlayButton("播放", Icons.Rounded.PlayArrow, Modifier.weight(1f), primary = true) { lib.play(context, detail.songs, 0, source = "playlist:$playlistId") }
                            PlayButton("隨機播放", Icons.Rounded.Shuffle, Modifier.weight(1f)) {
                                if (detail.songs.isNotEmpty()) lib.play(context, detail.songs, detail.songs.indices.random(), shuffle = true, source = "playlist:$playlistId")
                            }
                        }
                    }
                }
                itemsIndexed(detail.songs, key = { i, s -> "$i-${s.id}" }) { index, song ->
                    val isCurrent = playing.item?.mediaId == song.id
                    Row(
                        Modifier.fillMaxWidth().quietClickable { lib.play(context, detail.songs, index, source = "playlist:$playlistId") }.padding(vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Box(contentAlignment = Alignment.Center) {
                            CoverArt(lib.coverUrl(song.coverArt, 120) ?: DownloadStore.localAlbumCover(song.albumId)?.toURI()?.toString(), Modifier.size(46.dp), corner = 8.dp)
                            if (isCurrent) Icon(Icons.Rounded.GraphicEq, null, tint = c.accent, modifier = Modifier.size(20.dp))
                        }
                        Column(Modifier.weight(1f)) {
                            Text(song.title, style = VerbatimTheme.type.body.weight(if (isCurrent) 600 else 400),
                                color = if (isCurrent) c.accent else c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(listOfNotNull(song.artist, song.formatLabel).joinToString(" · "), style = VerbatimTheme.type.caption,
                                color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        downloads[song.id]?.let { d ->
                            when {
                                d.completed -> Icon(Icons.Rounded.CheckCircle, "已下載", tint = c.textTertiary, modifier = Modifier.size(15.dp))
                                d.inProgress -> CircularProgressIndicator(progress = { d.percent / 100f }, modifier = Modifier.size(14.dp), strokeWidth = 1.5.dp)
                            }
                        }
                        song.durationSec?.let { Text(formatDuration(it.toLong()), style = VerbatimTheme.type.caption, color = c.textTertiary) }
                    }
                }
            }
        }
    }
}
