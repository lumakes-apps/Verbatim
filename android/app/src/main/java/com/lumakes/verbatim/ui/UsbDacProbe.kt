package com.lumakes.verbatim.ui

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioMixerAttributes
import android.media.AudioTrack
import android.os.Build
import android.util.Log

/**
 * USB DAC 探測（只查詢；試開 bit-perfect 時只送數位靜音，不會發出聲音）。
 * 結果同時寫進 logcat，tag = UsbDac。
 */
object UsbDacProbe {
    private const val TAG = "UsbDac"
    private val USB_TYPES = setOf(AudioDeviceInfo.TYPE_USB_DEVICE, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_ACCESSORY)

    private val musicAttrs: AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build()

    private fun usbOutputs(am: AudioManager) = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).filter { it.type in USB_TYPES }

    fun encodingName(enc: Int) = when (enc) {
        AudioFormat.ENCODING_PCM_16BIT -> "PCM16"
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> "PCM24"
        AudioFormat.ENCODING_PCM_32BIT -> "PCM32"
        AudioFormat.ENCODING_PCM_FLOAT -> "FLOAT"
        AudioFormat.ENCODING_PCM_8BIT -> "PCM8"
        else -> "enc$enc"
    }

    private fun typeName(t: Int) = when (t) {
        AudioDeviceInfo.TYPE_USB_DEVICE -> "USB_DEVICE"
        AudioDeviceInfo.TYPE_USB_HEADSET -> "USB_HEADSET"
        AudioDeviceInfo.TYPE_USB_ACCESSORY -> "USB_ACCESSORY"
        else -> "type$t"
    }

    private fun rates(r: IntArray) = if (r.isEmpty()) "任意" else r.sorted().joinToString(" ") { if (it % 1000 == 0) "${it / 1000}k" else "%.1fk".format(it / 1000.0) }

    /** 列出 USB 輸出裝置與它回報的格式。 */
    fun describe(context: Context): List<String> {
        val am = context.getSystemService(AudioManager::class.java)
        val out = mutableListOf("Android ${Build.VERSION.RELEASE}（API ${Build.VERSION.SDK_INT}）· ${Build.MODEL}")
        val usb = usbOutputs(am)
        if (usb.isEmpty()) {
            out += "沒有偵測到 USB 音訊輸出裝置。"
            out += "目前的輸出：" + am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).joinToString { "${it.productName}(${it.type})" }
        }
        usb.forEach { d ->
            out += "■ ${d.productName} · ${typeName(d.type)} · id ${d.id}"
            out += "  取樣率：${rates(d.sampleRates)}"
            out += "  格式：" + (d.encodings.takeIf { it.isNotEmpty() }?.joinToString(" ") { encodingName(it) } ?: "任意")
            out += "  聲道數：" + (d.channelCounts.takeIf { it.isNotEmpty() }?.joinToString(" ") ?: "任意")
            d.audioProfiles.forEach { p ->
                out += "  profile ${encodingName(p.format)}：${rates(p.sampleRates)}"
            }
            if (Build.VERSION.SDK_INT >= 34) {
                val mixers = am.getSupportedMixerAttributes(d)
                val bp = mixers.filter { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT }
                out += "  Bit-perfect 可用組合：${bp.size} 個（全部混音器組合 ${mixers.size} 個）"
                mixers.forEach { m -> out += "    mixer ${encodingName(m.format.encoding)} ${m.format.sampleRate} ch=0x${Integer.toHexString(m.format.channelMask)} behavior=${m.mixerBehavior}" }
                bp.groupBy { it.format.encoding }.forEach { (enc, list) ->
                    out += "    ${encodingName(enc)}：" + rates(list.map { it.format.sampleRate }.distinct().toIntArray())
                }
            } else out += "  這版 Android 沒有 bit-perfect 模式（需要 Android 14）"
        }
        out.forEach { Log.i(TAG, it) }
        return out
    }

    /**
     * 對每個 bit-perfect 組合：設定偏好 → 開一條同格式的 AudioTrack 送 0.8 秒數位靜音 → 看系統是否接受 → 清除偏好。
     * 會阻塞，請在背景執行緒呼叫。
     */
    fun tryBitPerfect(context: Context): List<String> {
        if (Build.VERSION.SDK_INT < 34) return listOf("需要 Android 14 以上").onEach { Log.i(TAG, it) }
        val am = context.getSystemService(AudioManager::class.java)
        val dac = usbOutputs(am).firstOrNull() ?: return listOf("沒有偵測到 USB DAC").onEach { Log.i(TAG, it) }
        val out = mutableListOf("試開 bit-perfect：${dac.productName}")
        val candidates = am.getSupportedMixerAttributes(dac)
            .filter { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT }
            .sortedWith(compareBy({ it.format.encoding }, { it.format.sampleRate }))
        if (candidates.isEmpty()) out += "這個 DAC 沒有回報任何 bit-perfect 組合"
        candidates.forEach { mixer ->
            val f = mixer.format
            val label = "${encodingName(f.encoding)} ${f.sampleRate / 1000.0}k"
            val set = runCatching { am.setPreferredMixerAttributes(musicAttrs, dac, mixer) }.getOrElse { Log.w(TAG, "set $label", it); false }
            var line = "$label → 設定${if (set) "成功" else "失敗"}"
            if (set) {
                val result = runCatching { playSilence(dac, f) }.getOrElse { "AudioTrack 錯誤：${it.message}" }
                val preferred = am.getPreferredMixerAttributes(musicAttrs, dac)
                line += "；$result；偏好仍在：${preferred?.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT}"
            }
            runCatching { am.clearPreferredMixerAttributes(musicAttrs, dac) }
            out += line
            Log.i(TAG, line)
        }
        return out
    }

    /**
     * 一般混音器（DEFAULT）組合：逐一設成偏好、送 3 秒靜音，期間可用 dumpsys media.audio_flinger 看輸出執行緒的實際格式。
     */
    fun tryMixerRates(context: Context): List<String> {
        if (Build.VERSION.SDK_INT < 34) return listOf("需要 Android 14 以上")
        val am = context.getSystemService(AudioManager::class.java)
        val dac = usbOutputs(am).firstOrNull() ?: return listOf("沒有偵測到 USB DAC").onEach { Log.i(TAG, it) }
        val out = mutableListOf("混音器取樣率測試：${dac.productName}")
        val mixers = am.getSupportedMixerAttributes(dac).filter { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_DEFAULT }
            .sortedWith(compareBy({ it.format.encoding }, { it.format.sampleRate }))
        mixers.forEach { mixer ->
            val f = mixer.format
            val label = "${encodingName(f.encoding)} ${f.sampleRate}"
            Log.i(TAG, "BEGIN $label")
            val set = runCatching { am.setPreferredMixerAttributes(musicAttrs, dac, mixer) }.getOrElse { Log.w(TAG, "set $label", it); false }
            var line = "$label → 設定${if (set) "成功" else "失敗"}"
            if (set) {
                // AudioTrack 用 FLOAT、同取樣率，模擬 ExoPlayer 的輸出
                val trackFmt = AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_FLOAT).setSampleRate(f.sampleRate).setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build()
                line += "；" + runCatching { playSilence(dac, trackFmt, 6.0) }.getOrElse { "AudioTrack 錯誤：${it.message}" }
            }
            runCatching { am.clearPreferredMixerAttributes(musicAttrs, dac) }
            Log.i(TAG, "END $line")
            out += line
            Thread.sleep(700)
        }
        return out
    }

    private fun playSilence(dac: AudioDeviceInfo, f: AudioFormat, seconds: Double = 0.8): String {
        val channelMask = if (f.channelMask != 0 && f.channelMask != AudioFormat.CHANNEL_INVALID) f.channelMask else AudioFormat.CHANNEL_OUT_STEREO
        val fmt = AudioFormat.Builder().setEncoding(f.encoding).setSampleRate(f.sampleRate).setChannelMask(channelMask).build()
        val minBuf = AudioTrack.getMinBufferSize(f.sampleRate, channelMask, f.encoding).coerceAtLeast(4096)
        val track = AudioTrack.Builder().setAudioAttributes(musicAttrs).setAudioFormat(fmt)
            .setTransferMode(AudioTrack.MODE_STREAM).setBufferSizeInBytes(minBuf * 2).build()
        try {
            track.setPreferredDevice(dac)
            track.play()
            val frameBytes = fmt.frameSizeInBytes
            // 用 ByteBuffer 寫：FLOAT 編碼不接受 byte[]（會回 ERROR_INVALID_OPERATION）
            val chunk = java.nio.ByteBuffer.allocateDirect(minBuf).order(java.nio.ByteOrder.nativeOrder())
            val total = (f.sampleRate * seconds).toLong() * frameBytes
            var written = 0L
            var routed: AudioDeviceInfo? = null
            // 用 AudioTrack 時間戳量 DAC 實際消耗的速度（時脈不對 → 速度與音高偏差）
            val ts = android.media.AudioTimestamp()
            var first: Pair<Long, Long>? = null
            var last: Pair<Long, Long>? = null
            val warmup = f.sampleRate.toLong() * 3 / 2 * frameBytes
            while (written < total) {
                chunk.clear(); chunk.limit(minOf(chunk.capacity().toLong(), total - written).toInt())
                val n = track.write(chunk, chunk.remaining(), AudioTrack.WRITE_BLOCKING)
                if (n <= 0) { Log.w(TAG, "write → $n"); break }
                written += n
                if (routed == null) routed = track.routedDevice
                if (written > warmup && track.getTimestamp(ts)) {
                    if (first == null) first = ts.framePosition to ts.nanoTime else last = ts.framePosition to ts.nanoTime
                }
            }
            routed = track.routedDevice ?: routed
            val rate = if (first != null && last != null && last.second > first.second)
                (last.first - first.first) * 1e9 / (last.second - first.second) / f.sampleRate else null
            val rateText = rate?.let { "；實測速度 ×%.4f".format(it) } ?: ""
            return "實際取樣率 ${track.sampleRate}、走 ${routed?.productName ?: "?"}$rateText"
        } finally {
            runCatching { track.stop() }
            track.release()
        }
    }
}
