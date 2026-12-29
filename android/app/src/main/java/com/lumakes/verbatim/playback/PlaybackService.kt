package com.lumakes.verbatim.playback

import android.app.PendingIntent
import android.content.Intent
import androidx.media3.session.MediaSession
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.lumakes.verbatim.ui.MainActivity
import androidx.media3.session.MediaSessionService
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.DefaultMediaNotificationProvider
import com.lumakes.verbatim.R

@OptIn(UnstableApi::class)
class PlaybackService : MediaSessionService() {
    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        android.util.Log.i("Verbatim", "PlaybackService.onCreate")
        // 點通知列時回到 APP
        val openApp = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        // 通知列小圖示：Phosphor 實心音符（預設是 Media3 內建的 Material 音符）
        setMediaNotificationProvider(
            DefaultMediaNotificationProvider.Builder(this).build().apply { setSmallIcon(R.drawable.ic_stat_playing) },
        )
        session = MediaSession.Builder(this, PlayerHolder.sessionPlayer(this))
            .setSessionActivity(openApp)
            .setCallback(ResumptionCallback())
            .setBitmapLoader(CoilBitmapLoader(this))
            .build()
    }

    /** 藍牙耳機／系統媒體控制在佇列是空的時候按播放：接上次保存的佇列（見 QueueStore）。 */
    private inner class ResumptionCallback : MediaSession.Callback {
        override fun onPlaybackResumption(
            mediaSession: MediaSession,
            controller: MediaSession.ControllerInfo,
            isForPlayback: Boolean,
        ): ListenableFuture<MediaSession.MediaItemsWithStartPosition> {
            val player = mediaSession.player
            if (player.mediaItemCount > 0) {
                val items = (0 until player.mediaItemCount).map(player::getMediaItemAt)
                return Futures.immediateFuture(MediaSession.MediaItemsWithStartPosition(items, player.currentMediaItemIndex, player.currentPosition))
            }
            val saved = QueueStore.readForResumption(this@PlaybackService)
                ?: return Futures.immediateFailedFuture(UnsupportedOperationException("沒有保存的佇列"))
            return Futures.immediateFuture(MediaSession.MediaItemsWithStartPosition(saved.first, saved.second, saved.third))
        }
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo) = session

    override fun onDestroy() {
        android.util.Log.i("Verbatim", "PlaybackService.onDestroy")
        // 只釋放 session，不釋放播放器：UI 和服務共用 PlayerHolder 的同一個播放器。
        // 若在這裡釋放，服務重建時會產生新播放器，畫面卻還盯著舊的（實測：迷你播放器消失、按鈕失效）。
        session?.release()
        session = null
        super.onDestroy()
    }
}
