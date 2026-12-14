package com.lumakes.verbatim.playback

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test

class QueueEditTest {

    @Test fun `move down`() = assertEquals(listOf("b", "c", "a", "d"), QueueEdit.move(listOf("a", "b", "c", "d"), 0, 2))

    @Test fun `move up`() = assertEquals(listOf("d", "a", "b", "c"), QueueEdit.move(listOf("a", "b", "c", "d"), 3, 0))

    @Test fun `same position is unchanged`() = assertEquals(listOf("a", "b"), QueueEdit.move(listOf("a", "b"), 1, 1))

    @Test fun `positions are relative to the current track`() {
        // 已播：7、2；目前：5；接下來：0、3、1、6、4
        val order = intArrayOf(7, 2, 5, 0, 3, 1, 6, 4)
        // 把第 4 首（6）移到下一首
        assertArrayEquals(intArrayOf(7, 2, 5, 6, 0, 3, 1, 4), QueueEdit.moveAfter(order, current = 5, from = 4, to = 1))
        // 把下一首（0）移到最後
        assertArrayEquals(intArrayOf(7, 2, 5, 3, 1, 6, 4, 0), QueueEdit.moveAfter(order, current = 5, from = 1, to = 5))
    }

    @Test(expected = IllegalArgumentException::class)
    fun `cannot move the current track`() {
        QueueEdit.moveAfter(intArrayOf(0, 1, 2), current = 1, from = 0, to = 1)
    }

    @Test(expected = IllegalArgumentException::class)
    fun `cannot move past the end`() {
        QueueEdit.moveAfter(intArrayOf(0, 1, 2), current = 1, from = 1, to = 2)
    }
}
