package com.lumakes.verbatim.ui

import android.media.MediaCodecList

data class AudioDecoder(val name: String, val mimeTypes: List<String>, val maxSampleRate: Int?, val hardware: Boolean)

/** 列出裝置上的無損音訊解碼器，用來判斷 ALAC 等格式要不要另外打包 FFmpeg。 */
fun losslessAudioDecoders(): List<AudioDecoder> {
    val wanted = setOf("audio/flac", "audio/alac", "audio/raw", "audio/x-ape", "audio/x-wav")
    return MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos
        .filter { !it.isEncoder }
        .mapNotNull { info ->
            val types = info.supportedTypes.filter { it.lowercase() in wanted }
            if (types.isEmpty()) return@mapNotNull null
            val maxRate = types.mapNotNull { type ->
                info.getCapabilitiesForType(type).audioCapabilities
                    ?.supportedSampleRateRanges?.maxOfOrNull { it.upper }
            }.maxOrNull()
            AudioDecoder(info.name, types, maxRate, info.isHardwareAccelerated)
        }
}
