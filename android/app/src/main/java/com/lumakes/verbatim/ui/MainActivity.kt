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
        com.lumakes.verbatim.download.DownloadStore.onAppForeground() // 背景時只能在 App 內下載的，交給下載服務
        val token = SessionToken(this, ComponentName(this, PlaybackService::class.java))
        controllerFuture = MediaController.Builder(this, token).buildAsync()
    }

    // 獨占模式（自定義核心）：音量鍵調 DAC 的硬體音量（Android 音量不會作用到 DAC）。
    // 播放中系統會把音量鍵交給 MediaSession（DacVolumePlayer）；這裡處理 App 在前景、暫停時的情況。
    override fun onKeyDown(keyCode: Int, event: android.view.KeyEvent): Boolean {
        val delta = when (keyCode) {
            android.view.KeyEvent.KEYCODE_VOLUME_UP -> 1
            android.view.KeyEvent.KEYCODE_VOLUME_DOWN -> -1
            else -> 0
        }
        if (delta != 0 && com.lumakes.verbatim.playback.usb.UsbExclusive.volume.value != null) {
            com.lumakes.verbatim.playback.usb.UsbExclusive.adjustVolume(delta)
            return true
        }
        return super.onKeyDown(keyCode, event)
    }

    override fun onStop() {
        controllerFuture?.let { MediaController.releaseFuture(it) }
        controllerFuture = null
        super.onStop()
    }
}
