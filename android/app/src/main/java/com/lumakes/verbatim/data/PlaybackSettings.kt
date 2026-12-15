package com.lumakes.verbatim.data

import android.content.Context
import android.content.SharedPreferences
import com.lumakes.verbatim.playback.OutputMode
import com.lumakes.verbatim.playback.PlaybackEngine
import com.lumakes.verbatim.playback.ReplayGainMode
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** 播放相關設定；預設 Bit-exact、ReplayGain 關閉（以無損為優先）。 */
object PlaybackSettings {
    private lateinit var prefs: SharedPreferences

    private val _outputMode = MutableStateFlow(OutputMode.BIT_EXACT)
    val outputMode: StateFlow<OutputMode> = _outputMode.asStateFlow()

    private val _engine = MutableStateFlow(PlaybackEngine.OFFICIAL)
    /** 播放核心：官方（Android 音訊）或自定義（Verbatim USB 驅動，只在接 USB DAC 時生效） */
    val engine: StateFlow<PlaybackEngine> = _engine.asStateFlow()

    private val _replayGain = MutableStateFlow(ReplayGainMode.OFF)
    val replayGain: StateFlow<ReplayGainMode> = _replayGain.asStateFlow()

    /** 耳機或藍牙裝置斷線時自動暫停（預設開）。 */
    private val _pauseOnUnplug = MutableStateFlow(true)
    val pauseOnUnplug: StateFlow<Boolean> = _pauseOnUnplug.asStateFlow()

    fun setPauseOnUnplug(on: Boolean) {
        _pauseOnUnplug.value = on
        prefs.edit().putBoolean("pauseOnUnplug", on).apply()
    }

    fun init(context: Context) {
        if (::prefs.isInitialized) return
        prefs = context.getSharedPreferences("playback", Context.MODE_PRIVATE)
        _outputMode.value = prefs.getString("outputMode", null)?.let { runCatching { OutputMode.valueOf(it) }.getOrNull() } ?: OutputMode.BIT_EXACT
        _engine.value = prefs.getString("engine", null)?.let { runCatching { PlaybackEngine.valueOf(it) }.getOrNull() } ?: PlaybackEngine.OFFICIAL
        _replayGain.value = prefs.getString("replayGain", null)?.let { runCatching { ReplayGainMode.valueOf(it) }.getOrNull() } ?: ReplayGainMode.OFF
        _pauseOnUnplug.value = prefs.getBoolean("pauseOnUnplug", true)
    }

    fun setOutputMode(mode: OutputMode) {
        _outputMode.value = mode
        prefs.edit().putString("outputMode", mode.name).apply()
    }

    fun setEngine(engine: PlaybackEngine) {
        _engine.value = engine
        prefs.edit().putString("engine", engine.name).apply()
    }

    fun setReplayGain(mode: ReplayGainMode) {
        _replayGain.value = mode
        prefs.edit().putString("replayGain", mode.name).apply()
    }
}
