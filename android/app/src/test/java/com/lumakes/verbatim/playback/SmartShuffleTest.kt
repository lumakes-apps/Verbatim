@file:OptIn(androidx.media3.common.util.UnstableApi::class)

package com.lumakes.verbatim.playback

import androidx.media3.common.C
import androidx.media3.exoplayer.source.ShuffleOrder.DefaultShuffleOrder
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.random.Random

/** docs/SHUFFLE.md「共同測試」1–6（Swift 那邊用同一組），加上播放器用到的順序計算。 */
class SmartShuffleTest {
    private val now = 1_800_000_000_000L
    private val day = 86_400_000L

    private fun track(id: Int, artist: String?, album: String? = "al-$id", played: Long? = null) =
        ShuffleTrack("s$id", listOfNotNull(artist), album, played)

    /** 每首一位藝人：隨機分配，直到最多那位不超過 [maxCount]。 */
    private fun artists(n: Int, a: Int, maxCount: Int, random: Random): List<Int> {
        while (true) {
            val list = List(n) { random.nextInt(a) }
            if (list.groupingBy { it }.eachCount().values.max() <= maxCount) return list
        }
    }

    private fun adjacent(list: List<ShuffleTrack>, previous: ShuffleTrack?, same: (ShuffleTrack, ShuffleTrack) -> Boolean): Int {
        val all = listOfNotNull(previous) + list
        return (1 until all.size).count { same(all[it - 1], all[it]) }
    }

    private val sameArtist = { a: ShuffleTrack, b: ShuffleTrack -> a.artistKeys.any { it in b.artistKeys } }
    private val sameAlbum = { a: ShuffleTrack, b: ShuffleTrack -> a.albumKey != null && a.albumKey == b.albumKey }

    // ---------- 共同測試 ----------

    @Test fun `1 output is the same songs`() {
        val random = Random(1)
        repeat(1000) {
            val n = random.nextInt(0, 41)
            val items = List(n) { i ->
                ShuffleTrack(
                    id = "s${random.nextInt(30)}", // 同一首可能出現兩次
                    artistKeys = List(random.nextInt(0, 3)) { "ar-${random.nextInt(6)}" },
                    albumKey = if (random.nextBoolean()) "al-${random.nextInt(5)}" else null,
                    lastPlayed = if (random.nextInt(4) == 0) now - random.nextLong(30 * day) else null,
                )
            }
            val previous = if (random.nextBoolean()) track(99, "ar-${random.nextInt(6)}") else null
            val out = SmartShuffle.shuffle(items, previous, now, random)
            assertEquals(items.map { it.id }.sorted(), out.map { it.id }.sorted())
        }
        assertTrue(SmartShuffle.shuffle(emptyList(), null).isEmpty())
        assertEquals(listOf(track(1, "a")), SmartShuffle.shuffle(listOf(track(1, "a")), track(2, "a")))
        assertEquals(setOf("s1", "s2"), SmartShuffle.shuffle(listOf(track(1, "a"), track(2, "a")), null).map { it.id }.toSet())
    }

    @Test fun `2 no adjacent artist when it can be avoided`() {
        val random = Random(2)
        var hits = 0
        repeat(3000) {
            val n = random.nextInt(2, 61)
            val owners = artists(n, random.nextInt(2, 9), (n + 1) / 2, random)
            val items = owners.mapIndexed { i, a -> track(i, "ar-$a") }
            hits += adjacent(SmartShuffle.shuffle(items, null, now, random), null, sameArtist)
        }
        assertEquals(0, hits)
    }

    @Test fun `3 previous counts as a neighbour`() {
        val random = Random(3)
        var hits = 0
        repeat(3000) {
            val n = random.nextInt(2, 61)
            var a: Int
            do a = random.nextInt(2, 9) while (a * (n / 2) < n) // 每位最多 ⌊n/2⌋ 首，藝人要夠多才排得出來
            var owners: List<Int>
            var p: Int
            do {
                owners = artists(n, a, n / 2, random)
                p = random.nextInt(a)
            } while (owners.count { it == p } > n / 2)
            val items = owners.mapIndexed { i, x -> track(i, "ar-$x") }
            val previous = track(-1, "ar-$p")
            hits += adjacent(SmartShuffle.shuffle(items, previous, now, random), previous, sameArtist)
        }
        assertEquals(0, hits)
    }

