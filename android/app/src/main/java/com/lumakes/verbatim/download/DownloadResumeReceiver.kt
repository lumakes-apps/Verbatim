package com.lumakes.verbatim.download

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper

/**
 * App 沒在跑時接著下載：
 * - 更新安裝後（MY_PACKAGE_REPLACED）：系統允許從這裡啟動前景服務，直接交給下載服務
 * - 開機後（BOOT_COMPLETED）：Android 15 起不准從開機廣播啟動 dataSync 前景服務，
 *   由 DownloadStore 在 App 內繼續並發通知（見 DownloadStore.resumeUnfinished）；這裡只是讓 App 被叫起來
 */
class DownloadResumeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val result = goAsync()
        val main = Handler(Looper.getMainLooper())
        var done = false
        val finish = { if (!done) { done = true; result.finish() } }
        main.postDelayed(finish, 8_000) // 保險：索引讀不完也要結束廣播
        main.post {
            DownloadStore.init(context)
            DownloadStore.whenReady { pending ->
                if (pending > 0 && intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) DownloadStore.resumeWithForegroundService(context)
                finish()
            }
        }
    }
}
