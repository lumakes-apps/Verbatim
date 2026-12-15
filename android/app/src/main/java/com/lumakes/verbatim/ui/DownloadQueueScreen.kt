package com.lumakes.verbatim.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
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
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.lumakes.verbatim.data.SubsonicUrls
import com.lumakes.verbatim.download.DownloadStore
import com.lumakes.verbatim.download.TrackDownload
import com.lumakes.verbatim.playback.Queue
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.weight

private val Danger = Color(0xFFE5484D)
private const val WAITING_PREVIEW = 20

/** 設計稿 16b 下載中：每首歌的進度、速度，等待中的順序，失敗的原因與重試。 */
@Composable
fun DownloadQueueScreen(urls: SubsonicUrls, bottomInset: Dp, onBack: () -> Unit) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    val downloads by DownloadStore.downloads.collectAsStateWithLifecycle()
    val failures by DownloadStore.failures.collectAsStateWithLifecycle()
    val parallel by DownloadStore.parallel.collectAsStateWithLifecycle()
    val all = downloads.values
    val active = all.filter { it.downloading }.sortedBy { it.queuedAt }
    val waiting = all.filter { it.inProgress && !it.downloading }.sortedBy { it.queuedAt }
    val failed = all.filter { it.failed }.sortedBy { it.meta.song.title }
    var showAllWaiting by remember { mutableStateOf(false) }

    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 16.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        item { SubpageTitle("下載中", onBack) }
        item { SummaryCard(active, waiting, failed.size, parallel, Modifier.padding(top = 8.dp, bottom = 14.dp)) }
        if (active.isEmpty() && waiting.isEmpty() && failed.isEmpty()) item {
            Text("目前沒有要下載的歌。", style = VerbatimTheme.type.body, color = c.textSecondary, modifier = Modifier.padding(top = 12.dp))
        }
        if (active.isNotEmpty()) {
            item { SectionHead("正在下載") }
            items(active, key = { "a-" + it.meta.song.id }) { ActiveRow(urls, it) }
        }
        if (waiting.isNotEmpty()) {
            item { SectionHead("等待中 · ${waiting.size} 首", Modifier.padding(top = 14.dp)) }
            val shown = if (showAllWaiting) waiting else waiting.take(WAITING_PREVIEW)
            items(shown.withIndex().toList(), key = { "w-" + it.value.meta.song.id }) { (i, t) -> WaitingRow(i + 1, t) }
            if (shown.size < waiting.size) item {
                Text(
                    "還有 ${waiting.size - shown.size} 首 · 全部顯示", style = VerbatimTheme.type.caption, color = c.accent,
                    modifier = Modifier.padding(start = 56.dp, top = 4.dp).quietClickable { showAllWaiting = true },
                )
            }
        }
        if (failed.isNotEmpty()) {
            item {
                SectionHead("失敗 · ${failed.size} 首", Modifier.padding(top = 14.dp), action = "全部重試") { DownloadStore.retry(context) }
            }
            items(failed, key = { "f-" + it.meta.song.id }) { t ->
                FailedRow(urls, t, failures[t.meta.song.id] ?: "下載失敗") { DownloadStore.retry(context, t.meta.song.id) }
            }
        }
    }
}

@Composable
private fun SummaryCard(active: List<TrackDownload>, waiting: List<TrackDownload>, failed: Int, parallel: Int, modifier: Modifier) {
    val c = VerbatimTheme.colors
    val pending = active + waiting
    val total = pending.sumOf { it.total.coerceAtLeast(0) }
    val done = pending.sumOf { it.bytes }
    val speed = active.sumOf { it.speed }
    Column(
        modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(c.field).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    if (active.isNotEmpty()) "${active.size} 首同時下載" else if (waiting.isNotEmpty()) "準備下載" else "沒有下載中的歌",
                    style = VerbatimTheme.type.title.copy(fontSize = 22.sp, letterSpacing = 0.sp), color = c.textPrimary,
                )
                val sub = listOfNotNull(
                    waiting.size.takeIf { it > 0 }?.let { "還有 $it 首等待" },
                    failed.takeIf { it > 0 }?.let { "$it 首失敗" },
                ).joinToString(" · ")
                if (sub.isNotEmpty()) Text(sub, style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = c.textSecondary)
            }
            if (pending.isNotEmpty()) Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                if (speed > 0) Text(formatSpeed(speed), style = VerbatimTheme.mono, color = c.accent)
                if (total > 0) Text("剩 ${formatBytes((total - done).coerceAtLeast(0))}", style = VerbatimTheme.mono, color = c.textSecondary)
            }
        }
        if (total > 0) Bar(done.toFloat() / total, 6.dp, c.accent)
        Text("同時下載 $parallel 首，可在 設定 → 串流與下載 調整", style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = c.textTertiary)
    }
}

