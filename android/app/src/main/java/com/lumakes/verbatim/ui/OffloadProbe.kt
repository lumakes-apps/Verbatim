package com.lumakes.verbatim.ui

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager

/** 問系統：用公開 API 要求 PCM offload，各格式／取樣率支援到什麼程度（只查詢，不播放）。 */
@Suppress("UNUSED_PARAMETER")
fun probePcmOffload(context: Context): List<String> {
    val attrs = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build()
    val encodings = listOf(
        "PCM16" to AudioFormat.ENCODING_PCM_16BIT,
        "PCM24" to AudioFormat.ENCODING_PCM_24BIT_PACKED,
        "PCM32" to AudioFormat.ENCODING_PCM_32BIT,
        "FLOAT" to AudioFormat.ENCODING_PCM_FLOAT,
    )
    return encodings.flatMap { (name, enc) ->
        listOf(44_100, 96_000, 192_000).map { rate ->
            val fmt = AudioFormat.Builder().setEncoding(enc).setSampleRate(rate).setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build()
            val support = when (AudioManager.getPlaybackOffloadSupport(fmt, attrs)) {
                AudioManager.PLAYBACK_OFFLOAD_SUPPORTED -> "SUPPORTED"
                AudioManager.PLAYBACK_OFFLOAD_GAPLESS_SUPPORTED -> "GAPLESS_SUPPORTED"
                else -> "NOT_SUPPORTED"
            }
            "$name ${rate / 1000.0}k → $support"
        }
    }
}
