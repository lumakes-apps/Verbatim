package com.lumakes.verbatim.playback

import java.time.OffsetDateTime
import kotlin.random.Random

/** 打亂時用到的一首歌的資料；Song 建 MediaItem 時把這些放進 extras，從 MediaItem 也轉得回來（見 ShuffleController.track）。 */
data class ShuffleTrack(
    val id: String,
    /** 藝人鍵（見 [SmartShuffle.artistKeys]）；第一個用來散開分組。 */
    val artistKeys: List<String>,
    /** 專輯 ID；沒有就是 null（不算同專輯）。 */
    val albumKey: String?,
    /** 上次播放（epoch 毫秒）；沒播過是 null。 */
    val lastPlayed: Long?,
)

/**
 * 隨機模式用的打亂順序（規格：docs/SHUFFLE.md「演算法」；Mac／iOS 的 SmartShuffle.swift 照同一份規格、用同一組測試）。
 * 1. 散開（Spotify 2014）：同一位藝人、同一張專輯的歌平均攤在整份清單上，間距隨機抖動。
 * 2. 相鄰保證：排得開就不讓同一位藝人、同一張專輯連續出現（第一首也要避開 previous）。
 * 3. 少重複（Spotify 2025）：最近 14 天播過的歌盡量往後放。
 */
object SmartShuffle {
    /** 相鄰保證往前、往後找的範圍：整份都是同一位藝人時也只要 O(n·W)。 */
    const val WINDOW = 64
    /** 播過幾天內的歌要往後推。 */
    private const val FRESH_DAYS = 14.0
    /** 有最近播過的歌時，產生幾個候選順序挑最好的。 */
    private const val CANDIDATES = 5
    private const val DAY_MS = 86_400_000.0

    fun shuffle(
        items: List<ShuffleTrack>, previous: ShuffleTrack?,
        now: Long = System.currentTimeMillis(), random: Random = Random.Default,
    ): List<ShuffleTrack> = shuffle(items, previous, { it }, now, random)

    /**
     * [previous]：會排在第一首前面的那首（開隨機時是目前這首；新一輪是上一輪最後一首；點歌時是點的那首）。
     * [track] 取出每個項目的資料，播放器用它直接打亂佇列索引（同一首歌在佇列裡出現兩次也分得開）。
     */
    fun <T> shuffle(
        items: List<T>, previous: T?, track: (T) -> ShuffleTrack,
        now: Long = System.currentTimeMillis(), random: Random = Random.Default,
    ): List<T> {
        if (items.size < 2) return items
        val table = KeyTable()
        val keys = items.map { table.keys(track(it)) }
        val previousKeys = previous?.let { table.keys(track(it)) }
        val penalty = DoubleArray(items.size) { penalty(track(items[it]).lastPlayed, now) }

        // 衝突等級：0 = 沒關係，1 = 同藝人，2 = 同專輯。-1 代表 previous（可能沒有）
        fun level(a: Int, b: Int): Int {
            val ka = (if (a < 0) previousKeys else keys[a]) ?: return 0
            val kb = keys[b]
            if (ka.album >= 0 && ka.album == kb.album) return 2
            for (artist in ka.artists) if (artist in kb.artists) return 1
            return 0
        }

        val all = items.indices.toList()
        val count = if (penalty.any { it > 0 }) CANDIDATES else 1
        var best: List<Int>? = null
        var bestScore = Double.MAX_VALUE
        repeat(count) {
            val order = spread(all, { keys[it].artistGroup }, random) { group ->
                spread(group, { keys[it].albumGroup }, random) { it.shuffled(random) }
            }.toMutableList()
            arrange(order, ::level)
            var score = 0.0
            order.forEachIndexed { i, item -> score += penalty[item] / (i + 1) }
            if (best == null || score < bestScore) { best = order; bestScore = score } // 同分取先產生的
        }
        return best!!.map { items[it] }
    }

    // ---------- 第 1 步：散開 ----------

