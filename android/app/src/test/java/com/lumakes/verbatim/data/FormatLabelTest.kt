package com.lumakes.verbatim.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class FormatLabelTest {
    private fun song(suffix: String?, bitRate: Int? = null, bitDepth: Int? = null, rate: Int? = null) =
        Song(id = "1", title = "t", artist = null, album = null, suffix = suffix, bitRate = bitRate, bitDepth = bitDepth, samplingRate = rate)

    @Test fun `hi-res flac`() = assertEquals("FLAC 24/192", song("flac", 4600, 24, 192_000).formatLabel)
    @Test fun `cd quality keeps decimal rate`() = assertEquals("FLAC 16/44.1", song("flac", 900, 16, 44_100).formatLabel)
    @Test fun `lossy uses bitrate`() = assertEquals("MP3 320", song("mp3", 320).formatLabel)
    @Test fun `mp3 with bit depth zero falls back to bitrate`() = assertEquals("MP3 320", song("mp3", 320, 0, 44_100).formatLabel)
    @Test fun `codec only`() = assertEquals("OGG", song("ogg").formatLabel)
    @Test fun `no suffix`() = assertNull(song(null, 320).formatLabel)
}
