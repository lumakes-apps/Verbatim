package com.lumakes.verbatim.playback

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

/**
 * docs/SHUFFLE.md「修訂（2026-12-27）」的共同測試 7–13（Swift 那邊在 QueueEditingTests 用同一組）。
 * [Sim] 照 ShuffleController、Queue.play、QueueEdit.playFromUpcoming 的接法呼叫 ShuffleOrders，只把 ExoPlayer 換成時間軸＋隨機順序。
 */
class ShuffleRoundTest {
    private val now = 1_800_000_000_000L
    private val list = (1..10).map { "$it" }

    /** 佇列裡的一份：同一首歌（[id]）出現兩次也是兩個不同的 Item，跟 MediaItem 一樣。 */
    private class Item(val id: String)

    private inner class Sim(private val random: Random = Random(0)) {
        /** 時間軸（隨機開著時就是原順序）。 */
        var timeline: List<Item> = emptyList()
        var shuffle = false
        /** ExoPlayer 的隨機順序（時間軸索引的排列）。 */
        var order = IntArray(0)
        var current = 0
        val played = HashMap<String, Int>()
        /** 依序成為正在播的那份。 */
        val heard = ArrayList<Item>()

        fun ids() = timeline.map { it.id }
        private fun tracks() = timeline.map { ShuffleTrack(it.id, listOf("ar-${it.id}"), null, null) }
        fun playbackOrder(): List<Int> = if (shuffle) order.toList() else timeline.indices.toList()

        /** 換到第 [index] 份（ShuffleController.onMediaItemTransition）。 */
        fun go(index: Int) {
            current = index
            heard += timeline[index]
            ShuffleOrders.markPlayed(played, timeline[index].id, timeline.count { it.id == timeline[index].id })
        }

        /** Queue.play：隨機關著時點新清單的第 [start] 首（新一輪）。 */
        fun playInOrder(songs: List<String>, start: Int) {
            played.clear(); heard.clear()
            timeline = songs.map(::Item); shuffle = false
            go(start)
        }

        /** Queue.play：「隨機」鈕（新一輪）；[fixed] 固定隨機順序。 */
        fun playShuffled(songs: List<String>, fixed: IntArray? = null) {
            played.clear(); heard.clear()
            timeline = songs.map(::Item); shuffle = true
            order = fixed ?: ShuffleOrders.all(tracks(), now = now, random = random)
            go(order[0])
        }

        fun next() = playbackOrder().let { o -> go(o[o.indexOf(current) + 1]) }
        fun previous() = playbackOrder().let { o -> go(o[o.indexOf(current) - 1]) }

        /** ShuffleController.onShuffleModeEnabledChanged。 */
        fun turnShuffle(on: Boolean) {
            if (on == shuffle) return
            shuffle = on
            if (on) {
                order = ShuffleOrders.enable(tracks(), current, played, now, random)
            } else {
                val target = ShuffleOrders.disable(order, current, ids(), played)
                timeline = target.map { timeline[it] }
                current = target.indexOf(current)
            }
        }

        /** Queue.play：隨機開著時點了清單頁的 [id]；同一份清單（不看順序）就移到下一首立刻播。 */
        fun pick(songs: List<String>, id: String) {
            assertEquals("同一份清單", songs.sorted(), ids().sorted())
            val picked = ShuffleOrders.find(order, current, ids(), id)
            order = ShuffleOrders.playNext(order, current, picked)
            go(picked)
        }

        /** QueueEdit.playFromUpcoming（ShuffleController.skipTo 再跳過去）：[position] 是目前這首之後的第幾首（1 = 下一首）。 */
        fun tapUpcoming(position: Int) {
            val o = playbackOrder()
            val index = o[o.indexOf(current) + position]
            for (i in ShuffleOrders.skipped(o.toIntArray(), current, index)) {
                ShuffleOrders.markPlayed(played, timeline[i].id, timeline.count { it.id == timeline[i].id })
            }
            go(index)
        }

        val playing: String get() = timeline[current].id
        val upcoming: List<String> get() = playbackOrder().let { o -> o.drop(o.indexOf(current) + 1).map { timeline[it].id } }
        /** 按上一首依序會回到哪些歌（最近的在前）。 */
        val previousSongs: List<String> get() = playbackOrder().let { o -> o.take(o.indexOf(current)).reversed().map { timeline[it].id } }
    }

    // ---------- 共同測試 ----------

