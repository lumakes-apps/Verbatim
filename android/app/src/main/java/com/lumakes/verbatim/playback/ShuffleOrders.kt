package com.lumakes.verbatim.playback

import kotlin.random.Random

/**
 * 隨機模式下 ExoPlayer 的隨機順序（佇列索引的排列）怎麼算；佇列本身（時間軸）永遠是原順序，關掉隨機就自然回到原順序。
 * 對應 docs/SHUFFLE.md「播放器怎麼用它」，全部是純函式。
 */
object ShuffleOrders {

    /** 打開隨機：目前這首和之前的不動（上一首回得去），只打亂接下來的歌。 */
    fun enable(tracks: List<ShuffleTrack>, current: Int, now: Long = System.currentTimeMillis(), random: Random = Random.Default): IntArray {
        val upcoming = (current + 1 until tracks.size).toList()
        return ((0..current).toList() + SmartShuffle.shuffle(upcoming, current, tracks::get, now, random)).toIntArray()
    }

    /** 「隨機」鈕：整份打亂，從第一首播。[previous] 是新一輪時的上一輪最後一首。 */
    fun all(tracks: List<ShuffleTrack>, previous: Int? = null, now: Long = System.currentTimeMillis(), random: Random = Random.Default): IntArray =
        SmartShuffle.shuffle(tracks.indices.toList(), previous, tracks::get, now, random).toIntArray()

    /** 隨機開著時點了別的清單：點的那首先播，其他歌打亂接在後面。 */
    fun startingWith(tracks: List<ShuffleTrack>, first: Int, now: Long = System.currentTimeMillis(), random: Random = Random.Default): IntArray {
        val others = tracks.indices.filter { it != first }
        return (listOf(first) + SmartShuffle.shuffle(others, first, tracks::get, now, random)).toIntArray()
    }

    /** 隨機開著時點了同一份清單裡的歌：那首移到目前這首後面（接著立刻播），其他歌的順序不變。 */
    fun playNext(order: IntArray, current: Int, picked: Int): IntArray {
        if (picked == current) return order
        val list = order.toMutableList()
        list.remove(picked)
        list.add(list.indexOf(current) + 1, picked)
        return list.toIntArray()
    }

    /**
     * 重複全部＋隨機的換輪（ExoPlayer 會預載下一首，所以最後一首開始播時就要算好）：
     * [bridge] 在最後一首播放時套用：下一輪的第一首移到最前面，重複全部播完最後一首就接到它，其他歌（上一首回得去）不動；
     * 真的換到它時再換成 [round]（整份重新打亂，最後一首在新一輪可以出現在任何位置）。
     */
    class RoundPlan(val bridge: IntArray, val round: IntArray) {
        /** 下一輪先播的那首。 */
        val first get() = bridge[0]
    }

    /** 目前這首是隨機順序裡的最後一首時，算好下一輪；不是最後一首或只有一首歌時是 null。 */
    fun planRound(
        tracks: List<ShuffleTrack>, order: IntArray, current: Int,
        now: Long = System.currentTimeMillis(), random: Random = Random.Default,
    ): RoundPlan? {
        if (order.size < 2 || order.last() != current) return null
        val round = all(tracks, current, now, random)
        // 新一輪排第一的剛好是最後一首（它沒有藝人、專輯可比）：從第二首開始，免得同一首連播兩次
        val first = round.first { it != current }
        return RoundPlan(intArrayOf(first) + order.filter { it != first }, round)
    }
}
