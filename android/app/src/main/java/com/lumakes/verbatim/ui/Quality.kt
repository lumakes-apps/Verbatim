package com.lumakes.verbatim.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.graphics.Color
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.lumakes.verbatim.playback.BitExactEvaluator
import com.lumakes.verbatim.playback.PlayerHolder
import com.lumakes.verbatim.playback.Queue
import com.lumakes.verbatim.playback.RemoteMacPlayer
import com.lumakes.verbatim.playback.UsbDac
import com.lumakes.verbatim.playback.usb.UsbExclusive
import com.lumakes.verbatim.ui.theme.SignalQuality

data class QualityInfo(val title: String, val color: Color, val explanation: String? = null)

private val LOSSY = listOf("MP3", "AAC", "M4A", "OGG", "OPUS", "WMA")

/**
 * 目前這首歌的訊號路徑等級（與 Mac 版同一套燈號）。
 * 遙控 Mac 時用 Mac 算好的結果；手機自己播時看 APP → AudioTrack 這一段有沒有動到資料。
 */
@Composable
fun rememberQuality(state: PlayerUiState): QualityInfo? {
    val extras = state.item?.mediaMetadata?.extras ?: return null
    extras.getString(RemoteMacPlayer.EXTRA_QUALITY)?.let { title ->
        val color = extras.getString(RemoteMacPlayer.EXTRA_QUALITY_COLOR)?.let(::parseHex) ?: SignalQuality.LOSSLESS.color
        return QualityInfo(title, color, SignalQuality.entries.firstOrNull { it.color == color }?.explanation)
    }
    val snapshot by PlayerHolder.inspector.snapshot.collectAsStateWithLifecycle()
    val dac by UsbDac.status.collectAsStateWithLifecycle()
    val exclusive by UsbExclusive.active.collectAsStateWithLifecycle()
    val format = extras.getString(Queue.EXTRA_FORMAT)
    val tier = signalTier(format, snapshot.result, dac, exclusive)
    val reason = limitingReasons(format, snapshot.result, dac, exclusive)
    return QualityInfo(tier.title, tier.color, reason ?: tier.explanation)
}

/** 沿用評等的依據。沒有讀值時不推測裝置做了什麼。 */
internal fun limitingReasons(
    format: String?,
    result: BitExactEvaluator.Result?,
    dac: UsbDac.Status?,
    exclusive: UsbExclusive.Active?,
): String? {
    val codec = LOSSY.firstOrNull { format?.startsWith(it) == true }
    val reasons = buildList {
        // 容器名稱本身不足以判斷內容的壓縮格式。
        if (codec != null && codec != "M4A" && codec != "OGG") add("來源 · $codec 是有損格式")
        if (exclusive != null) {
            if (!exclusive.exact) add("USB 輸出 · 從 ${exclusive.sourceBits} 位元截短至 ${exclusive.bitDepth} 位元")
        } else {
            if (result?.verdict == BitExactEvaluator.Verdict.DEGRADED) {
                result.reasons.forEach { add("處理 · $it") }
            }
            if (dac?.applied?.clockFault == true) add("USB 輸出 · 播放速度異常，已改由系統轉換取樣率")
            else if (dac?.applied?.matched == false) add("USB 輸出 · DAC 不支援來源取樣率，已改由系統轉換")
            if (dac != null && !dac.volumeAtMax) add("USB 輸出 · 手機音量未開到最大，系統會調整音量")
        }
    }
    return reasons.takeIf { it.isNotEmpty() }?.joinToString("\n")
}

/** 不依賴 Compose 的等級計算（桌面小工具也用）。 */
fun signalTier(
    format: String?,
    result: BitExactEvaluator.Result?,
    d: UsbDac.Status?,
    x: UsbExclusive.Active?,
): SignalQuality {
    val lossy = format != null && LOSSY.any { format.startsWith(it) }
    return when {
        lossy -> SignalQuality.LOW_QUALITY
        // 自定義核心：Verbatim USB 驅動直接送到 DAC，不經過 Android
        x != null -> if (x.exact) SignalQuality.BIT_PERFECT else SignalQuality.HIGH_QUALITY
        result == null -> SignalQuality.LOSSLESS
        // 接 USB DAC：APP 端完全沒動，但系統那段有改到 → 不能算 Bit-perfect
        result.verdict == BitExactEvaluator.Verdict.BIT_EXACT && d != null && !d.exact ->
            if (d.applied?.matched == true && !d.volumeAtMax) SignalQuality.ENHANCED else SignalQuality.HIGH_QUALITY
        result.verdict == BitExactEvaluator.Verdict.BIT_EXACT -> SignalQuality.BIT_PERFECT
        result.verdict == BitExactEvaluator.Verdict.DEGRADED && result.reasons.all { it.startsWith("軟體音量") } -> SignalQuality.ENHANCED
        result.verdict == BitExactEvaluator.Verdict.DEGRADED -> SignalQuality.HIGH_QUALITY
        else -> SignalQuality.LOSSLESS
    }
}

private fun parseHex(hex: String): Color? = runCatching { Color(android.graphics.Color.parseColor(hex)) }.getOrNull()
