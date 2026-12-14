package com.lumakes.verbatim.playback

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.ChannelMixingAudioProcessor
import androidx.media3.common.audio.ChannelMixingMatrix
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.ForwardingAudioSink
import java.nio.ByteBuffer

/**
 * 把非立體聲的 PCM 混成立體聲再交給 [delegate]。
 *
 * 為什麼不用 DefaultAudioSink 的 audioProcessors：開了 float 輸出後，DefaultAudioSink 會跳過自訂處理器
 * （Media3 1.11.1 DefaultAudioSink L755-760），所以只能在 sink 外面處理。
 * 立體聲檔案完全不經過這裡，維持 bit-exact；N7 把 6 聲道開成 DIRECT 輸出時耳機會沒聲音（實測）。
 */
@OptIn(UnstableApi::class)
class StereoDownmixAudioSink(delegate: AudioSink) : ForwardingAudioSink(delegate) {

    private var mixer: ChannelMixingAudioProcessor? = null
    private var pendingOutput: ByteBuffer? = null

    override fun configure(config: AudioSink.AudioSinkConfig) {
        mixer?.reset()
        mixer = null
        pendingOutput = null
        val matrix = downmixMatrix(config.format)
        if (matrix == null) {
            super.configure(config)
            return
        }
        mixer = ChannelMixingAudioProcessor().apply {
            putChannelMixingMatrix(matrix)
            configure(AudioProcessor.AudioFormat(config.format))
            flush()
        }
        // 聲道數變了，原本的 outputChannelMapping 不適用，不帶過去
        val stereo = AudioSink.AudioSinkConfig.Builder(config.format.buildUpon().setChannelCount(2).build())
            .setPreferredBufferSizeOverride(config.preferredBufferSizeOverride)
        config.timeline?.let { stereo.setTimeline(it) }
        config.mediaPeriodId?.let { stereo.setMediaPeriodId(it) }
        super.configure(stereo.build())
    }

    override fun handleBuffer(buffer: ByteBuffer, presentationTimeUs: Long, encodedAccessUnitCount: Int): Boolean {
        val mixer = mixer ?: return super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount)
        // ChannelMixingAudioProcessor 一次吃完整個輸入；delegate 若沒寫完，renderer 會帶同一個 buffer 再呼叫，
        // 這時繼續送上次混好的輸出，不要重複混。
        val output = pendingOutput ?: run {
            mixer.queueInput(buffer)
            mixer.output.also { pendingOutput = it }
        }
        if (!super.handleBuffer(output, presentationTimeUs, encodedAccessUnitCount)) return false
        pendingOutput = null
        return true
    }

    override fun flush() {
        pendingOutput = null
        mixer?.flush()
        super.flush()
    }

    override fun reset() {
        pendingOutput = null
        mixer?.reset()
        mixer = null
        super.reset()
    }

    companion object {
        /** 需要混音時回傳矩陣；立體聲、非 PCM、或不支援的格式回傳 null（原樣輸出）。 */
        fun downmixMatrix(format: Format): ChannelMixingMatrix? {
            if (format.sampleMimeType != MimeTypes.AUDIO_RAW) return null
            if (format.pcmEncoding != C.ENCODING_PCM_FLOAT && format.pcmEncoding != C.ENCODING_PCM_16BIT) return null
            return when (format.channelCount) {
                1 -> ChannelMixingMatrix.createForConstantGain(1, 2) // 單聲道複製到左右，數值不變
                in 3..6 -> ChannelMixingMatrix.createForConstantPower(format.channelCount, 2) // 同 Android 系統混音係數
                else -> null
            }
        }
    }
}
