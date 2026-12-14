package com.lumakes.verbatim.ui

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.util.Log
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.concurrent.thread
import kotlin.math.PI
import kotlin.math.roundToLong
import kotlin.math.sin

/**
 * 實驗：同一段 -40 dBFS、440 Hz 測試音，分別用 Int32 / Int24 / Float 寫進 AudioTrack，
 * 觀察 N7（HiBy DTA）各給哪條輸出路徑（用 dumpsys media.audio_flinger 看）。
 */
object OutputFormatExperiment {
    private const val TAG = "LosslessExperiment"
    private const val AMPLITUDE = 0.01 // -40 dBFS

    enum class Format(val label: String, val encoding: Int, val bytesPerSample: Int) {
        INT32("Int32", AudioFormat.ENCODING_PCM_32BIT, 4),
        INT24("Int24", AudioFormat.ENCODING_PCM_24BIT_PACKED, 3),
        FLOAT("Float", AudioFormat.ENCODING_PCM_FLOAT, 4),
    }

    @Volatile private var running = false

    fun play(format: Format, sampleRate: Int = 96_000, seconds: Int = 6) {
        if (running) return
        running = true
        thread(name = "tone-${format.label}") {
            try {
                playBlocking(format, sampleRate, seconds)
            } catch (e: Exception) {
                Log.e(TAG, "${format.label} failed", e)
            } finally {
                running = false
            }
        }
    }

    private fun playBlocking(format: Format, sampleRate: Int, seconds: Int) {
        val audioFormat = AudioFormat.Builder()
            .setEncoding(format.encoding).setSampleRate(sampleRate).setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build()
        val minBuf = AudioTrack.getMinBufferSize(sampleRate, AudioFormat.CHANNEL_OUT_STEREO, format.encoding)
        val track = AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            .setAudioFormat(audioFormat)
            .setTransferMode(AudioTrack.MODE_STREAM)
            .setBufferSizeInBytes(minBuf * 4)
            .build()
        Log.i(TAG, "START ${format.label} ${sampleRate}Hz minBuf=$minBuf state=${track.state}")
        track.play()
        val framesPerChunk = sampleRate / 10
        val chunk = ByteBuffer.allocateDirect(framesPerChunk * 2 * format.bytesPerSample).order(ByteOrder.LITTLE_ENDIAN)
        var frame = 0L
        repeat(seconds * 10) {
            chunk.clear()
            repeat(framesPerChunk) {
                val v = AMPLITUDE * sin(2 * PI * 440 * frame / sampleRate)
                repeat(2) { putSample(chunk, format, v) }
                frame++
            }
            chunk.flip()
            while (chunk.hasRemaining()) {
                val n = track.write(chunk, chunk.remaining(), AudioTrack.WRITE_BLOCKING)
                if (n < 0) { Log.e(TAG, "write error $n"); return@repeat }
            }
        }
        track.stop()
        track.release()
        Log.i(TAG, "END ${format.label}")
    }

    private fun putSample(buf: ByteBuffer, format: Format, v: Double) {
        when (format) {
            Format.FLOAT -> buf.putFloat(v.toFloat())
            Format.INT32 -> buf.putInt((v * Int.MAX_VALUE).roundToLong().toInt())
            Format.INT24 -> {
                val s = (v * 8_388_607).roundToLong().toInt()
                buf.put((s and 0xFF).toByte()); buf.put((s shr 8 and 0xFF).toByte()); buf.put((s shr 16 and 0xFF).toByte())
            }
        }
    }
}
