package com.lumakes.verbatim.download

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DownloadedPlaylistTest {
    private val albumOf = mapOf("s1" to "albumA", "s2" to "albumB", "s3" to "albumC", "s4" to "albumA")

    @Test
    fun `round trip keeps order`() {
        val p = DownloadedPlaylist("pl1", "B01・最愛人聲", "Homo", "pl-1", listOf("s3", "s1", "s2"))
        assertEquals(p, DownloadedPlaylist.decode(p.encode()))
        assertEquals(p.copy(owner = null, coverArt = null), DownloadedPlaylist.decode(p.copy(owner = null, coverArt = null).encode()))
        assertNull(DownloadedPlaylist.decode("{broken"))
    }

    @Test
    fun `removing a playlist keeps songs of downloaded albums`() {
        val removable = DownloadedPlaylist.removable(listOf("s1", "s2", "s3"), albumOf::get, pinnedAlbums = setOf("albumA"), otherPlaylists = emptyList())
        assertEquals(setOf("s2", "s3"), removable)
    }

    @Test
    fun `removing a playlist keeps songs used by another playlist`() {
        val other = DownloadedPlaylist("pl2", "B02", null, null, listOf("s2"))
        val removable = DownloadedPlaylist.removable(listOf("s1", "s2", "s3"), albumOf::get, emptySet(), listOf(other))
        assertEquals(setOf("s1", "s3"), removable)
    }

    @Test
    fun `removing an album keeps songs that are in a downloaded playlist`() {
        // 專輯 A 已取消下載（不在 pinned 裡），但 s4 還在某個清單中
        val pl = DownloadedPlaylist("pl1", "B01", null, null, listOf("s4"))
        val removable = DownloadedPlaylist.removable(listOf("s1", "s4"), albumOf::get, emptySet(), listOf(pl))
        assertEquals(setOf("s1"), removable)
    }

    @Test
    fun `everything goes when nothing else references it`() =
        assertEquals(setOf("s1", "s2"), DownloadedPlaylist.removable(listOf("s1", "s2"), albumOf::get, emptySet(), emptyList()))
}
