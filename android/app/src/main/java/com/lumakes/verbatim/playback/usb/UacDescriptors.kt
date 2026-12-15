package com.lumakes.verbatim.playback.usb

/**
 * USB Audio Class（UAC1／UAC2）描述元解析。輸入是 UsbDeviceConnection.getRawDescriptors() 的位元組，
 * 輸出 USB 獨占模式需要的資訊：串流介面的每個 alt setting（格式、端點、同步方式）、時脈、音量控制。
 * 純 Kotlin，不碰 Android API，方便單元測試；之後的階段（設定取樣率、等時傳輸）直接沿用。
 */
object UacDescriptors {

    enum class SyncType { NONE, ASYNC, ADAPTIVE, SYNC }
    enum class EpUsage { DATA, FEEDBACK, IMPLICIT_FEEDBACK_DATA }

    data class Endpoint(
        val address: Int,
        val isochronous: Boolean,
        val sync: SyncType,
        val usage: EpUsage,
        /** 每個（micro）frame 的位元組數，含 high-bandwidth 的額外交易 */
        val maxPacketBytes: Int,
        val interval: Int,
    ) {
        val isIn get() = address and 0x80 != 0
        val number get() = address and 0x0F
    }

    data class AltSetting(
        val interfaceNumber: Int,
        val alternate: Int,
        val terminalLink: Int?,
        val pcm: Boolean,
        val channels: Int?,
        /** 每個樣本在 USB 上佔幾個位元組（2／3／4） */
        val subslotBytes: Int?,
        val bitResolution: Int?,
        /** UAC1 才有：格式描述元列出的取樣率；UAC2 要另外問時脈 */
        val uac1Rates: List<Int> = emptyList(),
        val endpoints: List<Endpoint> = emptyList(),
    ) {
        val dataEndpoint get() = endpoints.firstOrNull { it.isochronous && it.usage != EpUsage.FEEDBACK }
        val feedbackEndpoint get() = endpoints.firstOrNull { it.isochronous && it.usage == EpUsage.FEEDBACK }
    }

    data class ClockSource(val id: Int, val type: String, val frequencyProgrammable: Boolean, val frequencyReadable: Boolean)
    data class ClockSelector(val id: Int, val inputs: List<Int>)
    data class Terminal(val id: Int, val type: Int, val output: Boolean, val sourceId: Int?, val clockId: Int?)
    data class FeatureUnit(val id: Int, val sourceId: Int, val masterMute: Boolean, val masterVolume: Boolean, val channelVolume: Boolean = false)

    data class Device(
        val usbVersion: Int,
        val vendorId: Int,
        val productId: Int,
        /** 0x0100 = UAC1、0x0200 = UAC2；null = 沒有音訊控制介面 */
        val uacVersion: Int?,
        val controlInterface: Int?,
        val clockSources: List<ClockSource>,
        val clockSelectors: List<ClockSelector>,
        val terminals: List<Terminal>,
        val featureUnits: List<FeatureUnit>,
        /** 只列音訊串流介面中有端點的 alt setting（alt 0 是零頻寬，不列） */
        val streaming: List<AltSetting>,
    ) {
        val uac2 get() = uacVersion == 0x0200
        /** 播放用（OUT）的 alt settings */
        val playback get() = streaming.filter { a -> a.dataEndpoint?.isIn == false }

        /** 播放介面用的時脈：OUT 介面 → Input Terminal（USB streaming）→ bCSourceID */
        fun clockFor(alt: AltSetting): Int? = terminals.firstOrNull { it.id == alt.terminalLink }?.clockId
    }

    private const val DT_DEVICE = 0x01
    private const val DT_INTERFACE = 0x04
    private const val DT_ENDPOINT = 0x05
    private const val CS_INTERFACE = 0x24
    private const val CLASS_AUDIO = 0x01
    private const val SUB_CONTROL = 0x01
    private const val SUB_STREAMING = 0x02

