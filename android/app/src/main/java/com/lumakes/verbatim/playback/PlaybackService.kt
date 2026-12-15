package com.lumakes.verbatim.playback

import android.app.PendingIntent
import android.content.Intent
import androidx.media3.session.MediaSession
import com.lumakes.verbatim.ui.MainActivity
import androidx.media3.session.MediaSessionService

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
        session = MediaSession.Builder(this, PlayerHolder.sessionPlayer(this)).setSessionActivity(openApp).build()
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
