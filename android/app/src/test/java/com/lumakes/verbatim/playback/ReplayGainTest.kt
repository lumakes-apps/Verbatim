package com.lumakes.verbatim.playback

import org.junit.Assert.assertEquals
import org.junit.Test

class ReplayGainTest {
    private fun v(out: OutputMode = OutputMode.NORMAL, mode: ReplayGainMode = ReplayGainMode.TRACK,
                  tg: Float? = null, tp: Float? = null, ag: Float? = null, ap: Float? = null) =
        ReplayGain.volume(out, mode, tg, tp, ag, ap)

    @Test fun `bit-exact mode never touches volume`() = assertEquals(1f, v(out = OutputMode.BIT_EXACT, tg = -10.72f), 0f)
    @Test fun `off never touches volume`() = assertEquals(1f, v(mode = ReplayGainMode.OFF, tg = -10.72f), 0f)

    @Test fun `track gain attenuates`() {
        // IU strawberry moon：trackGain -10.72 dB → 約 0.291
        assertEquals(0.2911f, v(tg = -10.72f, tp = 0.986f), 0.0005f)
    }

    @Test fun `positive gain is clamped to unity`() = assertEquals(1f, v(tg = 4f, tp = 0.5f), 0f)

    @Test fun `peak protection limits volume`() {
        // -1 dB（0.891）但 peak 1.2 → 最多 1/1.2 = 0.833
        assertEquals(0.8333f, v(tg = -1f, tp = 1.2f), 0.0005f)
    }

    @Test fun `album mode uses album gain`() = assertEquals(0.5012f, v(mode = ReplayGainMode.ALBUM, tg = -10f, ag = -6f), 0.0005f)
    @Test fun `album mode falls back to track gain`() = assertEquals(0.3162f, v(mode = ReplayGainMode.ALBUM, tg = -10f), 0.0005f)
    @Test fun `missing gain leaves volume alone`() = assertEquals(1f, v(), 0f)

    @Test fun `evaluator flags software volume`() = assertEquals(
        BitExactEvaluator.Verdict.DEGRADED,
        BitExactEvaluator.evaluate(96_000, 24, androidx.media3.common.C.ENCODING_PCM_FLOAT, 96_000, offload = false, volume = 0.29f).verdict,
    )
}
