package com.lumakes.verbatim.ui

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Bundle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import com.lumakes.verbatim.playback.BitExactEvaluator
import com.lumakes.verbatim.playback.OutputInspector
import com.lumakes.verbatim.playback.OutputSnapshot
import com.lumakes.verbatim.playback.PlayerHolder
import com.lumakes.verbatim.ui.theme.VerbatimTheme

/** 設定與診斷：伺服器資訊、登出、輸出鏈路檢查（Phase 0 探測工具保留在這裡）。 */
@Composable
fun ProbeScreen(onBack: () -> Unit) {
    val context = LocalContext.current
    val c = VerbatimTheme.colors
    val snapshot by PlayerHolder.inspector.snapshot.collectAsStateWithLifecycle()
    var decoders by remember { mutableStateOf<List<AudioDecoder>?>(null) }
    var offload by remember { mutableStateOf<List<String>?>(null) }
    var usbDac by remember { mutableStateOf<List<String>?>(null) }
    var usbBusy by remember { mutableStateOf(false) }
    val pickFile = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) playLocal(context, uri)
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize().background(c.bg).statusBarsPadding(),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 0.dp, bottom = 180.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item { SubpageTitle("診斷工具", onBack) }
        item { Text("Bit-perfect 檢查", style = VerbatimTheme.type.sectionTitle, color = c.textPrimary) }
        item { PlaybackSettingsSection() }
        item { Text("USB DAC", style = VerbatimTheme.type.sectionTitle, color = c.textPrimary) }
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(enabled = !usbBusy, onClick = { usbDac = UsbDacProbe.describe(context) }) { Text("偵測 DAC 格式") }
                OutlinedButton(enabled = !usbBusy, onClick = {
                    PlayerHolder.get(context).pause()
                    usbBusy = true
                    usbDac = listOf("測試中…（只送靜音）")
                    Thread {
                        val r = UsbDacProbe.describe(context) + "" + UsbDacProbe.tryBitPerfect(context)
                        android.os.Handler(android.os.Looper.getMainLooper()).post { usbDac = r; usbBusy = false }
                    }.start()
                }) { Text("試開 Bit-perfect") }
                OutlinedButton(enabled = !usbBusy, onClick = {
                    PlayerHolder.get(context).pause()
                    usbBusy = true
                    usbDac = listOf("測試中…（只送靜音）")
                    Thread {
                        val r = UsbDacProbe.tryMixerRates(context)
                        android.os.Handler(android.os.Looper.getMainLooper()).post { usbDac = r; usbBusy = false }
                    }.start()
                }) { Text("混音器取樣率") }
            }
        }
        item {
            OutlinedButton(enabled = !usbBusy, onClick = {
                com.lumakes.verbatim.playback.UsbDac.forgetFaults()
                usbDac = listOf("已清除：下次播放會重新實測每個取樣率")
            }) { Text("重新實測 DAC 速度") }
        }
        item {
            OutlinedButton(enabled = !usbBusy, onClick = {
                usbBusy = true
                usbDac = listOf("讀取中…（只讀描述元，不送聲音）")
                UsbExclusiveProbe.run(context) { usbDac = it; usbBusy = false }
            }) { Text("USB 獨占：讀取 DAC 描述元") }
        }
        item {
            OutlinedButton(enabled = !usbBusy, onClick = {
                PlayerHolder.get(context).pause()
                usbBusy = true
                usbDac = listOf("測試中…（接管 DAC 約 30 秒，只送靜音；期間其他 App 沒聲音）")
                UsbExclusiveProbe.silenceTest(context, rate = 44100, bits = 24, seconds = 30) { usbDac = it; usbBusy = false }
            }) { Text("USB 獨占：44.1k 送靜音 30 秒") }
        }
        item {
            val engine by com.lumakes.verbatim.data.PlaybackSettings.engine.collectAsState()
            val custom = engine == com.lumakes.verbatim.playback.PlaybackEngine.CUSTOM
            OutlinedButton(enabled = !usbBusy, onClick = {
                val next = if (custom) com.lumakes.verbatim.playback.PlaybackEngine.OFFICIAL else com.lumakes.verbatim.playback.PlaybackEngine.CUSTOM
                if (next == com.lumakes.verbatim.playback.PlaybackEngine.CUSTOM) com.lumakes.verbatim.playback.usb.UsbExclusive.requestPermission(context)
                com.lumakes.verbatim.data.PlaybackSettings.setEngine(next)
                com.lumakes.verbatim.playback.usb.UsbExclusive.reopenOutput?.invoke() // 重開輸出，馬上換核心
                usbDac = listOf("播放核心：" + if (next == com.lumakes.verbatim.playback.PlaybackEngine.CUSTOM) "自定義（Verbatim USB，測試中）" else "官方（Android 音訊）")
            }) { Text(if (custom) "播放核心：自定義（測試）→ 改回官方" else "播放核心：官方 → 改用自定義（測試）") }
        }
        usbDac?.let { lines -> item { Column { lines.forEach { Text(it, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall, color = c.textSecondary) } } } }
        item { Text("輸出鏈路", style = VerbatimTheme.type.sectionTitle, color = c.textPrimary) }
        item { OutputPanel(snapshot) }
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { pickFile.launch(arrayOf("audio/*")) }) { Text("播放本機檔案") }
                OutlinedButton(onClick = { decoders = losslessAudioDecoders() }) { Text("列出解碼器") }
            }
        }
        item {
            OutlinedButton(onClick = {
                offload = probePcmOffload(context).also { it.forEach { line -> android.util.Log.i("LosslessOffload", line) } }
            }) { Text("查詢 PCM Offload 支援") }
        }
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutputFormatExperiment.Format.entries.forEach { f ->
                    OutlinedButton(onClick = {
                        PlayerHolder.get(context).pause()
                        OutputFormatExperiment.play(f)
                    }) { Text("測試音 ${f.label}") }
                }
            }
        }
        offload?.let { lines -> item { Column { lines.forEach { Text(it, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall, color = c.textSecondary) } } } }
        item { HorizontalDivider(color = c.separator) }
        item { Text("A/B 實驗：Int32 vs Float", style = VerbatimTheme.type.sectionTitle, color = c.textPrimary) }
        item { AbPanel() }
        decoders?.let { list ->
            item {
                Column {
                    Text("無損解碼器", fontWeight = FontWeight.SemiBold, color = c.textPrimary)
                    if (list.isEmpty()) Text("（找不到）", color = c.textSecondary)
                    list.forEach { d ->
                        Text(
                            "${d.name}  ${d.mimeTypes.joinToString()}  max ${d.maxSampleRate ?: "?"} Hz${if (d.hardware) "  HW" else ""}",
                            fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall, color = c.textSecondary,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun OutputPanel(snapshot: OutputSnapshot) {
    val c = VerbatimTheme.colors
    val src = snapshot.source
    val out = snapshot.output
    val result = snapshot.result
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text("來源：" + (src?.let { "${it.mimeType} · ${it.bitDepth ?: "?"}-bit · ${it.sampleRate ?: "?"} Hz · ${it.channels ?: "?"}ch" } ?: "—"),
            fontFamily = FontFamily.Monospace, color = c.textPrimary)
        Text("AudioTrack：" + (out?.let { "${BitExactEvaluator.encodingName(it.encoding)} · ${it.sampleRate} Hz${if (it.offload) " · offload" else ""}" } ?: "—"),
            fontFamily = FontFamily.Monospace, color = c.textPrimary)
        if (result != null) {
            val (label, color) = when (result.verdict) {
                BitExactEvaluator.Verdict.BIT_EXACT -> "APP 端 Bit-exact ✓" to c.ok
                BitExactEvaluator.Verdict.DEGRADED -> "APP 端有改動資料 ✗" to MaterialTheme.colorScheme.error
                BitExactEvaluator.Verdict.UNKNOWN -> "資訊不足，無法判定" to c.textSecondary
            }
            Text(label, color = color, fontWeight = FontWeight.Bold)
            result.reasons.forEach { Text("・$it", style = VerbatimTheme.type.caption, color = c.textSecondary) }
        }
        Text("系統端請再用 adb shell dumpsys media.audio_flinger 確認", style = VerbatimTheme.type.caption, color = c.textTertiary)
    }
}

internal fun playLocal(context: Context, uri: Uri) {
    val bitDepth = runCatching {
        MediaMetadataRetriever().use { r ->
            r.setDataSource(context, uri)
            r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITS_PER_SAMPLE)?.toIntOrNull()
        }
    }.getOrNull()
    val item = MediaItem.Builder()
        .setUri(uri)
        .setMediaMetadata(
            MediaMetadata.Builder()
                .setTitle(uri.lastPathSegment)
                .setExtras(Bundle().apply { bitDepth?.let { putInt(OutputInspector.EXTRA_BIT_DEPTH, it) } })
                .build(),
        )
        .build()
    PlayerHolder.get(context).run {
        setMediaItem(item)
        prepare()
        play()
    }
}

@Composable
private fun AbPanel() {
    val context = LocalContext.current
    val c = VerbatimTheme.colors
    val ab by AbExperimentPlayer.state.collectAsStateWithLifecycle()
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) AbExperimentPlayer.select(uri)
    }
    fun pauseMain() = PlayerHolder.get(context).pause()
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("同一個檔案、同一個位置，只換送給系統的格式。N7 兩種都走 DIRECT；內建播放器是 OFFLOAD + Int32。",
            style = VerbatimTheme.type.caption, color = c.textSecondary)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            OutlinedButton(onClick = { pick.launch(arrayOf("audio/*")) }) { Text("選擇檔案") }
            OutlinedButton(enabled = ab.playing, onClick = { AbExperimentPlayer.stop() }) { Text("停止") }
        }
        if (ab.uri != null) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { pauseMain(); AbExperimentPlayer.play(context, AbExperimentPlayer.Mode.INT32, blind = false) }) { Text("Int32") }
                OutlinedButton(onClick = { pauseMain(); AbExperimentPlayer.play(context, AbExperimentPlayer.Mode.FLOAT, blind = false) }) { Text("Float") }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(onClick = { pauseMain(); AbExperimentPlayer.startBlind(context) }) { Text("盲測（隨機）") }
                OutlinedButton(enabled = ab.mode != null, onClick = { pauseMain(); AbExperimentPlayer.toggle(context) }) { Text("切換") }
                OutlinedButton(enabled = ab.blind && !ab.revealed, onClick = { AbExperimentPlayer.reveal() }) { Text("揭曉") }
            }
            val modeLabel = when {
                ab.mode == null -> "—"
                ab.blind && !ab.revealed -> "?（盲測中）"
                else -> ab.mode!!.label
            }
            Text("檔案：${ab.uri!!.lastPathSegment?.substringAfterLast('/')}", style = VerbatimTheme.type.caption, color = c.textSecondary)
            Text("${if (ab.playing) "播放中" else "停止"} · 模式：$modeLabel · ${formatDuration(ab.positionMs / 1000)}",
                style = VerbatimTheme.type.body, color = c.textPrimary)
            if (!(ab.blind && !ab.revealed)) ab.info?.let { Text(it, style = VerbatimTheme.type.caption, color = c.textTertiary) }
            ab.error?.let { Text("錯誤：$it", style = VerbatimTheme.type.caption, color = MaterialTheme.colorScheme.error) }
        }
    }
}
