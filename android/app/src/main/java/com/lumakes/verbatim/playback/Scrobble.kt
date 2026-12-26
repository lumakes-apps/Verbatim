package com.lumakes.verbatim.playback

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import com.lumakes.verbatim.data.ServerStore
import com.lumakes.verbatim.data.SubsonicClient
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.util.concurrent.ConcurrentHashMap

/**
 * 判斷什麼時候要向伺服器回報「播完一首」（照 Mac 的 ScrobbleTracker，Last.fm 規則：聽了一半或 4 分鐘，且歌曲長於 30 秒）。
 * 只累計實際播放的時間，拖動進度條不算。
 */
class ScrobbleTracker(val songId: String, val durationSec: Double) {
    var listenedSec = 0.0
        private set
    var submitted = false
        private set
    private var lastPosition: Double? = null

    val thresholdSec get() = minOf(durationSec / 2, 240.0)

    /** 播放中定期呼叫。回傳 true 表示這次剛好達到門檻、應該送出 scrobble。 */
    fun update(positionSec: Double, isPlaying: Boolean): Boolean {
        val last = lastPosition
        lastPosition = positionSec
        if (!isPlaying || last == null) return false
        val delta = positionSec - last
        // 正常播放每次只前進一點點；跳很遠或倒退代表跳轉，不計入
        if (delta > 0 && delta < 2) listenedSec += delta
        if (submitted || durationSec <= 30 || listenedSec < thresholdSec) return false
        submitted = true
        return true
    }

    /** 跳轉之後呼叫，避免把跳轉的距離算進去。 */
    fun resetPosition(positionSec: Double) {
        lastPosition = positionSec
    }
}

/**
 * 手機自己播放時向 Navidrome 回報播放紀錄（遙控 Mac 時手機的播放器是停的，由 Mac 回報）：
 * 開始播一首送「正在播放」（submission=false），聽夠了（見 [ScrobbleTracker]）再送一次 submission=true。
 * 失敗（離線、沒登入）就安靜略過，不影響播放。
 */
class ScrobbleReporter(context: Context, private val player: Player) : Player.Listener {
    private val appContext = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private var tracker: ScrobbleTracker? = null
    private val tick = object : Runnable {
        override fun run() {
            update()
            if (player.isPlaying) main.postDelayed(this, TICK_MS)
        }
    }

    override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
        // 換歌（含單曲重複又從頭播）：當成新的一次播放
        tracker = null
        update()
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        main.removeCallbacks(tick)
        update()
        if (isPlaying) main.postDelayed(tick, TICK_MS)
    }

    override fun onPositionDiscontinuity(oldPosition: Player.PositionInfo, newPosition: Player.PositionInfo, reason: Int) {
        if (reason == Player.DISCONTINUITY_REASON_SEEK || reason == Player.DISCONTINUITY_REASON_SEEK_ADJUSTMENT) {
            tracker?.resetPosition(newPosition.positionMs / 1000.0)
        }
    }

    private fun update() {
        val id = player.currentMediaItem?.mediaId ?: return
        val playing = player.isPlaying
        val position = player.currentPosition / 1000.0
        var t = tracker
        if (t == null || t.songId != id) {
            // 真的開始播（而且知道長度）才算一次播放
            val durationMs = player.duration
            if (!playing || durationMs == C.TIME_UNSET) return
            t = ScrobbleTracker(id, durationMs / 1000.0).also { it.resetPosition(position) }
            tracker = t
            send(id, submission = false)
        }
        if (t.update(position, playing)) {
            played[id] = System.currentTimeMillis()
            send(id, submission = true)
        }
    }

    private fun send(songId: String, submission: Boolean) {
        val time = System.currentTimeMillis()
        io.launch {
            runCatching {
                val config = ServerStore(appContext).load() ?: return@launch
                SubsonicClient(config).scrobble(songId, submission, time)
            }.onFailure { Log.i(TAG, "scrobble 失敗（略過）：${it.message}") }
        }
    }

    companion object {
        private const val TAG = "Scrobble"
        private const val TICK_MS = 1_000L
        private val io = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        private val played = ConcurrentHashMap<String, Long>()

        /** 這次開 App 後在手機上聽完的時間：佇列裡的「上次播放」是載入清單時的，隨機要的是最新的。 */
        fun lastPlayed(songId: String): Long? = played[songId]
    }
}
