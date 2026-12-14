package com.lumakes.verbatim.ui

import android.content.ComponentName
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import com.lumakes.verbatim.VerbatimApplication
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.lumakes.verbatim.playback.PlaybackService
import com.google.common.util.concurrent.ListenableFuture

class MainActivity : ComponentActivity() {

    // 連上 MediaSessionService，讓播放能在背景與通知列持續（播放本身仍由 PlayerHolder 的 ExoPlayer 驅動）。
    private var controllerFuture: ListenableFuture<MediaController>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val session = (application as VerbatimApplication).session
        setContent {
            VerbatimTheme { VerbatimApp(session) }
        }
        handleViewIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleViewIntent(intent)
    }

    private fun handleViewIntent(intent: Intent?) {
        val uri = intent?.data ?: return
        if (intent.action != Intent.ACTION_VIEW) return
        // 測試用：帶 ab=true 時載入 A/B 實驗播放器，方便用 adb 驗證
        if (intent.getBooleanExtra("ab", false)) AbExperimentPlayer.select(uri) else playLocal(this, uri)
    }

    override fun onStart() {
        super.onStart()
        val token = SessionToken(this, ComponentName(this, PlaybackService::class.java))
        controllerFuture = MediaController.Builder(this, token).buildAsync()
    }

    override fun onStop() {
        controllerFuture?.let { MediaController.releaseFuture(it) }
        controllerFuture = null
        super.onStop()
    }
}
