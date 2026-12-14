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
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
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
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.lumakes.verbatim.download.DownloadStore
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.lumakes.verbatim.data.AlbumDetail
import com.lumakes.verbatim.data.Library
import com.lumakes.verbatim.data.NavidromeLibrary
import com.lumakes.verbatim.playback.Queue
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.weight

@Composable
fun AlbumScreen(
    albumId: String,
    lib: Library,
    playing: PlayerUiState,
    bottomInset: Dp,
    onBack: () -> Unit,
) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    // 下載只有手機自己播（Navidrome）時才有
    val urls = (lib as? NavidromeLibrary)?.urls
    val downloads by DownloadStore.downloads.collectAsStateWithLifecycle()
    val storageReady by DownloadStore.available.collectAsStateWithLifecycle()
    var offline by remember { mutableStateOf(false) }
    // 連不上伺服器時改用下載紀錄（離線模式）
    val result by produceState<Result<AlbumDetail>?>(null, albumId) {
        value = runCatching { lib.album(albumId) }.recoverCatching { e -> (if (lib.isRemote) null else DownloadStore.offlineAlbum(albumId))?.also { offline = true } ?: throw e }
    }
    var confirmRemove by remember { mutableStateOf(false) }

    Column(Modifier.fillMaxSize().background(c.bg).statusBarsPadding()) {
        val detail = result?.getOrNull()
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp), verticalAlignment = Alignment.CenterVertically) {
            GlassIconButton(Icons.AutoMirrored.Rounded.ArrowBackIos, "返回", onClick = onBack)
            Spacer(Modifier.weight(1f))
            if (detail != null && urls != null) {
                val tracks = detail.songs.mapNotNull { downloads[it.id] }
                val allDone = tracks.size == detail.songs.size && tracks.all { it.completed }
                val active = tracks.filter { it.inProgress }
                when {
                    allDone -> IconButton(onClick = { confirmRemove = true }) { Icon(Icons.Rounded.CheckCircle, "已下載", tint = c.accent) }
                    active.isNotEmpty() -> Row(Modifier.padding(end = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                        CircularProgressIndicator(progress = { (tracks.sumOf { it.percent.toDouble() } / detail.songs.size / 100).toFloat() }, modifier = Modifier.size(20.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(6.dp))
                        Text("${(tracks.sumOf { it.percent.toDouble() } / detail.songs.size).toInt()}%", style = VerbatimTheme.type.caption, color = c.accent)
                    }
                    !offline -> IconButton(enabled = storageReady, onClick = { DownloadStore.downloadAlbum(context, urls, detail) }) {
                        Icon(Icons.Rounded.ArrowCircleDown, "下載專輯", tint = if (storageReady) c.accent else c.textTertiary)
                    }
                }
            }
        }
        if (offline) Text("離線模式：只顯示已下載的曲目", style = VerbatimTheme.type.caption, color = c.accent, modifier = Modifier.padding(horizontal = 16.dp))
        if (confirmRemove && detail != null) AlertDialog(
            onDismissRequest = { confirmRemove = false },
            title = { Text("移除下載？") },
            text = { Text("會刪除《${detail.album.name}》已下載的 ${detail.songs.size} 首歌，之後播放會改用串流。") },
            confirmButton = { TextButton(onClick = { DownloadStore.removeAlbum(context, albumId); confirmRemove = false }) { Text("移除") } },
            dismissButton = { TextButton(onClick = { confirmRemove = false }) { Text("取消") } },
        )
        when {
            result == null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
            detail == null -> Text("載入失敗：${result?.exceptionOrNull()?.message}", color = c.textSecondary, modifier = Modifier.padding(16.dp))
            else -> LazyColumn(contentPadding = PaddingValues(start = 20.dp, end = 20.dp, bottom = bottomInset + 16.dp)) {
                item { AlbumHeader(detail, lib) { shuffle -> lib.play(context, detail.songs, if (shuffle) detail.songs.indices.random() else 0, shuffle, "album:$albumId") } }
                itemsIndexed(detail.songs, key = { _, s -> s.id }) { index, song ->
                    val isCurrent = playing.item?.mediaId == song.id
                    Row(
                        Modifier.fillMaxWidth().height(50.dp).quietClickable { lib.play(context, detail.songs, index, source = "album:$albumId") },
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Box(Modifier.width(20.dp), contentAlignment = Alignment.Center) {
                            if (isCurrent) Icon(Icons.Rounded.GraphicEq, null, tint = c.accent, modifier = Modifier.size(16.dp))
                            else Text("${song.track ?: index + 1}", style = VerbatimTheme.type.body, color = c.textTertiary, textAlign = TextAlign.Center)
                        }
                        Text(
                            song.title, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis,
                            style = VerbatimTheme.type.body.weight(if (isCurrent) 600 else 400),
                            color = if (isCurrent) c.accent else c.textPrimary,
                        )
                        downloads[song.id]?.let { d ->
                            when {
                                d.completed -> Icon(Icons.Rounded.CheckCircle, "已下載", tint = c.textTertiary, modifier = Modifier.size(15.dp))
                                d.inProgress -> CircularProgressIndicator(progress = { d.percent / 100f }, modifier = Modifier.size(14.dp), strokeWidth = 1.5.dp)
                            }
                        }
                        song.durationSec?.let { Text(formatDuration(it.toLong()), style = VerbatimTheme.type.caption, color = c.textTertiary) }
                    }
                    if (index < detail.songs.lastIndex) HorizontalDivider(color = c.separator, modifier = Modifier.padding(start = 32.dp))
                }
            }
        }
    }
}

@Composable
private fun AlbumHeader(detail: AlbumDetail, lib: Library, onPlay: (shuffle: Boolean) -> Unit) {
    val c = VerbatimTheme.colors
    val album = detail.album
    Column(Modifier.fillMaxWidth().padding(top = 4.dp, bottom = 14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        CoverArt(lib.coverUrl(album.coverArt, 800), Modifier.size(250.dp), corner = 20.dp, elevation = 22.dp)
        Spacer(Modifier.height(18.dp))
        Text(album.name, style = VerbatimTheme.type.title, color = c.textPrimary, textAlign = TextAlign.Center)
        Text(album.artist.orEmpty(), style = VerbatimTheme.type.body.weight(500).copy(fontSize = VerbatimTheme.type.body.fontSize * 1.13f), color = c.accent)
        Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            val meta = listOfNotNull(album.genre, album.year?.toString()).joinToString(" · ")
            if (meta.isNotEmpty()) Text(meta, style = VerbatimTheme.type.caption, color = c.textSecondary)
            detail.dominantFormat?.let { Text(it, style = VerbatimTheme.mono, color = c.textSecondary) }
        }
        Row(Modifier.padding(top = 18.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            PlayButton("播放", Icons.Rounded.PlayArrow, Modifier.weight(1f), primary = true) { onPlay(false) }
            PlayButton("隨機播放", Icons.Rounded.Shuffle, Modifier.weight(1f)) { onPlay(true) }
        }
    }
}
