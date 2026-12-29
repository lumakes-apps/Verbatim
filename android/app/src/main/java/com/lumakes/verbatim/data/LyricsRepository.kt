package com.lumakes.verbatim.data

import android.content.Context
import com.lumakes.verbatim.download.DownloadStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.ConcurrentHashMap

/**
 * 歌詞來源：記憶體 → 已下載的歌詞檔（離線）→ 手機上的歌詞快取 → 伺服器；抓到的存起來。
 * 存檔一律是 subsonic-response 的形式（lyricsList.structuredLyrics），和下載的歌詞檔同一種格式。
 * 只存有歌詞的；「沒有歌詞」只記在記憶體，伺服器之後補上歌詞，重開 APP 就抓得到。網路錯誤不記。
 */
object LyricsRepository {
    private val memory = ConcurrentHashMap<String, Optional>()
    /** 沒下載的歌的歌詞：放 cacheDir，系統空間不夠時可能被清掉，清掉就重新向伺服器要。 */
    private var cacheRoot: File? = null

    private data class Optional(val lyrics: Lyrics?)

    fun init(context: Context) {
        cacheRoot = File(context.cacheDir, "lyrics")
    }

    suspend fun load(client: SubsonicClient?, songId: String, artist: String?, title: String?): Lyrics? {
        val key = "${client?.urls?.serverKey}/$songId"
        memory[key]?.let { return it.lyrics }
        val saved = withContext(Dispatchers.IO) {
            DownloadStore.localLyrics(songId) ?: client?.let { cacheFile(it.urls, songId) }?.takeIf { it.isFile }?.readText()
        }
        saved?.let(::parseText)?.let { memory[key] = Optional(it); return it }
        client ?: return null
        val response = withContext(Dispatchers.IO) {
            runCatching { fetch(client.urls, songId, artist, title) }.onSuccess { it?.let { r -> store(client.urls, songId, r) } }
        }.getOrElse { return null }
        return response?.let(SubsonicParser::lyrics).also { memory[key] = Optional(it) }
    }

    /**
     * 正在播放「重新整理封面與歌詞」：重新向伺服器要，蓋掉手機上存的（包括已下載的）。
     * 抓不到（例如離線）回傳 false，原本的照舊。
     */
    suspend fun refresh(client: SubsonicClient, songId: String, artist: String?, title: String?): Boolean = withContext(Dispatchers.IO) {
        val response = runCatching { fetch(client.urls, songId, artist, title) }.getOrElse { return@withContext false }
        if (response != null) {
            store(client.urls, songId, response)
        } else {
            cacheFile(client.urls, songId)?.delete()
            DownloadStore.deleteLyrics(songId)
        }
        memory["${client.urls.serverKey}/$songId"] = Optional(response?.let(SubsonicParser::lyrics))
        true
    }

    /** 「重新整理媒體庫」（伺服器重新掃描，可能補了歌詞檔）：快取的歌詞全部重抓；下載的留著（離線要用）。 */
    fun clearCache() {
        memory.clear()
        cacheRoot?.deleteRecursively()
    }

    /**
     * 向伺服器要歌詞（會連網，要在背景執行緒呼叫）。和 iOS、Mac 一樣：先要 OpenSubsonic 的 structuredLyrics，
     * 伺服器不支援或沒有時改用舊版 getLyrics（純文字，用歌手＋歌名找），包成一份不同步的 structuredLyrics。
     * 沒有歌詞回傳 null；連不上伺服器丟例外。下載時（DownloadStore）也用這個。
     */
    fun fetch(urls: SubsonicUrls, songId: String, artist: String?, title: String?): JSONObject? {
        val structured = runCatching { get(urls.lyrics(songId)) }.getOrNull()
        if ((structured?.optJSONObject("lyricsList")?.optJSONArray("structuredLyrics")?.length() ?: 0) > 0) return structured
        if (artist.isNullOrBlank() || title.isNullOrBlank()) return null
        return plainResponse(get(urls.plainLyrics(artist, title)))
    }

    /** getLyrics 的回應（純文字）→ 一份不同步的 structuredLyrics（一行一句，和 iOS、Mac 一樣）；沒有內容回傳 null。 */
    internal fun plainResponse(response: JSONObject): JSONObject? {
        val plain = response.optJSONObject("lyrics")
        val text = if (plain == null || plain.isNull("value")) "" else plain.optString("value")
        if (text.isBlank()) return null
        val lines = JSONArray().apply { text.lines().forEach { put(JSONObject().put("value", it)) } }
        val lyrics = JSONObject().put("synced", false).put("line", lines)
        return JSONObject().put("lyricsList", JSONObject().put("structuredLyrics", JSONArray().put(lyrics)))
    }

    private fun parseText(json: String): Lyrics? = runCatching { SubsonicParser.lyrics(JSONObject(json)) }.getOrNull()

    /** 已下載的歌存到下載庫（離線用），其他放快取。 */
    private fun store(urls: SubsonicUrls, songId: String, response: JSONObject) {
        val text = response.toString()
        val cache = cacheFile(urls, songId)
        if (DownloadStore.storeLyricsIfDownloaded(songId, text)) {
            cache?.delete()
        } else if (cache != null) {
            runCatching { cache.parentFile?.mkdirs(); cache.writeText(text) }
        }
    }

    private fun cacheFile(urls: SubsonicUrls, songId: String): File? = cacheRoot?.resolve(urls.serverKey)?.resolve("$songId.json")

    private fun get(url: String): JSONObject {
        val conn = URL(url).openConnection() as HttpURLConnection
        try {
            conn.connectTimeout = 10_000
            conn.readTimeout = 15_000
            conn.setRequestProperty("User-Agent", "Verbatim")
            val root = JSONObject(conn.inputStream.bufferedReader().use { it.readText() }).getJSONObject("subsonic-response")
            if (root.optString("status") != "ok") {
                throw SubsonicException(root.optJSONObject("error")?.optString("message") ?: "Subsonic 回應失敗")
            }
            return root
        } finally {
            conn.disconnect()
        }
    }
}
