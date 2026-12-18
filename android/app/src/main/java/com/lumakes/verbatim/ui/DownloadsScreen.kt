package com.lumakes.verbatim.ui

import androidx.compose.foundation.layout.heightIn
import com.lumakes.verbatim.ui.theme.Tokens
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.lumakes.verbatim.data.SubsonicUrls
import com.lumakes.verbatim.download.DownloadStore
import com.lumakes.verbatim.download.StorageLocation
import com.lumakes.verbatim.download.TrackDownload
import com.lumakes.verbatim.playback.Queue
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.weight

private data class DownloadedAlbum(val id: String, val name: String, val artist: String?, val cover: String?, val done: Int, val total: Int, val bytes: Long, val inProgress: Boolean)

@Composable
fun DownloadsScreen(urls: SubsonicUrls, bottomInset: Dp, onAlbum: (String) -> Unit, onPlaylist: (String) -> Unit, onQueue: () -> Unit, onBack: () -> Unit) {
    val c = VerbatimTheme.colors
    val downloads by DownloadStore.downloads.collectAsStateWithLifecycle()
    val available by DownloadStore.available.collectAsStateWithLifecycle()
    val location by DownloadStore.location.collectAsStateWithLifecycle()
    val pinnedAlbums by DownloadStore.pinnedAlbums.collectAsStateWithLifecycle()
    val playlists by DownloadStore.playlists.collectAsStateWithLifecycle()
    val usage = remember(downloads, available) { DownloadStore.usage() }
    // 只列主動下載的專輯；只因為播放清單而下載的歌不會在這裡變成一堆不完整的專輯
    val albums = remember(downloads, pinnedAlbums) { group(downloads.values.filter { it.meta.albumId in pinnedAlbums }) }
    val playlistRows = remember(downloads, playlists) {
        playlists.values.sortedBy { it.name }.map { p -> p to p.songIds.count { downloads[it]?.completed == true } }
    }
    val active = downloads.values.filter { it.inProgress }

    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item { SubpageTitle("已下載", onBack) }
        item {
            val where = if (location == StorageLocation.SD_CARD) "SD 卡" else "內部空間"
            val space = usage?.let { (used, free) -> " · 已用 ${formatBytes(used)} · 可用 ${formatBytes(free)}" }.orEmpty()
            Text(where + space, style = VerbatimTheme.type.caption, color = c.textSecondary)
        }
        if (!available) item {
            Text("找不到 SD 卡。已下載的歌暫時無法離線播放，有網路時會改用串流；插回 SD 卡後會自動恢復。",
                style = VerbatimTheme.type.caption, color = c.accent)
        }
        val failed = downloads.values.count { it.failed }
        if (active.isNotEmpty() || failed > 0) item {
            // 點進去看每首的進度、速度、等待順序與失敗重試（設計稿 16b）
            Row(Modifier.fillMaxWidth().quietClickable(onQueue), verticalAlignment = Alignment.CenterVertically) {
                Text(
                    listOfNotNull(
                        active.takeIf { it.isNotEmpty() }?.let { "下載中 ${it.size} 首 · ${it.map { t -> t.percent }.average().toInt()}%" },
                        failed.takeIf { it > 0 }?.let { "$it 首失敗" },
                    ).joinToString(" · "),
                    style = VerbatimTheme.type.headline, color = c.accent, modifier = Modifier.weight(1f),
                )
                Text("每首進度 ›", style = VerbatimTheme.type.caption.weight(600), color = c.accent)
            }
        }
        if (albums.isEmpty() && playlistRows.isEmpty()) item {
            Text("還沒有下載的內容。到專輯頁或播放清單頁按右上角的下載按鈕。", style = VerbatimTheme.type.body, color = c.textSecondary, modifier = Modifier.padding(top = 24.dp))
        }
        if (playlistRows.isNotEmpty()) item { Text("播放清單", style = VerbatimTheme.type.sectionTitle, color = c.textPrimary, modifier = Modifier.padding(top = 8.dp)) }
        items(playlistRows, key = { "pl-" + it.first.id }) { (p, done) ->
            Row(
                Modifier.fillMaxWidth().heightIn(min = Tokens.RowSize.large.dp).quietClickable { onPlaylist(p.id) },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                CoverArt(p.coverArt?.let { Queue.artworkUrl(urls, it, 200) }, Modifier.size(Tokens.RowSize.coverLarge.dp))
                Column(Modifier.weight(1f)) {
                    Text(p.name, style = VerbatimTheme.type.headline, color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(
                        if (done == p.songIds.size) "${p.songIds.size} 首" else "$done/${p.songIds.size} 首 · 下載中",
                        style = VerbatimTheme.type.caption, color = c.textTertiary,
                    )
                }
            }
        }
        if (albums.isNotEmpty()) item { Text("專輯", style = VerbatimTheme.type.sectionTitle, color = c.textPrimary, modifier = Modifier.padding(top = 8.dp)) }
        items(albums, key = { it.id }) { a ->
            Row(
                Modifier.fillMaxWidth().heightIn(min = Tokens.RowSize.large.dp).quietClickable { onAlbum(a.id) },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                CoverArt(a.cover?.let { Queue.artworkUrl(urls, it, 200) }, Modifier.size(Tokens.RowSize.coverLarge.dp))
                Column(Modifier.weight(1f)) {
                    Text(a.name, style = VerbatimTheme.type.headline, color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(a.artist.orEmpty(), style = VerbatimTheme.type.caption, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(
                        (if (a.done == a.total) "${a.total} 首" else "${a.done}/${a.total} 首") + " · ${formatBytes(a.bytes)}" + if (a.inProgress) " · 下載中" else "",
                        style = VerbatimTheme.type.caption, color = c.textTertiary,
                    )
                }
            }
        }
    }
}

private fun group(tracks: Collection<TrackDownload>) = tracks.groupBy { it.meta.albumId }.map { (id, list) ->
    val m = list.first().meta
    DownloadedAlbum(id, m.albumName, m.albumArtist, m.albumCover, list.count { it.completed }, list.size, list.sumOf { it.bytes }, list.any { it.inProgress })
}.sortedBy { it.name.lowercase() }

fun formatBytes(bytes: Long): String = when {
    bytes >= 1L shl 30 -> "%.1f GB".format(bytes / (1L shl 30).toDouble())
    bytes >= 1L shl 20 -> "%.0f MB".format(bytes / (1L shl 20).toDouble())
    else -> "%.0f KB".format(bytes / 1024.0)
}
