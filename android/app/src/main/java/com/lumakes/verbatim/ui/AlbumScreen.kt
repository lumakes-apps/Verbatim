package com.lumakes.verbatim.ui

import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.fillMaxHeight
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
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.lumakes.verbatim.data.AlbumDetail
import com.lumakes.verbatim.data.Library
import com.lumakes.verbatim.data.NavidromeLibrary
import com.lumakes.verbatim.download.DownloadStore
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.weight

/** 專輯內頁（設計稿 03）。 */
@Composable
fun AlbumScreen(
    albumId: String,
    lib: Library,
    playing: PlayerUiState,
    bottomInset: Dp,
    onBack: () -> Unit,
) {
    val c = VerbatimTheme.colors
    val nav = LocalLibraryNav.current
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
    var menu by remember { mutableStateOf(false) }
    val detail = result?.getOrNull()

    val wide = LocalWide.current
    // 右上角的下載、更多
    val toolActions: @Composable () -> Unit = {
        if (detail != null) GlassActions(emptyList()) {
            if (urls != null) {
                val tracks = detail.songs.mapNotNull { downloads[it.id] }
                val allDone = tracks.size == detail.songs.size && tracks.all { it.completed }
                val active = tracks.any { it.inProgress }
                Box(Modifier.size(44.dp).clip(CircleShape).quietClickable {
                    when {
                        allDone -> confirmRemove = true
                        !active && !offline && storageReady -> DownloadStore.downloadAlbum(context, urls, detail)
                    }
                }, contentAlignment = Alignment.Center) {
                    when {
                        allDone -> Symbol(Sym.downloadDone, 22.dp, tint = c.accent, contentDescription = "已下載")
                        active -> CircularProgressIndicator(
                            progress = { (tracks.sumOf { it.percent.toDouble() } / detail.songs.size / 100).toFloat() },
                            modifier = Modifier.size(20.dp), strokeWidth = 2.dp, color = c.accent, trackColor = c.separator,
                        )
                        else -> Symbol(Sym.download, 22.dp, tint = if (storageReady && !offline) c.textPrimary else c.textTertiary, contentDescription = "下載專輯")
                    }
                }
            }
            Box {
                Box(Modifier.size(44.dp).clip(CircleShape).quietClickable { menu = true }, contentAlignment = Alignment.Center) {
                    Symbol(Sym.moreHoriz, 22.dp, contentDescription = "更多")
                }
                DropdownMenu(menu, onDismissRequest = { menu = false }) {
                    detail.album.artistId?.let { id ->
                        DropdownMenuItem(text = { Text("前往藝人") }, leadingIcon = { Symbol(Sym.person, 20.dp) }, onClick = { menu = false; nav.artist(id) })
                    }
                    DropdownMenuItem(text = { Text("隨機播放") }, leadingIcon = { Symbol(Sym.shuffle, 20.dp) }, onClick = {
                        menu = false
                        if (detail.songs.isNotEmpty()) lib.play(context, detail.songs, detail.songs.indices.random(), true, "album:$albumId")
                    })
                }
            }
        }
    }
    val topBar: @Composable () -> Unit = { SubpageBar(onBack) { toolActions() } }
    val header: @Composable (AlbumDetail) -> Unit = { detail ->
        val album = detail.album
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.Bottom) {
            CoverArt(lib.coverUrl(album.coverArt, 600), Modifier.size(148.dp), corner = 14.dp, elevation = 12.dp)
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(listOfNotNull("專輯", album.year?.takeIf { it > 0 }?.toString()).joinToString(" · "),
                    style = VerbatimTheme.type.caption.weight(600), color = c.textTertiary)
                Text(album.name, style = VerbatimTheme.type.title.copy(lineHeight = 31.sp), color = c.textPrimary, maxLines = 3, overflow = TextOverflow.Ellipsis)
                Text(album.artist.orEmpty(), style = VerbatimTheme.type.headline, color = c.accent, maxLines = 2, overflow = TextOverflow.Ellipsis,
                    modifier = album.artistId?.let { id -> Modifier.quietClickable { nav.artist(id) } } ?: Modifier)
                val total = album.durationSec ?: detail.songs.sumOf { it.durationSec ?: 0 }
                // 規格是檔案本身的事實（不是播放狀態），用等寬字接在後面
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(listOfNotNull("${detail.songs.size} 首", total.takeIf { it > 0 }?.let { formatLongDuration(it) }).joinToString(" · "),
                        style = VerbatimTheme.type.caption, color = c.textSecondary)
                    detail.dominantFormat?.let { Text(" · $it", style = VerbatimTheme.mono.copy(fontSize = 12.sp), color = c.textSecondary, maxLines = 1) }
                }
            }
        }
    }
    val actions: @Composable (AlbumDetail) -> Unit = { detail ->
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            PlayButton("播放", Sym.playArrow, Modifier.weight(1f), primary = true) { lib.play(context, detail.songs, 0, source = "album:$albumId") }
            PlayButton("隨機", Sym.shuffle, Modifier.weight(1f)) {
                if (detail.songs.isNotEmpty()) lib.play(context, detail.songs, detail.songs.indices.random(), true, "album:$albumId")
            }
        }
    }
    val tracks: @Composable (AlbumDetail) -> Unit = { detail ->
        val album = detail.album
        Column {
            detail.songs.forEachIndexed { index, song ->
                val isCurrent = playing.item?.mediaId == song.id
                Row(
                    Modifier.fillMaxWidth().height(54.dp).quietClickable { lib.play(context, detail.songs, index, source = "album:$albumId") }
                        .clip(RoundedCornerShape(12.dp)).background(if (isCurrent) c.rowActive else Color.Transparent).padding(horizontal = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    Box(Modifier.width(18.dp), contentAlignment = Alignment.CenterStart) {
                        if (isCurrent) Symbol(Sym.graphicEq, 18.dp, tint = c.accent)
                        else Text("${song.track ?: index + 1}", style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = c.textTertiary)
                    }
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                        Text(song.title, maxLines = 1, overflow = TextOverflow.Ellipsis,
                            style = VerbatimTheme.type.body.weight(if (isCurrent) 600 else 500), color = if (isCurrent) c.accent else c.textPrimary)
                        // 跟專輯藝人不同（合作、客串）時才多一行
                        if (song.artist != null && song.artist != album.artist) Text(song.artist, style = VerbatimTheme.type.caption, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    // 跟專輯主要規格不同的曲目才標出來
                    song.formatLabel?.takeIf { it != detail.dominantFormat }?.let {
                        Text(it, style = VerbatimTheme.mono, color = c.textTertiary, maxLines = 1)
                    }
                    downloads[song.id]?.let { d ->
                        when {
                            d.completed -> Symbol(Sym.downloadDone, 16.dp, tint = c.textTertiary, contentDescription = "已下載")
                            d.inProgress -> CircularProgressIndicator(progress = { d.percent / 100f }, modifier = Modifier.size(14.dp), strokeWidth = 1.5.dp, color = c.accent)
                        }
                    }
                    song.durationSec?.let { Text(formatDuration(it.toLong()), style = VerbatimTheme.type.caption, color = c.textSecondary) }
                }
            }
        }
    }
    val offlineNote: @Composable () -> Unit = { Text("離線模式：只顯示已下載的曲目", style = VerbatimTheme.type.caption, color = c.accent) }

    if (wide) {
        // 橫向：左欄是大封面，下面接藝人、首數時長、播放鈕；標題放在右邊曲目的最上方（不跟封面搶寬度）
        Row(Modifier.fillMaxSize().background(c.bg).padding(end = 24.dp), horizontalArrangement = Arrangement.spacedBy(28.dp)) {
            Column(
                Modifier.width(WIDE_COVER).fillMaxHeight().verticalScroll(rememberScrollState()).padding(top = statusBarTop() + 12.dp, bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                when {
                    result == null -> Loading()
                    detail == null -> LoadError(result?.exceptionOrNull()?.message) {}
                    else -> {
                        val album = detail.album
                        CoverArt(lib.coverUrl(album.coverArt, 600), Modifier.size(WIDE_COVER), corner = 16.dp, elevation = 16.dp)
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(album.artist.orEmpty(), style = VerbatimTheme.type.headline, color = c.accent, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                modifier = album.artistId?.let { id -> Modifier.quietClickable { nav.artist(id) } } ?: Modifier)
                            val total = album.durationSec ?: detail.songs.sumOf { it.durationSec ?: 0 }
                            Text(listOfNotNull("${detail.songs.size} 首", total.takeIf { it > 0 }?.let { formatLongDuration(it) }).joinToString(" · "),
                                style = VerbatimTheme.type.caption, color = c.textSecondary)
                        }
                        actions(detail)
                    }
                }
            }
            Column(Modifier.weight(1f).fillMaxHeight()) {
                WideTitleBar(detail?.album?.name.orEmpty(), onBack) { toolActions() }
                if (offline) offlineNote()
                if (detail != null) Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(bottom = bottomInset + 16.dp)) { tracks(detail) }
            }
        }
    } else LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item { topBar() }
        if (offline) item { offlineNote() }
        when {
            result == null -> item { Loading() }
            detail == null -> item { LoadError(result?.exceptionOrNull()?.message) {} }
            else -> {
                item { header(detail) }
                item { actions(detail) }
                item { tracks(detail) }
            }
        }
    }
    if (confirmRemove && detail != null) AlertDialog(
        onDismissRequest = { confirmRemove = false },
        title = { Text("移除下載？") },
        text = { Text("會刪除《${detail.album.name}》已下載的 ${detail.songs.size} 首歌，之後播放會改用串流。") },
        confirmButton = { TextButton(onClick = { DownloadStore.removeAlbum(context, albumId); confirmRemove = false }) { Text("移除") } },
        dismissButton = { TextButton(onClick = { confirmRemove = false }) { Text("取消") } },
    )
}

/** 橫向兩欄頁面左欄的封面寬度。 */
val WIDE_COVER = 236.dp

/** 橫向兩欄頁面右欄的頁首：返回、標題（最多兩行）、工具。 */
@Composable
fun WideTitleBar(title: String, onBack: () -> Unit, actions: @Composable () -> Unit = {}) {
    Row(
        Modifier.fillMaxWidth().padding(top = statusBarTop() + 4.dp, bottom = 8.dp).heightIn(min = 52.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically,
    ) {
        GlassIconButton(Sym.arrowBackIosNew, "返回", size = 20.dp, onClick = onBack)
        Text(title, style = VerbatimTheme.type.title.copy(fontSize = 24.sp, lineHeight = 29.sp), color = VerbatimTheme.colors.textPrimary,
            maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) { actions() }
    }
}
