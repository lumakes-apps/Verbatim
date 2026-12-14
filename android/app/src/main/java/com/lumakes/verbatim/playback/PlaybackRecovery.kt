package com.lumakes.verbatim.playback

import android.os.SystemClock
import android.util.Log
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player

/**
 * 處理「被別的 APP 中斷」和「播放出錯」後的恢復。
 *
 * N7 實測：內建播放器開始播放時會搶走 DIRECT 輸出，我們的 AudioTrack 被系統判定失效。
 * 若保留這個音軌，之後按播放時 ExoPlayer 會一直試著救它（log 刷「dead IAudioTrack」），
 * 位置不前進，最後被 StuckPlayerDetector 判定卡住（ERROR_CODE_TIMEOUT）。
 *
 * 做法：
 * 1. 永久失去音訊焦點時 stop()：釋放 AudioTrack，保留播放清單與位置；按播放時再 prepare，重建音軌。
 * 2. 萬一還是出錯：暫停並重新 prepare，讓使用者按播放就能從原位置繼續；同一首短時間內連續出錯就不再重試。
 * 不自動續播：別的 APP 正在用輸出，搶回來只會互相干擾。
 */
class PlaybackRecovery(
    private val player: Player,
    private val clock: () -> Long = SystemClock::elapsedRealtime,
) : Player.Listener {

    private var lastRecoveryAt = Long.MIN_VALUE
    private var lastRecoveredItem: String? = null

    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
        if (!playWhenReady && reason == Player.PLAY_WHEN_READY_CHANGE_REASON_AUDIO_FOCUS_LOSS) {
            Log.i(TAG, "Lost audio focus permanently, releasing AudioTrack")
            player.stop()
        }
    }

    override fun onPlayerError(error: PlaybackException) {
        Log.e(TAG, "Playback error ${error.errorCodeName}", error)
        val item = player.currentMediaItem?.mediaId
        val now = clock()
        if (!shouldRecover(item, now)) {
            Log.w(TAG, "Same item failed again within ${RETRY_WINDOW_MS}ms, leaving player in error state")
            return
        }
        lastRecoveryAt = now
        lastRecoveredItem = item
        player.playWhenReady = false
        player.prepare() // 播放清單和播放位置都會保留
    }

    internal fun recordForTest(item: String?, at: Long) {
        lastRecoveredItem = item
        lastRecoveryAt = at
    }

    internal fun shouldRecover(item: String?, now: Long): Boolean =
        lastRecoveryAt == Long.MIN_VALUE || item != lastRecoveredItem || now - lastRecoveryAt > RETRY_WINDOW_MS

    companion object {
        private const val TAG = "Verbatim"
        const val RETRY_WINDOW_MS = 5_000L
    }
}
