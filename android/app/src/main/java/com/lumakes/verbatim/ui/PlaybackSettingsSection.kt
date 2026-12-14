package com.lumakes.verbatim.ui

import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.lumakes.verbatim.data.PlaybackSettings
import com.lumakes.verbatim.playback.BitExactEvaluator
import com.lumakes.verbatim.playback.OutputMode
import com.lumakes.verbatim.playback.PlayerHolder
import com.lumakes.verbatim.playback.ReplayGainMode
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.weight

@Composable
fun PlaybackSettingsSection() {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    val outputMode by PlaybackSettings.outputMode.collectAsStateWithLifecycle()
    val rgMode by PlaybackSettings.replayGain.collectAsStateWithLifecycle()
    val snapshot by PlayerHolder.inspector.snapshot.collectAsStateWithLifecycle()

    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        SettingRow("輸出模式") {
            Segmented(listOf(OutputMode.BIT_EXACT to "Bit-exact", OutputMode.NORMAL to "一般"), outputMode) { PlaybackSettings.setOutputMode(it) }
        }
        SettingRow("ReplayGain", enabled = outputMode == OutputMode.NORMAL) {
            Segmented(
                listOf(ReplayGainMode.OFF to "關", ReplayGainMode.TRACK to "單曲", ReplayGainMode.ALBUM to "專輯"), rgMode,
                enabled = outputMode == OutputMode.NORMAL,
            ) { PlaybackSettings.setReplayGain(it) }
        }
        Text(
            if (outputMode == OutputMode.BIT_EXACT) "Bit-exact：音量固定 1.0，不做任何處理。要用 ReplayGain 請切到「一般」。"
            else "一般：ReplayGain 只會調小聲（播放器音量上限 1.0），並用 peak 防止破音。",
            style = VerbatimTheme.type.caption, color = c.textSecondary,
        )

        Text("Bit-exact 檢查清單", style = VerbatimTheme.type.headline, color = c.textPrimary, modifier = Modifier.padding(top = 6.dp))
        val peq = remember { readPeqOpen(context) }
        val wired = remember { wiredOutputOnly(context) }
        CheckItem("輸出模式為 Bit-exact", outputMode == OutputMode.BIT_EXACT)
        CheckItem("播放器音量 1.0（沒有 ReplayGain）", snapshot.volume >= 1f)
        CheckItem("N7 系統 PEQ 關閉", peq?.not(), unknownHint = "讀不到系統設定，請到 N7 設定確認")
        CheckItem("輸出到有線耳機 / Line Out（不是藍牙）", wired)
        CheckItem(
            "目前播放的歌 APP 端判定 Bit-exact",
            when (snapshot.result?.verdict) {
                BitExactEvaluator.Verdict.BIT_EXACT -> true
                BitExactEvaluator.Verdict.DEGRADED -> false
                else -> null
            },
            unknownHint = "播放一首歌後再看",
        )
        Text("系統端（DTA / HAL）仍需用 adb shell dumpsys media.audio_flinger 確認。", style = VerbatimTheme.type.caption, color = c.textTertiary)
    }
}

@Composable
private fun SettingRow(label: String, enabled: Boolean = true, content: @Composable () -> Unit) {
    Row(Modifier.alpha(if (enabled) 1f else 0.45f), verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = VerbatimTheme.type.body, color = VerbatimTheme.colors.textPrimary, modifier = Modifier.width(110.dp))
        content()
    }
}

@Composable
private fun <T> Segmented(options: List<Pair<T, String>>, selected: T, enabled: Boolean = true, onSelect: (T) -> Unit) {
    val c = VerbatimTheme.colors
    Row(Modifier.clip(RoundedCornerShape(10.dp)).background(c.surface).padding(3.dp), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        options.forEach { (value, label) ->
            val on = value == selected
            Text(
                label,
                style = VerbatimTheme.type.caption.weight(if (on) 600 else 500),
                color = if (on) c.textPrimary else c.textSecondary,
                modifier = Modifier
                    .then(if (enabled) Modifier.quietClickable { onSelect(value) } else Modifier)
                    .clip(RoundedCornerShape(8.dp))
                    .background(if (on) c.surfaceRaised else androidx.compose.ui.graphics.Color.Transparent)
                    .padding(horizontal = 14.dp, vertical = 7.dp),
            )
        }
    }
}

