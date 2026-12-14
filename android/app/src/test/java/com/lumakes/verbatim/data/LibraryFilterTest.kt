package com.lumakes.verbatim.data

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LibraryFilterTest {
    private val folders = listOf(MusicFolder("1", "B 人聲"), MusicFolder("2", "A 純音樂"))

    @Test fun `all enabled sends no filter`() = assertEquals(emptyList<String>(), LibraryFilter.effective(folders, emptySet()))
    @Test fun `one disabled sends the other`() = assertEquals(listOf("2"), LibraryFilter.effective(folders, setOf("1")))
    @Test fun `all disabled is rejected`() = assertNull(LibraryFilter.effective(folders, setOf("1", "2")))
    @Test fun `unknown folders means no filter`() = assertEquals(emptyList<String>(), LibraryFilter.effective(emptyList(), setOf("1")))
    @Test fun `stale disabled id from removed library is ignored`() = assertEquals(emptyList<String>(), LibraryFilter.effective(folders, setOf("9")))

    @Test
    fun `album list repeats musicFolderId for each library`() {
        val url = SubsonicUrls(ServerConfig("http://nas", "u", "t", "s")).albumList("newest", 60, 0, listOf("1", "2"))
        assertTrue(url.endsWith("type=newest&size=60&offset=0&musicFolderId=1&musicFolderId=2"))
    }

    @Test
    fun `no filter adds no musicFolderId`() {
        val urls = SubsonicUrls(ServerConfig("http://nas", "u", "t", "s"))
        assertTrue("musicFolderId" !in urls.albumList("newest", 60))
        assertTrue(urls.search3("moon", musicFolderIds = listOf("2")).endsWith("musicFolderId=2"))
    }

    @Test
    fun `parses Navidrome getMusicFolders with numeric ids`() {
        val r = JSONObject("""{"status":"ok","musicFolders":{"musicFolder":[{"id":1,"name":"B 人聲"},{"id":2,"name":"A 純音樂"}]}}""")
        assertEquals(folders, SubsonicParser.musicFolders(r))
    }
}
