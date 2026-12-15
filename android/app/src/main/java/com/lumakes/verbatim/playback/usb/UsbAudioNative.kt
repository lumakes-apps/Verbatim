package com.lumakes.verbatim.playback.usb

/** 原生 USB 音訊驅動（app/src/main/cpp/usb_audio.cpp，libusb）。 */
object UsbAudioNative {
    init {
        System.loadLibrary("verbatim_usb")
    }

    /**
     * 第 1 階段測試：接管 DAC、把時脈設成 [rate]、切到 [alt]，依 DAC 回饋送 [seconds] 秒靜音，結束後交還給系統。
     * [fd] 來自 UsbDeviceConnection.getFileDescriptor()；阻塞呼叫，回傳多行結果。
     */
    external fun silenceTest(
        fd: Int, ctrlIf: Int, streamIf: Int, alt: Int, epOut: Int, epFb: Int, clock: Int,
        rate: Int, subslot: Int, channels: Int, maxPacket: Int, seconds: Int,
    ): String
}