@Composable
private fun CheckItem(label: String, ok: Boolean?, unknownHint: String? = null) {
    val c = VerbatimTheme.colors
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(
            when (ok) { true -> "✓"; false -> "✗"; null -> "?" },
            style = VerbatimTheme.type.headline,
            color = when (ok) { true -> c.ok; false -> androidx.compose.material3.MaterialTheme.colorScheme.error; null -> c.textTertiary },
            modifier = Modifier.width(18.dp),
        )
        Column {
            Text(label, style = VerbatimTheme.type.body, color = c.textPrimary)
            if (ok == null && unknownHint != null) Text(unknownHint, style = VerbatimTheme.type.caption, color = c.textTertiary)
        }
    }
}

/** N7（HiBy 系統）的系統 PEQ 開關存在 Settings.System 的 peq_is_open；讀不到就回傳 null。 */
private fun readPeqOpen(context: Context): Boolean? = runCatching {
    Settings.System.getString(context.contentResolver, "peq_is_open")?.let { it == "1" }
}.getOrNull()

/** 有接有線耳機 / Line Out，且沒有連著藍牙 A2DP。 */
private fun wiredOutputOnly(context: Context): Boolean {
    val devices = context.getSystemService(AudioManager::class.java).getDevices(AudioManager.GET_DEVICES_OUTPUTS)
    val wired = devices.any { it.type in setOf(AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_LINE_ANALOG) }
    val bt = devices.any { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP }
    return wired && !bt
}

@Composable
fun DownloadLocationSection() {
    val c = VerbatimTheme.colors
    val location by com.lumakes.verbatim.download.DownloadStore.location.collectAsStateWithLifecycle()
    val downloads by com.lumakes.verbatim.download.DownloadStore.downloads.collectAsStateWithLifecycle()
    val hasSd = remember { com.lumakes.verbatim.download.DownloadStore.sdCardDir() != null }
    val locked = downloads.isNotEmpty()
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        SettingRow("下載位置", enabled = !locked) {
            Segmented(
                listOf(com.lumakes.verbatim.download.StorageLocation.SD_CARD to "SD 卡", com.lumakes.verbatim.download.StorageLocation.INTERNAL to "內部空間"),
                location, enabled = !locked,
            ) { if (it != com.lumakes.verbatim.download.StorageLocation.SD_CARD || hasSd) com.lumakes.verbatim.download.DownloadStore.setLocation(it) }
        }
        Text(
            buildString {
                if (!hasSd) append("沒有偵測到 SD 卡。")
                if (locked) append("已有下載內容，要換位置請先移除所有下載。")
                append("下載的檔案放在 APP 專屬資料夾，解除安裝 APP 時會一起刪除。")
            },
            style = VerbatimTheme.type.caption, color = c.textSecondary,
        )
    }
}

@Composable
fun LibrarySection() {
    val c = VerbatimTheme.colors
    val folders by com.lumakes.verbatim.data.LibraryFilter.folders.collectAsStateWithLifecycle()
    val disabled by com.lumakes.verbatim.data.LibraryFilter.disabled.collectAsStateWithLifecycle()
    var warning by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        if (folders.isEmpty()) Text("讀取媒體庫中…（需要連線到伺服器）", style = VerbatimTheme.type.caption, color = c.textSecondary)
        folders.forEach { f ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(f.name, style = VerbatimTheme.type.body, color = c.textPrimary, modifier = Modifier.weight(1f))
                androidx.compose.material3.Switch(
                    checked = f.id !in disabled,
                    onCheckedChange = { on -> warning = !com.lumakes.verbatim.data.LibraryFilter.setEnabled(f.id, on) },
                )
            }
        }
        Text(
            if (warning) "至少要保留一個媒體庫。" else "關掉的媒體庫不會出現在媒體庫頁和搜尋結果裡；已下載的內容不受影響。",
            style = VerbatimTheme.type.caption, color = if (warning) c.accent else c.textSecondary,
        )
    }
}
