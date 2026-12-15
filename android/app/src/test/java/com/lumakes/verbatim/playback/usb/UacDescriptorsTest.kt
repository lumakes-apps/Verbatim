package com.lumakes.verbatim.playback.usb

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class UacDescriptorsTest {

    private fun bytes(vararg v: Int) = ByteArray(v.size) { v[it].toByte() }

    /** 典型的 UAC2 DAC：一個可程式時脈、硬體音量、24-bit 非同步播放介面帶回饋端點。 */
    private val uac2Dac = bytes(
        18, 0x01, 0x00, 0x02, 0xEF, 0x02, 0x01, 64, 0x34, 0x12, 0x78, 0x56, 0x00, 0x01, 1, 2, 3, 1, // device
        9, 0x02, 0, 0, 2, 1, 0, 0x80, 50, // config（wTotalLength 不檢查）
        9, 0x04, 0, 0, 0, 0x01, 0x01, 0x20, 0, // AC interface
        9, 0x24, 0x01, 0x00, 0x02, 0x08, 0, 0, 0, // AC header bcdADC 2.00
        8, 0x24, 0x0A, 0x29, 0x03, 0x07, 0, 0, // clock source #41 內部可程式，頻率可設定
        17, 0x24, 0x02, 0x01, 0x01, 0x01, 0, 0x29, 2, 0, 0, 0, 0, 0, 0, 0, 0, // input terminal #1 USB streaming
        18, 0x24, 0x06, 0x02, 0x01, 0x0F, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, // feature unit #2：master mute + volume
        12, 0x24, 0x03, 0x03, 0x01, 0x03, 0, 0x02, 0x29, 0, 0, 0, // output terminal #3 speaker
        9, 0x04, 1, 0, 0, 0x01, 0x02, 0x20, 0, // AS interface alt 0（零頻寬）
        9, 0x04, 1, 1, 2, 0x01, 0x02, 0x20, 0, // AS interface alt 1
        16, 0x24, 0x01, 0x01, 0, 0x01, 0x01, 0, 0, 0, 2, 0x03, 0, 0, 0, 0, // AS_GENERAL：PCM、2 聲道
        6, 0x24, 0x02, 0x01, 4, 24, // FORMAT_TYPE_I：4 bytes / 24-bit
        7, 0x05, 0x01, 0x05, 0x88, 0x01, 1, // EP 0x01 iso async，392 bytes，間隔 1
        8, 0x25, 0x01, 0, 0, 0, 0, 0,
        7, 0x05, 0x81, 0x11, 0x04, 0x00, 4, // EP 0x81 iso 回饋
    )

    @Test
    fun parsesUac2Dac() {
        val d = UacDescriptors.parse(uac2Dac)
        assertEquals(0x0200, d.uacVersion)
        assertEquals(0x1234, d.vendorId)
        assertEquals(0, d.controlInterface)
        assertEquals(listOf(UacDescriptors.ClockSource(0x29, "內部可程式", frequencyProgrammable = true, frequencyReadable = true)), d.clockSources)
        assertTrue(d.featureUnits.single().masterVolume)

        val alt = d.playback.single()
        assertEquals(1, alt.interfaceNumber)
        assertEquals(1, alt.alternate)
        assertTrue(alt.pcm)
        assertEquals(2, alt.channels)
        assertEquals(4, alt.subslotBytes)
        assertEquals(24, alt.bitResolution)
        assertEquals(UacDescriptors.SyncType.ASYNC, alt.dataEndpoint!!.sync)
        assertEquals(392, alt.dataEndpoint!!.maxPacketBytes)
        assertEquals(0x81, alt.feedbackEndpoint!!.address)
        assertEquals(0x29, d.clockFor(alt))
    }

    @Test
    fun parsesPerChannelVolume() {
        // ROSE RZ500S 實際的 feature unit：master 只有 mute，各聲道才有音量
        val fu = bytes(
            9, 0x04, 0, 0, 0, 0x01, 0x01, 0x20, 0,
            9, 0x24, 0x01, 0x00, 0x02, 0x0A, 0x40, 0, 0,
            0x12, 0x24, 0x06, 0x0A, 0x03, 0x03, 0, 0, 0, 0x0C, 0, 0, 0, 0x0C, 0, 0, 0, 0,
        )
        val f = UacDescriptors.parse(fu).featureUnits.single()
        assertTrue(f.masterMute)
        assertTrue(!f.masterVolume)
        assertTrue(f.channelVolume)
    }

    @Test
    fun parsesFrequencyRanges() {
        val r = bytes(
            2, 0,
            0x44, 0xAC, 0, 0, 0x44, 0xAC, 0, 0, 0, 0, 0, 0, // 44100
            0x00, 0xEE, 2, 0, 0x00, 0xEE, 2, 0, 0, 0, 0, 0, // 192000
        )
        assertEquals(listOf(44100..44100, 192000..192000), UacDescriptors.parseFrequencyRanges(r, r.size))
    }
}
