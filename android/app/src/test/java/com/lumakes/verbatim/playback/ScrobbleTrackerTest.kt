package com.lumakes.verbatim.playback

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ScrobbleTrackerTest {

    /** 從 [from] 秒每秒播到 [to] 秒，回傳哪一秒剛好要送出。 */
    private fun ScrobbleTracker.play(from: Int, to: Int, playing: Boolean = true): List<Int> =
        (from..to).filter { update(it.toDouble(), playing) }

    @Test fun `threshold is half the song or four minutes`() {
        assertEquals(50.0, ScrobbleTracker("s", 100.0).thresholdSec, 0.0)
        assertEquals(240.0, ScrobbleTracker("s", 600.0).thresholdSec, 0.0)
    }

    @Test fun `submits once after listening long enough`() {
        val t = ScrobbleTracker("s", 100.0)
        assertEquals(listOf(50), t.play(0, 100))
        assertTrue(t.submitted)
        assertFalse(t.update(101.0, true))
    }

    @Test fun `long songs submit at four minutes`() {
        assertEquals(listOf(240), ScrobbleTracker("s", 600.0).play(0, 300))
    }

    @Test fun `seeking forward does not count as listening`() {
        val t = ScrobbleTracker("s", 100.0)
        t.play(0, 10)
        t.resetPosition(80.0) // 拖到 80 秒
        assertEquals(emptyList<Int>(), t.play(80, 100))
        assertEquals(30.0, t.listenedSec, 0.001)
    }

    @Test fun `jumps without a seek event are ignored too`() {
        val t = ScrobbleTracker("s", 100.0)
        t.play(0, 5)
        assertFalse(t.update(90.0, true))
        assertEquals(5.0, t.listenedSec, 0.001)
    }

    @Test fun `paused time does not count`() {
        val t = ScrobbleTracker("s", 100.0)
        assertEquals(emptyList<Int>(), t.play(0, 100, playing = false))
        assertEquals(0.0, t.listenedSec, 0.0)
    }

    @Test fun `songs of 30 seconds or less are never submitted`() {
        assertEquals(emptyList<Int>(), ScrobbleTracker("s", 30.0).play(0, 30))
        assertEquals(listOf(16), ScrobbleTracker("s", 31.0).play(0, 31))
    }
}
