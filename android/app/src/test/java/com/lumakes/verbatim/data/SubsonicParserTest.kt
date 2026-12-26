package com.lumakes.verbatim.data

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SubsonicParserTest {

    private fun response(body: String) = JSONObject("""{"status":"ok","version":"1.16.1",$body}""")

    @Test
    fun `parses getAlbum with OpenSubsonic hi-res fields`() {
        val detail = SubsonicParser.albumDetail(response("""
            "album":{"id":"al-1","name":"Midnight Cartography","artist":"Lune Arden","coverArt":"al-1","songCount":2,
              "duration":500,"year":2025,"genre":"Electronic","song":[
                {"id":"s1","title":"Coordinates","album":"Midnight Cartography","artist":"Lune Arden","albumId":"al-1",
                 "track":1,"discNumber":1,"duration":252,"suffix":"flac","bitRate":2400,"bitDepth":24,"samplingRate":96000,"coverArt":"al-1"},
                {"id":"s2","title":"Lantern Grid","track":2,"duration":228,"suffix":"flac","bitRate":2300,"bitDepth":24,"samplingRate":96000}
              ]}
        """))
        assertEquals("Midnight Cartography", detail.album.name)
        assertEquals(2025, detail.album.year)
        assertEquals(2, detail.songs.size)
        val s = detail.songs[0]
        assertEquals(24, s.bitDepth)
        assertEquals(96000, s.samplingRate)
        assertEquals(252, s.durationSec)
        assertEquals("FLAC 24/96", detail.dominantFormat)
    }

    @Test
    fun `album without songs and legacy server fields`() {
        val detail = SubsonicParser.albumDetail(response(""""album":{"id":"x","name":"Old"}"""))
        assertTrue(detail.songs.isEmpty())
        assertNull(detail.album.artist)
        assertNull(detail.dominantFormat)
    }

    @Test
    fun `parses getAlbumList2 and tolerates empty list`() {
        val list = SubsonicParser.albumList(response(""""albumList2":{"album":[{"id":"a","name":"A","artist":"X"},{"id":"b","name":"B"}]}"""))
        assertEquals(listOf("a", "b"), list.map { it.id })
        assertTrue(SubsonicParser.albumList(response(""""albumList2":{}""")).isEmpty())
    }

    @Test
    fun `parses search3 songs`() {
        val songs = SubsonicParser.searchSongs(response(""""searchResult3":{"song":[{"id":"s","title":"Good Day","suffix":"mp3","bitRate":320}]}"""))
        assertEquals("MP3 320", songs.single().formatLabel)
    }

    @Test
    fun `parses OpenSubsonic replayGain`() {
        val song = SubsonicParser.searchSongs(response(""""searchResult3":{"song":[{"id":"s","title":"strawberry moon","suffix":"flac",
            "replayGain":{"trackGain":-10.72,"trackPeak":0.986421}}]}""")).single()
        assertEquals(-10.72f, song.replayGain!!.trackGain!!, 0.001f)
        assertEquals(0.986421f, song.replayGain!!.trackPeak!!, 0.000001f)
        assertNull(song.replayGain!!.albumGain)
    }

    @Test
    fun `parses OpenSubsonic artists, artistId and played for shuffle`() {
        val songs = SubsonicParser.searchSongs(response(""""searchResult3":{"song":[
            {"id":"s1","title":"Duet","artist":"A & B","artistId":"ar-a","played":"2026-12-23T17:32:00.552Z",
             "artists":[{"id":"ar-a","name":"A"},{"id":"ar-b","name":"B"}]},
            {"id":"s2","title":"Old server","artist":"C"}
        ]}"""))
        assertEquals(listOf("ar-a", "ar-b"), songs[0].artistIds)
        assertEquals("ar-a", songs[0].artistId)
        assertEquals(1798047120552L, songs[0].played)
        assertTrue(songs[1].artistIds.isEmpty())
        assertNull(songs[1].artistId)
        assertNull(songs[1].played)
    }

    @Test
    fun `empty replayGain object is treated as absent`() {
        val song = SubsonicParser.searchSongs(response(""""searchResult3":{"song":[{"id":"s","title":"t","replayGain":{}}]}""")).single()
        assertNull(song.replayGain)
    }
}
