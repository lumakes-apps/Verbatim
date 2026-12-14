package com.lumakes.verbatim.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SubsonicTest {

    @Test
    fun `token matches Subsonic API documentation example`() {
        // http://www.subsonic.org/pages/api.jsp：password "sesame" + salt "c19b2d"
        assertEquals("26719a1196d2a940705a59634eb18eab", SubsonicAuth.token("sesame", "c19b2d"))
    }

    @Test
    fun `stream url always requests the original file`() {
        val url = SubsonicUrls(ServerConfig("https://music.example.com/", "me", "tok", "salt")).stream("song-1")
        assertTrue(url.startsWith("https://music.example.com/rest/stream?"))
        val params = url.substringAfter('?').split('&').associate { it.substringBefore('=') to it.substringAfter('=') }
        assertEquals("song-1", params["id"])
        assertEquals("raw", params["format"])
        assertEquals("0", params["maxBitRate"])
        assertEquals("me", params["u"])
        assertEquals("tok", params["t"])
        assertEquals("salt", params["s"])
    }

    @Test
    fun `query parameters are url encoded`() {
        val url = SubsonicUrls(ServerConfig("http://nas:4533", "a b", "t", "s")).search3("周杰倫 & co")
        assertTrue(url.contains("u=a+b"))
        assertTrue(url.contains("query=%E5%91%A8%E6%9D%B0%E5%80%AB+%26+co"))
    }

    @Test
    fun `new salt is random hex`() {
        val a = SubsonicAuth.newSalt()
        val b = SubsonicAuth.newSalt()
        assertTrue(a.matches(Regex("[0-9a-f]{16}")))
        assertTrue(a != b)
    }

    @Test
    fun `album list and cover art urls`() {
        val urls = SubsonicUrls(ServerConfig("http://nas:4533", "me", "t", "s"))
        assertTrue(urls.albumList("newest", 60, 120).contains("/rest/getAlbumList2?"))
        assertTrue(urls.albumList("newest", 60, 120).endsWith("type=newest&size=60&offset=120"))
        assertTrue(urls.album("al-1").endsWith("/rest/getAlbum?u=me&t=t&s=s&v=1.16.1&c=Verbatim&f=json&id=al-1"))
        assertTrue(urls.coverArt("al-1", 600).endsWith("id=al-1&size=600"))
    }
}
