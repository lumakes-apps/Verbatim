package com.lumakes.verbatim.data

import android.content.Context
import com.lumakes.verbatim.playback.Queue

enum class AlbumSort { ALPHABETICAL, ARTIST, NEWEST, RECENT, FREQUENT, STARRED }

/** 怎麼開始播一份清單（docs/SHUFFLE.md「已決定」第 2、3 條）。 */
enum class PlayMode {
    /** 點一首歌：照目前的隨機開關（開著就保持開著，那首先播）。 */
    PICK,
    /** 「播放」鈕：關掉隨機，照順序播。 */
    IN_ORDER,
    /** 「隨機」鈕：打開隨機，整份打亂從第一首播。 */
    SHUFFLE,
}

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
    suspend fun search(query: String): SearchResults
    suspend fun starredSongs(): List<Song>
    suspend fun setStarred(songId: String, on: Boolean)
    /** 新增播放清單；來源不支援時是 false。 */
    val canCreatePlaylist: Boolean
    suspend fun createPlaylist(name: String)
    /** 把歌加進播放清單（正在播放的「加入播放清單」）；來源不支援時 [canEditPlaylists] 是 false。 */
    val canEditPlaylists: Boolean
    suspend fun addToPlaylist(playlistId: String, songIds: List<String>)
    /** 藝人的熱門歌曲；來源沒有這個資料時回傳空清單。 */
    suspend fun topSongs(artist: Artist): List<Song>
    /** 藝人參與的歌（不在他自己的專輯裡），藝人頁的播放／隨機接在他的專輯後面（照 Mac）。 */
    suspend fun appearances(detail: ArtistDetail): List<Song>
    fun coverUrl(coverId: String?, size: Int): String?

    /** [source] 是這些歌的來源（album:ID、playlist:ID…），Mac 重開過時用它重新載入。[PlayMode.SHUFFLE] 不看 [startIndex]。 */
    fun play(context: Context, songs: List<Song>, startIndex: Int = 0, mode: PlayMode = PlayMode.PICK, source: String? = null)
}

class NavidromeLibrary(val client: SubsonicClient, private val folderIds: List<String>) : Library {
    val urls get() = client.urls
    override val isRemote = false

    override suspend fun albums(sort: AlbumSort, size: Int, offset: Int): List<Album> {
        val type = when (sort) {
            AlbumSort.ALPHABETICAL -> "alphabeticalByName"
            AlbumSort.ARTIST -> "alphabeticalByArtist"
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
    override suspend fun search(query: String) = client.search(query, folderIds)
    override suspend fun starredSongs() = client.starredSongs(folderIds)
    override suspend fun setStarred(songId: String, on: Boolean) = client.star(songId, on)
    override val canCreatePlaylist = true
    override suspend fun createPlaylist(name: String) = client.createPlaylist(name)
    override val canEditPlaylists = true
    override suspend fun addToPlaylist(playlistId: String, songIds: List<String>) = client.addToPlaylist(playlistId, songIds)
    override suspend fun topSongs(artist: Artist) = runCatching { client.topSongs(artist.name) }.getOrDefault(emptyList())
    override suspend fun appearances(detail: ArtistDetail) =
        client.appearances(detail.artist.id, detail.artist.name, detail.albums.map { it.id }.toSet(), folderIds)
    override fun coverUrl(coverId: String?, size: Int) = coverId?.let { Queue.artworkUrl(urls, it, size) }

    override fun play(context: Context, songs: List<Song>, startIndex: Int, mode: PlayMode, source: String?) =
        Queue.play(context, urls, songs, startIndex, mode)
}