    @Test fun `4 no adjacent album when it can be avoided`() {
        val random = Random(4)
        var hits = 0
        repeat(3000) {
            val n = random.nextInt(2, 61)
            val albums = artists(n, random.nextInt(2, 6), (n + 1) / 2, random)
            val items = albums.mapIndexed { i, al -> track(i, "same", "al-$al") }
            hits += adjacent(SmartShuffle.shuffle(items, null, now, random), null, sameAlbum)
        }
        assertEquals(0, hits)
    }

    @Test fun `5 recently played songs move back`() {
        val random = Random(5)
        val items = List(20) { i -> track(i, "ar-$i", played = if (i < 5) now - day else null) }
        var early = 0
        repeat(1000) { early += SmartShuffle.shuffle(items, null, now, random).take(3).count { it.lastPlayed != null } }
        val average = early / 1000.0
        assertTrue("前 3 首平均有 $average 首播過", average < 0.3)
    }

    @Test fun `6 five thousand songs are fast`() {
        val random = Random(6)
        val mixed = List(5000) { i -> val album = random.nextInt(20); track(i, "ar-${album % 3}", "al-$album") }
        val oneAlbum = List(5000) { i -> track(i, "same", "al-1") }
        for (items in listOf(mixed, oneAlbum)) {
            val t0 = System.nanoTime()
            val out = SmartShuffle.shuffle(items, null, now, random)
            val ms = (System.nanoTime() - t0) / 1_000_000
            assertEquals(5000, out.size)
            assertTrue("花了 $ms ms", ms < 500)
        }
    }

    // ---------- 欄位 ----------

    @Test fun `artist keys fall back from ids to artistId to name`() {
        assertEquals(listOf("a1", "a2"), SmartShuffle.artistKeys(listOf("a1", "a2", "a1"), "x", "Name"))
        assertEquals(listOf("x"), SmartShuffle.artistKeys(emptyList(), "x", "Name"))
        assertEquals(listOf("周杰倫 jay"), SmartShuffle.artistKeys(emptyList(), null, "  周杰倫 JAY "))
        assertEquals(emptyList<String>(), SmartShuffle.artistKeys(emptyList(), "", " "))
    }

    @Test fun `played parses ISO 8601 with and without millis`() {
        assertEquals(1798047120552L, SmartShuffle.parsePlayed("2026-12-23T17:32:00.552Z"))
        assertEquals(1798047120000L, SmartShuffle.parsePlayed("2026-12-23T17:32:00Z"))
        assertEquals(1798047120000L, SmartShuffle.parsePlayed("2026-12-24T01:32:00+08:00"))
        assertNull(SmartShuffle.parsePlayed("yesterday"))
        assertNull(SmartShuffle.parsePlayed(null))
    }

    @Test fun `penalty fades out over 14 days`() {
        assertEquals(0.0, SmartShuffle.penalty(null, now), 0.0)
        assertEquals(1.0, SmartShuffle.penalty(now, now), 1e-9)
        assertEquals(0.5, SmartShuffle.penalty(now - 7 * day, now), 1e-9)
        assertEquals(0.0, SmartShuffle.penalty(now - 20 * day, now), 0.0)
    }

    @Test fun `same seed gives the same order`() {
        val items = List(30) { i -> track(i, "ar-${i % 4}", "al-${i % 7}") }
        assertEquals(SmartShuffle.shuffle(items, null, now, Random(9)), SmartShuffle.shuffle(items, null, now, Random(9)))
    }

    // ---------- 播放器的隨機順序 ----------

    private fun mixedTracks(n: Int) = List(n) { i -> track(i, "ar-${i % 3}") }

    private fun assertPermutation(n: Int, order: IntArray) = assertEquals((0 until n).toList(), order.sorted())

