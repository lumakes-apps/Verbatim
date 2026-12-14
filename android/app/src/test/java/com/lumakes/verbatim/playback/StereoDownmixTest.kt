package com.lumakes.verbatim.playback

import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class StereoDownmixTest {
    private fun pcm(channels: Int, encoding: Int = C.ENCODING_PCM_FLOAT) =
        Format.Builder().setSampleMimeType(MimeTypes.AUDIO_RAW).setChannelCount(channels).setSampleRate(48_000).setPcmEncoding(encoding).build()

    @Test fun `stereo passes through untouched`() = assertNull(StereoDownmixAudioSink.downmixMatrix(pcm(2)))

    @Test fun `5_1 gets a 6 to 2 matrix`() {
        val m = assertNotNull(StereoDownmixAudioSink.downmixMatrix(pcm(6)))
        assertEquals(6, StereoDownmixAudioSink.downmixMatrix(pcm(6))!!.inputChannelCount)
        assertEquals(2, StereoDownmixAudioSink.downmixMatrix(pcm(6))!!.outputChannelCount)
    }

    @Test fun `mono is duplicated with unity gain`() {
        val m = StereoDownmixAudioSink.downmixMatrix(pcm(1))!!
        assertEquals(1f, m.getMixingCoefficient(0, 0), 0f)
        assertEquals(1f, m.getMixingCoefficient(0, 1), 0f)
    }

    @Test fun `non pcm is left alone`() =
        assertNull(StereoDownmixAudioSink.downmixMatrix(Format.Builder().setSampleMimeType(MimeTypes.AUDIO_FLAC).setChannelCount(6).build()))
}
