package com.lumakes.verbatim.ui

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbManager
import android.util.Log
import androidx.core.content.ContextCompat
import com.lumakes.verbatim.playback.usb.UacDescriptors

/**
 * USB 獨占模式第 0 階段：取得 USB 權限、讀出 DAC 的描述元並解析，問 UAC2 時脈支援哪些取樣率。
 * 只讀：不 claim 介面、不送聲音，系統的 USB 音訊照常運作。結果同時寫到 logcat（tag UsbExclusive）。
 */
object UsbExclusiveProbe {
    private const val TAG = "UsbExclusive"
    private const val ACTION = "com.lumakes.verbatim.USB_PERMISSION"

    /** 找到 USB 音訊裝置就要權限（已有權限直接讀），結果用 [onResult] 回傳（主執行緒）。 */
    fun run(context: Context, onResult: (List<String>) -> Unit) {
        val um = context.getSystemService(UsbManager::class.java)
        val dev = um.deviceList.values.firstOrNull(::isAudio)
            ?: return onResult(listOf("沒有偵測到 USB 音訊裝置"))
        val main = android.os.Handler(android.os.Looper.getMainLooper())
        fun readAsync() = Thread { val r = read(um, dev); main.post { onResult(r) } }.start()
        if (um.hasPermission(dev)) return readAsync()
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                c.unregisterReceiver(this)
                val granted = i.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
                if (granted) readAsync() else onResult(listOf("沒有取得 USB 權限"))
            }
        }
        ContextCompat.registerReceiver(context, receiver, IntentFilter(ACTION), ContextCompat.RECEIVER_NOT_EXPORTED)
        val intent = Intent(ACTION).setPackage(context.packageName)
        um.requestPermission(dev, PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_MUTABLE))
    }

    /**
     * 第 1 階段：接管 DAC，以 [rate] Hz、[bits]-bit 送 [seconds] 秒靜音，量 DAC 實際消耗速度，結束後交還給系統。
     * 期間系統看不到這台 DAC（其他 App 沒聲音）。
     */
    fun silenceTest(context: Context, rate: Int, bits: Int, seconds: Int, onResult: (List<String>) -> Unit) {
        val um = context.getSystemService(UsbManager::class.java)
        val dev = um.deviceList.values.firstOrNull(::isAudio)
            ?: return onResult(listOf("沒有偵測到 USB 音訊裝置"))
        if (!um.hasPermission(dev)) return onResult(listOf("還沒有 USB 權限：先按一次「讀取 DAC 描述元」"))
        val main = android.os.Handler(android.os.Looper.getMainLooper())
        Thread {
            val lines = runCatching { silence(um, dev, rate, bits, seconds) }.getOrElse { listOf("錯誤：${it.message}") }
            lines.forEach { Log.i(TAG, it) }
            main.post { onResult(lines) }
        }.start()
    }

    private fun silence(um: UsbManager, dev: UsbDevice, rate: Int, bits: Int, seconds: Int): List<String> {
        val conn = um.openDevice(dev) ?: return listOf("無法開啟 USB 裝置")
        try {
            val d = UacDescriptors.parse(conn.rawDescriptors ?: return listOf("讀不到描述元"))
            if (!d.uac2) return listOf("目前只支援 UAC2 DAC")
            val alt = d.playback.firstOrNull { it.pcm && it.bitResolution == bits }
                ?: return listOf("DAC 沒有 $bits-bit PCM 格式")
            val ep = alt.dataEndpoint!!
            val clock = d.clockFor(alt) ?: d.clockSources.firstOrNull()?.id ?: return listOf("找不到時脈")
            val head = "測試：$rate Hz、$bits-bit、alt ${alt.alternate}、$seconds 秒靜音"
            Log.i(TAG, head)
            // 用 Android 自己的 API 卸下系統驅動並 claim（force = true）；原生層在同一個 fd 上接手
            val ctrl = dev.getInterface((0 until dev.interfaceCount).first { dev.getInterface(it).id == d.controlInterface && dev.getInterface(it).alternateSetting == 0 })
            val stream = dev.getInterface((0 until dev.interfaceCount).first { dev.getInterface(it).id == alt.interfaceNumber && dev.getInterface(it).alternateSetting == 0 })
            if (!conn.claimInterface(ctrl, true)) return listOf(head, "接管控制介面 #${ctrl.id} 失敗")
            if (!conn.claimInterface(stream, true)) return listOf(head, "接管串流介面 #${stream.id} 失敗")
            Log.i(TAG, "已用 claimInterface(force) 接管介面 #${ctrl.id}、#${stream.id}")
            val r = com.lumakes.verbatim.playback.usb.UsbAudioNative.silenceTest(
                conn.fileDescriptor, d.controlInterface ?: 0, alt.interfaceNumber, alt.alternate,
                ep.address, alt.feedbackEndpoint?.address ?: 0, clock,
                rate, alt.subslotBytes ?: 4, alt.channels ?: 2, ep.maxPacketBytes, seconds,
            )
            return listOf(head) + r.lines()
        } finally {
            conn.close()
        }
    }

    private fun isAudio(d: UsbDevice) = (0 until d.interfaceCount).any { d.getInterface(it).interfaceClass == UsbConstants.USB_CLASS_AUDIO }

    private fun read(um: UsbManager, dev: UsbDevice): List<String> {
        val conn = um.openDevice(dev) ?: return listOf("無法開啟 USB 裝置")
        val lines = try {
            val raw = conn.rawDescriptors ?: return listOf("讀不到描述元")
            Log.i(TAG, "raw ${raw.size} bytes: " + raw.joinToString("") { "%02x".format(it) })
            describe(dev, UacDescriptors.parse(raw), conn)
        } finally {
            conn.close()
        }
        lines.forEach { Log.i(TAG, it) }
        return lines
    }

    private fun describe(dev: UsbDevice, d: UacDescriptors.Device, conn: UsbDeviceConnection): List<String> {
        val out = mutableListOf<String>()
        out += "${dev.productName?.filter { it.isLetterOrDigit() || it == ' ' || it == '-' }?.trim() ?: "?"}（%04x:%04x）USB %x.%02x".format(d.vendorId, d.productId, d.usbVersion shr 8, d.usbVersion and 0xFF)
        out += "音訊規格：" + when (d.uacVersion) { 0x0200 -> "UAC2"; 0x0100 -> "UAC1"; null -> "沒有音訊控制介面"; else -> "bcdADC %04x".format(d.uacVersion) } +
            "，控制介面 #${d.controlInterface}"
        d.clockSources.forEach { c ->
            out += "時脈 #${c.id}：${c.type}，頻率${if (c.frequencyProgrammable) "可設定" else if (c.frequencyReadable) "唯讀" else "不可讀"}"
            if (d.uac2 && d.controlInterface != null) {
                out += "  取樣率：" + (frequencyRanges(conn, c.id, d.controlInterface)?.joinToString { r ->
                    if (r.first == r.last) khz(r.first) else "${khz(r.first)}–${khz(r.last)}"
                } ?: "查詢失敗（介面被系統驅動占用時可能不能問）")
                currentFrequency(conn, c.id, d.controlInterface)?.let { out += "  目前：${khz(it)} kHz" }
            }
        }
        d.clockSelectors.forEach { s -> out += "時脈選擇器 #${s.id}：輸入 ${s.inputs.joinToString()}" }
        d.featureUnits.forEach { f -> out += "音量單元 #${f.id}：${listOfNotNull("硬體音量".takeIf { f.masterVolume }, "各聲道硬體音量".takeIf { f.channelVolume }, "靜音".takeIf { f.masterMute }).ifEmpty { listOf("無主控制") }.joinToString("、")}" }
        val playback = d.playback
        out += "播放用 alt setting：${playback.size} 組"
        playback.forEach { a ->
            val ep = a.dataEndpoint!!
            val fb = a.feedbackEndpoint
            val sync = when (ep.sync) {
                UacDescriptors.SyncType.ASYNC -> "非同步" + (fb?.let { "，回饋 EP 0x%02x".format(it.address) } ?: if (ep.usage == UacDescriptors.EpUsage.IMPLICIT_FEEDBACK_DATA) "（隱式回饋）" else "（沒有回饋 EP）")
                UacDescriptors.SyncType.ADAPTIVE -> "自適應"
                UacDescriptors.SyncType.SYNC -> "同步"
                UacDescriptors.SyncType.NONE -> "無同步"
            }
            out += "  介面 #${a.interfaceNumber} alt ${a.alternate}：${if (a.pcm) "PCM" else "非 PCM"} ${a.bitResolution ?: "?"}-bit（佔 ${a.subslotBytes ?: "?"} bytes）${a.channels ?: "?"} 聲道，" +
                "EP 0x%02x 最大 %d bytes／間隔 %d，%s".format(ep.address, ep.maxPacketBytes, ep.interval, sync) +
                (d.clockFor(a)?.let { "，時脈 #$it" } ?: "") +
                (if (a.uac1Rates.isNotEmpty()) "，取樣率 ${a.uac1Rates.joinToString { khz(it) }}" else "")
        }
        return out
    }

    // UAC2 類別請求：介面收件、IN；wValue = 控制選擇子 << 8；wIndex = 實體 ID << 8 | 控制介面
    private const val REQ_IN_IF = 0xA1
    private const val CUR = 0x01
    private const val RANGE = 0x02
    private const val SAM_FREQ = 0x01

    private fun frequencyRanges(conn: UsbDeviceConnection, clock: Int, ctrlIf: Int): List<IntRange>? {
        val head = ByteArray(2)
        val wIndex = (clock shl 8) or ctrlIf
        if (conn.controlTransfer(REQ_IN_IF, RANGE, SAM_FREQ shl 8, wIndex, head, 2, 1000) < 2) return null
        val n = (head[0].toInt() and 0xFF) or ((head[1].toInt() and 0xFF) shl 8)
        val buf = ByteArray(2 + n * 12)
        val got = conn.controlTransfer(REQ_IN_IF, RANGE, SAM_FREQ shl 8, wIndex, buf, buf.size, 1000)
        return if (got < 2) null else UacDescriptors.parseFrequencyRanges(buf, got)
    }

    private fun currentFrequency(conn: UsbDeviceConnection, clock: Int, ctrlIf: Int): Int? {
        val buf = ByteArray(4)
        if (conn.controlTransfer(REQ_IN_IF, CUR, SAM_FREQ shl 8, (clock shl 8) or ctrlIf, buf, 4, 1000) < 4) return null
        return (0..3).sumOf { (buf[it].toInt() and 0xFF) shl (8 * it) }
    }

    private fun khz(hz: Int): String = (hz / 1000.0).let { if (it % 1.0 == 0.0) it.toInt().toString() else "%.1f".format(it) }
}