    @Test fun `turning shuffle on keeps played songs before the current one`() {
        val random = Random(10)
        val played = (0..4).associate { "s$it" to 1 }
        repeat(200) {
            val tracks = mixedTracks(12)
            val order = ShuffleOrders.enable(tracks, current = 4, played = played, now = now, random = random)
            assertPermutation(12, order)
            assertEquals(listOf(0, 1, 2, 3, 4), order.take(5))
            assertNotEquals("下一首避開目前這首的藝人", tracks[4].artistKeys, tracks[order[5]].artistKeys)
        }
        assertArrayEquals(intArrayOf(0, 1, 2), ShuffleOrders.enable(mixedTracks(3), current = 2, played = played))
    }

    @Test fun `shuffle button shuffles everything`() {
        val order = ShuffleOrders.all(mixedTracks(40), random = Random(11))
        assertPermutation(40, order)
        assertNotEquals((0 until 40).toList(), order.toList())
    }

    @Test fun `picking from another list plays it first and shuffles the rest`() {
        val random = Random(12)
        repeat(200) {
            val tracks = mixedTracks(15)
            val order = ShuffleOrders.startingWith(tracks, first = 7, now = now, random = random)
            assertPermutation(15, order)
            assertEquals(7, order[0])
            assertNotEquals(tracks[7].artistKeys, tracks[order[1]].artistKeys)
        }
    }

    @Test fun `picking from the same list plays it next and keeps the rest`() {
        // 已播：7、2；目前：5；接下來：0、3、1、6、4
        val order = intArrayOf(7, 2, 5, 0, 3, 1, 6, 4)
        assertArrayEquals(intArrayOf(7, 2, 5, 6, 0, 3, 1, 4), ShuffleOrders.playNext(order, current = 5, picked = 6))
        // 點了播過的歌：從前面拿出來，接在目前這首後面
        assertArrayEquals(intArrayOf(7, 5, 2, 0, 3, 1, 6, 4), ShuffleOrders.playNext(order, current = 5, picked = 2))
        assertArrayEquals(order, ShuffleOrders.playNext(order, current = 5, picked = 5))
    }

    @Test fun `repeat all plans the next round when the last song starts`() {
        val random = Random(13)
        val tracks = mixedTracks(10)
        val order = intArrayOf(3, 8, 1, 0, 6, 9, 2, 5, 7, 4)
        assertNull("不是最後一首", ShuffleOrders.planRound(tracks, order, current = 7, now = now, random = random))
        repeat(200) {
            val plan = ShuffleOrders.planRound(tracks, order, current = 4, now = now, random = random)!!
            // 第 1 步：最後一首還是最後，後面接下一輪的第一首；其他歌照原本的順序（上一首回得去）
            assertEquals(4, plan.bridge.last())
            assertEquals(plan.round.first { it != 4 }, plan.first)
            assertEquals(order.filter { it != plan.first }, plan.bridge.drop(1))
            assertNotEquals("新一輪第一首避開上一輪最後一首的藝人", tracks[4].artistKeys, tracks[plan.first].artistKeys)
            // 第 2 步：整份重新打亂，最後一首可以在任何位置
            assertPermutation(10, plan.round)
        }
        val lastPositions = List(300) { ShuffleOrders.planRound(tracks, order, 4, now, random)!!.round.indexOf(4) }.toSet()
        assertTrue("上一輪最後一首在新一輪的位置：$lastPositions", lastPositions.size > 5)
        assertNull("只有一首", ShuffleOrders.planRound(mixedTracks(1), intArrayOf(0), current = 0))
    }

    @Test fun `removing a song keeps the rest of the shuffled order`() {
        // 移除交給 ExoPlayer（DefaultShuffleOrder.cloneAndRemove）：佇列和隨機順序都少那一首，其他歌的順序不變
        val removed = DefaultShuffleOrder(intArrayOf(7, 2, 5, 0, 3, 1, 6, 4), 0).cloneAndRemove(3, 4)
        val walked = generateSequence(removed.firstIndex.takeIf { it != C.INDEX_UNSET }) { removed.getNextIndex(it).takeIf { n -> n != C.INDEX_UNSET } }.toList()
        assertEquals(listOf(6, 2, 4, 0, 1, 5, 3), walked)
    }
}
