package com.lumakes.verbatim.playback

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PlaybackRecoveryTest {
    // shouldRecover 只看紀錄，不碰 player，所以這裡不需要真的 Player
    private fun recovery() = PlaybackRecovery(player = java.lang.reflect.Proxy.newProxyInstance(
        javaClass.classLoader, arrayOf(androidx.media3.common.Player::class.java),
    ) { _, _, _ -> null } as androidx.media3.common.Player)

    @Test fun `first error always recovers`() = assertTrue(recovery().shouldRecover("a", 0))

    @Test fun `same item failing again quickly is not retried`() {
        val r = recovery()
        r.recordForTest("a", 1_000)
        assertFalse(r.shouldRecover("a", 1_000 + PlaybackRecovery.RETRY_WINDOW_MS))
    }

    @Test fun `same item after the window is retried`() {
        val r = recovery()
        r.recordForTest("a", 1_000)
        assertTrue(r.shouldRecover("a", 1_001 + PlaybackRecovery.RETRY_WINDOW_MS))
    }

    @Test fun `different item is retried`() {
        val r = recovery()
        r.recordForTest("a", 1_000)
        assertTrue(r.shouldRecover("b", 1_100))
    }
}
