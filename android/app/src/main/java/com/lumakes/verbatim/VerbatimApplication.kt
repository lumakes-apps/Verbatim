package com.lumakes.verbatim

import android.app.Application
import com.lumakes.verbatim.data.LibraryFilter
import com.lumakes.verbatim.data.PlaybackSettings
import com.lumakes.verbatim.data.SessionStore
import com.lumakes.verbatim.download.DownloadStore
import com.lumakes.verbatim.playback.MediaStorage
import com.lumakes.verbatim.ui.theme.AppFonts

class VerbatimApplication : Application() {
    val session: SessionStore by lazy { SessionStore(this) }

    override fun onCreate() {
        super.onCreate()
        AppFonts.init(this)
        PlaybackSettings.init(this)
        LibraryFilter.init(this)
        MediaStorage.init(this)
        com.lumakes.verbatim.playback.UsbDac.init(this)
        com.lumakes.verbatim.playback.usb.UsbExclusive.init(this)
        DownloadStore.init(this)
        com.lumakes.verbatim.data.LyricsRepository.init(this)
        com.lumakes.verbatim.widget.WidgetData.init(this)
    }
}
