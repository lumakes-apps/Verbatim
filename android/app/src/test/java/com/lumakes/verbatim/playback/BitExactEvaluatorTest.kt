package com.lumakes.verbatim.playback

import androidx.media3.common.C
import com.lumakes.verbatim.playback.BitExactEvaluator.Verdict
import org.junit.Assert.assertEquals
import org.junit.Test

class BitExactEvaluatorTest {

    private fun verdict(srcRate: Int?, srcBits: Int?, enc: Int, outRate: Int, offload: Boolean = false) =
        BitExactEvaluator.evaluate(srcRate, srcBits, enc, outRate, offload).verdict

    @Test fun `16-bit source to int16 at same rate is bit-exact`() =
        assertEquals(Verdict.BIT_EXACT, verdict(44_100, 16, C.ENCODING_PCM_16BIT, 44_100))

    @Test fun `24-bit source to float is bit-exact`() =
        assertEquals(Verdict.BIT_EXACT, verdict(96_000, 24, C.ENCODING_PCM_FLOAT, 96_000))

    @Test fun `24-bit source truncated to int16 is degraded`() =
        assertEquals(Verdict.DEGRADED, verdict(96_000, 24, C.ENCODING_PCM_16BIT, 96_000))

    @Test fun `32-bit integer source to float loses low bits`() =
        assertEquals(Verdict.DEGRADED, verdict(192_000, 32, C.ENCODING_PCM_FLOAT, 192_000))

    @Test fun `resampled output is degraded`() =
        assertEquals(Verdict.DEGRADED, verdict(44_100, 16, C.ENCODING_PCM_16BIT, 48_000))

    @Test fun `offload is degraded`() =
        assertEquals(Verdict.DEGRADED, verdict(44_100, 16, C.ENCODING_PCM_16BIT, 44_100, offload = true))

    @Test fun `missing bit depth is unknown, not bit-exact`() =
        assertEquals(Verdict.UNKNOWN, verdict(96_000, null, C.ENCODING_PCM_FLOAT, 96_000))

    @Test fun `lossy source without bit depth is judged on rate and processing only`() =
        assertEquals(
            Verdict.BIT_EXACT,
            BitExactEvaluator.evaluate(44_100, null, C.ENCODING_PCM_16BIT, 44_100, offload = false, lossySource = true).verdict,
        )

    @Test fun `lossy source resampled is still degraded`() =
        assertEquals(
            Verdict.DEGRADED,
            BitExactEvaluator.evaluate(44_100, null, C.ENCODING_PCM_FLOAT, 48_000, offload = false, lossySource = true).verdict,
        )

    @Test fun `5_1 downmixed to stereo is degraded`() =
        assertEquals(
            Verdict.DEGRADED,
            BitExactEvaluator.evaluate(48_000, 24, C.ENCODING_PCM_FLOAT, 48_000, offload = false, sourceChannels = 6, outputChannels = 2).verdict,
        )

    @Test fun `mono duplicated to stereo stays bit-exact`() =
        assertEquals(
            Verdict.BIT_EXACT,
            BitExactEvaluator.evaluate(44_100, 16, C.ENCODING_PCM_16BIT, 44_100, offload = false, sourceChannels = 1, outputChannels = 2).verdict,
        )

    @Test fun `known problem wins over missing info`() =
        assertEquals(Verdict.DEGRADED, verdict(null, 24, C.ENCODING_PCM_16BIT, 48_000))
}
