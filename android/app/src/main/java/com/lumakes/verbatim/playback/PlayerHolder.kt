package com.lumakes.verbatim.playback

import kotlinx.coroutines.launch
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
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import com.lumakes.verbatim.playback.usb.DacVolumePlayer
import com.lumakes.verbatim.playback.usb.UsbExclusive
import com.lumakes.verbatim.playback.usb.UsbExclusiveAudioSink

/** 全 APP 共用一個播放器，存活到 process 結束；PlaybackService 和 UI 都從這裡拿，不要另外釋放。 */
@OptIn(UnstableApi::class)
object PlayerHolder {

    @Volatile private var instance: ExoPlayer? = null
    val inspector = OutputInspector()

    fun get(context: Context): ExoPlayer =
        instance ?: synchronized(this) {
            instance ?: create(context.applicationContext).also { instance = it }
        }

    private var forSession: DacVolumePlayer? = null

    /** MediaSession 用：獨占模式時音量鍵改調 DAC 硬體音量（主執行緒呼叫）。 */
    fun sessionPlayer(context: Context): androidx.media3.common.Player =
        forSession ?: DacVolumePlayer(get(context)).also { forSession = it }

    @Suppress("DEPRECATION")
    private fun create(context: Context): ExoPlayer {
        // 關鍵：預設會把所有 PCM 轉成 16-bit（DefaultAudioSink 的 ToInt16PcmAudioProcessor）。
        // 開 float 後，24-bit 來源以 float32 輸出（精確），16-bit 來源維持 int16。
        val renderers = object : DefaultRenderersFactory(context) {
            // 多聲道 → 立體聲在 sink 外處理（見 StereoDownmixAudioSink）
            override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioOutputPlaybackParams: Boolean): AudioSink =
                DefaultAudioSink.Builder(context)
                    .setEnableFloatOutput(enableFloatOutput)
                    .setEnableAudioOutputPlaybackParameters(enableAudioOutputPlaybackParams)
                    .setAudioTrackProvider(UsbDacTrackProvider)
                    .build()
                    .let(::UsbExclusiveAudioSink) // 自定義核心：USB DAC 直接交給 Verbatim USB 驅動
                    .let(::StereoDownmixAudioSink)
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
            .setHandleAudioBecomingNoisy(com.lumakes.verbatim.data.PlaybackSettings.pauseOnUnplug.value)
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
        com.lumakes.verbatim.widget.WidgetData.attach(player) // 桌面小工具
        ShuffleController.attach(player) // 隨機順序（要在還原佇列之前）
        player.addListener(ScrobbleReporter(context, player)) // 回報播放紀錄
        QueueStore.attach(context, player) // 保存佇列，App 被關掉後還能繼續播
        // 設定頁的「耳機拔除時暫停」
        kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.Dispatchers.Main.immediate).launch {
            com.lumakes.verbatim.data.PlaybackSettings.pauseOnUnplug.collect { player.setHandleAudioBecomingNoisy(it) }
        }
        // DAC 實測速度不對：重開輸出（放掉 AudioTrack），下一次建立時改用系統轉換的格式，播放位置不變
        val reopen = {
            val pos = player.currentPosition
            val play = player.playWhenReady
            player.stop()
            player.prepare()
            player.seekTo(pos)
            player.playWhenReady = play
        }
        UsbDac.reopenOutput = reopen
        // 換播放核心、拿到 USB 權限：重開輸出，下一次 configure 依設定選核心
        UsbExclusive.reopenOutput = {
            android.util.Log.i("UsbExclusive", "重開輸出（佇列 ${player.mediaItemCount} 首）")
            if (player.mediaItemCount > 0) reopen()
        }
        // 獨占中拔掉 DAC：先暫停（跟拔耳機一樣），再改回官方核心
        UsbExclusive.onDeviceLost = {
            player.pause()
            if (player.mediaItemCount > 0) reopen()
        }
        return player
    }
}

// Media3 1.11 把 AudioTrackProvider 標成 deprecated（改推 AudioOutputProvider），但 DefaultAudioSink 仍照用
@Suppress("DEPRECATION")
/** 建立 AudioTrack 之前先讓 USB DAC 切到這首歌的格式（系統在建立 AudioTrack 時決定輸出）。 */
@OptIn(UnstableApi::class)
private object UsbDacTrackProvider : DefaultAudioSink.AudioTrackProvider {
    private val delegate = androidx.media3.exoplayer.audio.DefaultAudioTrackProvider()
    override fun getAudioTrack(
        config: AudioSink.AudioTrackConfig, audioAttributes: androidx.media3.common.AudioAttributes, audioSessionId: Int, context: Context?,
    ): android.media.AudioTrack {
        val watched = !config.offload && !config.tunneling
        if (watched) UsbDac.prepare(config.encoding, config.sampleRate)
        return delegate.getAudioTrack(config, audioAttributes, audioSessionId, context).also { if (watched) UsbDac.watch(it) }
    }
}
