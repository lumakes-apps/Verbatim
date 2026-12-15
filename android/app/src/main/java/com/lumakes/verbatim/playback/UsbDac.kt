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
 */
object UsbDac {
    private const val TAG = "UsbDac"
    private val USB_TYPES = setOf(AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET)

    /** 這首歌送到 DAC 的格式。[matched] = false 表示 DAC 不支援這個取樣率，交給系統轉換。 */
    data class Applied(val bitDepth: Int, val sampleRate: Int, val matched: Boolean)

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

    fun init(context: Context) {
        if (::am.isInitialized) return
        am = context.getSystemService(AudioManager::class.java)
        val main = Handler(Looper.getMainLooper())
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
        val options = runCatching { am.getSupportedMixerAttributes(device) }.getOrDefault(emptyList())
            .filter { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_DEFAULT && it.format.sampleRate == sampleRate }
        // 依位元深度挑：剛好相同最好，其次是更高的（補 0 不失真），最後才退到較低的
        val order = when (sourceBits) {
            16 -> listOf(16, 24, 32)
            24 -> listOf(24, 32, 16)
            else -> listOf(32, 24, 16)
        }
        val pick = order.firstNotNullOfOrNull { bits -> options.firstOrNull { bitsOf(it.format.encoding) == bits } }
        if (pick == null) {
            clear()
            setApplied(Applied(sourceBits, sampleRate, matched = false))
            Log.i(TAG, "DAC 不支援 $sampleRate Hz，交給系統轉換")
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
