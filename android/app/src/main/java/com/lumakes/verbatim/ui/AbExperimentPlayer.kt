package com.lumakes.verbatim.ui

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.util.Log
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.concurrent.thread
import kotlin.math.roundToLong

/**
 * A/B 實驗用播放器（不經過 Media3）：用系統解碼器把檔案解成 Float，
 * 再依模式以 Float 原樣、或精確轉成 Int32 寫進 AudioTrack。
 * N7 實測兩種格式都走 DIRECT，HAL 分別收到 PCM_FLOAT / PCM_32_BIT；內建播放器則是 OFFLOAD + PCM_32_BIT。
 * 24-bit 來源：float = s / 2^23，int32 = float × 2^31 = s << 8，兩者都精確、沒有 dither。
 */
object AbExperimentPlayer {
    private const val TAG = "LosslessAB"

    enum class Mode(val label: String, val encoding: Int, val bytesPerSample: Int) {
        INT32("Int32", AudioFormat.ENCODING_PCM_32BIT, 4),
        FLOAT("Float", AudioFormat.ENCODING_PCM_FLOAT, 4),
    }

    data class State(
        val uri: Uri? = null,
        val playing: Boolean = false,
        val mode: Mode? = null,
        val blind: Boolean = false,
        val revealed: Boolean = false,
        val positionMs: Long = 0,
        val info: String? = null,
        val error: String? = null,
    )

    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state.asStateFlow()

    @Volatile private var stopRequested = false
    private var worker: Thread? = null
    private var focusRequest: AudioFocusRequest? = null

    fun select(uri: Uri) {
        stop()
        _state.value = State(uri = uri)
    }

    fun play(context: Context, mode: Mode, blind: Boolean = _state.value.blind, fromMs: Long = _state.value.positionMs) {
        val uri = _state.value.uri ?: return
        stop()
        requestFocus(context)
        _state.value = _state.value.copy(playing = true, mode = mode, blind = blind, revealed = if (blind) false else _state.value.revealed, error = null)
        stopRequested = false
        worker = thread(name = "ab-${mode.label}") {
            try {
                decodeAndPlay(context.applicationContext, uri, mode, fromMs)
            } catch (e: Exception) {
                Log.e(TAG, "playback failed", e)
                _state.value = _state.value.copy(error = e.message)
            } finally {
                _state.value = _state.value.copy(playing = false)
            }
        }
    }

    fun startBlind(context: Context) = play(context, Mode.entries.random(), blind = true, fromMs = 0)

    fun toggle(context: Context) {
        val current = _state.value.mode ?: return
        play(context, if (current == Mode.INT32) Mode.FLOAT else Mode.INT32)
    }

    fun reveal() {
        _state.value = _state.value.copy(revealed = true)
    }

    fun stop() {
        stopRequested = true
        worker?.join(2_000)
        worker = null
    }

    private fun requestFocus(context: Context) {
        val am = context.getSystemService(AudioManager::class.java)
        val req = focusRequest ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(attributes())
            .setOnAudioFocusChangeListener { if (it == AudioManager.AUDIOFOCUS_LOSS) stopRequested = true }
            .build().also { focusRequest = it }
        am.requestAudioFocus(req)
    }

    private fun attributes() = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build()

    private fun decodeAndPlay(context: Context, uri: Uri, mode: Mode, fromMs: Long) {
        val extractor = MediaExtractor().apply { setDataSource(context, uri, null) }
        val trackIndex = (0 until extractor.trackCount).first {
            extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
        }
        extractor.selectTrack(trackIndex)
        val inputFormat = extractor.getTrackFormat(trackIndex)
        val mime = inputFormat.getString(MediaFormat.KEY_MIME)!!
        extractor.seekTo(fromMs * 1000, MediaExtractor.SEEK_TO_CLOSEST_SYNC)

        val codec = MediaCodec.createDecoderByType(mime)
        inputFormat.setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_FLOAT)
        codec.configure(inputFormat, null, null, 0)
        codec.start()

