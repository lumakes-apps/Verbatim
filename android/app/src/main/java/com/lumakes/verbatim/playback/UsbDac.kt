package com.lumakes.verbatim.playback

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioAttributes
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioMixerAttributes
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import com.lumakes.verbatim.data.PlaybackSettings
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.launch

/**
 * USB DAC：每次建立 AudioTrack 前，把系統混音器設成跟這首歌相同的取樣率與位元深度
 * （AudioManager.setPreferredMixerAttributes，Android 14+）。
 *
 * 不是嚴格的 bit-perfect：資料仍經過系統混音器。但取樣率相同就不會重新取樣，
 * 手機音量開滿、沒有其他聲音時，數值會原樣送到 DAC。
 * Pixel 7 的廠商設定沒有開放 MIXER_BEHAVIOR_BIT_PERFECT，所以只能走這條（實測紀錄見 UsbDacProbe）。
 *
 * 設定成功不代表 DAC 真的照這個時脈跑：Pixel 7 + ROSE RZ500S 開 44.1 kHz 系列時，DAC 實際仍以 48 kHz 系列在跑，
 * 速度與音高偏高 8.9%；16-bit 也不對。所以每次開啟後用 AudioTrack 時間戳實測速度（[watch]），
 * 不對就記住這台 DAC 的這個格式不能用，重開輸出改由系統轉換。
 */
object UsbDac {
    private const val TAG = "UsbDac"
    private val USB_TYPES = setOf(AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET)

    /** 這首歌送到 DAC 的格式。[matched] = false 表示 DAC 不支援這個取樣率，交給系統轉換。 */
    data class Applied(
        val bitDepth: Int,
        val sampleRate: Int,
        val matched: Boolean,
        /** 實測播放速度（1.0 正常）；null = 還沒量到 */
        val measured: Double? = null,
        /** DAC 在這個格式下速度不對，改由系統轉換 */
        val clockFault: Boolean = false,
    )

    data class Status(
        val name: String,
        /** null：還沒播放，或「一般」模式（由系統決定格式） */
        val applied: Applied? = null,
        val volumeAtMax: Boolean = true,
        /** 裝置太舊（Android 13 以下）無法指定格式 */
        val unsupported: Boolean = false,
    ) {
        /** 這條路徑能不能把數值原樣送到 DAC */
        val exact: Boolean get() = !unsupported && applied?.matched == true && volumeAtMax
    }

    private val _status = MutableStateFlow<Status?>(null)
    /** null = 沒有接 USB DAC */
    val status: StateFlow<Status?> = _status.asStateFlow()

    private lateinit var am: AudioManager
    private val musicAttrs: AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build()

    @Volatile private var dac: AudioDeviceInfo? = null
    @Volatile private var preferred: Any? = null // AudioMixerAttributes（API 34+）
    @Volatile private var lastTrack: Pair<Int, Int>? = null // encoding, sampleRate

    /** 來源位元深度的提示（float 輸出時分不出 24 / 32-bit），由 OutputInspector 更新。 */
    @Volatile var sourceBitDepthHint: Int? = null

    /** 重開輸出（放掉 AudioTrack 再建）；PlayerHolder 設定，主執行緒呼叫。 */
    var reopenOutput: (() -> Unit)? = null

    private lateinit var prefs: android.content.SharedPreferences
    /** 這台 DAC 實測不能用的格式："24@44100"、整個取樣率 "*@44100"、整個位元深度 "16@*" */
    @Volatile private var faulty: Set<String> = emptySet()
    private val main = Handler(Looper.getMainLooper())

