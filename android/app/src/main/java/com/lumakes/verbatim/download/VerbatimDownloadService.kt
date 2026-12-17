package com.lumakes.verbatim.download

import android.app.Notification
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.offline.Download
import androidx.media3.exoplayer.offline.DownloadManager
import androidx.media3.exoplayer.offline.DownloadNotificationHelper
import androidx.media3.exoplayer.offline.DownloadService
import androidx.media3.exoplayer.scheduler.Scheduler
import com.lumakes.verbatim.R

/** 前景下載服務：通知列顯示進度，APP 關掉也會繼續下載。 */
@OptIn(UnstableApi::class)
class VerbatimDownloadService : DownloadService(
    NOTIFICATION_ID, DEFAULT_FOREGROUND_NOTIFICATION_UPDATE_INTERVAL, CHANNEL_ID, R.string.download_channel, 0,
) {
    private val helper by lazy { DownloadNotificationHelper(this, CHANNEL_ID) }

    override fun getDownloadManager(): DownloadManager {
        DownloadStore.init(this)
        return DownloadStore.requireManager()
    }

    override fun getScheduler(): Scheduler? = null

    override fun getForegroundNotification(downloads: MutableList<Download>, notMetRequirements: Int): Notification =
        helper.buildProgressNotification(this, com.lumakes.verbatim.R.drawable.ic_stat_download, null, null, downloads, notMetRequirements)

    companion object {
        private const val NOTIFICATION_ID = 2001
        private const val CHANNEL_ID = "downloads"
    }
}
