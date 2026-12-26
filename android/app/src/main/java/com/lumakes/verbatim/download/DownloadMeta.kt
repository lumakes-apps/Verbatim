package com.lumakes.verbatim.download

import com.lumakes.verbatim.data.Album
import com.lumakes.verbatim.data.ReplayGainInfo
import com.lumakes.verbatim.data.Song
import org.json.JSONArray
import org.json.JSONObject

/** 存在 DownloadRequest.data 裡的曲目資訊，讓離線時也能列出、播放（不必連伺服器）。 */
data class DownloadMeta(val song: Song, val albumId: String, val albumName: String, val albumArtist: String?, val albumCover: String?) {

    fun encode(): ByteArray = JSONObject().apply {
        put("v", 1)
        put("albumId", albumId); put("albumName", albumName)
        putOpt("albumArtist", albumArtist); putOpt("albumCover", albumCover)
        put("song", JSONObject().apply {
            put("id", song.id); put("title", song.title)
            putOpt("artist", song.artist); putOpt("album", song.album); putOpt("albumId", song.albumId)
            putOpt("coverArt", song.coverArt); putOpt("track", song.track); putOpt("discNumber", song.discNumber)
            putOpt("duration", song.durationSec); putOpt("suffix", song.suffix); putOpt("bitRate", song.bitRate)
            putOpt("bitDepth", song.bitDepth); putOpt("samplingRate", song.samplingRate); putOpt("size", song.sizeBytes)
            if (song.artistIds.isNotEmpty()) put("artistIds", JSONArray(song.artistIds))
            putOpt("artistId", song.artistId)
            song.replayGain?.let { rg ->
                put("replayGain", JSONObject().apply {
                    putOpt("trackGain", rg.trackGain?.toDouble()); putOpt("trackPeak", rg.trackPeak?.toDouble())
                    putOpt("albumGain", rg.albumGain?.toDouble()); putOpt("albumPeak", rg.albumPeak?.toDouble())
                })
            }
        })
    }.toString().toByteArray()

    companion object {
        fun of(song: Song, album: Album) = DownloadMeta(song, album.id, album.name, album.artist, album.coverArt)

        fun decode(bytes: ByteArray): DownloadMeta? = runCatching {
            val o = JSONObject(String(bytes))
            val s = o.getJSONObject("song")
            fun JSONObject.str(k: String) = if (has(k) && !isNull(k)) getString(k) else null
            fun JSONObject.int(k: String) = if (has(k) && !isNull(k)) getInt(k) else null
            fun JSONObject.flt(k: String) = if (has(k) && !isNull(k)) getDouble(k).toFloat() else null
            DownloadMeta(
                song = Song(
                    id = s.getString("id"), title = s.getString("title"), artist = s.str("artist"), album = s.str("album"),
                    albumId = s.str("albumId"), coverArt = s.str("coverArt"), track = s.int("track"), discNumber = s.int("discNumber"),
                    durationSec = s.int("duration"), suffix = s.str("suffix"), bitRate = s.int("bitRate"),
                    bitDepth = s.int("bitDepth"), samplingRate = s.int("samplingRate"),
                    replayGain = s.optJSONObject("replayGain")?.let { ReplayGainInfo(it.flt("trackGain"), it.flt("trackPeak"), it.flt("albumGain"), it.flt("albumPeak")) },
                    sizeBytes = if (s.has("size") && !s.isNull("size")) s.getLong("size") else null,
                    // 舊版下載沒有這兩個欄位：隨機改用藝人名稱
                    artistIds = s.optJSONArray("artistIds")?.let { a -> (0 until a.length()).map { a.getString(it) } } ?: emptyList(),
                    artistId = s.str("artistId"),
                ),
                albumId = o.getString("albumId"), albumName = o.getString("albumName"),
                albumArtist = o.str("albumArtist"), albumCover = o.str("albumCover"),
            )
        }.getOrNull()
    }
}

/**
 * 已下載的播放清單：只存清單資訊與曲目順序，曲目本身是一般的下載（同一首歌只存一份）。
 * 存成 playlists/<id>.json，離線時用來列出與播放。
 */
data class DownloadedPlaylist(
    val id: String,
    val name: String,
    val owner: String?,
    val coverArt: String?,
    val songIds: List<String>,
) {
    fun encode(): String = JSONObject().apply {
        put("v", 1); put("id", id); put("name", name)
        putOpt("owner", owner); putOpt("coverArt", coverArt)
        put("songIds", org.json.JSONArray(songIds))
    }.toString()

    companion object {
        fun decode(text: String): DownloadedPlaylist? = runCatching {
            val o = JSONObject(text)
            val ids = o.getJSONArray("songIds")
            DownloadedPlaylist(
                id = o.getString("id"), name = o.getString("name"),
                owner = if (o.isNull("owner") || !o.has("owner")) null else o.getString("owner"),
                coverArt = if (o.isNull("coverArt") || !o.has("coverArt")) null else o.getString("coverArt"),
                songIds = (0 until ids.length()).map { ids.getString(it) },
            )
        }.getOrNull()

        /**
         * 移除某個下載（專輯或清單）時，哪些歌可以真的刪掉：
         * 不屬於其他已下載的專輯，也不在其他已下載的清單裡。純函式，方便測試。
         */
        fun removable(
            candidates: Collection<String>,
            albumOf: (String) -> String?,
            pinnedAlbums: Set<String>,
            otherPlaylists: Collection<DownloadedPlaylist>,
        ): Set<String> {
            val keptByPlaylists = otherPlaylists.flatMapTo(HashSet()) { it.songIds }
            return candidates.filterTo(HashSet()) { id -> id !in keptByPlaylists && albumOf(id) !in pinnedAlbums }
        }
    }
}
