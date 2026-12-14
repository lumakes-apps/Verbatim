package com.lumakes.verbatim.playback

import androidx.media3.common.C

/**
 * 只判斷「APP → AudioTrack」這一段有沒有動到資料。
 * AudioTrack 之後（AudioFlinger / DTA / HAL）要用 `dumpsys media.audio_flinger` 驗證。
 */
object BitExactEvaluator {

    enum class Verdict { BIT_EXACT, DEGRADED, UNKNOWN }

    data class Result(val verdict: Verdict, val reasons: List<String>)

    fun evaluate(
        sourceSampleRate: Int?,
        sourceBitDepth: Int?,
        outputEncoding: Int,
        outputSampleRate: Int,
        offload: Boolean,
        lossySource: Boolean = false,
        sourceChannels: Int? = null,
        outputChannels: Int? = null,
        volume: Float = 1f,
    ): Result {
        val problems = mutableListOf<String>()
        val unknowns = mutableListOf<String>()

        if (offload) problems += "走 offload：由 DSP 解碼，音質取決於韌體"
        if (volume < 1f) problems += "軟體音量 %.1f dB（ReplayGain）".format(20 * kotlin.math.log10(volume.toDouble()))
        // 單聲道複製成雙聲道數值不變；多聲道混成立體聲就改動了資料
        if (sourceChannels != null && outputChannels != null && sourceChannels > 2 && outputChannels < sourceChannels) {
            problems += "多聲道混成立體聲：$sourceChannels → $outputChannels 聲道"
        }

        when {
            sourceSampleRate == null -> unknowns += "不知道來源取樣率"
            sourceSampleRate != outputSampleRate ->
                problems += "取樣率被轉換：$sourceSampleRate → $outputSampleRate Hz"
        }

        val outputBits = losslessCapacityBits(outputEncoding)
        when {
            outputBits == null -> problems += "非線性 PCM 輸出（encoding=$outputEncoding）"
            // MP3 等有損格式沒有固定位元深度，只能確認「解碼結果沒被再加工」
            lossySource -> Unit
            sourceBitDepth == null -> unknowns += "不知道來源位元深度"
            sourceBitDepth > outputBits ->
                problems += "位元深度被截斷：$sourceBitDepth-bit → ${encodingName(outputEncoding)}"
        }

        val verdict = when {
            problems.isNotEmpty() -> Verdict.DEGRADED
            unknowns.isNotEmpty() -> Verdict.UNKNOWN
            else -> Verdict.BIT_EXACT
        }
        return Result(verdict, problems + unknowns)
    }

    /** 這種輸出格式最多能無損容納幾 bit 的整數 PCM。float32 有 24-bit 尾數，可精確表示 int24。 */
    private fun losslessCapacityBits(encoding: Int): Int? = when (encoding) {
        C.ENCODING_PCM_8BIT -> 8
        C.ENCODING_PCM_16BIT -> 16
        C.ENCODING_PCM_24BIT -> 24
        C.ENCODING_PCM_FLOAT -> 24
        C.ENCODING_PCM_32BIT -> 32
        else -> null
    }

    fun encodingName(encoding: Int): String = when (encoding) {
        C.ENCODING_PCM_8BIT -> "PCM 8-bit"
        C.ENCODING_PCM_16BIT -> "PCM 16-bit"
        C.ENCODING_PCM_24BIT -> "PCM 24-bit"
        C.ENCODING_PCM_32BIT -> "PCM 32-bit"
        C.ENCODING_PCM_FLOAT -> "PCM Float"
        else -> "encoding $encoding"
    }
}
