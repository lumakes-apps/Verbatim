package com.lumakes.verbatim.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import com.lumakes.verbatim.playback.OutputInspector
import com.lumakes.verbatim.playback.OutputSnapshot
import com.lumakes.verbatim.playback.PlayerHolder
import com.lumakes.verbatim.playback.Queue
import com.lumakes.verbatim.playback.UsbDac
import com.lumakes.verbatim.playback.usb.UsbExclusive
import com.lumakes.verbatim.ui.theme.SignalQuality
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.weight
import kotlinx.coroutines.flow.MutableStateFlow
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.concurrent.thread

/** 診斷工具的狀態放在 App 層級：離開這頁再回來，上次結果還在。 */
private object Diagnostics {
    val last = MutableStateFlow<ProbeReport?>(null)
    /** 正在跑的檢查名稱；null = 沒有在跑 */
    val busy = MutableStateFlow<String?>(null)
    private val main = Handler(Looper.getMainLooper())

    fun run(context: Context, title: String, pause: Boolean, work: () -> ProbeReport) = start(context, title, pause) { done ->
        thread(name = "diagnostics") { done(runCatching(work).getOrElse { ProbeReport.plain(title, listOf("錯誤：${it.message}")) }) }
    }

    /** [begin] 結束時呼叫 done（任何執行緒都可以）。 */
    fun start(context: Context, title: String, pause: Boolean, begin: (done: (ProbeReport) -> Unit) -> Unit) {
        if (busy.value != null) return
        if (pause) PlayerHolder.get(context).pause()
        busy.value = title
        val t0 = System.currentTimeMillis()
        begin { r -> main.post { last.value = r.copy(at = System.currentTimeMillis(), tookMs = System.currentTimeMillis() - t0); busy.value = null } }
    }
}

private val RED = Color(0xFFE5484D)
private val GREEN = Color(0xFF1F9D6B)
private val USB_TYPES = setOf(AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_ACCESSORY)

