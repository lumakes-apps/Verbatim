package com.lumakes.verbatim.data

import android.content.Context
import android.net.Uri
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/** 配對過的 Mac（Mac 上的 Verbatim 開了「設定 › 遙控」）。[address] 是 host:port。 */
data class MacServer(val id: String, val name: String, val address: String, val token: String)

class RemoteMacException(message: String) : Exception(message)

/** Mac 推給手機的播放狀態（對應 Mac 版 RemoteState）。 */
/** 訊號路徑上的一個環節（來源、傳輸、解碼…），color 是這一段的品質燈號。 */
data class PathNode(val title: String, val lines: List<String>, val notes: List<String>, val color: String?)

data class MacOutput(
    val quality: String?, val qualityColor: String?, val explanation: String?, val nodes: List<PathNode>,
    val devices: List<Pair<String, String>>, val deviceUid: String?, val bitPerfect: Boolean, val hog: Boolean,
)

data class RemoteState(
    /** Mac 目前的輸出裝置（DAC）名稱，不是 Mac 的名字。 */
    val device: String,
    val hasSong: Boolean,
    val songId: String?,
    val albumId: String?,
    val title: String?,
    val artist: String?,
    val album: String?,
    val coverId: String?,
    val isPlaying: Boolean,
    val statusText: String?,
    val positionSec: Double,
    val durationSec: Double,
    val quality: String?,
    val qualityColor: String?,
    val format: String?,
    val repeatMode: String,
    /** 隨機模式開著（舊版 Mac 沒有這個欄位，當成關著）。 */
    val shuffle: Boolean = false,
    val starred: Boolean = false,
    val upcomingCount: Int = 0,
    val upcoming: List<UpcomingItem>,
) {
    data class UpcomingItem(val index: Int, val title: String, val artist: String?, val coverId: String?)

    companion object {
        fun parse(o: JSONObject) = RemoteState(
            device = o.optString("device"),
            hasSong = o.optBoolean("hasSong"),
            songId = o.str("songID"),
            albumId = o.str("albumID"),
            title = o.str("title"),
            artist = o.str("artist"),
            album = o.str("album"),
            coverId = o.str("coverID"),
            isPlaying = o.optBoolean("isPlaying"),
            statusText = o.str("statusText"),
            positionSec = o.optDouble("position", 0.0),
            durationSec = o.optDouble("duration", 0.0),
            quality = o.str("quality"),
            qualityColor = o.str("qualityColor"),
            format = o.str("format"),
            repeatMode = o.optString("repeatMode", "off"),
            shuffle = o.optBoolean("shuffle"),
            starred = o.optBoolean("starred"),
            upcomingCount = o.optInt("upcomingCount"),
            upcoming = o.optJSONArray("upcoming").objects().map {
                UpcomingItem(it.optInt("index"), it.optString("title"), it.str("artist"), it.str("coverID"))
            },
        )
    }
}

/** Mac 版遙控 API（Verbatim/Remote）：區網 HTTP，用配對碼認證。 */
class MacClient(val server: MacServer) {
    private val base = "http://${server.address}"

    fun coverUrl(coverId: String?, size: Int): String? =
        coverId?.let { "$base/api/cover?id=${enc(it)}&size=$size&t=${enc(server.token)}" }

    suspend fun state(): RemoteState = RemoteState.parse(JSONObject(get("/api/state")))

    /** 送出指令，回傳指令執行後的狀態。 */
    suspend fun command(action: String, build: JSONObject.() -> Unit = {}): RemoteState {
        val body = JSONObject().put("action", action).apply(build)
        return RemoteState.parse(JSONObject(request("POST", "/api/command", body.toString())))
    }

    suspend fun lyrics(): Pair<String?, Lyrics?> {
        val o = JSONObject(get("/api/lyrics"))
        val lines = o.optJSONArray("groups").objects().map { g ->
            val time = if (g.has("time") && !g.isNull("time")) (g.getDouble("time") * 1000).toLong() else null
            // Mac 已經把同一時間點的行（原文＋翻譯）分好組
            val texts = g.optJSONArray("lines").strings()
            LyricLine(time, texts.firstOrNull().orEmpty(), texts.drop(1))
        }
        val lyrics = if (lines.isEmpty()) null else Lyrics(o.optBoolean("synced"), 0, lines)
        return o.str("songID") to lyrics
    }

    suspend fun recent(size: Int, offset: Int) = JSONArray(get("/api/recent?size=$size&offset=$offset")).objects().map(::album)

    suspend fun allAlbums() = sections(get("/api/albums")).map(::album)

    suspend fun starredAlbums() = JSONObject(get("/api/starred")).optJSONArray("albums").objects().map(::album)

