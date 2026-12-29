package com.lumakes.verbatim.data

import java.net.URLEncoder
import java.security.MessageDigest
import java.security.SecureRandom

/** 只存 token + salt，不存明文密碼（Subsonic token 認證允許重複使用同一組 t/s）。 */
data class ServerConfig(
    val baseUrl: String,
    val user: String,
    val token: String,
    val salt: String,
)

object SubsonicAuth {
    fun newSalt(): String {
        val bytes = ByteArray(8).also { SecureRandom().nextBytes(it) }
        return bytes.toHex()
    }

    /** t = md5(password + salt)，見 Subsonic API 文件。 */
    fun token(password: String, salt: String): String =
        MessageDigest.getInstance("MD5").digest((password + salt).toByteArray()).toHex()

    private fun ByteArray.toHex() = joinToString("") { "%02x".format(it) }
}

class SubsonicUrls(private val config: ServerConfig) {

    /**
     * 一律明確要求原檔：Navidrome 在客戶端不帶參數時，仍可能套用伺服器端 player 的 MaxBitRate 強制轉碼
     * （core/stream/legacy_client.go）。串流、快取、下載都走這裡，確保規則一致。
     */
    fun stream(songId: String): String =
        build("stream", "id" to songId, "format" to "raw", "maxBitRate" to "0")

    fun star(id: String, on: Boolean): String = build(if (on) "star" else "unstar", "id" to id)

    fun createPlaylist(name: String): String = build("createPlaylist", "name" to name)

    fun addToPlaylist(playlistId: String, songIds: List<String>): String =
        build("updatePlaylist", "playlistId" to playlistId, *songIds.map { "songIdToAdd" to it }.toTypedArray())

    fun search3(query: String, songCount: Int = 50, musicFolderIds: List<String> = emptyList(), albumCount: Int = 0, artistCount: Int = 0, songOffset: Int = 0): String =
        build("search3", "query" to query, "songCount" to songCount.toString(), "albumCount" to albumCount.toString(), "artistCount" to artistCount.toString(),
            *(if (songOffset > 0) arrayOf("songOffset" to songOffset.toString()) else emptyArray()), *folders(musicFolderIds))

    /** 回報播放紀錄：submission=false 是「正在播放」，true 是聽完一首（[timeMs] 是 epoch 毫秒）。 */
    fun scrobble(id: String, submission: Boolean, timeMs: Long): String =
        build("scrobble", "id" to id, "submission" to submission.toString(), "time" to timeMs.toString())

    fun starred(musicFolderIds: List<String> = emptyList()): String = build("getStarred2", *folders(musicFolderIds))

    fun topSongs(artistName: String, count: Int = 5): String = build("getTopSongs", "artist" to artistName, "count" to count.toString())

    fun ping(): String = build("ping")

    fun startScan(): String = build("startScan")

    /** type：newest / recent / frequent / alphabeticalByName …（Subsonic getAlbumList2） */
    fun albumList(type: String, size: Int, offset: Int = 0, musicFolderIds: List<String> = emptyList()): String =
        build("getAlbumList2", "type" to type, "size" to size.toString(), "offset" to offset.toString(), *folders(musicFolderIds))

    fun musicFolders(): String = build("getMusicFolders")

    fun playlists(): String = build("getPlaylists")

    fun playlist(id: String): String = build("getPlaylist", "id" to id)

    /** 媒體庫篩選：空清單代表不篩選；多個媒體庫就重複帶 musicFolderId（Navidrome 0.61 實測可用）。 */
    private fun folders(ids: List<String>) = ids.map { "musicFolderId" to it }.toTypedArray()

    fun album(id: String): String = build("getAlbum", "id" to id)

    fun artists(musicFolderIds: List<String> = emptyList()): String = build("getArtists", *folders(musicFolderIds))

    fun artist(id: String): String = build("getArtist", "id" to id)

    fun coverArt(id: String, size: Int): String = build("getCoverArt", "id" to id, "size" to size.toString())

    /** OpenSubsonic songLyrics；enhanced=true 讓支援 v2 的伺服器回傳較完整的資料，v1 伺服器會忽略。 */
    fun lyrics(songId: String): String = build("getLyricsBySongId", "id" to songId, "enhanced" to "true")

    /** 舊版 getLyrics：只有純文字，用歌手＋歌名找（伺服器沒有 structuredLyrics 時用，和 iOS、Mac 一樣）。 */
    fun plainLyrics(artist: String, title: String): String = build("getLyrics", "artist" to artist, "title" to title)

