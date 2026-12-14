package com.lumakes.verbatim.playback

import com.lumakes.verbatim.ui.AbExperimentPlayer
import org.junit.Assert.assertEquals
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

class Int32ConversionTest {

    @Test
    fun `every 24-bit sample converts exactly to s shl 8`() {
        // Float 解碼結果 = s / 2^23；轉成 Int32 必須剛好是 s << 8，才代表沒有損失
        var s = -(1 shl 23)
        while (s < (1 shl 23)) {
            val f = s / 8_388_608f
            assertEquals("s=$s", s shl 8, AbExperimentPlayer.toInt32(f))
            s += 1
        }
    }

    @Test
    fun `full scale positive clamps to int max`() = assertEquals(Int.MAX_VALUE, AbExperimentPlayer.toInt32(1.0f))

    @Test
    fun `buffer conversion keeps sample order`() {
        val src = ByteBuffer.allocate(16).order(ByteOrder.nativeOrder())
        floatArrayOf(0f, 0.5f, -0.5f, -1f).forEach { src.putFloat(it) }
        src.flip()
        val out = AbExperimentPlayer.floatToInt32(src, null)
        assertEquals(listOf(0, 1 shl 30, -(1 shl 30), Int.MIN_VALUE), (0 until 4).map { out.getInt() })
    }
}
