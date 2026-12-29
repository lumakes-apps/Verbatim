package com.lumakes.verbatim.data

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class LyricsTest {
    private val lyrics = Lyrics(true, 0, listOf(LyricLine(0, "title"), LyricLine(12_020, "a"), LyricLine(17_680, "b"), LyricLine(30_000, "c")))

    @Test fun `before first timed line`() = assertEquals(0, lyrics.indexAt(0))
    @Test fun `exactly at a line start`() = assertEquals(1, lyrics.indexAt(12_020))
    @Test fun `between lines stays on previous`() = assertEquals(2, lyrics.indexAt(29_999))
    @Test fun `after last line`() = assertEquals(3, lyrics.indexAt(999_999))
    @Test fun `positive offset shows lines earlier`() = assertEquals(1, lyrics.copy(offsetMs = 500).indexAt(11_600))
    @Test fun `unsynced lyrics never highlight`() = assertEquals(-1, lyrics.copy(synced = false).indexAt(20_000))
    @Test fun `nothing before the first line`() = assertEquals(-1, Lyrics(true, 0, listOf(LyricLine(5_000, "x"))).indexAt(1_000))

    private fun response(body: String) = JSONObject("""{"status":"ok",$body}""")

    @Test
    fun `parses Navidrome songLyrics v1 response`() {
        val l = SubsonicParser.lyrics(response(""""lyricsList":{"structuredLyrics":[{"displayArtist":"IU","displayTitle":"strawberry moon","lang":"xxx","synced":true,
            "line":[{"start":0,"value":"strawberry moon - IU"},{"start":12020,"value":"달이 익어가니"}]}]}"""))!!
        assertEquals(true, l.synced)
        assertEquals(2, l.lines.size)
        assertEquals(12_020L, l.lines[1].startMs)
    }

    @Test
    fun `prefers synced lyrics and handles unsynced lines`() {
        val l = SubsonicParser.lyrics(response(""""lyricsList":{"structuredLyrics":[
            {"synced":false,"line":[{"value":"plain"}]},
            {"synced":true,"offset":-200,"line":[{"start":1000,"value":"timed"}]}]}"""))!!
        assertEquals("timed", l.lines.single().text)
        assertEquals(-200L, l.offsetMs)
        val plain = SubsonicParser.lyrics(response(""""lyricsList":{"structuredLyrics":[{"synced":false,"line":[{"value":"plain"}]}]}"""))!!
        assertFalse(plain.synced)
        assertNull(plain.lines.single().startMs)
    }

    @Test
    fun `no lyrics returns null`() = assertNull(SubsonicParser.lyrics(response(""""lyricsList":{}""")))

    @Test
    fun `lines sharing a timestamp become one line with translations`() {
        val l = SubsonicParser.lyrics(response(""""lyricsList":{"structuredLyrics":[{"synced":true,
            "line":[{"start":1000,"value":"달이 익어가니"},{"start":1000,"value":"月亮漸漸成熟"},{"start":3000,"value":"next"}]}]}"""))!!
        assertEquals(2, l.lines.size)
        assertEquals("달이 익어가니", l.lines[0].text)
        assertEquals(listOf("月亮漸漸成熟"), l.lines[0].translations)
        assertEquals(1, l.indexAt(3_000))
    }

    @Test
    fun `separate translation lyrics merge by time`() {
        val l = SubsonicParser.lyrics(response(""""lyricsList":{"structuredLyrics":[
            {"synced":true,"lang":"kor","line":[{"start":1000,"value":"a"},{"start":3000,"value":"b"}]},
            {"synced":true,"lang":"zho","offset":0,"line":[{"start":1000,"value":"甲"},{"start":3000,"value":"乙"}]}]}"""))!!
        assertEquals(listOf("a" to listOf("甲"), "b" to listOf("乙")), l.lines.map { it.text to it.translations })
    }

    @Test
    fun `plain getLyrics text becomes unsynced lines`() {
        val l = SubsonicParser.lyrics(LyricsRepository.plainResponse(response(""""lyrics":{"artist":"IU","title":"Love wins all","value":"첫 줄\n\n둘째 줄"}"""))!!)!!
        assertFalse(l.synced)
        assertEquals(listOf("첫 줄", "", "둘째 줄"), l.lines.map { it.text })
        assertEquals(listOf(null, null, null), l.lines.map { it.startMs })
    }

    @Test
    fun `empty or missing plain lyrics means no lyrics`() {
        assertNull(LyricsRepository.plainResponse(response(""""lyrics":{"value":"  \n "}""")))
        assertNull(LyricsRepository.plainResponse(response(""""lyrics":{}""")))
        assertNull(LyricsRepository.plainResponse(response(""""lyrics":{"value":null}""")))
    }
}
