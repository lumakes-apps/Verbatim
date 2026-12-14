package com.lumakes.verbatim.data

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

    /** 取第一份有時間軸的歌詞，沒有就取第一份；全部是空的回傳 null。 */
    fun lyrics(response: JSONObject): Lyrics? {
        val all = response.optJSONObject("lyricsList")?.optJSONArray("structuredLyrics").objects().map { l ->
            Lyrics(
                synced = l.optBoolean("synced", false),
                offsetMs = l.optLong("offset", 0),
                lines = l.optJSONArray("line").objects().map { LyricLine(if (it.has("start")) it.getLong("start") else null, it.optString("value")) },
            )
        }.filter { it.lines.any { line -> line.text.isNotBlank() } }
        return all.firstOrNull { it.synced } ?: all.firstOrNull()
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
