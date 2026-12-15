package com.lumakes.verbatim.playback.usb

import androidx.annotation.OptIn
import androidx.media3.common.DeviceInfo
import androidx.media3.common.ForwardingSimpleBasePlayer
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

/**
 * 給 MediaSession 用的播放器：獨占模式（自定義核心）時對系統回報「遠端音量」，
 * 手機音量鍵、通知列的音量條就改成調 DAC 的硬體音量（Android 音量此時不會作用到 DAC）。
 * 其他時候完全照原播放器。
 */
@OptIn(UnstableApi::class)
class DacVolumePlayer(player: Player) : ForwardingSimpleBasePlayer(player) {

    init {
        // 主執行緒（播放器的 application looper）
        CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate).launch {
            UsbExclusive.volume.collect { invalidateState() }
        }
    }

    override fun getState(): State {
        val state = super.getState()
        val v = UsbExclusive.volume.value ?: return state
        return state.buildUpon()
            .setDeviceInfo(DeviceInfo.Builder(DeviceInfo.PLAYBACK_TYPE_REMOTE).setMinVolume(0).setMaxVolume(v.steps).build())
            .setDeviceVolume(v.index)
            .setIsDeviceMuted(false)
            .setAvailableCommands(
                state.availableCommands.buildUpon().addAll(
                    Player.COMMAND_GET_DEVICE_VOLUME,
                    Player.COMMAND_SET_DEVICE_VOLUME_WITH_FLAGS,
                    Player.COMMAND_ADJUST_DEVICE_VOLUME_WITH_FLAGS,
                ).build(),
            )
            .build()
    }

    override fun handleSetDeviceVolume(deviceVolume: Int, flags: Int): ListenableFuture<*> {
        if (UsbExclusive.volume.value == null) return super.handleSetDeviceVolume(deviceVolume, flags)
        UsbExclusive.setVolumeIndex(deviceVolume)
        return Futures.immediateVoidFuture()
    }

    override fun handleIncreaseDeviceVolume(flags: Int): ListenableFuture<*> {
        if (UsbExclusive.volume.value == null) return super.handleIncreaseDeviceVolume(flags)
        UsbExclusive.adjustVolume(1)
        return Futures.immediateVoidFuture()
    }

    override fun handleDecreaseDeviceVolume(flags: Int): ListenableFuture<*> {
        if (UsbExclusive.volume.value == null) return super.handleDecreaseDeviceVolume(flags)
        UsbExclusive.adjustVolume(-1)
        return Futures.immediateVoidFuture()
    }
}