        var track: AudioTrack? = null
        var sampleRate = inputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var framesWritten = 0L
        var startUs = extractor.sampleTime.coerceAtLeast(0)
        val info = MediaCodec.BufferInfo()
        var inputDone = false
        var converted: ByteBuffer? = null
        try {
            while (!stopRequested) {
                if (!inputDone) {
                    val inIdx = codec.dequeueInputBuffer(10_000)
                    if (inIdx >= 0) {
                        val buf = codec.getInputBuffer(inIdx)!!
                        val size = extractor.readSampleData(buf, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(inIdx, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(inIdx, 0, size, extractor.sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }
                val outIdx = codec.dequeueOutputBuffer(info, 10_000)
                if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val out = codec.outputFormat
                    sampleRate = out.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    val channels = out.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    val pcm = if (out.containsKey(MediaFormat.KEY_PCM_ENCODING)) out.getInteger(MediaFormat.KEY_PCM_ENCODING) else AudioFormat.ENCODING_PCM_16BIT
                    require(channels == 2) { "實驗只支援立體聲（這個檔案是 $channels 聲道）" }
                    require(pcm == AudioFormat.ENCODING_PCM_FLOAT) { "解碼器沒有輸出 Float（encoding=$pcm）" }
                    track = buildTrack(sampleRate, mode).also { it.play() }
                    _state.value = _state.value.copy(info = "$mime · ${sampleRate} Hz → ${mode.label}")
                    Log.i(TAG, "START ${mode.label} $mime ${sampleRate}Hz from ${fromMs}ms")
                } else if (outIdx >= 0) {
                    val out = codec.getOutputBuffer(outIdx)!!.order(ByteOrder.nativeOrder())
                    out.position(info.offset).limit(info.offset + info.size)
                    val t = track
                    if (t != null && info.size > 0) {
                        val data = when (mode) {
                            Mode.FLOAT -> out
                            Mode.INT32 -> floatToInt32(out, converted).also { converted = it }
                        }
                        while (data.hasRemaining() && !stopRequested) t.write(data, data.remaining(), AudioTrack.WRITE_BLOCKING)
                        framesWritten += info.size / 8 // Float 立體聲一個 frame 8 bytes
                        _state.value = _state.value.copy(positionMs = startUs / 1000 + framesWritten * 1000 / sampleRate)
                    }
                    codec.releaseOutputBuffer(outIdx, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
        } finally {
            track?.run { if (stopRequested) pause() else stop(); flush(); release() }
            codec.stop(); codec.release(); extractor.release()
            Log.i(TAG, "END ${mode.label}")
        }
    }

    private fun buildTrack(sampleRate: Int, mode: Mode): AudioTrack {
        val format = AudioFormat.Builder().setEncoding(mode.encoding).setSampleRate(sampleRate).setChannelMask(AudioFormat.CHANNEL_OUT_STEREO).build()
        val minBuf = AudioTrack.getMinBufferSize(sampleRate, AudioFormat.CHANNEL_OUT_STEREO, mode.encoding)
        return AudioTrack.Builder().setAudioAttributes(attributes()).setAudioFormat(format)
            .setTransferMode(AudioTrack.MODE_STREAM).setBufferSizeInBytes(minBuf * 4).build()
    }

    /** float（-1..1）→ int32，乘 2^31 後四捨五入並夾在 int 範圍內；24-bit 來源的結果是精確的 s << 8。 */
    internal fun floatToInt32(src: ByteBuffer, reuse: ByteBuffer?): ByteBuffer {
        val n = src.remaining() / 4
        val dst = (reuse?.takeIf { it.capacity() >= n * 4 } ?: ByteBuffer.allocateDirect(n * 4).order(ByteOrder.nativeOrder()))
        dst.clear()
        val floats = src.slice().order(src.order()).asFloatBuffer()
        repeat(n) { dst.putInt(toInt32(floats.get(it))) }
        dst.flip()
        return dst
    }

    internal fun toInt32(v: Float): Int = (v.toDouble() * 2147483648.0).roundToLong().coerceIn(Int.MIN_VALUE.toLong(), Int.MAX_VALUE.toLong()).toInt()
}
