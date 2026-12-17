package com.lumakes.verbatim.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import coil3.SingletonImageLoader
import com.lumakes.verbatim.playback.OutputMode
import com.lumakes.verbatim.data.PlaybackSettings
import com.lumakes.verbatim.playback.ReplayGainMode
import com.lumakes.verbatim.download.DownloadStore
import com.lumakes.verbatim.download.StorageLocation
import com.lumakes.verbatim.download.TrackDownload
import com.lumakes.verbatim.playback.MediaStorage
import com.lumakes.verbatim.playback.PlaybackEngine
import com.lumakes.verbatim.playback.PlayerHolder
import com.lumakes.verbatim.playback.UsbDac
import com.lumakes.verbatim.playback.usb.UsbExclusive
import com.lumakes.verbatim.playback.usb.chooseEngine
import com.lumakes.verbatim.ui.theme.SignalQuality
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// MARK: 播放（設計稿 15e）

@Composable
fun PlaybackSettingsScreen(bottomInset: Dp, onBack: () -> Unit) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    val engine by PlaybackSettings.engine.collectAsStateWithLifecycle()
    val outputMode by PlaybackSettings.outputMode.collectAsStateWithLifecycle()
    val rgMode by PlaybackSettings.replayGain.collectAsStateWithLifecycle()
    val pauseOnUnplug by PlaybackSettings.pauseOnUnplug.collectAsStateWithLifecycle()
    val dac by UsbDac.status.collectAsStateWithLifecycle()
    val exclusive by UsbExclusive.active.collectAsStateWithLifecycle()
    val snapshot by PlayerHolder.inspector.snapshot.collectAsStateWithLifecycle()

    // 輸出裝置與取樣率：獨占時是 DAC 實際的格式；否則是交給系統的格式
    val device = exclusive?.deviceName ?: dac?.name ?: "手機"
    val rate = when {
        exclusive != null -> "跟隨歌曲"
        dac?.applied?.matched == true -> "跟隨歌曲"
        snapshot.output != null -> "${khz(snapshot.output!!.sampleRate)} kHz（系統）"
        else -> "—"
    }

    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 24.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp),
    ) {
        item { SubpageTitle("播放", onBack) }
        item {
            Group("輸出", "沒接 USB DAC 時自動用 Android 原生；暫停 1 分鐘後把 DAC 交還系統。") {
                SettingRow(Sym.usb, Tile.LAVENDER, "輸出裝置", value = device, onClick = null)
                RowDivider()
                SettingRow(Sym.graphicEq, Tile.LAVENDER, "輸出取樣率", value = rate, onClick = null)
                RowDivider()
                Column(Modifier.fillMaxWidth().padding(top = 14.dp, end = 16.dp, bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Segmented(listOf(PlaybackEngine.OFFICIAL to "Android 原生", PlaybackEngine.CUSTOM to "USB 獨占（實驗性）"), engine, Modifier.fillMaxWidth()) {
                        chooseEngine(context, it)
                    }
                    Text(
                        if (engine == PlaybackEngine.OFFICIAL) "交給 Android 音訊系統播放。部分 DAC 在 Android 上無法用原始取樣率播放（例如 44.1 kHz），會由系統轉換。"
                        else "接 USB DAC 時由原音直接送到 DAC：取樣率、位元深度跟來源相同，不經過 Android 混音器，其他 APP 和通知聲不會混進來。音量鍵改調 DAC 的硬體音量。",
                        style = VerbatimTheme.type.caption.copy(lineHeight = 17.sp), color = c.textSecondary,
                    )
                }
            }
        }
        item {
            Group("播放模式", "ReplayGain 只在一般模式生效，訊號路徑會標示為 Enhanced。") {
                Column(Modifier.fillMaxWidth().padding(top = 14.dp, end = 16.dp, bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Segmented(listOf(OutputMode.BIT_EXACT to "Bit-perfect", OutputMode.NORMAL to "一般"), outputMode, Modifier.fillMaxWidth()) { PlaybackSettings.setOutputMode(it) }
                    Text(
                        if (outputMode == OutputMode.BIT_EXACT) "資料原樣送到 DAC：不套用 ReplayGain、不調整音量。請用 DAC 調音量。"
                        else "允許 ReplayGain：只會調小聲（音量上限 1.0），並用 peak 防止破音。",
                        style = VerbatimTheme.type.caption.copy(lineHeight = 17.sp), color = c.textSecondary,
                    )
                }
                RowDivider()
                MenuRow(
                    null, null, "ReplayGain", listOf(ReplayGainMode.OFF to "關", ReplayGainMode.TRACK to "單曲", ReplayGainMode.ALBUM to "專輯"), rgMode,
                    enabled = outputMode == OutputMode.NORMAL, last = true,
                ) { PlaybackSettings.setReplayGain(it) }
            }
        }
        item {
            Group("耳機", null) {
                SettingRow(Sym.headphones, Tile.MINT, "耳機拔除時暫停", last = true, trailing = {
                    Toggle(pauseOnUnplug) { PlaybackSettings.setPauseOnUnplug(it) }
                }, onClick = null)
            }
        }
    }
}

// MARK: 下載與儲存空間（設計稿 15f）

@Composable
fun StorageSettingsScreen(bottomInset: Dp, onDownloads: () -> Unit, onCache: () -> Unit, onBack: () -> Unit) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    val location by DownloadStore.location.collectAsStateWithLifecycle()
    val downloads by DownloadStore.downloads.collectAsStateWithLifecycle()
    val parallel by DownloadStore.parallel.collectAsStateWithLifecycle()
    val wifiOnly by DownloadStore.wifiOnly.collectAsStateWithLifecycle()
    val hasSd = remember { DownloadStore.sdCardDir() != null }
    val done = downloads.values.filter { it.completed }
    val cacheBytes by produceState(0L) { value = withContext(Dispatchers.IO) { MediaStorage.streamCacheBytes() + imageCacheBytes(context) } }
    val free = remember(downloads) { DownloadStore.usage()?.second }

    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 24.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp),
    ) {
        item { SubpageTitle("下載與儲存空間", onBack) }
        item { StorageCard(done, free) }
        item {
            Group("下載", "下載的檔案放在 APP 專屬資料夾，解除安裝 APP 時會一起刪除。" + if (downloads.isNotEmpty()) "已有下載內容時不能換位置。" else "") {
                MenuRow(
                    Sym.folderOpen, Tile.SKY, "下載位置",
                    listOfNotNull(StorageLocation.SD_CARD.takeIf { hasSd }?.let { it to "SD 卡" }, StorageLocation.INTERNAL to "內部空間"), location,
                    enabled = downloads.isEmpty(),
                ) { DownloadStore.setLocation(it) }
                RowDivider()
                MenuRow(Sym.download, Tile.SKY, "同時下載", listOf(1, 2, 3, 4, 6).map { it to "$it 首" }, parallel) { DownloadStore.setParallel(it) }
                RowDivider()
                SettingRow(Sym.wifi, Tile.SKY, "只在 Wi‑Fi 下載", trailing = { Toggle(wifiOnly) { DownloadStore.setWifiOnly(it) } }, onClick = null)
                RowDivider()
                val bytes = done.sumOf { it.bytes }
                SettingRow(Sym.downloadDone, Tile.SKY, "已下載", value = if (bytes > 0) formatBytes(bytes) else "無", chevron = true, last = true, onClick = onDownloads)
            }
        }
        item {
            Group("儲存空間", null) {
                SettingRow(Sym.database, Tile.AMBER, "快取", value = formatBytes(cacheBytes), chevron = true, last = true, onClick = onCache)
            }
        }
    }
}

