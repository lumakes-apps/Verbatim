package com.lumakes.verbatim.playback.usb

import android.content.Context
import com.lumakes.verbatim.data.PlaybackSettings
import com.lumakes.verbatim.playback.PlaybackEngine

/** 介面上切換播放核心（主執行緒）：存設定、要 USB 權限、重開輸出讓新核心馬上生效。 */
fun chooseEngine(context: Context, engine: PlaybackEngine) {
    if (PlaybackSettings.engine.value == engine) return
    PlaybackSettings.setEngine(engine)
    UsbExclusive.resetFailures()
    if (engine == PlaybackEngine.CUSTOM) UsbExclusive.requestPermission(context)
    UsbExclusive.reopenOutput?.invoke()
}
