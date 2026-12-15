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
     * 對每個 bit-perfect 組合：設定偏好 → 開一條同格式的 AudioTrack 送 3 秒數位靜音、量實際速度 → 清除偏好。
     * 會阻塞，請在背景執行緒呼叫。
     */
    fun tryBitPerfect(context: Context): ProbeReport {
        val title = "試開 Bit-perfect"
        if (Build.VERSION.SDK_INT < 34) return ProbeReport.plain(title, listOf("需要 Android 14 以上"))
        val am = context.getSystemService(AudioManager::class.java)
        val dac = usbOutputs(am).firstOrNull() ?: return ProbeReport.plain(title, listOf("沒有偵測到 USB DAC"))
        val candidates = am.getSupportedMixerAttributes(dac)
            .filter { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_BIT_PERFECT }
            .sortedWith(compareBy({ it.format.sampleRate }, { it.format.encoding }))
        if (candidates.isEmpty()) return ProbeReport.plain(title, listOf("${dac.productName} 沒有回報任何 bit-perfect 組合"), "這台 DAC 在 Android 原生核心下無法直通，建議改用「USB 獨占」核心（設定 → 播放）。")
        val lines = candidates.map { mixer ->
            val f = mixer.format
            val set = runCatching { am.setPreferredMixerAttributes(musicAttrs, dac, mixer) }.getOrElse { Log.w(TAG, "set", it); false }
            val result = if (set) runCatching { playSilence(dac, f, 3.0) } else null
            runCatching { am.clearPreferredMixerAttributes(musicAttrs, dac) }
            judge(f, set, result, "直通").also { Log.i(TAG, "${it.label} → ${it.result}") }
        }
        return ProbeReport(title, lines, adviceFor(lines))
    }

    /** 一般混音器（DEFAULT）組合：逐一設成偏好、用 Float 送 6 秒靜音，量實際速度。 */
    fun tryMixerRates(context: Context): ProbeReport {
        val title = "混音器取樣率"
        if (Build.VERSION.SDK_INT < 34) return ProbeReport.plain(title, listOf("需要 Android 14 以上"))
        val am = context.getSystemService(AudioManager::class.java)
        val dac = usbOutputs(am).firstOrNull() ?: return ProbeReport.plain(title, listOf("沒有偵測到 USB DAC"))
        val mixers = am.getSupportedMixerAttributes(dac).filter { it.mixerBehavior == AudioMixerAttributes.MIXER_BEHAVIOR_DEFAULT }
            .sortedWith(compareBy({ it.format.sampleRate }, { it.format.encoding }))
        val lines = mixers.map { mixer ->
            val f = mixer.format
            val set = runCatching { am.setPreferredMixerAttributes(musicAttrs, dac, mixer) }.getOrElse { Log.w(TAG, "set", it); false }
            val trackFmt = AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_FLOAT).setSampleRate(f.sampleRate).setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build()
            val result = if (set) runCatching { playSilence(dac, trackFmt, 6.0) } else null
            runCatching { am.clearPreferredMixerAttributes(musicAttrs, dac) }
            Thread.sleep(700)
            judge(f, set, result, "正常").also { Log.i(TAG, "${it.label} → ${it.result}") }
        }
        return ProbeReport(title, lines, adviceFor(lines))
    }

    /** 一個格式的結果：設定、路由、取樣率、實測速度依序檢查。 */
    private fun judge(f: AudioFormat, set: Boolean, result: Result<Silence>?, pass: String): ProbeLine {
        val label = "${khzLabel(f.sampleRate)} kHz · ${bitsLabel(f.encoding)}"
        if (!set) return ProbeLine(label, "✗ 無法設定", false)
        val s = result?.getOrNull() ?: return ProbeLine(label, "✗ 開不起來", false)
        if (!s.toDac) return ProbeLine(label, "✗ 沒有送到 DAC", false)
        if (s.sampleRate != f.sampleRate) return ProbeLine(label, "✗ 變成 ${khzLabel(s.sampleRate)} kHz", false)
        val speed = s.speed ?: return ProbeLine(label, "? 沒量到速度", null)
        val off = (speed - 1) * 100
        if (kotlin.math.abs(off) > 0.2) return ProbeLine(label, "✗ 時脈錯（${if (off > 0) "快" else "慢"} %.1f%%）".format(kotlin.math.abs(off)), false, clock = true)
        return ProbeLine(label, "✓ $pass", true)
    }

    private fun adviceFor(lines: List<ProbeLine>): String? {
        if (lines.isEmpty()) return null
        val bad = lines.filter { it.ok == false }
        val clock = bad.filter { it.clock }
        return when {
            bad.isEmpty() && lines.all { it.ok == true } -> "全部格式都正常。"
            clock.isNotEmpty() && clock.all { it.label.startsWith("44.1") || it.label.startsWith("88.2") || it.label.startsWith("176.4") } ->
                "這台 DAC 在 Android 原生核心下 44.1k 系列會變調，建議改用「USB 獨占」核心（設定 → 播放）。"
            clock.isNotEmpty() -> "有 ${clock.size} 種格式時脈不對（音高會偏），建議改用「USB 獨占」核心（設定 → 播放）。"
            bad.isNotEmpty() -> "有 ${bad.size} 種格式不能直通，播放這些格式時會交給系統轉換。"
            else -> "有些格式沒量到速度，可以再跑一次。"
        }
    }

    private fun khzLabel(rate: Int): String = if (rate % 1000 == 0) "${rate / 1000}" else "%.1f".format(rate / 1000.0)
    private fun bitsLabel(enc: Int) = when (enc) {
        AudioFormat.ENCODING_PCM_16BIT -> "16-bit"
        AudioFormat.ENCODING_PCM_24BIT_PACKED -> "24-bit"
        AudioFormat.ENCODING_PCM_32BIT -> "32-bit"
        AudioFormat.ENCODING_PCM_FLOAT -> "Float"
        else -> encodingName(enc)
    }

    private class Silence(val sampleRate: Int, val toDac: Boolean, val speed: Double?)

    private fun playSilence(dac: AudioDeviceInfo, f: AudioFormat, seconds: Double): Silence {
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
            return Silence(track.sampleRate, routed?.id == dac.id || routed?.type in USB_TYPES, rate)
        } finally {
            runCatching { track.stop() }
            track.release()
        }
    }
}

/** 診斷結果的一行：格式＋結果；ok = null 表示只是資訊。 */
data class ProbeLine(val label: String, val result: String = "", val ok: Boolean? = null, val clock: Boolean = false)

/** 一次診斷的結果，畫在「上次結果」卡上，也能整段複製。 */
data class ProbeReport(val title: String, val lines: List<ProbeLine>, val hint: String? = null, val at: Long = System.currentTimeMillis(), val tookMs: Long = 0) {
    fun text(): String = buildString {
        appendLine("■ $title")
        lines.forEach { appendLine(if (it.result.isEmpty()) it.label else "${it.label}  ${it.result}") }
        hint?.let { appendLine("建議：$it") }
    }.trimEnd()

    companion object {
        fun plain(title: String, lines: List<String>, hint: String? = null) = ProbeReport(title, lines.map { ProbeLine(it) }, hint)
    }
}
