package com.lumakes.verbatim.playback.usb

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import com.lumakes.verbatim.data.PlaybackSettings
import com.lumakes.verbatim.playback.PlaybackEngine
import java.util.concurrent.Executors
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

    /**
     * 目前送到 DAC 的格式；null = 沒在用自定義核心。
     * [sourceBits] ≤ [bitDepth] 時數值原樣送達（16-bit 放進 24-bit 只是補 0）。
     * [idle] = 暫停太久，DAC 已暫時交還系統（繼續播放時再接管）。
     */
    data class Active(val deviceName: String, val sampleRate: Int, val bitDepth: Int, val sourceBits: Int, val idle: Boolean = false) {
        val exact: Boolean get() = sourceBits <= bitDepth
    }

    private val _active = MutableStateFlow<Active?>(null)
    val active: StateFlow<Active?> = _active.asStateFlow()

    /** DAC 的硬體音量：[index] 0..[steps]，每格 [stepDb] dB，[index] = [steps] 是 DAC 的最大音量（[maxDb]）。 */
    data class Volume(val db: Double, val minDb: Double, val maxDb: Double, val stepDb: Double) {
        val steps: Int get() = Math.round((maxDb - minDb) / stepDb).toInt()
        val index: Int get() = Math.round((db - minDb) / stepDb).toInt().coerceIn(0, steps)
    }

    private val _volume = MutableStateFlow<Volume?>(null)
    /** null = 不在獨占模式，或 DAC 沒有可控的硬體音量 */
    val volume: StateFlow<Volume?> = _volume.asStateFlow()

    private lateinit var um: UsbManager
    private lateinit var prefs: android.content.SharedPreferences
    private lateinit var app: Context
    private val main = Handler(Looper.getMainLooper())
    private val control = Executors.newSingleThreadExecutor { Thread(it, "UsbExclusiveControl") }

    /** 需要重開輸出（換核心）時呼叫：PlayerHolder 設定，主執行緒呼叫。 */
    var reopenOutput: (() -> Unit)? = null
    /** DAC 在獨占播放時被拔掉：PlayerHolder 設定（暫停並改用官方核心）。 */
    var onDeviceLost: (() -> Unit)? = null

    fun init(context: Context) {
        if (::um.isInitialized) return
        app = context.applicationContext
        um = context.getSystemService(UsbManager::class.java)
        prefs = context.getSharedPreferences("usb_exclusive", Context.MODE_PRIVATE)
        // 拿到權限：自定義核心馬上接手
        ContextCompat.registerReceiver(context, object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                val granted = i.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
                Log.i(TAG, "USB 權限：${if (granted) "允許" else "拒絕"}")
                if (granted && PlaybackSettings.engine.value == PlaybackEngine.CUSTOM) reopenOutput?.invoke()
            }
        }, IntentFilter(ACTION_PERMISSION), ContextCompat.RECEIVER_NOT_EXPORTED)
        // 插上 DAC（自定義核心）：要權限，有權限就馬上接手。
        // 用 Android 的音訊裝置事件偵測（接管、交還 DAC 時不會觸發），再用 USB 裝置名稱避免同一次插入重複處理
        context.getSystemService(android.media.AudioManager::class.java).registerAudioDeviceCallback(object : android.media.AudioDeviceCallback() {
            override fun onAudioDevicesAdded(added: Array<out android.media.AudioDeviceInfo>) {
                val dev = findDac() ?: return
                if (dev.deviceName == seen) return
                if (seen != null) attachedAt = android.os.SystemClock.elapsedRealtime()
                val first = seen == null
                seen = dev.deviceName
                if (first || PlaybackSettings.engine.value != PlaybackEngine.CUSTOM || session != null) return
                val granted = um.hasPermission(dev)
                Log.i(TAG, "插上 ${dev.productName?.filter { it.isLetterOrDigit() || it == ' ' }?.trim()}（權限：${if (granted) "有" else "沒有，詢問"}）")
                if (granted) reopenOutput?.invoke() else requestPermission()
            }
        }, main)
        seen = findDac()?.deviceName ?: ""
        // 拔掉 DAC
        ContextCompat.registerReceiver(context, object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                @Suppress("DEPRECATION")
                val dev = i.getParcelableExtra<UsbDevice>(UsbManager.EXTRA_DEVICE)
                asked.remove(dev?.deviceName)
                // 重新插拔 = 使用者想再試一次
                if (suspended) Log.i(TAG, "DAC 拔掉了，下次插上再試自定義核心")
                suspended = false
                failures.clear()
                if (dev?.deviceName == seen) seen = ""
                val s = session
                if (s != null && dev?.deviceName == s.device.deviceName) {
                    Log.i(TAG, "獨占中的 DAC 被拔掉")
                    onDeviceLost?.invoke()
                }
            }
        }, IntentFilter(UsbManager.ACTION_USB_DEVICE_DETACHED), ContextCompat.RECEIVER_EXPORTED)
    }

    /** 已經看過的 DAC（USB 裝置名稱）；"" = 沒有 */
    @Volatile private var seen: String? = null

    /** 這次插上已經問過權限的裝置（避免每首歌都跳對話框）。 */
    private val asked = java.util.Collections.synchronizedSet(mutableSetOf<String>())

    fun findDac(): UsbDevice? = if (!::um.isInitialized) null else um.deviceList.values.firstOrNull { d ->
        (0 until d.interfaceCount).any { d.getInterface(it).interfaceClass == UsbConstants.USB_CLASS_AUDIO }
    }

    fun hasPermission(): Boolean = findDac()?.let(um::hasPermission) == true

    /** 向使用者要 USB 權限（系統對話框）。 */
    fun requestPermission(context: Context = app) {
        val dev = findDac() ?: return
        if (um.hasPermission(dev)) return
        asked += dev.deviceName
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

        /** 硬體音量的 feature unit 與聲道（0 = master；否則左右聲道各設一次）。 */
        private val volumeUnit = descriptors.featureUnits.firstOrNull { it.masterVolume || it.channelVolume }
        private val volumeChannels = when {
            volumeUnit == null -> emptyList()
            volumeUnit.masterVolume -> listOf(0)
            else -> listOf(1, 2)
        }
        private var range: IntArray? = null

        /** 讀硬體音量（控制執行緒）。 */
        internal fun readVolume(): Volume? {
            val u = volumeUnit ?: return null
            val ch = volumeChannels.first()
            val r = range ?: UsbAudioNative.volumeRange(handle, u.id, ch)?.also { range = it } ?: return null
            val cur = UsbAudioNative.getVolume(handle, u.id, ch).takeIf { it != Int.MIN_VALUE } ?: return null
            val min = r[0] / 256.0; val max = r[1] / 256.0; val res = r[2] / 256.0
            // 每格 2 dB（DAC 解析度更粗就用 DAC 的），最低 -60 dB；更小聲沒有實用意義，音量鍵按太多下
            val step = maxOf(2.0, res)
            val floor = maxOf(min, max - 60.0)
            return Volume(cur / 256.0, floor, max, step)
        }

        internal fun writeVolume(db: Double): Boolean {
            val u = volumeUnit ?: return false
            val v = Math.round(db * 256).toInt()
            return volumeChannels.map { UsbAudioNative.setVolume(handle, u.id, it, v) }.all { it }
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
            _active.value = Active(name, rate, bits, sourceBits)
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
            _volume.value = null
            Log.i(TAG, "已交還 DAC")
        }

        private fun iface(id: Int) = (0 until device.interfaceCount).map(device::getInterface).firstOrNull { it.id == id && it.alternateSetting == 0 }
    }

    @Volatile private var session: Session? = null

    /** 接管 DAC（已接管就沿用）。沒有 DAC、沒有權限、不是 UAC2、接管失敗都回傳 null（改用官方核心）。 */
    @Synchronized
    fun acquire(): Session? {
        // 串流死掉的 session 在這裡（播放執行緒）才釋放，避免 sink 還在用時就被關掉
        if (needsReset) { needsReset = false; releaseLocked() }
        session?.let { s -> if (findDac()?.deviceName == s.device.deviceName) return s else releaseLocked() }
        val dev = findDac() ?: return null
        if (suspended) return null
        // 剛插上時 Android 還在設定 DAC（音訊 HAL、系統驅動），這時接管會被系統搶回去、串流停掉（實測）：先等它弄完
        val wait = attachedAt + SETTLE_MS - android.os.SystemClock.elapsedRealtime()
        if (wait > 0) {
            Log.i(TAG, "DAC 剛插上，等 $wait ms 再接管")
            Thread.sleep(wait)
        }
        if (!um.hasPermission(dev)) {
            Log.i(TAG, "沒有 USB 權限，先用官方核心")
            if (dev.deviceName !in asked) main.post { requestPermission() }
            return null
        }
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
        return Session(dev, conn, d, handle).also {
            session = it
            Log.i(TAG, "已接管 ${it.name}")
            control.execute { refreshVolume() }
        }
    }

    private const val SETTLE_MS = 3_000L
    @Volatile private var attachedAt = 0L

    /** 串流接連死掉：先停用自定義核心，直到重新插拔 DAC 或重新選核心。 */
    @Volatile private var suspended = false
    @Volatile private var needsReset = false
    private val failures = ArrayDeque<Long>()

    /** 播放中串流停了、DAC 還插著（例如被系統搶回去）：交還後重開輸出再接一次；1 分鐘內第 2 次就改用官方核心。 */
    fun streamDied() {
        synchronized(this) {
            val s = session ?: return
            if (findDac()?.deviceName != s.device.deviceName) return // 拔掉了：交給 onDeviceLost
            val now = android.os.SystemClock.elapsedRealtime()
            failures.addLast(now)
            while (failures.isNotEmpty() && now - failures.first() > 60_000) failures.removeFirst()
            if (failures.size >= 2) {
                suspended = true
                Log.w(TAG, "串流接連中斷 ${failures.size} 次，先改用官方核心（重新插拔 DAC 或重新選核心後再試）")
            } else {
                Log.w(TAG, "串流中斷，重新接管 DAC")
            }
            needsReset = true
        }
        main.post { reopenOutput?.invoke() }
    }

    /** 使用者重新選了核心：清掉停用狀態。 */
    fun resetFailures() {
        suspended = false
        failures.clear()
    }

    /** 暫停太久交還 DAC 時，介面上仍顯示在用自定義核心（標示閒置）。 */
    internal fun markIdle(a: Active?) { _active.value = a?.copy(idle = true) }

    /** 每台 DAC 各記一個音量（USB 廠商＋產品 ID）。 */
    private fun volumeKey(s: Session) = "volume_%04x_%04x".format(s.device.vendorId, s.device.productId)

    @Synchronized
    private fun refreshVolume() {
        val s = session ?: return
        var v = s.readVolume()
        if (v != null) {
            Log.i(TAG, "硬體音量 %.1f dB（%.0f ~ %.0f dB，每格 %.1f dB）".format(v.db, v.minDb, v.maxDb, v.stepDb))
            // DAC 斷電後音量會回到預設（RZ500S 是 0 dB = 最大聲）；官方核心有 Android 幫忙設回去，獨占時要自己來：
            // 還原上次在 Verbatim 設的音量；第一次用而且是最大聲，先降到 -30 dB 免得爆音
            val saved = prefs.getFloat(volumeKey(s), Float.NaN).toDouble()
            val target = when {
                !saved.isNaN() -> saved.coerceIn(v.minDb, v.maxDb)
                v.db >= v.maxDb - 0.5 -> maxOf(v.minDb, v.maxDb - 30.0)
                else -> v.db
            }
            if (target != v.db && s.writeVolume(target)) {
                Log.i(TAG, "硬體音量還原為 %.1f dB".format(target))
                v = v.copy(db = target)
            }
            prefs.edit().putFloat(volumeKey(s), v.db.toFloat()).apply()
        }
        _volume.value = v
    }

    /** 設定硬體音量（格數，0..steps）。 */
    fun setVolumeIndex(index: Int) = changeVolume { index }

    /** 音量鍵：一次調 [delta] 格。在控制執行緒依最新值計算，連按不會掉格。 */
    fun adjustVolume(delta: Int) = changeVolume { it.index + delta }

    private fun changeVolume(target: (Volume) -> Int) = control.execute {
        synchronized(this) {
            val s = session ?: return@synchronized
            val v = _volume.value ?: return@synchronized
            val db = (v.minDb + target(v).coerceIn(0, v.steps) * v.stepDb).coerceAtMost(v.maxDb)
            if (db != v.db && s.writeVolume(db)) {
                _volume.value = v.copy(db = db)
                prefs.edit().putFloat(volumeKey(s), db.toFloat()).apply()
            }
        }
    }

    @Synchronized
    fun release() = releaseLocked()

    private fun releaseLocked() {
        session?.close()
        session = null
    }
}
