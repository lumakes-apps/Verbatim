package com.lumakes.verbatim.playback.usb

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbManager
import android.util.Log
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * USB 獨占模式（自定義播放核心）的 DAC 連線：接管、依格式開串流、交還。
 * 由 [UsbExclusiveAudioSink] 在播放執行緒呼叫。
 */
object UsbExclusive {
    private const val TAG = "UsbExclusive"
    const val ACTION_PERMISSION = "com.lumakes.verbatim.USB_PERMISSION"

    /** 目前送到 DAC 的格式；null = 沒在用自定義核心 */
    data class Active(val deviceName: String, val sampleRate: Int, val bitDepth: Int)

    private val _active = MutableStateFlow<Active?>(null)
    val active: StateFlow<Active?> = _active.asStateFlow()

    private lateinit var um: UsbManager
    private lateinit var prefs: android.content.SharedPreferences

    fun init(context: Context) {
        um = context.getSystemService(UsbManager::class.java)
        prefs = context.getSharedPreferences("usb_exclusive", Context.MODE_PRIVATE)
    }

    fun findDac(): UsbDevice? = if (!::um.isInitialized) null else um.deviceList.values.firstOrNull { d ->
        (0 until d.interfaceCount).any { d.getInterface(it).interfaceClass == UsbConstants.USB_CLASS_AUDIO }
    }

    fun hasPermission(): Boolean = findDac()?.let(um::hasPermission) == true

    /** 向使用者要 USB 權限（系統對話框）。 */
    fun requestPermission(context: Context) {
        val dev = findDac() ?: return
        if (um.hasPermission(dev)) return
        val intent = Intent(ACTION_PERMISSION).setPackage(context.packageName)
        um.requestPermission(dev, PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_MUTABLE))
    }

    class Session internal constructor(
        val device: UsbDevice,
        private val conn: UsbDeviceConnection,
        val descriptors: UacDescriptors.Device,
        val handle: Long,
    ) {
        var rate = 0; private set
        var bits = 0; private set
        var alt: UacDescriptors.AltSetting? = null; private set
        val name: String = device.productName?.filter { it.isLetterOrDigit() || it == ' ' || it == '-' }?.trim() ?: "USB DAC"

        /** 這個 DAC 能不能用 [rate] 播放（UAC2 不在描述元裡列取樣率，先一律當作可以，start 失敗再退回）。 */
        fun pickAlt(sourceBits: Int): UacDescriptors.AltSetting? {
            val pcm = descriptors.playback.filter { it.pcm && it.channels == 2 && it.bitResolution != null }
            return pcm.filter { it.bitResolution!! >= sourceBits }.minByOrNull { it.bitResolution!! }
                ?: pcm.maxByOrNull { it.bitResolution!! }
        }

        /** 依格式開串流；同格式已在跑就沿用（無縫）。 */
        fun start(sampleRate: Int, sourceBits: Int): Boolean {
            val a = pickAlt(sourceBits) ?: return false
            if (sampleRate == rate && a == alt) return true
            val ep = a.dataEndpoint ?: return false
            val fb = a.feedbackEndpoint
            val ok = UsbAudioNative.start(
                handle, a.alternate, ep.address, ep.maxPacketBytes, fb?.address ?: 0, fb?.maxPacketBytes ?: 4,
                sampleRate, a.channels ?: 2, a.subslotBytes ?: 4, a.bitResolution ?: 24,
            )
            if (!ok) { rate = 0; alt = null; return false }
            rate = sampleRate; bits = a.bitResolution ?: 24; alt = a
            _active.value = Active(name, rate, bits)
            Log.i(TAG, "串流 $rate Hz、$bits-bit（來源 $sourceBits-bit）")
            return true
        }

        internal fun close() {
            UsbAudioNative.close(handle)
            runCatching {
                descriptors.controlInterface?.let { id -> iface(id)?.let(conn::releaseInterface) }
                alt?.interfaceNumber?.let { id -> iface(id)?.let(conn::releaseInterface) }
            }
            conn.close()
            _active.value = null
            Log.i(TAG, "已交還 DAC")
        }

        private fun iface(id: Int) = (0 until device.interfaceCount).map(device::getInterface).firstOrNull { it.id == id && it.alternateSetting == 0 }
    }

    @Volatile private var session: Session? = null

    /** 接管 DAC（已接管就沿用）。沒有 DAC、沒有權限、不是 UAC2、接管失敗都回傳 null（改用官方核心）。 */
    @Synchronized
    fun acquire(): Session? {
        session?.let { s -> if (findDac()?.deviceName == s.device.deviceName) return s else releaseLocked() }
        val dev = findDac() ?: return null
        if (!um.hasPermission(dev)) { Log.i(TAG, "沒有 USB 權限，改用官方核心"); return null }
        val conn = um.openDevice(dev) ?: return null
        val d = UacDescriptors.parse(conn.rawDescriptors ?: ByteArray(0))
        val ctrl = d.controlInterface
        val streamIf = d.playback.firstOrNull()?.interfaceNumber
        val clock = d.playback.firstOrNull()?.let(d::clockFor) ?: d.clockSources.firstOrNull()?.id
        if (!d.uac2 || ctrl == null || streamIf == null || clock == null) {
            Log.i(TAG, "不是可用的 UAC2 DAC，改用官方核心"); conn.close(); return null
        }
        fun iface(id: Int) = (0 until dev.interfaceCount).map(dev::getInterface).firstOrNull { it.id == id && it.alternateSetting == 0 }
        if (iface(ctrl)?.let { conn.claimInterface(it, true) } != true || iface(streamIf)?.let { conn.claimInterface(it, true) } != true) {
            Log.w(TAG, "接管介面失敗"); conn.close(); return null
        }
        val handle = UsbAudioNative.open(conn.fileDescriptor, ctrl, streamIf, clock)
        if (handle == 0L) { conn.close(); return null }
        // 自動化測試用（adb 寫 shared_prefs/usb_exclusive.xml 的 testMute）：照常播放但送 0
        UsbAudioNative.setTestMute(prefs.getBoolean("testMute", false).also { if (it) Log.i(TAG, "測試靜音開啟") })
        return Session(dev, conn, d, handle).also { session = it; Log.i(TAG, "已接管 ${it.name}") }
    }

    @Synchronized
    fun release() = releaseLocked()

    private fun releaseLocked() {
        session?.close()
        session = null
    }
}
