package com.lumakes.verbatim.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

class SubsonicException(message: String) : Exception(message)

class SubsonicClient(config: ServerConfig) {
    val urls = SubsonicUrls(config)

    /** 回傳 subsonic-response（含 version、type、serverVersion）。 */
    suspend fun ping(): JSONObject = getResponse(urls.ping())

    /** 請伺服器重新掃描媒體庫（Navidrome 需要管理員權限）。 */
    suspend fun startScan() { getResponse(urls.startScan()) }

    suspend fun searchSongs(query: String, musicFolderIds: List<String> = emptyList()): List<Song> =
        SubsonicParser.searchSongs(getResponse(urls.search3(query, musicFolderIds = musicFolderIds)))

    suspend fun search(query: String, musicFolderIds: List<String> = emptyList()): SearchResults =
        SubsonicParser.search(getResponse(urls.search3(query, 30, musicFolderIds, albumCount = 12, artistCount = 8)))

    suspend fun starredSongs(musicFolderIds: List<String> = emptyList()): List<Song> =
        SubsonicParser.starredSongs(getResponse(urls.starred(musicFolderIds)))

    suspend fun topSongs(artistName: String): List<Song> = SubsonicParser.topSongs(getResponse(urls.topSongs(artistName)))

    /**
     * 藝人參與的歌（照 Mac 的 appearances）：Subsonic 沒有「依藝人列出歌曲」，所以用名字搜尋，
     * 只留下 `artists` 裡真的有這個藝人 ID 的歌（名字相近的其他人不會混進來），並排除他自己專輯裡的歌。
     */
    suspend fun appearances(artistId: String, name: String, excludingAlbums: Set<String>, musicFolderIds: List<String> = emptyList()): List<Song> {
        val matched = mutableListOf<Song>()
        var offset = 0
        // 最多看 2000 首搜尋結果，避免很常見的名字一直翻頁
        while (offset < 2000) {
            val page = runCatching {
                SubsonicParser.searchSongs(getResponse(urls.search3(name, 500, musicFolderIds, songOffset = offset)))
            }.getOrNull() ?: break
            matched += page.filter { artistId in it.artistIds && (it.albumId ?: "") !in excludingAlbums }
            if (page.size < 500) break
            offset += 500
        }
        return matched
    }

    suspend fun scrobble(id: String, submission: Boolean, timeMs: Long) { getResponse(urls.scrobble(id, submission, timeMs)) }

    suspend fun star(id: String, on: Boolean) { getResponse(urls.star(id, on)) }

    suspend fun createPlaylist(name: String) { getResponse(urls.createPlaylist(name)) }

    suspend fun addToPlaylist(playlistId: String, songIds: List<String>) { getResponse(urls.addToPlaylist(playlistId, songIds)) }

    suspend fun albumList(type: String, size: Int, offset: Int = 0, musicFolderIds: List<String> = emptyList()): List<Album> =
        SubsonicParser.albumList(getResponse(urls.albumList(type, size, offset, musicFolderIds)))

    suspend fun musicFolders(): List<MusicFolder> = SubsonicParser.musicFolders(getResponse(urls.musicFolders()))

    suspend fun playlists(): List<Playlist> = SubsonicParser.playlists(getResponse(urls.playlists()))

    suspend fun playlist(id: String): PlaylistDetail = SubsonicParser.playlistDetail(getResponse(urls.playlist(id)))

    suspend fun album(id: String): AlbumDetail = SubsonicParser.albumDetail(getResponse(urls.album(id)))

    suspend fun artists(musicFolderIds: List<String> = emptyList()): List<Artist> =
        SubsonicParser.artists(getResponse(urls.artists(musicFolderIds)))

    suspend fun artist(id: String): ArtistDetail = SubsonicParser.artistDetail(getResponse(urls.artist(id)))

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