/** 診斷工具（設計稿 15g）：目前訊號、USB DAC 檢查、上次結果、解碼與輸出。 */
@Composable
fun ProbeScreen(bottomInset: Dp, onBack: () -> Unit) {
    val context = LocalContext.current
    val c = VerbatimTheme.colors
    val snapshot by PlayerHolder.inspector.snapshot.collectAsStateWithLifecycle()
    val player = remember { PlayerHolder.get(context) }
    val ui by rememberPlayerUiState(player)
    val dac by UsbDac.status.collectAsStateWithLifecycle()
    val exclusive by UsbExclusive.active.collectAsStateWithLifecycle()
    val volume by UsbExclusive.volume.collectAsStateWithLifecycle()
    val last by Diagnostics.last.collectAsStateWithLifecycle()
    val busy by Diagnostics.busy.collectAsStateWithLifecycle()
    val pickFile = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri -> if (uri != null) playLocal(context, uri) }

    val signal = signalOf(ui.item, snapshot, dac, exclusive, volume)
    val usbDevice = remember(dac?.name) { usbOutput(context) }

    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 24.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp),
    ) {
        item {
            SubpageTitle("診斷工具", onBack) {
                GlassIconButton(Sym.copy, "複製診斷報告", size = 20.dp) {
                    val text = listOfNotNull(signal.text(), usbDevice?.let { dacSummary(it) }, last?.text()).joinToString("\n\n")
                    context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Verbatim 診斷", text))
                }
            }
        }
        item { SignalCard(signal) }
        item {
            Group("USB DAC", "「試開」與「靜音測試」只送靜音，會先暫停播放；測試時其他 App 暫時沒有聲音。") {
                if (usbDevice != null) DacInfo(usbDevice, volume) else
                    SettingRow(Sym.usbOff, Tile.GRAY, "沒有接 USB DAC", sub = "接上 DAC 後，這裡會顯示型號與支援的格式", onClick = null)
                RowDivider()
                TestRow(Sym.search, "偵測 DAC 格式", "Android 回報的取樣率與位元深度", busy) {
                    Diagnostics.run(context, "偵測 DAC 格式", pause = false) { ProbeReport.plain("偵測 DAC 格式", UsbDacProbe.describe(context)) }
                }
                RowDivider()
                TestRow(Sym.verified, "試開 Bit-perfect", "每個取樣率送靜音，確認能不能直通", busy) {
                    Diagnostics.run(context, "試開 Bit-perfect", pause = true) { UsbDacProbe.tryBitPerfect(context) }
                }
                RowDivider()
                TestRow(Sym.tune, "混音器取樣率", "Android 混音器實際用的格式與速度", busy) {
                    Diagnostics.run(context, "混音器取樣率", pause = true) { UsbDacProbe.tryMixerRates(context) }
                }
                RowDivider()
                TestRow(Sym.memory, "讀取 USB 描述元", "獨占模式用的時脈、端點與回饋格式", busy) {
                    Diagnostics.start(context, "讀取 USB 描述元", pause = false) { done ->
                        UsbExclusiveProbe.run(context) { done(ProbeReport.plain("讀取 USB 描述元", it)) }
                    }
                }
                RowDivider()
                TestRow(Sym.timer, "獨占靜音測試", "接管 DAC 30 秒，量測實際播放速度", busy) {
                    Diagnostics.start(context, "獨占靜音測試", pause = true) { done ->
                        UsbExclusiveProbe.silenceTest(context, rate = 44100, bits = 24, seconds = 30) { done(ProbeReport.plain("獨占靜音測試（44.1 kHz · 24-bit）", it)) }
                    }
                }
                RowDivider()
                TestRow(Sym.restartAlt, "重新實測 DAC 速度", "清除記錄的取樣率問題，下次播放重測", busy, tile = Tile.RED) {
                    Diagnostics.run(context, "重新實測 DAC 速度", pause = false) {
                        UsbDac.forgetFaults()
                        ProbeReport.plain("重新實測 DAC 速度", listOf("已清除：下次播放會重新實測每個取樣率"))
                    }
                }
            }
        }
        if (busy != null || last != null) item { ResultCard(last, busy) }
        item { DecodeGroup(onPickFile = { pickFile.launch(arrayOf("audio/*")) }) }
    }
}

/** 目前訊號：等級＋三段路徑（來源 → 解碼 → 輸出）。 */
private class Signal(val tier: SignalQuality?, val steps: List<Pair<String, String>>, val note: String?) {
    fun text() = buildString {
        appendLine("■ 目前訊號：${tier?.title ?: "沒有播放"}")
        if (steps.isNotEmpty()) appendLine(steps.joinToString(" → ") { "${it.first} ${it.second}" })
        note?.let { appendLine(it) }
    }.trimEnd()
}

private fun signalOf(item: MediaItem?, s: OutputSnapshot, dac: UsbDac.Status?, x: UsbExclusive.Active?, vol: UsbExclusive.Volume?): Signal {
    val out = s.output
    if (item == null || out == null) return Signal(null, emptyList(), null)
    val format = item.mediaMetadata.extras?.getString(Queue.EXTRA_FORMAT)
    val src = s.source
    val source = format ?: listOfNotNull(
        src?.mimeType?.substringAfter('/')?.uppercase(),
        src?.let { "${it.bitDepth ?: "?"}/${it.sampleRate?.let(::khz) ?: "?"}" },
    ).joinToString(" ")
    val decode = (if (out.offload) "Offload" else decodeName(out.encoding)) + " · ${khz(out.sampleRate)}k"
    val output = when {
        x != null -> "USB 獨占" to "${x.bitDepth}/${khz(x.sampleRate)}"
        dac != null -> "USB DAC" to (dac.applied?.let { "${it.bitDepth}/${khz(it.sampleRate)}" } ?: "系統決定")
        else -> "手機" to "${khz(out.sampleRate)} kHz"
    }
    val tier = signalTier(format, s.result, dac, x)
    val volumeNote = when {
        x != null && vol != null -> "音量交給 DAC（%.0f dB）".format(vol.db)
        s.volume < 1f -> "播放器音量 ${(s.volume * 100).toInt()}%"
        else -> null
    }
    val note = listOfNotNull(item.mediaMetadata.title?.let { "正在播放「$it」" }, volumeNote).joinToString(" · ").ifEmpty { null }
    return Signal(tier, listOf("來源" to source, "解碼" to decode, output), note)
}

