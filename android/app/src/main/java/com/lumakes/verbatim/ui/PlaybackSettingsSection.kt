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