/** 已下載的容量卡（設計稿 Storage Card）：總量、依音質分段的長條、手機剩餘空間。 */
@Composable
private fun StorageCard(done: List<TrackDownload>, free: Long?) {
    val c = VerbatimTheme.colors
    val parts = listOf(
        Triple("Hi-Res", SignalQuality.BIT_PERFECT.color, done.filter { tierOf(it) == 0 }.sumOf { it.bytes }),
        Triple("CD 品質", SignalQuality.LOSSLESS.color, done.filter { tierOf(it) == 1 }.sumOf { it.bytes }),
        Triple("有損", SignalQuality.HIGH_QUALITY.color, done.filter { tierOf(it) == 2 }.sumOf { it.bytes }),
    )
    val total = parts.sumOf { it.third }
    val scale = (total + (free ?: 0)).coerceAtLeast(1)
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(c.field).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
            Text(if (total > 0) formatBytes(total) else "還沒有下載", style = VerbatimTheme.type.title.copy(fontSize = 26.sp, letterSpacing = 0.sp), color = c.textPrimary, modifier = Modifier.weight(1f))
            free?.let { Text("手機剩餘 ${formatBytes(it)}", style = VerbatimTheme.type.caption, color = c.textSecondary) }
        }
        BoxWithConstraints(Modifier.fillMaxWidth().height(10.dp).clip(RoundedCornerShape(5.dp)).background(c.overlayStrong)) {
            val full = maxWidth
            Row(Modifier.fillMaxHeight()) {
                parts.forEach { (_, color, bytes) -> if (bytes > 0) Box(Modifier.width(full * (bytes.toFloat() / scale)).fillMaxHeight().background(color)) }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            parts.filter { it.third > 0 }.forEach { (label, color, bytes) ->
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                    Box(Modifier.size(7.dp).clip(CircleShape).background(color))
                    Text("$label ${formatBytes(bytes)}", style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = c.textSecondary)
                }
            }
        }
    }
}