private fun decodeName(encoding: Int) = when (encoding) {
    C.ENCODING_PCM_16BIT -> "Int16"
    C.ENCODING_PCM_24BIT -> "Int24"
    C.ENCODING_PCM_32BIT -> "Int32"
    C.ENCODING_PCM_FLOAT -> "Float"
    else -> "PCM"
}

private fun khz(rate: Int): String = if (rate % 1000 == 0) "${rate / 1000}" else "%.1f".format(rate / 1000.0)

@Composable
private fun SignalCard(s: Signal) {
    val c = VerbatimTheme.colors
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(c.field).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Box(Modifier.size(12.dp).clip(CircleShape).background(s.tier?.color ?: c.textTertiary))
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(s.tier?.title ?: "沒有播放", style = VerbatimTheme.type.title.copy(fontSize = 22.sp), color = c.textPrimary)
                Text(s.tier?.explanation ?: "播放一首歌後，這裡會顯示訊號從來源到輸出的路徑。", style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = c.textSecondary)
            }
        }
        if (s.steps.isNotEmpty()) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            s.steps.forEachIndexed { i, (label, value) ->
                if (i > 0) Symbol(Sym.arrowForward, 16.dp, tint = c.textTertiary)
                Column(
                    Modifier.weight(1f).clip(RoundedCornerShape(12.dp)).background(c.surface).padding(horizontal = 10.dp, vertical = 8.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(label, style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = c.textTertiary, maxLines = 1)
                    Text(value, style = VerbatimTheme.mono.copy(fontSize = 12.sp), color = c.textPrimary, maxLines = 1)
                }
            }
        }
        s.note?.let { Text(it, style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = c.textTertiary, maxLines = 2) }
    }
}

private fun usbOutput(context: Context): AudioDeviceInfo? =
    context.getSystemService(AudioManager::class.java).getDevices(AudioManager.GET_DEVICES_OUTPUTS).firstOrNull { it.type in USB_TYPES }

private fun ratesOf(d: AudioDeviceInfo): Set<Int> = (d.sampleRates.toList() + d.audioProfiles.flatMap { it.sampleRates.toList() }).toSet()
private fun depthsOf(d: AudioDeviceInfo): Set<String> = (d.encodings.toList() + d.audioProfiles.map { it.format }).mapNotNull {
    when (it) {
        AudioFormat.ENCODING_PCM_16BIT -> "16-bit"
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> "24-bit"
        AudioFormat.ENCODING_PCM_32BIT -> "32-bit"
        AudioFormat.ENCODING_PCM_FLOAT -> "Float"
        else -> null
    }
}.toSet()

private fun dacMeta(vol: UsbExclusive.Volume?): String = listOfNotNull(
    UsbExclusive.findDac()?.let { "%04x:%04x".format(it.vendorId, it.productId) },
    vol?.let { "硬體音量 %.0f ~ %.0f dB".format(it.minDb, it.maxDb) },
).joinToString(" · ")

private fun dacSummary(d: AudioDeviceInfo): String = buildString {
    appendLine("■ USB DAC：${d.productName}")
    val rates = ratesOf(d)
    appendLine("取樣率：" + if (rates.isEmpty()) "任意" else rates.sorted().joinToString(" ") { khz(it) })
    append("位元深度：" + depthsOf(d).ifEmpty { setOf("任意") }.joinToString(" "))
}

