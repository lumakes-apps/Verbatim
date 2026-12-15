package com.lumakes.verbatim.playback.usb

import android.util.Log
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.ForwardingAudioSink
import com.lumakes.verbatim.data.PlaybackSettings
import com.lumakes.verbatim.playback.PlaybackEngine
import com.lumakes.verbatim.playback.UsbDac
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * 播放核心切換：「自定義」且接著可用的 USB DAC 時，PCM 直接交給 Verbatim USB 驅動（[UsbExclusive]）；
 * 其他情況（官方核心、沒有 DAC、沒有權限、非立體聲 PCM）照舊交給 [delegate]（Android 音訊）。
 * 每次 configure（換格式）決定一次。
 *
 * 位置：送上 USB 的取樣數 ÷ 取樣率 + 這段的起始媒體時間。
 * 換格式：等環形緩衝區送完才切時脈，不切掉上一首的尾巴。
 */
@OptIn(UnstableApi::class)
class UsbExclusiveAudioSink(delegate: AudioSink) : ForwardingAudioSink(delegate) {

    private data class Fmt(val rate: Int, val sourceBits: Int, val isFloat: Boolean)

    private var session: UsbExclusive.Session? = null
    private var usb = false
    private var fmt: Fmt? = null
    private var pending: Fmt? = null
    private var started = false
    private var playing = false
    private var endRequested = false
    private var startMediaUs = C.TIME_UNSET
    private var playedBase = 0L // 這段開始時已送出的取樣數
    private var scratch: ByteBuffer? = null

    override fun configure(config: AudioSink.AudioSinkConfig) {
        val f = config.format
        val pcm = f.sampleMimeType == MimeTypes.AUDIO_RAW && f.channelCount == 2 &&
            (f.pcmEncoding == C.ENCODING_PCM_FLOAT || f.pcmEncoding == C.ENCODING_PCM_16BIT)
        val custom = PlaybackSettings.engine.value == PlaybackEngine.CUSTOM
        val s = if (custom && pcm) UsbExclusive.acquire() else null
        Log.i(TAG, "核心：${if (s != null) "自定義" else "官方"}（設定 ${PlaybackSettings.engine.value}、PCM 立體聲 $pcm、DAC ${UsbExclusive.findDac()?.productName}）")
        if (s == null) {
            if (usb) leaveUsb()
            super.configure(config)
            return
        }
        if (!usb) super.reset() // 從官方切過來：放掉 AudioTrack
        usb = true
        session = s
        val isFloat = f.pcmEncoding == C.ENCODING_PCM_FLOAT
        val sourceBits = UsbDac.sourceBitDepthHint ?: if (isFloat) 24 else 16
        val next = Fmt(f.sampleRate, sourceBits, isFloat)
        Log.i(TAG, "configure $next（目前 $fmt）")
        if (next == fmt && started) return // 同格式：無縫接續
        pending = next
        if (!started) applyPending()
    }

    /** 環形緩衝區送完（或還沒開始）才切格式。回傳 false = 還在等。 */
    private fun applyPending(): Boolean {
        val p = pending ?: return true
        val s = session ?: return false
        if (started && UsbAudioNative.queuedFrames(s.handle) > 0) return false
        val ok = s.start(p.rate, p.sourceBits)
        if (!ok) Log.w(TAG, "USB 串流開啟失敗：${p.rate} Hz")
        fmt = p
        pending = null
        started = ok
        startMediaUs = C.TIME_UNSET
        playedBase = 0
        UsbAudioNative.setPaused(s.handle, !playing)
        return true
    }

    override fun handleBuffer(buffer: ByteBuffer, presentationTimeUs: Long, encodedAccessUnitCount: Int): Boolean {
        if (!usb) return super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount)
        val s = session ?: return false
        if (pending != null && !applyPending()) return false
        val f = fmt ?: return false
        if (!started) { buffer.position(buffer.limit()); return true } // 開不起來：丟掉，避免卡住
        if (startMediaUs == C.TIME_UNSET) {
            startMediaUs = presentationTimeUs
            playedBase = UsbAudioNative.playedFrames(s.handle) + UsbAudioNative.queuedFrames(s.handle)
        }
        while (buffer.hasRemaining()) {
            val n = if (buffer.isDirect) {
                UsbAudioNative.write(s.handle, buffer, buffer.position(), buffer.remaining(), f.isFloat)
            } else {
                val chunk = minOf(buffer.remaining(), 64 * 1024)
                val tmp = scratch?.takeIf { it.capacity() >= chunk }
                    ?: ByteBuffer.allocateDirect(64 * 1024).order(ByteOrder.nativeOrder()).also { scratch = it }
                tmp.clear()
                val dup = buffer.duplicate().also { it.limit(it.position() + chunk) }
                tmp.put(dup).flip()
                UsbAudioNative.write(s.handle, tmp, 0, chunk, f.isFloat)
            }
            if (n <= 0) return false // 環形緩衝區滿了，等一下再送
            buffer.position(buffer.position() + n)
        }
        return true
    }

    override fun getCurrentPositionUs(sourceEnded: Boolean): Long {
        if (!usb) return super.getCurrentPositionUs(sourceEnded)
        val s = session ?: return AudioSink.CURRENT_POSITION_NOT_SET
        val f = fmt ?: return AudioSink.CURRENT_POSITION_NOT_SET
        if (startMediaUs == C.TIME_UNSET) return AudioSink.CURRENT_POSITION_NOT_SET
        val frames = (UsbAudioNative.playedFrames(s.handle) - playedBase).coerceAtLeast(0)
        return startMediaUs + frames * 1_000_000L / f.rate
    }

    override fun play() {
        playing = true
        if (!usb) return super.play()
        session?.let { UsbAudioNative.setPaused(it.handle, false) }
    }

    override fun pause() {
        playing = false
        if (!usb) return super.pause()
        session?.let { UsbAudioNative.setPaused(it.handle, true) }
    }

    override fun playToEndOfStream() {
        if (!usb) return super.playToEndOfStream()
        endRequested = true
    }

    override fun isEnded(): Boolean {
        if (!usb) return super.isEnded()
        val s = session ?: return true
        return endRequested && pending == null && UsbAudioNative.queuedFrames(s.handle) == 0L
    }

    override fun hasPendingData(): Boolean {
        if (!usb) return super.hasPendingData()
        val s = session ?: return false
        return UsbAudioNative.queuedFrames(s.handle) > 0
    }

    override fun handleDiscontinuity() {
        if (!usb) super.handleDiscontinuity()
    }

    override fun getAudioTrackBufferSizeUs(): Long = if (!usb) super.getAudioTrackBufferSizeUs() else 500_000L

    override fun flush() {
        endRequested = false
        if (!usb) return super.flush()
        session?.let { UsbAudioNative.flush(it.handle) }
        startMediaUs = C.TIME_UNSET
        playedBase = 0
        if (pending != null) applyPending()
    }

    override fun reset() {
        if (usb) leaveUsb()
        super.reset()
    }

    override fun release() {
        if (usb) leaveUsb()
        super.release()
    }

    /** 改回官方核心：停串流、交還 DAC。 */
    private fun leaveUsb() {
        usb = false
        started = false
        fmt = null
        pending = null
        endRequested = false
        startMediaUs = C.TIME_UNSET
        session = null
        UsbExclusive.release()
    }

    companion object { private const val TAG = "UsbExclusiveSink" }
}