    fun init(context: Context) {
        if (::am.isInitialized) return
        am = context.getSystemService(AudioManager::class.java)
        prefs = context.getSharedPreferences("usb_dac", Context.MODE_PRIVATE)
        am.registerAudioDeviceCallback(object : AudioDeviceCallback() {
            override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) = refreshDevice()
            override fun onAudioDevicesRemoved(removed: Array<out AudioDeviceInfo>) = refreshDevice()
        }, main)
        ContextCompat.registerReceiver(context, object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) = refreshVolume()
        }, IntentFilter("android.media.VOLUME_CHANGED_ACTION"), ContextCompat.RECEIVER_NOT_EXPORTED)
        // 切到「一般」模式：放掉指定的格式；切回 Bit-perfect：下次建 AudioTrack 時再設
        CoroutineScope(SupervisorJob() + Dispatchers.Main).launch {
            PlaybackSettings.outputMode.drop(1).collect { mode ->
                if (mode != OutputMode.BIT_EXACT) clear() else lastTrack?.let { (enc, rate) -> prepare(enc, rate) }
            }
        }
        refreshDevice()
    }

    private fun refreshDevice() {
        val found = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).firstOrNull { it.type in USB_TYPES }
        if (found?.id == dac?.id && (found == null) == (_status.value == null)) return
        dac = found
        preferred = null
        faulty = found?.let { prefs.getStringSet(faultKey(it), null)?.toSet() }.orEmpty()
        if (found == null) {
            _status.value = null
            Log.i(TAG, "DAC removed")
            return
        }
        Log.i(TAG, "DAC ${found.productName} rates=${found.sampleRates.joinToString()}")
        _status.value = Status(found.productName.toString(), unsupported = Build.VERSION.SDK_INT < 34, volumeAtMax = volumeAtMax())
        // 播放中插上 DAC：用目前這首的格式設好，下一次建 AudioTrack 時生效
        lastTrack?.let { (enc, rate) -> prepare(enc, rate) }
    }

    private fun refreshVolume() {
        val s = _status.value ?: return
        val max = volumeAtMax()
        if (s.volumeAtMax != max) _status.value = s.copy(volumeAtMax = max)
    }

    private fun volumeAtMax() = am.getStreamVolume(AudioManager.STREAM_MUSIC) >= am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)

    /**
     * ExoPlayer 建立 AudioTrack 之前呼叫（播放執行緒）。[encoding] 是 android.media.AudioFormat 的編碼。
     * 系統在建立 AudioTrack 時決定要開哪個輸出，所以要在這之前設好。
     */
    fun prepare(encoding: Int, sampleRate: Int) {
        lastTrack = encoding to sampleRate
        val device = dac ?: return
        if (Build.VERSION.SDK_INT < 34) return
        if (PlaybackSettings.outputMode.value != OutputMode.BIT_EXACT) { clear(); return }
        apply34(device, encoding, sampleRate)
    }

    @RequiresApi(34)
    private fun apply34(device: AudioDeviceInfo, encoding: Int, sampleRate: Int) {
        val sourceBits = when (encoding) {
            AudioFormat.ENCODING_PCM_16BIT -> 16
            AudioFormat.ENCODING_PCM_24BIT_PACKED -> 24
            AudioFormat.ENCODING_PCM_32BIT -> 32
            else -> sourceBitDepthHint?.coerceIn(24, 32) ?: 24 // float：24-bit 來源（最常見）
        }
        val all = runCatching { am.getSupportedMixerAttributes(device) }.getOrDefault(emptyList())
            .filter { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_DEFAULT && it.format.sampleRate == sampleRate }
        val options = all.filter { m -> bitsOf(m.format.encoding)?.let { !isFaulty(it, sampleRate) } ?: false }
        // 依位元深度挑：剛好相同或更高的（補 0 不失真）優先，最後才退到較低的。
        // 16-bit 來源也先用 24-bit：有些 DAC 在 16-bit 時格式對不上（RZ500S 實測速度 ×1.5）
        val order = when (sourceBits) {
            16 -> listOf(24, 32, 16)
            24 -> listOf(24, 32, 16)
            else -> listOf(32, 24, 16)
        }
        val pick = order.firstNotNullOfOrNull { bits -> options.firstOrNull { bitsOf(it.format.encoding) == bits } }
        if (pick == null) {
            clear()
            val fault = all.isNotEmpty()
            setApplied(Applied(sourceBits, sampleRate, matched = false, clockFault = fault))
            Log.i(TAG, if (fault) "DAC 在 $sampleRate Hz 實測速度不對，交給系統轉換" else "DAC 不支援 $sampleRate Hz，交給系統轉換")
            return
        }
        val current = preferred as? AudioMixerAttributes
        val ok = current == pick || runCatching { am.setPreferredMixerAttributes(musicAttrs, device, pick) }
            .onFailure { Log.w(TAG, "setPreferredMixerAttributes", it) }.getOrDefault(false)
        if (ok) preferred = pick else preferred = null
        val bits = bitsOf(pick.format.encoding) ?: sourceBits
        setApplied(Applied(bits, sampleRate, matched = ok && bits >= sourceBits))
        Log.i(TAG, "mixer → ${bits}-bit $sampleRate Hz ok=$ok (track enc=$encoding)")
    }

    private fun isFaulty(bits: Int, rate: Int) = "$bits@$rate" in faulty || "*@$rate" in faulty || "$bits@*" in faulty

    private fun faultKey(d: AudioDeviceInfo) = "faulty:${d.productName}"

    // ---- 實測速度 ----

    private var watchGen = 0

    /**
     * AudioTrack 建好之後呼叫（任何執行緒）。DAC 以指定格式開啟時，播放 1.5 秒後量 3 秒的時間戳，
     * 算出 DAC 實際消耗的速度；偏差超過 1%（44.1 ↔ 48 kHz 是 8.8%）就判定這個格式不能用。
     */
    fun watch(track: android.media.AudioTrack) {
        main.post {
            val a = _status.value?.applied?.takeIf { it.matched } ?: return@post
            val gen = ++watchGen
            val ref = java.lang.ref.WeakReference(track)
            val ts = android.media.AudioTimestamp()
            var playingTicks = 0
            var first: Pair<Long, Long>? = null
            val tick = object : Runnable {
                override fun run() {
                    if (gen != watchGen) return
                    val t = ref.get() ?: return
                    val playing = runCatching { t.playState == android.media.AudioTrack.PLAYSTATE_PLAYING }.getOrDefault(false)
                    if (t.state == android.media.AudioTrack.STATE_UNINITIALIZED) return
                    if (!playing) { playingTicks = 0; first = null; main.postDelayed(this, TICK_MS); return }
                    playingTicks++
                    val got = runCatching { t.getTimestamp(ts) }.getOrDefault(false)
                    if (got && playingTicks >= WARMUP_TICKS) {
                        val f = first
                        if (f == null) first = ts.framePosition to ts.nanoTime
                        else if (ts.nanoTime - f.second >= WINDOW_NS) {
                            val ratio = (ts.framePosition - f.first) * 1e9 / (ts.nanoTime - f.second) / t.sampleRate
                            verdict(a, ratio)
                            return
                        }
                    }
                    main.postDelayed(this, TICK_MS)
                }
            }
            main.postDelayed(tick, TICK_MS)
        }
    }

    private fun verdict(a: Applied, ratio: Double) {
        Log.i(TAG, "measured ×%.4f for ${a.bitDepth}-bit ${a.sampleRate} Hz".format(ratio))
        val current = _status.value?.applied
        if (kotlin.math.abs(ratio - 1.0) <= 0.01) {
            if (current == a) setApplied(a.copy(measured = ratio))
            return
        }
        val device = dac ?: return
        // 24/32-bit 不對 → 時脈問題，整個取樣率都不用；16-bit 不對 → 格式問題，16-bit 都不用
        val key = if (a.bitDepth == 16) "16@*" else "*@${a.sampleRate}"
        faulty = faulty + key
        prefs.edit().putStringSet(faultKey(device), faulty).apply()
        Log.w(TAG, "DAC ${device.productName} 在 ${a.bitDepth}-bit ${a.sampleRate} Hz 速度不對（×%.4f），記為不可用：$key".format(ratio))
        setApplied(a.copy(matched = false, measured = ratio, clockFault = true))
        reopenOutput?.invoke()
    }

    /** 診斷工具用：忘記實測不能用的格式，重新測一次。 */
    fun forgetFaults() {
        val device = dac ?: return
        faulty = emptySet()
        prefs.edit().remove(faultKey(device)).apply()
    }

    private const val TICK_MS = 500L
    private const val WARMUP_TICKS = 3
    private const val WINDOW_NS = 3_000_000_000L

    private fun setApplied(a: Applied?) {
        val s = _status.value ?: return
        _status.value = s.copy(applied = a, volumeAtMax = volumeAtMax())
    }

    private fun bitsOf(encoding: Int) = when (encoding) {
        AudioFormat.ENCODING_PCM_16BIT -> 16
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> 24
        AudioFormat.ENCODING_PCM_32BIT -> 32
        else -> null
    }

    private fun clear() {
        val device = dac
        if (Build.VERSION.SDK_INT >= 34 && device != null && preferred != null) {
            runCatching { am.clearPreferredMixerAttributes(musicAttrs, device) }
            Log.i(TAG, "mixer preference cleared")
        }
        preferred = null
        setApplied(null)
    }
}
