package com.lumakes.verbatim.data

import com.lumakes.verbatim.download.DownloadStore
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

/** 歌詞來源：記憶體快取 → 已下載的歌詞檔（離線）→ 伺服器。沒有歌詞也記住，避免重複請求。 */
object LyricsRepository {
    private val memory = ConcurrentHashMap<String, Optional>()

    private data class Optional(val lyrics: Lyrics?)

    suspend fun load(client: SubsonicClient?, songId: String): Lyrics? {
        memory[songId]?.let { return it.lyrics }
        val local = DownloadStore.localLyrics(songId)?.let { runCatching { SubsonicParser.lyrics(JSONObject(it)) }.getOrNull() }
        val lyrics = local ?: client?.let { runCatching { SubsonicParser.lyrics(it.lyricsRaw(songId)) }.getOrElse { return null } }
        memory[songId] = Optional(lyrics)
        return lyrics
    }
}
