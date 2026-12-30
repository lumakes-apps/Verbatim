package com.lumakes.verbatim.playback

import kotlin.random.Random

/**
 * 隨機模式下 ExoPlayer 的隨機順序（佇列索引的排列）怎麼算；隨機開著時佇列本身（時間軸）就是「原順序」，不去動它。
 * 關掉隨機時才把時間軸重排成「播過的＋目前這首＋原順序繞一圈的」（見 [disable]）。
 * 對應 docs/SHUFFLE.md「播放器怎麼用它」和「修訂（2026-12-27）」，全部是純函式。
 */
object ShuffleOrders {

    /**
     * 照播放順序 [order] 把目前這首以外的歌分成播過的和沒播過的，兩份都照 [order] 的先後。
     * [played] 是這一輪每首歌（歌曲 ID）播過幾份：目前這首自己先佔掉一份，其他的從前面往後數，先遇到的那幾份算播過。
     */
    fun split(order: IntArray, current: Int, ids: List<String>, played: Map<String, Int>): Pair<List<Int>, List<Int>> {
        val budget = HashMap(played)
        budget[ids[current]]?.let { budget[ids[current]] = it - 1 }
        val history = ArrayList<Int>()
        val rest = ArrayList<Int>()
        for (i in order) {
            if (i == current) continue
            val left = budget[ids[i]] ?: 0
            if (left > 0) { budget[ids[i]] = left - 1; history += i } else rest += i
        }
        return history to rest
    }

    /** 這首歌成為正在播的那首：算播過一份，最多算到它在佇列出現的份數 [copies]（按上一首回去再播不會多算）。 */
    fun markPlayed(played: MutableMap<String, Int>, id: String, copies: Int) {
        played[id] = minOf((played[id] ?: 0) + 1, maxOf(copies, 1))
    }

    /** 照播放順序 [order]，從 [current] 跳到後面的 [target] 會滑過哪些歌（不含兩端）；[target] 不在後面就沒有。 */
    fun skipped(order: IntArray, current: Int, target: Int): List<Int> {
        val from = order.indexOf(current)
        val to = order.indexOf(target)
        return if (from < 0 || to <= from) emptyList() else order.slice(from + 1 until to)
    }

    /** 還原保存的佇列（存的是實際播放順序）：照 [order]，目前這首和它前面的都算播過。 */
    fun history(order: IntArray, current: Int, ids: List<String>): Map<String, Int> {
        val played = HashMap<String, Int>()
        for (i in order) {
            played[ids[i]] = (played[ids[i]] ?: 0) + 1
            if (i == current) break
        }
        return played
    }

    /**
     * 打開隨機（隨機關著時播放順序就是佇列本身）：播過的照佇列順序排在前面（上一首回得去），
     * 接著目前這首，所有還沒播過的歌（不只目前這首之後的）打亂接在後面。
     */
    fun enable(
        tracks: List<ShuffleTrack>, current: Int, played: Map<String, Int>,
        now: Long = System.currentTimeMillis(), random: Random = Random.Default,
    ): IntArray {
        val (history, rest) = split(IntArray(tracks.size) { it }, current, tracks.map { it.id }, played)
        return (history + current + SmartShuffle.shuffle(rest, current, tracks::get, now, random)).toIntArray()
    }

    /**
     * 關掉隨機：佇列（時間軸）要排成的順序，回傳現在的索引照新順序排。
     * 播過的照隨機順序 [shuffled] 排在前面，接著目前這首，再來是原順序（時間軸）從目前這首的下一首開始繞一圈、還沒播過的。
     * 哪幾份算播過照 [shuffled] 決定一次，同一首歌有好幾份時才不會兩邊挑到同一份（結果一定是排列）。
     */
    fun disable(shuffled: IntArray, current: Int, ids: List<String>, played: Map<String, Int>): IntArray {
        val (history, rest) = split(shuffled, current, ids, played)
        val unplayed = BooleanArray(ids.size).also { a -> rest.forEach { a[it] = true } }
        val around = (current + 1 until ids.size) + (0 until current)
        return (history + current + around.filter { unplayed[it] }).toIntArray()
    }

    /**
     * 隨機開著時點了同一份清單（歌一樣、不看順序）裡的 [id]：照播放順序 [order] 找佇列裡的那一首，
     * 同一首有好幾份時優先找目前這首之後的那一份；找不到是 -1。
     */
    fun find(order: IntArray, current: Int, ids: List<String>, id: String): Int {
        val at = order.indexOf(current)
        return (at + 1 until order.size).firstOrNull { ids[order[it]] == id }?.let { order[it] }
            ?: order.firstOrNull { ids[it] == id } ?: -1
    }

    /** 「隨機」鈕：整份打亂，從第一首播。[previous] 是新一輪時的上一輪最後一首。 */
    fun all(tracks: List<ShuffleTrack>, previous: Int? = null, now: Long = System.currentTimeMillis(), random: Random = Random.Default): IntArray =
        SmartShuffle.shuffle(tracks.indices.toList(), previous, tracks::get, now, random).toIntArray()

    /** 隨機開著時點了別的清單：點的那首先播，其他歌打亂接在後面。 */
    fun startingWith(tracks: List<ShuffleTrack>, first: Int, now: Long = System.currentTimeMillis(), random: Random = Random.Default): IntArray {
        val others = tracks.indices.filter { it != first }
        return (listOf(first) + SmartShuffle.shuffle(others, first, tracks::get, now, random)).toIntArray()
    }

    /**
     * [picked] 移到目前這首後面（接著立刻播），其他歌的順序不變：隨機開著時點了同一份清單裡的歌。
     */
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
