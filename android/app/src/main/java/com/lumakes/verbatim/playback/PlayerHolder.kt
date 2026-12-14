package com.lumakes.verbatim.playback

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.TrackSelectionParameters.AudioOffloadPreferences
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory

/** 全 APP 共用一個播放器，存活到 process 結束；PlaybackService 和 UI 都從這裡拿，不要另外釋放。 */
@OptIn(UnstableApi::class)
object PlayerHolder {

    @Volatile private var instance: ExoPlayer? = null
    val inspector = OutputInspector()

    fun get(context: Context): ExoPlayer =
        instance ?: synchronized(this) {
            instance ?: create(context.applicationContext).also { instance = it }
        }

    private fun create(context: Context): ExoPlayer {
        // 關鍵：預設會把所有 PCM 轉成 16-bit（DefaultAudioSink 的 ToInt16PcmAudioProcessor）。
        // 開 float 後，24-bit 來源以 float32 輸出（精確），16-bit 來源維持 int16。
        val renderers = object : DefaultRenderersFactory(context) {
            // 多聲道 → 立體聲在 sink 外處理（見 StereoDownmixAudioSink）
            override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioOutputPlaybackParams: Boolean): AudioSink? =
                super.buildAudioSink(context, enableFloatOutput, enableAudioOutputPlaybackParams)?.let(::StereoDownmixAudioSink)
        }.setEnableAudioFloatOutput(true)

        // http(s)：下載庫 → 串流快取 → 網路；content:// 和 file:// 由 DefaultDataSource 直接讀
        val dataSource = DefaultDataSource.Factory(context, MediaStorage.playbackFactory())

        val player = ExoPlayer.Builder(context, renderers)
            .setMediaSourceFactory(DefaultMediaSourceFactory(dataSource))
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                    .build(),
                /* handleAudioFocus = */ true,
            )
            .setHandleAudioBecomingNoisy(true)
            .build()

        // offload 的音質取決於韌體，而且繞過我們能驗證的路徑 → 明確關閉。
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setAudioOffloadPreferences(
                AudioOffloadPreferences.Builder()
                    .setAudioOffloadMode(AudioOffloadPreferences.AUDIO_OFFLOAD_MODE_DISABLED)
                    .build(),
            )
            .build()
        // Sonic（變速/skip silence）只支援 int16，會讓 sink 改走非 float 路徑。
        player.skipSilenceEnabled = false

        android.util.Log.i("Verbatim", "PlayerHolder.create ${player.hashCode()}")
        player.addAnalyticsListener(inspector)
        player.addListener(PlaybackRecovery(player))
        player.addListener(ReplayGainController(player))
        inspector.attach(player)
        return player
    }
}