@Composable
private fun SectionHead(title: String, modifier: Modifier = Modifier, action: String? = null, onAction: () -> Unit = {}) {
    val c = VerbatimTheme.colors
    Row(modifier.fillMaxWidth().padding(bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, style = VerbatimTheme.type.sectionTitle, color = c.textPrimary, modifier = Modifier.weight(1f))
        action?.let { Text(it, style = VerbatimTheme.type.caption.weight(600).copy(fontSize = 13.sp), color = c.accent, modifier = Modifier.quietClickable(onAction)) }
    }
}

@Composable
private fun ActiveRow(urls: SubsonicUrls, t: TrackDownload) {
    val c = VerbatimTheme.colors
    val song = t.meta.song
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        CoverArt(coverOf(urls, t), Modifier.size(44.dp), corner = 8.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(song.title, style = VerbatimTheme.type.headline, color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                if (t.speed > 0) Text(formatSpeed(t.speed), style = VerbatimTheme.mono, color = c.accent)
            }
            Text(listOfNotNull(t.meta.albumName, song.artist).joinToString(" · "), style = VerbatimTheme.type.caption, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Bar(t.percent / 100f, 4.dp, c.accent)
            Text(
                (if (t.total > 0) "${formatMb(t.bytes)} / ${formatMb(t.total)} MB" else "${formatMb(t.bytes)} MB") + " · ${t.percent.toInt()}%",
                style = VerbatimTheme.mono, color = c.textSecondary,
            )
        }
    }
}

@Composable
private fun WaitingRow(index: Int, t: TrackDownload) {
    val c = VerbatimTheme.colors
    val song = t.meta.song
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.width(44.dp), contentAlignment = Alignment.Center) {
            Text("%02d".format(index), style = VerbatimTheme.mono, color = c.textTertiary)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(song.title, style = VerbatimTheme.type.body.weight(500), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(song.artist ?: t.meta.albumName, style = VerbatimTheme.type.caption, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (t.total > 0) Text(formatBytes(t.total), style = VerbatimTheme.mono, color = c.textTertiary)
    }
}

@Composable
private fun FailedRow(urls: SubsonicUrls, t: TrackDownload, reason: String, onRetry: () -> Unit) {
    val c = VerbatimTheme.colors
    val song = t.meta.song
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        CoverArt(coverOf(urls, t), Modifier.size(44.dp).alpha(0.5f), corner = 8.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(song.title, style = VerbatimTheme.type.body.weight(500), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(reason, style = VerbatimTheme.type.caption, color = Danger, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Box(
            Modifier.size(36.dp).quietClickable(onRetry).clip(CircleShape).background(c.surface).border(1.dp, c.separator, CircleShape),
            contentAlignment = Alignment.Center,
        ) { Symbol(Sym.refresh, 20.dp, tint = c.textPrimary, contentDescription = "重試") }
    }
}

@Composable
private fun Bar(fraction: Float, height: Dp, color: Color) {
    val c = VerbatimTheme.colors
    BoxWithConstraints(Modifier.fillMaxWidth().height(height).clip(RoundedCornerShape(height / 2)).background(c.overlayStrong)) {
        Box(Modifier.width(maxWidth * fraction.coerceIn(0f, 1f)).height(height).background(color))
    }
}

private fun coverOf(urls: SubsonicUrls, t: TrackDownload): String? =
    (t.meta.song.coverArt ?: t.meta.albumCover)?.let { Queue.artworkUrl(urls, it, 200) }

private fun formatMb(bytes: Long) = "%.1f".format(bytes / (1L shl 20).toDouble())

private fun formatSpeed(bps: Long) = if (bps >= 1L shl 20) "%.1f MB/s".format(bps / (1L shl 20).toDouble()) else "%.0f KB/s".format(bps / 1024.0)
