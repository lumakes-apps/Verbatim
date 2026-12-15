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

    // ---- 常駐引擎（usb_engine.cpp）----

    /** 在已 claim（force）的連線上接手；回傳 0 表示失敗。 */
    external fun open(fd: Int, ctrlIf: Int, streamIf: Int, clock: Int): Long

    /** 設定時脈與 alt setting 並開始等時串流（暫停狀態，送 0）。 */
    external fun start(handle: Long, alt: Int, epOut: Int, maxPacket: Int, epFb: Int, fbPacket: Int, rate: Int, channels: Int, subslot: Int, bits: Int): Boolean

    /** [buffer] 必須是 direct；回傳吃掉的位元組數（整數個 frame），-1 表示不是 direct buffer。 */
    external fun write(handle: Long, buffer: java.nio.ByteBuffer, offset: Int, length: Int, isFloat: Boolean): Int
    /** 測試用：照常消耗資料但送 0（自動化測試時不出聲）。 */
    external fun setTestMute(mute: Boolean)
    external fun setPaused(handle: Long, paused: Boolean)
    external fun playedFrames(handle: Long): Long
    external fun queuedFrames(handle: Long): Long
    external fun flush(handle: Long)
    external fun stop(handle: Long)
    /** 來源送完了：不再等預先緩衝 */
    external fun endOfStream(handle: Long)
    /** 串流還在跑（DAC 沒被拔掉） */
    external fun alive(handle: Long): Boolean
    /** 取出還沒送出的資料（DAC 格式）並清空；閒置交還 DAC 前用 */
    external fun takeQueued(handle: Long): ByteArray
    /** 放回 [takeQueued] 取出的資料 */
    external fun putRaw(handle: Long, data: ByteArray): Int
    /** 硬體音量範圍 {min, max, res}（1/256 dB）；[ch] 0 = master */
    external fun volumeRange(handle: Long, unit: Int, ch: Int): IntArray?
    /** 目前硬體音量（1/256 dB）；讀不到回傳 Int.MIN_VALUE */
    external fun getVolume(handle: Long, unit: Int, ch: Int): Int
    external fun setVolume(handle: Long, unit: Int, ch: Int, value: Int): Boolean
    external fun setMute(handle: Long, unit: Int, ch: Int, mute: Boolean): Boolean
    external fun close(handle: Long)
}