    @Test fun `7 the example table`() {
        val s = Sim()
        // 原清單 1～10，隨機順序固定成 4、8、6、…
        s.playShuffled(list, fixed = intArrayOf(3, 7, 5, 0, 9, 1, 8, 2, 6, 4))
        s.next(); s.next()
        assertEquals("6", s.playing)
        s.turnShuffle(false)
        assertEquals(listOf("7", "9", "10", "1", "2", "3", "5"), s.upcoming)
        assertEquals(listOf("8", "4"), s.previousSongs)
        assertEquals("時間軸換成新的順序", listOf("4", "8", "6", "7", "9", "10", "1", "2", "3", "5"), s.ids())
        s.next()
        assertEquals("7", s.playing)
        s.turnShuffle(true)
        assertEquals(listOf("9", "10", "1", "2", "3", "5").sorted(), s.upcoming.sorted())
        assertEquals(listOf("6", "8", "4"), s.previousSongs)
    }

    @Test fun `8 toggling never drops or repeats songs`() {
        val random = Random(8)
        val songs = (1..12).map { "$it" }
        repeat(50) {
            val s = Sim(random)
            s.playInOrder(songs, random.nextInt(songs.size))
            repeat(20) {
                s.turnShuffle(!s.shuffle)
                val o = s.playbackOrder()
                assertEquals("佇列一首都不少", songs.sorted(), s.ids().sorted())
                assertEquals("時間軸沒有重複的那份", songs.size, s.timeline.toSet().size)
                assertEquals("播放順序是排列", songs.indices.toList(), o.sorted())
                assertEquals("前面都是播過的", s.heard.toSet(), o.take(o.indexOf(s.current) + 1).map { s.timeline[it] }.toSet())
                repeat(random.nextInt(3)) { if (s.upcoming.isNotEmpty()) s.next() }
            }
            while (s.upcoming.isNotEmpty()) s.next()
            assertEquals("每首剛好播一次", songs.size, s.heard.size)
            assertEquals(songs.size, s.heard.toSet().size)
        }
    }

    @Test fun `8b toggling with duplicate songs keeps every copy`() {
        val random = Random(81)
        repeat(200) {
            val songs = List(random.nextInt(2, 12)) { "s${random.nextInt(5)}" } // 同一首可能出現好幾次
            val s = Sim(random)
            if (random.nextBoolean()) s.playInOrder(songs, random.nextInt(songs.size)) else s.playShuffled(songs)
            repeat(20) {
                s.turnShuffle(!s.shuffle)
                assertEquals(songs.sorted(), s.ids().sorted())
                assertEquals("時間軸沒有重複的那份", songs.size, s.timeline.toSet().size)
                assertEquals(songs.indices.toList(), s.playbackOrder().sorted())
                repeat(random.nextInt(3)) { if (s.upcoming.isNotEmpty()) s.next() }
            }
            while (s.upcoming.isNotEmpty()) s.next()
            assertEquals("每首播過的份數跟佇列一樣", songs.sorted(), s.heard.map { it.id }.sorted())
        }
    }

    @Test fun `9 turning on after starting in the middle shuffles earlier songs too`() {
        val s = Sim()
        s.playInOrder(list, 4)
        s.next()
        assertEquals("6", s.playing)
        s.turnShuffle(true)
        assertEquals(listOf("1", "2", "3", "4", "7", "8", "9", "10").sorted(), s.upcoming.sorted())
        assertEquals(listOf("5"), s.previousSongs)
    }

    @Test fun `10 turning on after going back moves played songs to history`() {
        val s = Sim()
        s.playInOrder(list, 0)
        s.next(); s.next(); s.previous()
        assertEquals("2", s.playing)
        s.turnShuffle(true)
        assertEquals("P 是 1、3", listOf("3", "1"), s.previousSongs)
        assertEquals((4..10).map { "$it" }.sorted(), s.upcoming.sorted())
    }