private val STANDARD_RATES = listOf(44_100, 48_000, 88_200, 96_000, 176_400, 192_000)

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DacInfo(d: AudioDeviceInfo, vol: UsbExclusive.Volume?) {
    val c = VerbatimTheme.colors
    val rates = remember(d) { ratesOf(d) }
    val depths = remember(d) { depthsOf(d) }
    Column(Modifier.fillMaxWidth().padding(top = 14.dp, bottom = 14.dp, end = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.size(30.dp).clip(RoundedCornerShape(8.dp)).background(Tile.LAVENDER.bg), contentAlignment = Alignment.Center) {
                Symbol(Sym.usb, 18.dp, tint = Color(0xFF3A1424))
            }
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(d.productName.toString(), style = VerbatimTheme.type.body.copy(fontSize = 16.sp).weight(600), color = c.textPrimary)
                dacMeta(vol).takeIf { it.isNotEmpty() }?.let { Text(it, style = VerbatimTheme.mono, color = c.textSecondary) }
            }
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (rates.isEmpty()) Chip("任意取樣率", true)
            else (STANDARD_RATES + rates.filter { it !in STANDARD_RATES }.sorted()).forEach { Chip(khz(it), it in rates) }
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            if (depths.isEmpty()) Chip("任意位元深度", true)
            else (listOf("16-bit", "24-bit", "32-bit") + depths.filter { it == "Float" }).forEach { Chip(it, it in depths) }
        }
    }
}

@Composable
private fun Chip(label: String, on: Boolean) {
    val c = VerbatimTheme.colors
    val shape = RoundedCornerShape(8.dp)
    Text(
        label, style = VerbatimTheme.mono, color = if (on) c.textPrimary else c.textTertiary,
        modifier = Modifier.clip(shape).then(if (on) Modifier.background(c.field) else Modifier.border(1.dp, c.separator, shape))
            .padding(horizontal = 9.dp, vertical = 4.dp),
    )
}

/** 一個檢查：圖示、名稱、說明、右邊「執行」。 */
@Composable
private fun TestRow(icon: String, title: String, sub: String, busy: String?, tile: Tile = Tile.LAVENDER, onRun: () -> Unit) {
    val c = VerbatimTheme.colors
    val running = busy == title
    val enabled = busy == null
    SettingRow(icon, tile, title, sub = sub, onClick = if (enabled) onRun else null, trailing = {
        Text(
            if (running) "執行中…" else "執行",
            style = VerbatimTheme.type.caption.copy(fontSize = 13.sp).weight(600),
            color = if (enabled || running) c.accent else c.textTertiary,
            modifier = Modifier.clip(RoundedCornerShape(50)).background(c.field).padding(horizontal = 12.dp, vertical = 5.dp),
        )
    })
}

@Composable
private fun ResultCard(r: ProbeReport?, busy: String?) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(c.surface).border(1.dp, c.separator, RoundedCornerShape(16.dp)).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(busy ?: r?.title ?: "", style = VerbatimTheme.type.headline, color = c.textPrimary, modifier = Modifier.weight(1f), maxLines = 1)
            if (busy == null && r != null) {
                Text(
                    SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(r.at)) + " · ${(r.tookMs + 500) / 1000} 秒",
                    style = VerbatimTheme.mono, color = c.textTertiary,
                )
                Box(Modifier.size(28.dp).clip(CircleShape).quietClickable {
                    context.getSystemService(ClipboardManager::class.java).setPrimaryClip(ClipData.newPlainText("Verbatim 診斷", r.text()))
                }, contentAlignment = Alignment.Center) { Symbol(Sym.copy, 18.dp, tint = c.textSecondary) }
            }
        }
        if (busy != null) {
            Text("測試中…（只送靜音，請稍候）", style = VerbatimTheme.type.caption, color = c.textSecondary)
            return@Column
        }
        if (r == null) return@Column
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(c.field).padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            r.lines.forEach { line ->
                if (line.result.isEmpty()) Text(line.label, style = VerbatimTheme.mono.copy(fontSize = 12.sp), color = c.textSecondary)
                else Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(line.label, style = VerbatimTheme.mono.copy(fontSize = 12.sp), color = c.textSecondary, modifier = Modifier.weight(1f))
                    Text(
                        line.result, style = VerbatimTheme.mono.copy(fontSize = 12.sp), textAlign = TextAlign.End,
                        color = when (line.ok) { true -> GREEN; false -> RED; null -> c.textTertiary },
                    )
                }
            }
        }
        r.hint?.let { Text("建議：$it", style = VerbatimTheme.type.caption.copy(lineHeight = 17.sp), color = c.textSecondary) }
    }
}

