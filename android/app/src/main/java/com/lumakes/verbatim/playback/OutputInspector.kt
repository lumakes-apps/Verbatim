package com.lumakes.verbatim.playback

import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioSink
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

data class SourceInfo(
    val mimeType: String?,
    val sampleRate: Int?,
    val channels: Int?,
    val bitDepth: Int?,
)

data class OutputInfo(
    val encoding: Int,
    val sampleRate: Int,
    val channelConfig: Int,
    val offload: Boolean,
)

data class OutputSnapshot(
    val source: SourceInfo? = null,
    val output: OutputInfo? = null,
    val volume: Float = 1f,
) {
    val result: BitExactEvaluator.Result?
        get() {
            val out = output ?: return null
            return BitExactEvaluator.evaluate(
                sourceSampleRate = source?.sampleRate,
                sourceBitDepth = source?.bitDepth,
                outputEncoding = out.encoding,
                outputSampleRate = out.sampleRate,
                offload = out.offload,
                lossySource = source?.mimeType in LOSSY_MIME_TYPES,
                sourceChannels = source?.channels,
                outputChannels = Integer.bitCount(out.channelConfig),
                volume = volume,
            )
        }

    companion object {
        private val LOSSY_MIME_TYPES = setOf(
            MimeTypes.AUDIO_MPEG,
            MimeTypes.AUDIO_AAC,
            MimeTypes.AUDIO_OPUS,
            MimeTypes.AUDIO_VORBIS,
        )
    }
}

/** 從 ExoPlayer 的 analytics 事件記錄「來源格式」與「實際交給 AudioTrack 的格式」。 */
@OptIn(UnstableApi::class)
class OutputInspector : AnalyticsListener {

    private val _snapshot = MutableStateFlow(OutputSnapshot())
    val snapshot: StateFlow<OutputSnapshot> = _snapshot.asStateFlow()

    private var player: Player? = null

    fun attach(player: Player) {
        this.player = player
    }

    override fun onAudioInputFormatChanged(
        eventTime: AnalyticsListener.EventTime,
        format: Format,
        decoderReuseEvaluation: DecoderReuseEvaluation?,
    ) {
        _snapshot.value = _snapshot.value.copy(
            source = SourceInfo(
                mimeType = format.sampleMimeType,
                sampleRate = format.sampleRate.takeIf { it != Format.NO_VALUE },
                channels = format.channelCount.takeIf { it != Format.NO_VALUE },
                bitDepth = bitDepthOf(format) ?: bitDepthFromMetadata(),
            ),
        )
        UsbDac.sourceBitDepthHint = _snapshot.value.source?.bitDepth
    }

    override fun onAudioTrackInitialized(
        eventTime: AnalyticsListener.EventTime,
        audioTrackConfig: AudioSink.AudioTrackConfig,
    ) {
        _snapshot.value = _snapshot.value.copy(
            output = OutputInfo(
                encoding = audioTrackConfig.encoding,
                sampleRate = audioTrackConfig.sampleRate,
                channelConfig = audioTrackConfig.channelConfig,
                offload = audioTrackConfig.offload,
            ),
        )
        // 給 `adb logcat -s LosslessOutput` 用，N7 實測時不用盯著螢幕
        val snap = _snapshot.value
        Log.i(TAG, "source=${snap.source} output=${snap.output} verdict=${snap.result}")
    }

    override fun onVolumeChanged(eventTime: AnalyticsListener.EventTime, volume: Float) {
        _snapshot.value = _snapshot.value.copy(volume = volume)
    }

    // 換歌、音軌重建、斷音：給 `adb logcat -s LosslessOutput` 判斷 gapless 用
    override fun onMediaItemTransition(eventTime: AnalyticsListener.EventTime, mediaItem: MediaItem?, reason: Int) {
        Log.i(TAG, "transition reason=$reason -> ${mediaItem?.mediaMetadata?.title}")
    }

    override fun onAudioTrackReleased(eventTime: AnalyticsListener.EventTime, audioTrackConfig: AudioSink.AudioTrackConfig) {
        Log.i(TAG, "audioTrack released ${audioTrackConfig.sampleRate}Hz enc=${audioTrackConfig.encoding}")
    }

    override fun onAudioUnderrun(eventTime: AnalyticsListener.EventTime, bufferSize: Int, bufferSizeMs: Long, elapsedSinceLastFeedMs: Long) {
        Log.w(TAG, "underrun bufferMs=$bufferSizeMs sinceLastFeedMs=$elapsedSinceLastFeedMs")
    }

    private fun bitDepthOf(format: Format): Int? = when (format.pcmEncoding) {
        androidx.media3.common.C.ENCODING_PCM_16BIT -> 16
        androidx.media3.common.C.ENCODING_PCM_24BIT -> 24
        androidx.media3.common.C.ENCODING_PCM_32BIT -> 32
        else -> null
    }

    /** 容器 Format 不一定帶位元深度，退回用 MediaItem extras（Navidrome bitDepth 或本機檔讀到的值）。 */
    private fun bitDepthFromMetadata(): Int? =
        player?.currentMediaItem?.mediaMetadata?.extras
            ?.getInt(EXTRA_BIT_DEPTH, 0)
            ?.takeIf { it > 0 }

    companion object {
        const val EXTRA_BIT_DEPTH = "bitDepth"
        private const val TAG = "LosslessOutput"
    }
}