    @Test fun `11 tapping in up next skips the songs in between`() {
        val six = (1..6).map { "$it" }
        for (shuffle in listOf(false, true)) {
            val s = Sim()
            if (shuffle) s.playShuffled(six, fixed = intArrayOf(0, 1, 2, 3, 4, 5)) else s.playInOrder(six, 0)
            s.tapUpcoming(3)
            assertEquals("4", s.playing)
            assertEquals(listOf("5", "6"), s.upcoming)
            assertEquals("上一首回得到跳過的歌", listOf("3", "2", "1"), s.previousSongs)
            assertEquals("中間的歌算播過", six.take(4).associateWith { 1 }, s.played)
            assertEquals("佇列不動", six, s.ids())
            // 切換隨機（關著的切兩次）：跳過的歌留在前面，不會再排進接下來
            s.turnShuffle(!shuffle)
            if (!shuffle) s.turnShuffle(false)
            assertEquals("4", s.playing)
            assertEquals(listOf("5", "6"), s.upcoming.sorted())
            assertEquals(listOf("1", "2", "3"), s.previousSongs.sorted())
        }
        assertEquals(listOf(2, 0), ShuffleOrders.skipped(intArrayOf(1, 2, 0, 3), current = 1, target = 3))
        assertEquals("點下一首不跳過任何歌", emptyList<Int>(), ShuffleOrders.skipped(intArrayOf(1, 2, 0, 3), current = 1, target = 2))
        assertEquals("點聽過的歌不跳過任何歌", emptyList<Int>(), ShuffleOrders.skipped(intArrayOf(1, 2, 0, 3), current = 0, target = 2))
    }

    @Test fun `12 a song listed twice still has one copy left`() {
        val s = Sim()
        s.playInOrder(listOf("A", "B", "A"), 0)
        s.turnShuffle(true)
        assertEquals("A", s.playing)
        assertEquals(listOf("A", "B"), s.upcoming.sorted())
        assertEquals(emptyList<String>(), s.previousSongs)
        s.turnShuffle(false)
        assertEquals(listOf("B", "A"), s.upcoming)
    }

    @Test fun `13 tapping the same list after toggling keeps the round`() {
        val s = Sim(Random(13))
        s.playShuffled(list)
        s.next()
        s.turnShuffle(false)
        s.turnShuffle(true)
        assertNotEquals("時間軸是從某首繞一圈的，跟清單頁的順序不同", list, s.ids())
        val history = s.playbackOrder().take(2).map { s.timeline[it].id }
        val target = s.upcoming.last()
        s.pick(list, target)
        assertTrue(s.shuffle)
        assertEquals("播過的留著，點的那首接在目前這首後面", history + target, s.playbackOrder().take(3).map { s.timeline[it].id })
        assertEquals(target, s.playing)
        assertEquals(10, s.timeline.size)
        assertEquals(7, s.upcoming.size)
    }

    // ---------- 其他 ----------

    @Test fun `restoring counts the current song and everything before it as played`() {
        val ids = listOf("a", "b", "c", "d", "b")
        val order = intArrayOf(2, 4, 0, 1, 3)
        assertEquals(mapOf("c" to 1, "b" to 1, "a" to 1), ShuffleOrders.history(order, current = 0, ids = ids))
        // 還原後打開隨機（時間軸順序）：目前這首前面的排前面，後面的洗過
        val restored = ShuffleOrders.history(intArrayOf(0, 1, 2, 3, 4), current = 1, ids = ids)
        val tracks = ids.map { ShuffleTrack(it, listOf("ar-$it"), null, null) }
        val on = ShuffleOrders.enable(tracks, current = 1, played = restored, now = now, random = Random(1))
        assertEquals(listOf(0, 1), on.take(2))
        assertEquals(listOf(2, 3, 4), on.drop(2).sorted())
    }

    @Test fun `played count is capped by the copies in the queue`() {
        val played = HashMap<String, Int>()
        ShuffleOrders.markPlayed(played, "a", copies = 1)
        ShuffleOrders.markPlayed(played, "a", copies = 1) // 按上一首回去再播
        assertEquals(1, played["a"])
        ShuffleOrders.markPlayed(played, "b", copies = 2)
        ShuffleOrders.markPlayed(played, "b", copies = 2)
        ShuffleOrders.markPlayed(played, "b", copies = 2)
        assertEquals(2, played["b"])
    }

    @Test fun `picking from the same list prefers the copy after the current song`() {
        val ids = listOf("a", "b", "a", "c")
        val order = intArrayOf(2, 1, 0, 3) // 正在播 1（b），前面播過索引 2 那份 a
        assertEquals(0, ShuffleOrders.find(order, current = 1, ids = ids, id = "a"))
        assertEquals(1, ShuffleOrders.find(order, current = 1, ids = ids, id = "b"))
        assertEquals(-1, ShuffleOrders.find(order, current = 1, ids = ids, id = "z"))
    }
}
