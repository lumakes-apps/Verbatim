package com.lumakes.verbatim.ui

import com.lumakes.verbatim.playback.BitExactEvaluator
import com.lumakes.verbatim.playback.UsbDac
import com.lumakes.verbatim.playback.usb.UsbExclusive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class QualityTest {
    @Test fun sourceAndOutputReasonsAreIndependent() {
        val dac = UsbDac.Status("DAC", UsbDac.Applied(16, 44100, matched = false))
        val text = limitingReasons("MP3 192k", null, dac, null).orEmpty()
        assertTrue(text.contains("MP3") && text.contains("DAC"))
        assertNull(limitingReasons(null, null, null, null))
        assertNull(limitingReasons("M4A", null, null, null))
    }

    @Test fun exclusiveOutputIgnoresTheSystemPath() {
        val result = BitExactEvaluator.Result(BitExactEvaluator.Verdict.DEGRADED, listOf("重新取樣"))
        assertTrue(limitingReasons("FLAC", result, null, null).orEmpty().contains("重新取樣"))
        val usb = UsbExclusive.Active("DAC", 48000, 16, 24)
        assertEquals("USB 輸出 · 從 24 位元截短至 16 位元", limitingReasons("FLAC", result, null, usb))
    }
}
