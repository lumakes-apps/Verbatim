package com.lumakes.verbatim.playback.usb

import android.os.Handler
import android.os.Looper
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
 * 每次 configure（換格式）決定一次。所有方法都在 ExoPlayer 的播放執行緒呼叫。
 *
 * 位置：送上 USB 的取樣數 ÷ 取樣率 + 這段的起始媒體時間。
 * 換格式：等環形緩衝區送完才切時脈，不切掉上一首的尾巴。
 * 暫停超過 [IDLE_RELEASE_MS]：把還沒送出的資料存起來、交還 DAC；繼續播放時重新接管並接著送，聽不出中斷。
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

    // 閒置交還 DAC
    private var handler: Handler? = null
    private var idle = false
    private var idleSaved: ByteArray? = null
    private var idlePositionUs = C.TIME_UNSET
    private val idleRelease = Runnable { goIdle() }
    private var deadReported = false

    override fun configure(config: AudioSink.AudioSinkConfig) {
        val f = config.format
        val pcm = f.sampleMimeType == MimeTypes.AUDIO_RAW && f.channelCount == 2 &&
            (f.pcmEncoding == C.ENCODING_PCM_FLOAT || f.pcmEncoding == C.ENCODING_PCM_16BIT)
        val custom = PlaybackSettings.engine.value == PlaybackEngine.CUSTOM
        val s = if (custom && pcm) UsbExclusive.acquire() else null
        Log.i(TAG, "核心：${if (s != null) "自定義" else "官方"}（設定 ${PlaybackSettings.engine.value}、PCM 立體聲 $pcm）")
        if (s == null) {
            if (usb) leaveUsb()
            super.configure(config)
            return
        }
        if (!usb) super.reset() // 從官方切過來：放掉 AudioTrack
        if (handler == null) handler = Looper.myLooper()?.let(::Handler)
        usb = true
        if (idle) { idle = false; idleSaved = null; started = false; fmt = null } // 閒置中換歌：重新開始
        // 換了新的 session（串流死掉後重新接管）：舊串流不算數，重新開始
        if (session != null && session !== s) { started = false; fmt = null; pending = null }
        session = s
        val isFloat = f.pcmEncoding == C.ENCODING_PCM_FLOAT
        val sourceBits = UsbDac.sourceBitDepthHint ?: if (isFloat) 24 else 16
        val next = Fmt(f.sampleRate, sourceBits, isFloat)
        Log.i(TAG, "configure $next（目前 $fmt）")
        if (!playing) scheduleIdle()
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
        deadReported = false
        startMediaUs = C.TIME_UNSET
        playedBase = 0
        UsbAudioNative.setPaused(s.handle, !playing)
        return true
    }

    override fun handleBuffer(buffer: ByteBuffer, presentationTimeUs: Long, encodedAccessUnitCount: Int): Boolean {
        if (!usb) return super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount)
        if (idle) return false // 暫停中、DAC 已交還：等繼續播放
        val s = session ?: return false
        if (started && !UsbAudioNative.alive(s.handle)) {
            // 拔掉了：等 onDeviceLost 改回官方核心；DAC 還在但串流停了：重新接管（見 UsbExclusive.streamDied）
            if (!deadReported) {
                deadReported = true
                UsbExclusive.streamDied()
            }
            return false
        }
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
        if (idle) return if (idlePositionUs == C.TIME_UNSET) AudioSink.CURRENT_POSITION_NOT_SET else idlePositionUs
        val s = session ?: return AudioSink.CURRENT_POSITION_NOT_SET
        val f = fmt ?: return AudioSink.CURRENT_POSITION_NOT_SET
        if (startMediaUs == C.TIME_UNSET) return AudioSink.CURRENT_POSITION_NOT_SET
        val frames = (UsbAudioNative.playedFrames(s.handle) - playedBase).coerceAtLeast(0)
        return startMediaUs + frames * 1_000_000L / f.rate
    }

    override fun play() {
        playing = true
        if (!usb) return super.play()
        handler?.removeCallbacks(idleRelease)
        if (idle) wake()
        session?.let { UsbAudioNative.setPaused(it.handle, false) }
    }

    override fun pause() {
        playing = false
        if (!usb) return super.pause()
        session?.let { UsbAudioNative.setPaused(it.handle, true) }
        scheduleIdle()
    }

    override fun playToEndOfStream() {
        if (!usb) return super.playToEndOfStream()
        endRequested = true
        session?.let { UsbAudioNative.endOfStream(it.handle) }
    }

    override fun isEnded(): Boolean {
        if (!usb) return super.isEnded()
        if (idle) return endRequested && idleSaved?.isEmpty() != false
        val s = session ?: return true
        return endRequested && pending == null && UsbAudioNative.queuedFrames(s.handle) == 0L
    }

    override fun hasPendingData(): Boolean {
        if (!usb) return super.hasPendingData()
        if (idle) return idleSaved?.isNotEmpty() == true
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
        if (idle) {
            // 閒置中跳轉：存起來的資料不要了，位置等新資料進來再算
            idleSaved = null
            idlePositionUs = C.TIME_UNSET
            startMediaUs = C.TIME_UNSET
            return
        }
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

    private fun scheduleIdle() {
        handler?.removeCallbacks(idleRelease)
        handler?.postDelayed(idleRelease, IDLE_RELEASE_MS)
    }

    /** 暫停太久：存下還沒送出的資料，交還 DAC 給系統（其他 App 可以用）。 */
    private fun goIdle() {
        if (!usb || playing || idle) return
        val s = session ?: return
        idlePositionUs = getCurrentPositionUs(false).takeIf { it != AudioSink.CURRENT_POSITION_NOT_SET } ?: C.TIME_UNSET
        idleSaved = if (started) UsbAudioNative.takeQueued(s.handle) else null
        val active = UsbExclusive.active.value
        UsbExclusive.release()
        UsbExclusive.markIdle(active)
        session = null
        idle = true
        Log.i(TAG, "暫停超過 ${IDLE_RELEASE_MS / 1000} 秒，交還 DAC（保留 ${idleSaved?.size ?: 0} bytes）")
    }

    /** 繼續播放：重新接管 DAC，先送閒置前存下的資料，位置接著算。 */
    private fun wake() {
        val f = fmt
        val s = UsbExclusive.acquire()
        if (s == null || f == null) {
            // 接不回來（拔掉了、權限沒了）：維持閒置狀態不送資料，重開輸出改用官方核心
            Log.w(TAG, "重新接管 DAC 失敗，改用官方核心")
            Handler(Looper.getMainLooper()).post { UsbExclusive.reopenOutput?.invoke() }
            return
        }
        session = s
        idle = false
        started = false
        pending = f
        applyPending() // 依原格式重開串流（startMediaUs 會被清掉，下面接回來）
        idleSaved?.let { UsbAudioNative.putRaw(s.handle, it) }
        idleSaved = null
        if (idlePositionUs != C.TIME_UNSET) {
            startMediaUs = idlePositionUs
            playedBase = 0
        }
        Log.i(TAG, "繼續播放，重新接管 DAC")
    }

    /** 改回官方核心：停串流、交還 DAC。 */
    private fun leaveUsb() {
        handler?.removeCallbacks(idleRelease)
        usb = false
        started = false
        fmt = null
        pending = null
        endRequested = false
        startMediaUs = C.TIME_UNSET
        idle = false
        idleSaved = null
        session = null
        UsbExclusive.release()
    }

    companion object {
        private const val TAG = "UsbExclusiveSink"
        const val IDLE_RELEASE_MS = 60_000L
    }
}