    /** 依 key 分組；每組先用 [inner] 排好組內順序，再平均攤在 0–1 之間（隨機起點，間距 1/n ± 0.1/n），最後全部照位置排序。 */
    private fun spread(items: List<Int>, key: (Int) -> Int, random: Random, inner: (List<Int>) -> List<Int>): List<Int> {
        // 組照第一次出現的順序處理，固定亂數種子時結果才會一樣
        val groups = LinkedHashMap<Int, MutableList<Int>>()
        for (item in items) groups.getOrPut(key(item)) { mutableListOf() } += item
        val positions = HashMap<Int, Double>(items.size * 2)
        for (members in groups.values) {
            val group = inner(members)
            val n = group.size.toDouble()
            val offset = random.nextDouble() / n
            group.forEachIndexed { k, item ->
                positions[item] = offset + k / n + (random.nextDouble() * 0.2 - 0.1) / n
            }
        }
        return items.sortedBy { positions.getValue(it) }
    }

    // ---------- 第 2 步：相鄰保證 ----------

    /**
     * 從頭檢查每一首和它前一首（第一首和 previous）：衝突時先試完全不衝突，不行再接受較輕的衝突。
     * (a) 往後找一首可以接在前一首後面的移過來；(b) 找不到就把這首往前塞到不衝突的空隙。
     * 「移過來」是拿出來再插入，其他歌的相對順序不變，不是交換。
     */
    private fun arrange(list: MutableList<Int>, level: (Int, Int) -> Int) {
        val n = list.size
        var i = 0
        while (i < n) {
            val left = if (i == 0) -1 else list[i - 1]
            val lv = level(left, list[i])
            search@ for (t in 0 until lv) {
                for (j in i + 1 until minOf(n, i + 1 + WINDOW)) {
                    if (level(left, list[j]) <= t) { list.add(i, list.removeAt(j)); break@search }
                }
                for (p in i - 1 downTo maxOf(0, i - WINDOW)) {
                    val before = if (p == 0) -1 else list[p - 1]
                    if (level(before, list[i]) <= t && level(list[i], list[p]) <= t) { list.add(p, list.removeAt(i)); break@search }
                }
            }
            i++
        }
    }

    // ---------- 第 3 步：少重複 ----------

    /** 沒播過 0；剛播過 1；14 天後降到 0。 */
    fun penalty(lastPlayed: Long?, now: Long): Double {
        if (lastPlayed == null) return 0.0
        return maxOf(0.0, 1 - (now - lastPlayed) / DAY_MS / FRESH_DAYS)
    }

    // ---------- 每首歌用到的欄位 ----------

    /** 藝人鍵：OpenSubsonic `artists` 的所有 ID；沒有就用 `artistId`；再沒有就用名稱（去頭尾空白、轉小寫）；都沒有是空的。 */
    fun artistKeys(artistIds: List<String>, artistId: String?, artistName: String?): List<String> {
        val ids = artistIds.filter { it.isNotBlank() }.distinct()
        if (ids.isNotEmpty()) return ids
        if (!artistId.isNullOrBlank()) return listOf(artistId)
        val name = artistName?.trim()?.lowercase()
        return if (name.isNullOrEmpty()) emptyList() else listOf(name)
    }

    /** OpenSubsonic 的 `played`：ISO 8601，可能帶毫秒（`2026-12-23T17:32:00.552Z`）；看不懂就當沒播過。 */
    fun parsePlayed(text: String?): Long? =
        text?.let { runCatching { OffsetDateTime.parse(it).toInstant().toEpochMilli() }.getOrNull() }

    /** 字串鍵換成整數，比較時快一點（5000 首也要在 0.5 秒內）。 */
    private class KeyTable {
        /** [album]：-1 代表沒有專輯。散開分組用第一個藝人鍵／專輯鍵，沒有就用 "song:"+id（自成一組）。 */
        class Keys(val artists: IntArray, val album: Int, val artistGroup: Int, val albumGroup: Int)

        private val ids = HashMap<String, Int>()

        private fun id(key: String) = ids.getOrPut(key) { ids.size }

        fun keys(track: ShuffleTrack): Keys {
            val artists = track.artistKeys.map { id("artist:$it") }.toIntArray()
            val album = track.albumKey?.takeIf { it.isNotEmpty() }?.let { id("album:$it") } ?: -1
            val alone = id("song:${track.id}")
            return Keys(artists, album, artists.firstOrNull() ?: alone, if (album >= 0) album else alone)
        }
    }
}
