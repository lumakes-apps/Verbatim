package com.lumakes.verbatim.data

import android.content.Context
import com.lumakes.verbatim.playback.Queue

enum class AlbumSort { ALPHABETICAL, NEWEST, RECENT, FREQUENT, STARRED }

/**
 * 媒體庫的來源：Navidrome（手機自己播）或 Mac 上的 Verbatim（遙控 Mac 播）。
 * 各頁面只透過這裡讀資料、送出播放，不用管背後是哪一種伺服器。
 */
interface Library {
    val isRemote: Boolean
    suspend fun albums(sort: AlbumSort, size: Int, offset: Int = 0): List<Album>
    suspend fun album(id: String): AlbumDetail
    suspend fun artists(): List<Artist>
    suspend fun artist(id: String): ArtistDetail
    suspend fun playlists(): List<Playlist>
    suspend fun playlist(id: String): PlaylistDetail
    suspend fun searchSongs(query: String): List<Song>
    fun coverUrl(coverId: String?, size: Int): String?

    /** [source] 是這些歌的來源（album:ID、playlist:ID…），Mac 重開過時用它重新載入。 */
    fun play(context: Context, songs: List<Song>, startIndex: Int, shuffle: Boolean = false, source: String? = null)
}

class NavidromeLibrary(val client: SubsonicClient, private val folderIds: List<String>) : Library {
    val urls get() = client.urls
    override val isRemote = false

    override suspend fun albums(sort: AlbumSort, size: Int, offset: Int): List<Album> {
        val type = when (sort) {
            AlbumSort.ALPHABETICAL -> "alphabeticalByName"
            AlbumSort.NEWEST -> "newest"
            AlbumSort.RECENT -> "recent"
            AlbumSort.FREQUENT -> "frequent"
            AlbumSort.STARRED -> "starred"
        }
        return client.albumList(type, size, offset, folderIds)
    }

    override suspend fun album(id: String) = client.album(id)
    override suspend fun artists() = client.artists(folderIds)
    override suspend fun artist(id: String) = client.artist(id)
    override suspend fun playlists() = client.playlists()
    override suspend fun playlist(id: String) = client.playlist(id)
    override suspend fun searchSongs(query: String) = client.searchSongs(query, folderIds)
    override fun coverUrl(coverId: String?, size: Int) = coverId?.let { Queue.artworkUrl(urls, it, size) }

    override fun play(context: Context, songs: List<Song>, startIndex: Int, shuffle: Boolean, source: String?) =
        Queue.play(context, urls, songs, startIndex, shuffle)
}
