package com.lumakes.verbatim.data

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PlaylistParserTest {
    private fun response(body: String) = JSONObject("""{"status":"ok",$body}""")

    @Test
    fun `parses getPlaylists`() {
        val list = SubsonicParser.playlists(response(""""playlists":{"playlist":[
            {"id":"aOq","name":"B01・最愛人聲","songCount":58,"duration":12203,"owner":"Homo","coverArt":"pl-aOq_6aef"},
            {"id":"N7C","name":"A01・所有人聲 by Title","songCount":1187,"duration":260870,"comment":"Auto-imported from 'A01.m3u'"}]}"""))
        assertEquals(2, list.size)
        assertEquals("B01・最愛人聲", list[0].name)
        assertEquals(58, list[0].songCount)
        assertEquals("pl-aOq_6aef", list[0].coverArt)
        assertNull(list[1].owner)
    }

    @Test
    fun `parses getPlaylist entries as songs`() {
        val d = SubsonicParser.playlistDetail(response(""""playlist":{"id":"aOq","name":"B01","songCount":2,"entry":[
            {"id":"s1","title":"Palette (feat. G-DRAGON)","artist":"IU • G-DRAGON","albumId":"a1","coverArt":"mf-s1","suffix":"flac","bitDepth":24,"samplingRate":96000,"duration":217},
            {"id":"s2","title":"Drama","artist":"IU","suffix":"flac","bitDepth":24,"samplingRate":48000,"duration":128}]}}"""))
        assertEquals(listOf("s1", "s2"), d.songs.map { it.id })
        assertEquals("FLAC 24/96", d.songs[0].formatLabel)
        assertEquals("a1", d.songs[0].albumId)
    }

    @Test
    fun `empty playlist and no playlists`() {
        assertTrue(SubsonicParser.playlistDetail(response(""""playlist":{"id":"x","name":"empty"}""")).songs.isEmpty())
        assertTrue(SubsonicParser.playlists(response(""""playlists":{}""")).isEmpty())
    }

    @Test
    fun `playlist urls`() {
        val urls = SubsonicUrls(ServerConfig("http://nas", "u", "t", "s"))
        assertTrue(urls.playlists().contains("/rest/getPlaylists?"))
        assertTrue(urls.playlist("aOq").endsWith("/rest/getPlaylist?u=u&t=t&s=s&v=1.16.1&c=Verbatim&f=json&id=aOq"))
    }
}