private val LOSSLESS = setOf("flac", "alac", "wav", "aif", "aiff", "ape", "wv", "dsf", "dff")

/** 0 = Hi-Res（無損且超過 16-bit／48 kHz），1 = CD 品質無損，2 = 有損。 */
private fun tierOf(t: TrackDownload): Int {
    val s = t.meta.song
    if (s.suffix?.lowercase() !in LOSSLESS) return 2
    return if ((s.bitDepth ?: 16) > 16 || (s.samplingRate ?: 44100) > 48000) 0 else 1
}

// MARK: 快取（設計稿 15c）

@Composable
fun CacheScreen(bottomInset: Dp, onBack: () -> Unit) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var version by remember { mutableIntStateOf(0) }
    val stream by produceState(0L, version) { value = withContext(Dispatchers.IO) { MediaStorage.streamCacheBytes() } }
    val images by produceState(0L, version) { value = withContext(Dispatchers.IO) { imageCacheBytes(context) } }
    val downloaded = DownloadStore.downloads.collectAsStateWithLifecycle().value.values.filter { it.completed }.sumOf { it.bytes }

    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 24.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp),
    ) {
        item { SubpageTitle("快取", onBack) }
        item {
            Column(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(c.field).padding(16.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(formatBytes(stream + images), style = VerbatimTheme.type.title.copy(fontSize = 26.sp, letterSpacing = 0.sp), color = c.textPrimary)
                Text(if (downloaded > 0) "不含已下載的 ${formatBytes(downloaded)}" else "不含已下載的歌", style = VerbatimTheme.type.caption, color = c.textSecondary)
            }
        }
        item {
            Group("音樂", "串流暫存是聽過的歌，再聽時不必重新下載；「已下載」的歌不在這裡。") {
                SettingRow(null, null, "串流暫存音檔", value = formatBytes(stream), trailing = {
                    ClearButton { scope.launch { withContext(Dispatchers.IO) { MediaStorage.clearStreamCache() }; version++ } }
                }, onClick = null)
                RowDivider()
                SettingRow(null, null, "暫存上限", value = formatBytes(MediaStorage.STREAM_CACHE_BYTES), last = true, onClick = null)
            }
        }
        item {
            Group("圖片", "封面與藝人照片，清除後會在需要時重新下載。") {
                SettingRow(null, null, "封面與照片", value = formatBytes(images), last = true, trailing = {
                    ClearButton {
                        scope.launch {
                            withContext(Dispatchers.IO) { SingletonImageLoader.get(context).diskCache?.clear() }
                            SingletonImageLoader.get(context).memoryCache?.clear()
                            version++
                        }
                    }
                }, onClick = null)
            }
        }
    }
}

@Composable
private fun ClearButton(onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    Text(
        "清除", style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = VerbatimTheme.colors.danger,
        modifier = Modifier.clip(RoundedCornerShape(50)).quietClickable(onClick).background(c.field).padding(horizontal = 12.dp, vertical = 5.dp),
    )
}

private fun imageCacheBytes(context: android.content.Context): Long = runCatching {
    SingletonImageLoader.get(context).diskCache?.size ?: 0L
}.getOrDefault(0L)

private fun khz(rate: Int): String {
    val k = rate / 1000.0
    return if (k % 1.0 == 0.0) k.toInt().toString() else "%.1f".format(k)
}
