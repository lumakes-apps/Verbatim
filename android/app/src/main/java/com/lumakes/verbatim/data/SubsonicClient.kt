package com.lumakes.verbatim.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

class SubsonicException(message: String) : Exception(message)

class SubsonicClient(config: ServerConfig) {
    val urls = SubsonicUrls(config)

    suspend fun ping() {
        getResponse(urls.ping())
    }

    suspend fun searchSongs(query: String, musicFolderIds: List<String> = emptyList()): List<Song> =
        SubsonicParser.searchSongs(getResponse(urls.search3(query, musicFolderIds = musicFolderIds)))

    suspend fun albumList(type: String, size: Int, offset: Int = 0, musicFolderIds: List<String> = emptyList()): List<Album> =
        SubsonicParser.albumList(getResponse(urls.albumList(type, size, offset, musicFolderIds)))

    suspend fun musicFolders(): List<MusicFolder> = SubsonicParser.musicFolders(getResponse(urls.musicFolders()))

    suspend fun playlists(): List<Playlist> = SubsonicParser.playlists(getResponse(urls.playlists()))

    suspend fun playlist(id: String): PlaylistDetail = SubsonicParser.playlistDetail(getResponse(urls.playlist(id)))

    suspend fun album(id: String): AlbumDetail = SubsonicParser.albumDetail(getResponse(urls.album(id)))

    suspend fun artists(musicFolderIds: List<String> = emptyList()): List<Artist> =
        SubsonicParser.artists(getResponse(urls.artists(musicFolderIds)))

    suspend fun artist(id: String): ArtistDetail = SubsonicParser.artistDetail(getResponse(urls.artist(id)))

    /** 回傳原始回應（下載時存檔用）與解析結果。 */
    suspend fun lyricsRaw(songId: String): JSONObject = getResponse(urls.lyrics(songId))

    private suspend fun getResponse(url: String): JSONObject = withContext(Dispatchers.IO) {
        val conn = URL(url).openConnection() as HttpURLConnection
        try {
            conn.connectTimeout = 10_000
            conn.readTimeout = 15_000
            val body = conn.inputStream.bufferedReader().use { it.readText() }
            val root = JSONObject(body).getJSONObject("subsonic-response")
            if (root.optString("status") != "ok") {
                val err = root.optJSONObject("error")
                throw SubsonicException(err?.optString("message") ?: "Subsonic 回應失敗")
            }
            root
        } finally {
            conn.disconnect()
        }
    }
}