    /** 這台伺服器＋帳號的代號：手機上的歌詞快取依它分資料夾，換伺服器不會拿到別台的歌詞。 */
    val serverKey: String get() = "${config.baseUrl.trimEnd('/')}|${config.user}".hashCode().toUInt().toString(16)

    private fun build(endpoint: String, vararg params: Pair<String, String>): String {
        val all = listOf(
            "u" to config.user,
            "t" to config.token,
            "s" to config.salt,
            "v" to API_VERSION,
            "c" to CLIENT_NAME,
            "f" to "json",
        ) + params
        val query = all.joinToString("&") { (k, v) -> "$k=${URLEncoder.encode(v, "UTF-8")}" }
        return "${config.baseUrl.trimEnd('/')}/rest/$endpoint?$query"
    }

    companion object {
        const val API_VERSION = "1.16.1"
        const val CLIENT_NAME = "Verbatim"
    }
}

/** Subsonic Child；bitDepth / samplingRate 是 OpenSubsonic 擴充欄位，舊伺服器可能沒有。 */
data class Song(
    val id: String,
    val title: String,
    val artist: String?,
    val album: String?,
    val albumId: String? = null,
    val coverArt: String? = null,
    val track: Int? = null,
    val discNumber: Int? = null,
    val durationSec: Int? = null,
    val suffix: String?,
    val bitRate: Int?,
    val bitDepth: Int?,
    val samplingRate: Int?,
    /** OpenSubsonic replayGain（dB / 線性 peak），舊伺服器或沒掃描過的檔案會是 null。 */
    val replayGain: ReplayGainInfo? = null,
    /** 原檔大小（bytes），用來估算下載容量。 */
    val sizeBytes: Long? = null,
    /** 遙控 Mac 時由 Mac 算好的格式標籤（Mac 那邊沒有給位元深度等原始欄位）。 */
    val presetFormat: String? = null,
    val starred: Boolean = false,
    /** OpenSubsonic `artists` 的 ID（合唱會有好幾位），隨機避免同藝人連續出現用。 */
    val artistIds: List<String> = emptyList(),
    val artistId: String? = null,
    /** OpenSubsonic `played`：上次播放（epoch 毫秒），沒播過或舊伺服器是 null。 */
    val played: Long? = null,
) {
    /** 例：FLAC 24/96、FLAC 16/44.1、MP3 320 */
    val formatLabel: String?
        get() {
            presetFormat?.let { return it }
            val codec = suffix?.uppercase() ?: return null
            if (bitDepth != null && bitDepth > 0 && samplingRate != null && samplingRate > 0) {
                val khz = samplingRate / 1000.0
                val rate = if (khz % 1.0 == 0.0) khz.toInt().toString() else "%.1f".format(khz)
                return "$codec $bitDepth/$rate"
            }
            return if (bitRate != null && bitRate > 0) "$codec $bitRate" else codec
        }
}

data class ReplayGainInfo(
    val trackGain: Float? = null,
    val trackPeak: Float? = null,
    val albumGain: Float? = null,
    val albumPeak: Float? = null,
)

data class MusicFolder(val id: String, val name: String)

data class Playlist(
    val id: String,
    val name: String,
    val songCount: Int?,
    val durationSec: Int?,
    val owner: String?,
    val coverArt: String?,
    val comment: String?,
    /** 不能改（例如 Navidrome 的智慧播放清單、別人的清單）：不出現在「加入播放清單」。 */
    val readonly: Boolean = false,
)

data class PlaylistDetail(val playlist: Playlist, val songs: List<Song>)

data class Album(
    val id: String,
    val name: String,
    val artist: String?,
    val coverArt: String?,
    val songCount: Int?,
    val durationSec: Int?,
    val year: Int?,
    val genre: String?,
    val artistId: String? = null,
    /** 播放次數（Navidrome 有，Mac 遙控沒有） */
    val playCount: Int? = null,
)

data class Artist(val id: String, val name: String, val coverArt: String?, val albumCount: Int?)

/** [appearances]：參與的歌；只有遙控 Mac 會跟藝人資料一起給，Navidrome 另外找（Library.appearances）。 */
data class ArtistDetail(val artist: Artist, val albums: List<Album>, val appearances: List<Song> = emptyList())

data class SearchResults(val songs: List<Song>, val albums: List<Album>, val artists: List<Artist>) {
    val isEmpty get() = songs.isEmpty() && albums.isEmpty() && artists.isEmpty()
}

data class AlbumDetail(val album: Album, val songs: List<Song>) {
    /** 專輯內最常見的格式，給專輯頁的格式標籤用。 */
    val dominantFormat: String?
        get() = songs.mapNotNull { it.formatLabel }.groupingBy { it }.eachCount().maxByOrNull { it.value }?.key
}