    suspend fun album(id: String): AlbumDetail {
        val o = JSONObject(get("/api/album?id=${enc(id)}"))
        return AlbumDetail(album(o.getJSONObject("album")), o.optJSONArray("songs").objects().map(::song))
    }

    suspend fun allArtists() = sections(get("/api/artists")).map(::artist)

    suspend fun artist(id: String): ArtistDetail {
        val o = JSONObject(get("/api/artist?id=${enc(id)}"))
        return ArtistDetail(
            artist(o.getJSONObject("artist")), o.optJSONArray("albums").objects().map(::album),
            appearances = o.optJSONArray("appearances").objects().map(::song),
        )
    }

    suspend fun playlists() = JSONArray(get("/api/playlists")).objects().map(::playlist)

    suspend fun playlist(id: String): PlaylistDetail {
        val o = JSONObject(get("/api/playlist?id=${enc(id)}"))
        return PlaylistDetail(playlist(o.getJSONObject("playlist")), o.optJSONArray("songs").objects().map(::song))
    }

    suspend fun search(query: String): SearchResults {
        val o = JSONObject(get("/api/search?q=${enc(query)}"))
        return SearchResults(
            songs = o.optJSONArray("songs").objects().map(::song),
            albums = o.optJSONArray("albums").objects().map(::album),
            artists = o.optJSONArray("artists").objects().map(::artist),
        )
    }

    /** 訊號路徑與輸出設定（裝置、模式、獨占）。 */
    suspend fun output(): MacOutput {
        val o = JSONObject(get("/api/output"))
        return MacOutput(
            quality = o.str("quality"), qualityColor = o.str("qualityColor"), explanation = o.str("qualityExplanation"),
            nodes = o.optJSONArray("nodes").objects().map { n ->
                PathNode(n.optString("title"), n.optJSONArray("lines").strings(), n.optJSONArray("notes").strings(), n.str("color"))
            },
            devices = o.optJSONArray("devices").objects().map { it.optString("uid") to it.optString("name") },
            deviceUid = o.str("deviceUID"), bitPerfect = o.optString("mode") == "bitPerfect", hog = o.optBoolean("hogMode"),
        )
    }

    suspend fun starredSongs() = JSONObject(get("/api/starred")).optJSONArray("songs").objects().map(::song)

    private fun sections(body: String) = JSONArray(body).objects().flatMap { it.optJSONArray("items").objects() }

    private fun album(o: JSONObject) = Album(
        id = o.getString("id"), name = o.optString("name"), artist = o.str("artist"), coverArt = o.str("coverID"),
        songCount = o.int("songCount"), durationSec = o.int("duration"), year = o.int("year"), genre = null, artistId = o.str("artistID"),
    )

    private fun artist(o: JSONObject) = Artist(o.getString("id"), o.optString("name"), o.str("coverID"), o.int("albumCount"))

    private fun playlist(o: JSONObject) = Playlist(
        id = o.getString("id"), name = o.optString("name"), songCount = o.int("songCount"), durationSec = o.int("duration"),
        owner = o.str("owner"), coverArt = o.str("coverID"), comment = null,
    )

    private fun song(o: JSONObject) = Song(
        id = o.getString("id"), title = o.optString("title"), artist = o.str("artist"), album = o.str("album"),
        albumId = o.str("albumID"), coverArt = o.str("coverID"), durationSec = o.int("duration"),
        suffix = null, bitRate = null, bitDepth = null, samplingRate = null, presetFormat = o.str("format"),
        starred = o.str("starred") != null && o.optString("starred") != "false",
    )

    private suspend fun get(path: String) = request("GET", path, null)

    private suspend fun request(method: String, path: String, body: String?): String =
        send(base, method, path, body, server.token)

