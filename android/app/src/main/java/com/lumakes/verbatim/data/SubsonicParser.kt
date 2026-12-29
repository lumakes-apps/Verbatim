package com.lumakes.verbatim.data

import com.lumakes.verbatim.playback.SmartShuffle
import org.json.JSONArray
import org.json.JSONObject

/** 解析 subsonic-response 裡的節點；獨立出來方便用 JVM 單元測試。 */
object SubsonicParser {

    fun albumList(response: JSONObject): List<Album> =
        response.optJSONObject("albumList2")?.optJSONArray("album").objects().map(::album)

    fun albumDetail(response: JSONObject): AlbumDetail {
        val o = response.getJSONObject("album")
        return AlbumDetail(album(o), o.optJSONArray("song").objects().map(::song))
    }

    fun artists(response: JSONObject): List<Artist> =
        response.optJSONObject("artists")?.optJSONArray("index").objects()
            .flatMap { it.optJSONArray("artist").objects() }.map(::artist)

    fun artistDetail(response: JSONObject): ArtistDetail {
        val o = response.getJSONObject("artist")
        return ArtistDetail(artist(o), o.optJSONArray("album").objects().map(::album))
    }

    fun artist(o: JSONObject) = Artist(
        id = o.getString("id"),
        name = o.str("name") ?: "",
        coverArt = o.str("coverArt"),
        albumCount = o.int("albumCount"),
    )

    fun searchSongs(response: JSONObject): List<Song> =
        response.optJSONObject("searchResult3")?.optJSONArray("song").objects().map(::song)

    fun search(response: JSONObject): SearchResults {
        val r = response.optJSONObject("searchResult3")
        return SearchResults(
            songs = r?.optJSONArray("song").objects().map(::song),
            albums = r?.optJSONArray("album").objects().map(::album),
            artists = r?.optJSONArray("artist").objects().map(::artist),
        )
    }

    fun starredSongs(response: JSONObject): List<Song> =
        response.optJSONObject("starred2")?.optJSONArray("song").objects().map(::song)

    fun topSongs(response: JSONObject): List<Song> =
        response.optJSONObject("topSongs")?.optJSONArray("song").objects().map(::song)

    /**
     * 有時間軸的歌詞優先。有好幾份（例如原文和翻譯分成不同語言）時依時間合併，
     * 同一時間的行合成一組；同一份裡時間重複的行（LRC 翻譯常見寫法）也一樣。
     */
    fun lyrics(response: JSONObject): Lyrics? {
        data class Raw(val synced: Boolean, val offset: Long, val lines: List<LyricLine>)
        val all = response.optJSONObject("lyricsList")?.optJSONArray("structuredLyrics").objects().map { l ->
            Raw(
                synced = l.optBoolean("synced", false),
                offset = l.optLong("offset", 0),
                lines = l.optJSONArray("line").objects().map { LyricLine(if (it.has("start")) it.getLong("start") else null, it.optString("value")) },
            )
        }.filter { it.lines.any { line -> line.text.isNotBlank() } }
        val synced = all.filter { it.synced }
        return when {
            synced.size > 1 -> Lyrics.grouped(true, 0, synced.flatMap { r -> r.lines.map { it.copy(startMs = it.startMs?.minus(r.offset)) } })
            synced.size == 1 -> Lyrics.grouped(true, synced[0].offset, synced[0].lines)
            else -> all.firstOrNull()?.let { Lyrics(false, it.offset, it.lines) }
        }
    }

    fun musicFolders(response: JSONObject): List<MusicFolder> =
        response.optJSONObject("musicFolders")?.optJSONArray("musicFolder").objects().map { MusicFolder(it.get("id").toString(), it.optString("name")) }

    fun playlists(response: JSONObject): List<Playlist> =
        response.optJSONObject("playlists")?.optJSONArray("playlist").objects().map(::playlist)

    fun playlistDetail(response: JSONObject): PlaylistDetail {
        val o = response.getJSONObject("playlist")
        return PlaylistDetail(playlist(o), o.optJSONArray("entry").objects().map(::song))
    }

    fun playlist(o: JSONObject) = Playlist(
        id = o.getString("id"),
        name = o.optString("name"),
        songCount = o.int("songCount"),
        durationSec = o.int("duration"),
        owner = o.str("owner"),
        coverArt = o.str("coverArt"),
        comment = o.str("comment"),
        readonly = o.optBoolean("readonly", false),
    )

    fun album(o: JSONObject) = Album(
        id = o.getString("id"),
        name = o.optString("name", o.optString("title")),
        artist = o.str("artist"),
        coverArt = o.str("coverArt"),
        songCount = o.int("songCount"),
        durationSec = o.int("duration"),
        year = o.int("year"),
        genre = o.str("genre"),
        artistId = o.str("artistId"),
        playCount = o.int("playCount"),
    )

    fun song(o: JSONObject) = Song(
        id = o.getString("id"),
        title = o.optString("title"),
        artist = o.str("artist"),
        album = o.str("album"),
        albumId = o.str("albumId"),
        starred = o.str("starred") != null,
        coverArt = o.str("coverArt"),
        track = o.int("track"),
        discNumber = o.int("discNumber"),
        durationSec = o.int("duration"),
        suffix = o.str("suffix"),
        bitRate = o.int("bitRate"),
        bitDepth = o.int("bitDepth"),
        samplingRate = o.int("samplingRate"),
        sizeBytes = if (o.has("size") && !o.isNull("size")) o.getLong("size") else null,
        artistIds = o.optJSONArray("artists").objects().mapNotNull { it.str("id") },
        artistId = o.str("artistId"),
        played = SmartShuffle.parsePlayed(o.str("played")),
        replayGain = o.optJSONObject("replayGain")?.let { rg ->
            ReplayGainInfo(rg.float("trackGain"), rg.float("trackPeak"), rg.float("albumGain"), rg.float("albumPeak"))
                .takeIf { it.trackGain != null || it.albumGain != null }
        },
    )

    private fun JSONArray?.objects(): List<JSONObject> =
        if (this == null) emptyList() else (0 until length()).map { getJSONObject(it) }

    private fun JSONObject.str(key: String) = if (has(key) && !isNull(key)) optString(key) else null
    private fun JSONObject.int(key: String) = if (has(key) && !isNull(key)) optInt(key) else null
    private fun JSONObject.float(key: String) = if (has(key) && !isNull(key)) optDouble(key).toFloat() else null
}
