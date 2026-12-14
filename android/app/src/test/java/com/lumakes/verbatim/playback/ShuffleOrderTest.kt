package com.lumakes.verbatim.playback

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test
import kotlin.random.Random

class ShuffleOrderTest {
    @Test fun `chosen track comes first`() = assertEquals(7, ShuffleOrder.startingWith(20, 7)[0])

    @Test fun `every track appears exactly once`() {
        val order = ShuffleOrder.startingWith(1185, 600)
        assertEquals((0 until 1185).toSet(), order.toSet())
        assertEquals(1185, order.size)
    }

    @Test fun `rest is actually shuffled`() =
        assertNotEquals((1 until 50).toList(), ShuffleOrder.startingWith(50, 0, Random(42)).drop(1))

    @Test fun `single track`() = assertEquals(listOf(0), ShuffleOrder.startingWith(1, 0).toList())
}