    companion object {
        const val DEFAULT_PORT = 47812

        /** 使用者輸入的位址：補上預設埠，去掉 http:// 與結尾斜線。 */
        fun normalizeAddress(input: String): String {
            val host = input.trim().removePrefix("http://").removePrefix("https://").trimEnd('/')
            return if (host.contains(':')) host else "$host:$DEFAULT_PORT"
        }

        /** Mac 的 QR code 是 http://IP:port/?t=配對碼，掃到就不用再輸入數字。 */
        fun parsePairingUrl(text: String): Pair<String, String>? {
            val uri = runCatching { Uri.parse(text.trim()) }.getOrNull() ?: return null
            if (uri.scheme != "http") return null
            val token = uri.getQueryParameter("t")?.takeIf { it.isNotBlank() } ?: return null
            val host = uri.host ?: return null
            return "$host:${if (uri.port > 0) uri.port else DEFAULT_PORT}" to token
        }

        /** 用 Mac 上顯示的六位數字換一組這台手機專用的配對碼。 */
        suspend fun pair(address: String, code: String): String {
            val body = JSONObject().put("code", code).put("standalone", true).toString()
            return JSONObject(send("http://$address", "POST", "/api/pair", body, null)).getString("token")
        }

        /**
         * 確認配對碼有效，並替這台 Mac 取名：遙控 API 沒有提供 Mac 的名字，
         * 用位址反查主機名稱（例如 Ian-MacBook-Pro.local → Ian-MacBook-Pro），查不到就叫「Mac」。
         */
        suspend fun deviceName(address: String, token: String): String {
            send("http://$address", "GET", "/api/state", null, token)
            val host = address.substringBeforeLast(':')
            val resolved = withContext(Dispatchers.IO) { runCatching { java.net.InetAddress.getByName(host).canonicalHostName }.getOrNull() }
            val name = (resolved ?: host).substringBefore('.').takeUnless { it.all { ch -> ch.isDigit() } }
            return name?.ifBlank { null } ?: "Mac"
        }

        private suspend fun send(base: String, method: String, path: String, body: String?, token: String?): String =
            withContext(Dispatchers.IO) {
                val conn = URL(base + path).openConnection() as HttpURLConnection
                try {
                    conn.requestMethod = method
                    conn.connectTimeout = 5_000
                    conn.readTimeout = 20_000
                    // Mac 用 User-Agent 幫配對的裝置取名（Android · 主畫面 App）
                    conn.setRequestProperty("User-Agent", "Verbatim Android")
                    token?.let { conn.setRequestProperty("X-Verbatim-Token", it) }
                    if (body != null) {
                        conn.doOutput = true
                        conn.setRequestProperty("Content-Type", "application/json")
                        conn.outputStream.use { it.write(body.toByteArray()) }
                    }
                    val code = conn.responseCode
                    val stream = if (code < 400) conn.inputStream else conn.errorStream
                    val text = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
                    if (code >= 400) throw RemoteMacException(text.ifBlank { "Mac 回應錯誤（$code）" })
                    text
                } finally {
                    conn.disconnect()
                }
            }

        private fun enc(s: String): String = URLEncoder.encode(s, "UTF-8")
    }
}

class RemoteMacLibrary(val mac: MacClient, private val sendPlay: (List<Song>, Int, PlayMode, String?) -> Unit) : Library {
    override val isRemote = true
    private var alphabetical: List<Album>? = null

    override suspend fun albums(sort: AlbumSort, size: Int, offset: Int): List<Album> = when (sort) {
        AlbumSort.ALPHABETICAL -> {
            val all = alphabetical ?: mac.allAlbums().also { alphabetical = it }
            all.drop(offset).take(size)
        }
        AlbumSort.ARTIST -> {
            val all = alphabetical ?: mac.allAlbums().also { alphabetical = it }
            all.sortedBy { Indexing.sortKey(it.artist.orEmpty()) }.drop(offset).take(size)
        }
        AlbumSort.STARRED -> if (offset == 0) mac.starredAlbums() else emptyList()
        // Mac 只提供「最近加入」，最近播放／常聽也用它
        else -> mac.recent(size.coerceAtMost(60), offset)
    }

    override suspend fun album(id: String) = mac.album(id)
    override suspend fun artists() = mac.allArtists()
    override suspend fun artist(id: String) = mac.artist(id)
    override suspend fun playlists() = mac.playlists()
    override suspend fun playlist(id: String) = mac.playlist(id)
    override suspend fun search(query: String) = mac.search(query)
    override suspend fun starredSongs() = mac.starredSongs()
    override suspend fun setStarred(songId: String, on: Boolean) { mac.command("starSong") { put("id", songId); put("flag", on) } }
    override val canCreatePlaylist = false
    override suspend fun createPlaylist(name: String) = throw UnsupportedOperationException()
    override val canEditPlaylists = false
    override suspend fun addToPlaylist(playlistId: String, songIds: List<String>) = throw UnsupportedOperationException()
    // Mac 的遙控 API 沒有熱門歌曲
    override suspend fun topSongs(artist: Artist) = emptyList<Song>()
    // Mac 的 /api/artist 已經一起給了
    override suspend fun appearances(detail: ArtistDetail) = detail.appearances
    override fun coverUrl(coverId: String?, size: Int) = mac.coverUrl(coverId, size)

    override fun play(context: Context, songs: List<Song>, startIndex: Int, mode: PlayMode, source: String?) =
        sendPlay(songs, startIndex, mode, source)
}

private fun JSONArray?.objects(): List<JSONObject> = if (this == null) emptyList() else (0 until length()).mapNotNull { optJSONObject(it) }
private fun JSONArray?.strings(): List<String> = if (this == null) emptyList() else (0 until length()).map { optString(it) }
private fun JSONObject.str(key: String) = if (has(key) && !isNull(key)) optString(key) else null
private fun JSONObject.int(key: String) = if (has(key) && !isNull(key)) optInt(key) else null
