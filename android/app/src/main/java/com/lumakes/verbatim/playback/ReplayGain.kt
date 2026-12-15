package com.lumakes.verbatim.playback

import kotlin.math.log10
import kotlin.math.min
import kotlin.math.pow

enum class OutputMode { BIT_EXACT, NORMAL }

/** 播放核心：OFFICIAL = Android 音訊；CUSTOM = Verbatim USB 驅動（USB 獨占）。 */
enum class PlaybackEngine { OFFICIAL, CUSTOM }

enum class ReplayGainMode { OFF, TRACK, ALBUM }

object ReplayGain {
    /**
     * 回傳要套用的播放器音量（線性，0..1）。
     * - Bit-exact 模式或 ReplayGain 關閉：1.0（完全不動）
     * - 只做衰減：AudioTrack.setVolume 上限是 1.0，正增益無法放大，夾在 1.0
     * - peak 保護：音量不超過 1/peak，避免套用後超過滿刻度
     * - 專輯模式缺 albumGain 時退回單曲增益
     */
    fun volume(
        outputMode: OutputMode,
        mode: ReplayGainMode,
        trackGain: Float?,
        trackPeak: Float?,
        albumGain: Float?,
        albumPeak: Float?,
    ): Float {
        if (outputMode == OutputMode.BIT_EXACT || mode == ReplayGainMode.OFF) return 1f
        val (gain, peak) = when (mode) {
            ReplayGainMode.ALBUM -> if (albumGain != null) albumGain to albumPeak else trackGain to trackPeak
            else -> trackGain to trackPeak
        }
        if (gain == null) return 1f
        var v = 10.0.pow(gain / 20.0)
        if (peak != null && peak > 0f) v = min(v, 1.0 / peak)
        return min(v, 1.0).toFloat()
    }

    fun toDb(volume: Float): Double = 20 * log10(volume.toDouble())
}
