package com.lumakes.verbatim.playback

import android.util.Log
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import com.lumakes.verbatim.data.PlaybackSettings
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch

/**
 * 依設定與目前曲目的 replayGain 設定播放器音量（AudioTrack 音量，由 AudioFlinger 以 float 套用）。
 * 不用 AudioProcessor：開 float 輸出後 DefaultAudioSink 會跳過自訂處理器（見 StereoDownmixAudioSink 說明）。
 */
class ReplayGainController(private val player: Player) : Player.Listener {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    init {
        scope.launch {
            combine(PlaybackSettings.outputMode, PlaybackSettings.replayGain) { _, _ -> }.collect { apply(player.currentMediaItem) }
        }
    }

    override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) = apply(mediaItem)

    private fun apply(item: MediaItem?) {
        val extras = item?.mediaMetadata?.extras
        fun f(key: String) = extras?.takeIf { it.containsKey(key) }?.getFloat(key)
        val v = ReplayGain.volume(
            PlaybackSettings.outputMode.value, PlaybackSettings.replayGain.value,
            f(EXTRA_TRACK_GAIN), f(EXTRA_TRACK_PEAK), f(EXTRA_ALBUM_GAIN), f(EXTRA_ALBUM_PEAK),
        )
        if (player.volume != v) {
            Log.i("Verbatim", "volume -> $v (%.2f dB) for ${item?.mediaMetadata?.title}".format(ReplayGain.toDb(v)))
            player.volume = v
        }
    }

    companion object {
        const val EXTRA_TRACK_GAIN = "rgTrackGain"
        const val EXTRA_TRACK_PEAK = "rgTrackPeak"
        const val EXTRA_ALBUM_GAIN = "rgAlbumGain"
        const val EXTRA_ALBUM_PEAK = "rgAlbumPeak"
    }
}