@Composable
private fun DecodeGroup(onPickFile: () -> Unit) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    val decoders = remember { losslessAudioDecoders() }
    val offload = remember { probePcmOffload(context) }
    val offloadOk = offload.any { !it.endsWith("NOT_SUPPORTED") }
    var showDecoders by remember { mutableStateOf(false) }
    var showOffload by remember { mutableStateOf(false) }
    Group("解碼與輸出", null) {
        SettingRow(Sym.audioFile, Tile.SKY, "播放本機檔案", sub = "不經伺服器，直接檢查解碼與輸出", chevron = true, onClick = onPickFile)
        RowDivider()
        SettingRow(Sym.developerBoard, Tile.SKY, "無損解碼器", value = "${decoders.size} 個", trailing = {
            Symbol(if (showDecoders) Sym.keyboardArrowUp else Sym.keyboardArrowDown, 20.dp, tint = c.textTertiary)
        }, onClick = { showDecoders = !showDecoders })
        if (showDecoders) MonoLines(decoders.map { d ->
            "${d.name}  ${d.mimeTypes.joinToString { it.substringAfter('/') }}  ≤ ${d.maxSampleRate?.let { khz(it) } ?: "?"} kHz${if (d.hardware) "  HW" else ""}"
        }.ifEmpty { listOf("（找不到）") })
        RowDivider()
        SettingRow(Sym.bolt, Tile.SKY, "PCM Offload", value = if (offloadOk) "支援" else "不支援", trailing = {
            Symbol(if (showOffload) Sym.keyboardArrowUp else Sym.keyboardArrowDown, 20.dp, tint = c.textTertiary)
        }, onClick = { showOffload = !showOffload })
        if (showOffload) MonoLines(offload)
        RowDivider()
        Column(Modifier.fillMaxWidth().padding(top = 14.dp, bottom = 14.dp, end = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.size(30.dp).clip(RoundedCornerShape(8.dp)).background(Tile.SKY.bg), contentAlignment = Alignment.Center) {
                    Symbol(Sym.graphicEq, 18.dp, tint = Color(0xFF3A1424))
                }
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text("測試音", style = VerbatimTheme.type.body.copy(fontSize = 16.sp), color = c.textPrimary)
                    Text("440 Hz 小音量正弦波（96 kHz、6 秒），用指定格式直接送給系統", style = VerbatimTheme.type.caption, color = c.textSecondary)
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutputFormatExperiment.Format.entries.forEach { f ->
                    Box(
                        Modifier.weight(1f).height(36.dp).clip(RoundedCornerShape(10.dp)).background(c.field).quietClickable {
                            PlayerHolder.get(context).pause()
                            OutputFormatExperiment.play(f)
                        },
                        contentAlignment = Alignment.Center,
                    ) { Text(f.label, style = VerbatimTheme.mono.copy(fontSize = 13.sp), color = c.textPrimary) }
                }
            }
        }
    }
}

@Composable
private fun MonoLines(lines: List<String>) {
    val c = VerbatimTheme.colors
    Column(
        Modifier.fillMaxWidth().padding(end = 16.dp, bottom = 12.dp).clip(RoundedCornerShape(10.dp)).background(c.field).padding(12.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) { lines.forEach { Text(it, style = VerbatimTheme.mono.copy(fontSize = 11.sp), color = c.textSecondary) } }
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
