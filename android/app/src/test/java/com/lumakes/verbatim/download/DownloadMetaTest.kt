package com.lumakes.verbatim.download

import com.lumakes.verbatim.data.Album
import com.lumakes.verbatim.data.ReplayGainInfo
import com.lumakes.verbatim.data.Song
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DownloadMetaTest {
    private val album = Album("al-1", "Be Better", "畢書盡", "al-1", 4, 1100, 2019, "Pop")

    @Test
    fun `round trip keeps everything needed for offline playback`() {
        val song = Song("s1", "Better fly", "畢書盡", "Be Better", "al-1", "al-1", 1, 1, 256, "flac", 2600, 24, 96_000,
            ReplayGainInfo(-8.5f, 0.99f, -7.9f, 1.0f))
        val decoded = DownloadMeta.decode(DownloadMeta.of(song, album).encode())!!
        assertEquals(song, decoded.song)
        assertEquals("al-1", decoded.albumId)
        assertEquals("Be Better", decoded.albumName)
        assertEquals("畢書盡", decoded.albumArtist)
    }

    @Test
    fun `optional fields stay null`() {
        val song = Song("s2", "t", null, null, suffix = null, bitRate = null, bitDepth = null, samplingRate = null)
        val decoded = DownloadMeta.decode(DownloadMeta.of(song, album.copy(artist = null, coverArt = null)).encode())!!
        assertEquals(song, decoded.song)
        assertNull(decoded.albumArtist)
        assertNull(decoded.albumCover)
    }

    @Test
    fun `artist ids survive the round trip and old downloads still decode`() {
        val song = Song("s3", "t", "A & B", "Be Better", "al-1", suffix = "flac", bitRate = null, bitDepth = null, samplingRate = null,
            artistIds = listOf("ar-a", "ar-b"), artistId = "ar-a")
        assertEquals(song, DownloadMeta.decode(DownloadMeta.of(song, album).encode())!!.song)
        val old = """{"v":1,"albumId":"al-1","albumName":"Be Better","song":{"id":"s4","title":"t"}}"""
        val decoded = DownloadMeta.decode(old.toByteArray())!!.song
        assertEquals(emptyList<String>(), decoded.artistIds)
        assertNull(decoded.artistId)
    }

    @Test
    fun `garbage data decodes to null instead of crashing`() = assertNull(DownloadMeta.decode("not json".toByteArray()))
}
