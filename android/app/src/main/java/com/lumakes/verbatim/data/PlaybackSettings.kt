package com.lumakes.verbatim.data

import android.content.Context
import android.content.SharedPreferences
import com.lumakes.verbatim.playback.OutputMode
import com.lumakes.verbatim.playback.ReplayGainMode
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** 播放相關設定；預設 Bit-exact、ReplayGain 關閉（以無損為優先）。 */
object PlaybackSettings {
    private lateinit var prefs: SharedPreferences

    private val _outputMode = MutableStateFlow(OutputMode.BIT_EXACT)
    val outputMode: StateFlow<OutputMode> = _outputMode.asStateFlow()

    private val _replayGain = MutableStateFlow(ReplayGainMode.OFF)
    val replayGain: StateFlow<ReplayGainMode> = _replayGain.asStateFlow()

    fun init(context: Context) {
        if (::prefs.isInitialized) return
        prefs = context.getSharedPreferences("playback", Context.MODE_PRIVATE)
        _outputMode.value = prefs.getString("outputMode", null)?.let { runCatching { OutputMode.valueOf(it) }.getOrNull() } ?: OutputMode.BIT_EXACT
        _replayGain.value = prefs.getString("replayGain", null)?.let { runCatching { ReplayGainMode.valueOf(it) }.getOrNull() } ?: ReplayGainMode.OFF
    }

    fun setOutputMode(mode: OutputMode) {
        _outputMode.value = mode
        prefs.edit().putString("outputMode", mode.name).apply()
    }

    fun setReplayGain(mode: ReplayGainMode) {
        _replayGain.value = mode
        prefs.edit().putString("replayGain", mode.name).apply()
    }
}
