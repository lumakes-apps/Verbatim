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
    val format = extras.getString(Queue.EXTRA_FORMAT)
    val lossy = format != null && LOSSY.any { format.startsWith(it) }
    val result = snapshot.result
    val dac by UsbDac.status.collectAsStateWithLifecycle()
    val exclusive by UsbExclusive.active.collectAsStateWithLifecycle()
    val d = dac
    val x = exclusive
    val tier = when {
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
    return QualityInfo(tier.title, tier.color, tier.explanation)
}

private fun parseHex(hex: String): Color? = runCatching { Color(android.graphics.Color.parseColor(hex)) }.getOrNull()
