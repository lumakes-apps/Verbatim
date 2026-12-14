package com.lumakes.verbatim.data

/**
 * 一句歌詞（OpenSubsonic structuredLyrics；startMs 為 null 代表沒有時間軸）。
 * 同一個時間點的其他行（通常是翻譯）放在 [translations]，跟原文一起顯示、一起亮。
 */
data class LyricLine(val startMs: Long?, val text: String, val translations: List<String> = emptyList())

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

    companion object {
        /**
         * 跟 Mac 版一樣：依時間排序（同一時間保持原順序，原文在前、翻譯在後），
         * 同一時間點的幾行合成一組。沒有時間軸的歌詞原樣保留。
         */
        fun grouped(synced: Boolean, offsetMs: Long, raw: List<LyricLine>): Lyrics {
            if (!synced) return Lyrics(false, offsetMs, raw)
            val out = mutableListOf<LyricLine>()
            for (line in raw.sortedBy { it.startMs ?: 0 }) {
                val last = out.lastOrNull()
                if (last != null && last.startMs != null && last.startMs == line.startMs) {
                    out[out.lastIndex] = last.copy(translations = last.translations + line.text + line.translations)
                } else out += line
            }
            return Lyrics(true, offsetMs, out)
        }
    }
}
