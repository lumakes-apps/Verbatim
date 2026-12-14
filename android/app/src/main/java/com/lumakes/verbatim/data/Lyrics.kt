package com.lumakes.verbatim.data

/** OpenSubsonic structuredLyrics（Navidrome 0.61 為逐行；startMs 為 null 代表沒有時間軸）。 */
data class LyricLine(val startMs: Long?, val text: String)

data class Lyrics(val synced: Boolean, val offsetMs: Long, val lines: List<LyricLine>) {

    /**
     * 目前應該亮起的行：最後一行 start ≤ 播放位置（加上 offset）。還沒到第一行時回傳 -1；沒有時間軸也回傳 -1。
     * OpenSubsonic 規定 offset 為正代表歌詞要提早顯示，所以用 position + offset 比對。
     */
    fun indexAt(positionMs: Long): Int {
        if (!synced || lines.isEmpty()) return -1
        val t = positionMs + offsetMs
        var lo = 0
        var hi = lines.lastIndex
        var ans = -1
        while (lo <= hi) {
            val mid = (lo + hi) ushr 1
            if ((lines[mid].startMs ?: Long.MAX_VALUE) <= t) { ans = mid; lo = mid + 1 } else hi = mid - 1
        }
        return ans
    }
}