    fun parse(raw: ByteArray): Device {
        fun u8(i: Int) = raw[i].toInt() and 0xFF
        fun u16(i: Int) = u8(i) or (u8(i + 1) shl 8)
        fun u24(i: Int) = u16(i) or (u8(i + 2) shl 16)
        fun u32(i: Int) = u16(i) or (u16(i + 2) shl 16)

        var usbVersion = 0; var vid = 0; var pid = 0
        var uacVersion: Int? = null
        var controlIf: Int? = null
        val clocks = mutableListOf<ClockSource>()
        val selectors = mutableListOf<ClockSelector>()
        val terminals = mutableListOf<Terminal>()
        val features = mutableListOf<FeatureUnit>()
        val streaming = mutableListOf<AltSetting>()

        // 目前所在的介面
        var ifClass = -1; var ifSub = -1
        var cur: AltSetting? = null
        fun flush() { cur?.takeIf { it.endpoints.isNotEmpty() }?.let(streaming::add); cur = null }

        var i = 0
        while (i + 1 < raw.size) {
            val len = u8(i)
            if (len < 2 || i + len > raw.size) break
            val type = u8(i + 1)
            when (type) {
                DT_DEVICE -> if (len >= 12) { usbVersion = u16(i + 2); vid = u16(i + 8); pid = u16(i + 10) }
                DT_INTERFACE -> if (len >= 9) {
                    flush()
                    ifClass = u8(i + 5); ifSub = u8(i + 6)
                    if (ifClass == CLASS_AUDIO && ifSub == SUB_CONTROL && controlIf == null) controlIf = u8(i + 2)
                    if (ifClass == CLASS_AUDIO && ifSub == SUB_STREAMING) {
                        cur = AltSetting(u8(i + 2), u8(i + 3), null, pcm = false, channels = null, subslotBytes = null, bitResolution = null)
                    }
                }
                DT_ENDPOINT -> if (len >= 7) cur?.let { a ->
                    val attr = u8(i + 3)
                    val mps = u16(i + 4)
                    val ep = Endpoint(
                        address = u8(i + 2),
                        isochronous = attr and 0x03 == 1,
                        sync = SyncType.entries[(attr shr 2) and 0x03],
                        usage = when ((attr shr 4) and 0x03) { 1 -> EpUsage.FEEDBACK; 2 -> EpUsage.IMPLICIT_FEEDBACK_DATA; else -> EpUsage.DATA },
                        maxPacketBytes = (mps and 0x7FF) * (1 + ((mps shr 11) and 0x03)),
                        interval = u8(i + 6),
                    )
                    cur = a.copy(endpoints = a.endpoints + ep)
                }
                CS_INTERFACE -> if (ifClass == CLASS_AUDIO && len >= 3) {
                    val sub = u8(i + 2)
                    if (ifSub == SUB_CONTROL) parseControl(sub, len, i, ::u8, ::u16, uacVersion)?.let { item ->
                        when (item) {
                            is Int -> uacVersion = item
                            is ClockSource -> clocks += item
                            is ClockSelector -> selectors += item
                            is Terminal -> terminals += item
                            is FeatureUnit -> features += item
                        }
                    }
                    if (ifSub == SUB_STREAMING) cur?.let { a ->
                        val uac2 = uacVersion == 0x0200
                        cur = when {
                            sub == 0x01 && uac2 && len >= 16 -> a.copy(terminalLink = u8(i + 3), pcm = u8(i + 5) == 1 && u32(i + 6) and 1 != 0, channels = u8(i + 10))
                            sub == 0x01 && !uac2 && len >= 7 -> a.copy(terminalLink = u8(i + 3), pcm = u16(i + 5) == 0x0001)
                            sub == 0x02 && uac2 && len >= 6 -> a.copy(subslotBytes = u8(i + 4), bitResolution = u8(i + 5))
                            sub == 0x02 && !uac2 && len >= 8 -> {
                                val n = u8(i + 7)
                                val rates = if (n == 0 && len >= 14) listOf(u24(i + 8), u24(i + 11))
                                else (0 until n).mapNotNull { k -> (i + 8 + k * 3).takeIf { it + 3 <= i + len }?.let(::u24) }
                                a.copy(channels = u8(i + 4), subslotBytes = u8(i + 5), bitResolution = u8(i + 6), uac1Rates = rates)
                            }
                            else -> a
                        }
                    }
                }
            }
            i += len
        }
        flush()
        return Device(usbVersion, vid, pid, uacVersion, controlIf, clocks, selectors, terminals, features, streaming)
    }

    /** 音訊控制介面的類別描述元；回傳 bcdADC（Int）或對應的資料類別，不認得就 null。 */
    private fun parseControl(sub: Int, len: Int, i: Int, u8: (Int) -> Int, u16: (Int) -> Int, version: Int?): Any? {
        val uac2 = version == 0x0200
        return when {
            sub == 0x01 && len >= 5 -> u16(i + 3) // HEADER
            sub == 0x0A && uac2 && len >= 8 -> ClockSource( // CLOCK_SOURCE
                id = u8(i + 3),
                type = when (u8(i + 4) and 0x03) { 0 -> "外部"; 1 -> "內部固定"; 2 -> "內部可變"; else -> "內部可程式" },
                frequencyProgrammable = u8(i + 5) and 0x03 == 0x03,
                frequencyReadable = u8(i + 5) and 0x03 != 0,
            )
            sub == 0x0B && uac2 && len >= 5 -> ClockSelector(u8(i + 3), (0 until u8(i + 4)).map { u8(i + 5 + it) })
            sub == 0x02 && len >= 8 -> Terminal(u8(i + 3), u16(i + 4), output = false, sourceId = null, clockId = if (uac2) u8(i + 7) else null)
            sub == 0x03 && len >= 8 -> Terminal(u8(i + 3), u16(i + 4), output = true, sourceId = u8(i + 7), clockId = if (uac2 && len >= 9) u8(i + 8) else null)
            sub == 0x06 && uac2 && len >= 9 -> {
                // bmaControls：master 一組、之後每個聲道一組，各 4 bytes（每個控制 2 bits：mute 在 0–1、volume 在 2–3）
                val controls = (0 until (len - 6) / 4).map { k -> u16(i + 5 + k * 4) or (u16(i + 7 + k * 4) shl 16) }
                val master = controls.firstOrNull() ?: 0
                FeatureUnit(u8(i + 3), u8(i + 4), masterMute = master and 0x03 != 0, masterVolume = (master shr 2) and 0x03 != 0,
                    channelVolume = controls.drop(1).any { (it shr 2) and 0x03 != 0 })
            }
            sub == 0x06 && !uac2 && len >= 7 -> {
                val master = if (u8(i + 5) >= 1) u8(i + 6) else 0
                FeatureUnit(u8(i + 3), u8(i + 4), masterMute = master and 0x01 != 0, masterVolume = master and 0x02 != 0)
            }
            else -> null
        }
    }

    /** UAC2 GET RANGE（SAM_FREQ）的回應：wNumSubRanges 後接 n 組 (dMIN, dMAX, dRES)。 */
    fun parseFrequencyRanges(data: ByteArray, length: Int): List<IntRange> {
        fun u32(i: Int) = (data[i].toInt() and 0xFF) or ((data[i + 1].toInt() and 0xFF) shl 8) or
            ((data[i + 2].toInt() and 0xFF) shl 16) or ((data[i + 3].toInt() and 0xFF) shl 24)
        if (length < 2) return emptyList()
        val n = (data[0].toInt() and 0xFF) or ((data[1].toInt() and 0xFF) shl 8)
        return (0 until n).mapNotNull { k -> (2 + k * 12).takeIf { it + 8 <= length }?.let { u32(it)..u32(it + 4) } }
    }
}
