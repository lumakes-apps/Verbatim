package com.lumakes.verbatim.ui

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.ui.text.intl.Locale
import androidx.compose.ui.text.intl.LocaleList
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.runtime.produceState
import androidx.compose.ui.platform.LocalUriHandler
import com.lumakes.verbatim.data.Library
import com.lumakes.verbatim.data.LibraryFilter
import com.lumakes.verbatim.data.NavidromeLibrary
import com.lumakes.verbatim.data.PlaybackSettings
import com.lumakes.verbatim.download.DownloadStore
import com.lumakes.verbatim.download.StorageLocation
import com.lumakes.verbatim.playback.OutputMode
import com.lumakes.verbatim.playback.PlaybackEngine
import com.lumakes.verbatim.playback.usb.chooseEngine
import com.lumakes.verbatim.playback.ReplayGainMode
import kotlinx.coroutines.delay
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import com.lumakes.verbatim.BuildConfig
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.lumakes.verbatim.data.MacClient
import com.lumakes.verbatim.data.MacServer
import com.lumakes.verbatim.data.ServerConfig
import com.lumakes.verbatim.data.SessionStore
import com.lumakes.verbatim.data.SubsonicAuth
import com.lumakes.verbatim.data.SubsonicClient
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.weight
import kotlinx.coroutines.launch

// MARK: 設定（設計稿 15）

@Composable
fun SettingsScreen(
    session: SessionStore,
    config: ServerConfig?,
    activeMac: MacServer?,
    lib: Library,
    bottomInset: Dp,
    onServers: () -> Unit,
    onDownloads: () -> Unit,
    onDiagnostics: () -> Unit,
    onBack: () -> Unit,
) {
    val c = VerbatimTheme.colors
    val uri = LocalUriHandler.current
    val local = activeMac == null && config != null
    val outputMode by PlaybackSettings.outputMode.collectAsStateWithLifecycle()
    val rgMode by PlaybackSettings.replayGain.collectAsStateWithLifecycle()
    val location by DownloadStore.location.collectAsStateWithLifecycle()
    val downloads by DownloadStore.downloads.collectAsStateWithLifecycle()
    val parallel by DownloadStore.parallel.collectAsStateWithLifecycle()
    val folders by LibraryFilter.folders.collectAsStateWithLifecycle()
    val disabled by LibraryFilter.disabled.collectAsStateWithLifecycle()
    val hasSd = remember { DownloadStore.sdCardDir() != null }

    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 24.dp),
        verticalArrangement = Arrangement.spacedBy(24.dp),
    ) {
        item { SubpageTitle("設定", onBack) }
        item { ServerCard(config, activeMac, lib, onServers) }
        if (activeMac != null) item { MacOutputGroup(activeMac) }
        if (local) {
            item {
                val engine by PlaybackSettings.engine.collectAsStateWithLifecycle()
                val context = LocalContext.current
                Group("播放核心", null) {
                    Column(Modifier.fillMaxWidth().padding(top = 14.dp, end = 16.dp, bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Segmented(listOf(PlaybackEngine.OFFICIAL to "官方", PlaybackEngine.CUSTOM to "自定義（實驗性）"), engine, Modifier.fillMaxWidth()) {
                            chooseEngine(context, it)
                        }
                        Text(
                            if (engine == PlaybackEngine.OFFICIAL) "交給 Android 音訊系統播放。部分 DAC 在 Android 上無法用原始取樣率播放（例如 44.1 kHz），會由系統轉換。"
                            else "接 USB DAC 時由 Verbatim 自己的 USB 驅動直接送到 DAC：取樣率、位元深度跟來源相同，不經過 Android 混音器。" +
                                "音量鍵改調 DAC 的硬體音量，不套用 ReplayGain。沒接 USB DAC 時自動用官方核心；暫停 1 分鐘後把 DAC 交還系統。",
                            style = VerbatimTheme.type.caption.copy(lineHeight = 17.sp), color = c.textSecondary,
                        )
                    }
                }
            }
            item {
                Group("播放模式", "ReplayGain 只在一般模式生效，訊號路徑會標示為 Enhanced。") {
                    Column(Modifier.fillMaxWidth().padding(top = 14.dp, end = 16.dp, bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Segmented(listOf(OutputMode.BIT_EXACT to "Bit-perfect", OutputMode.NORMAL to "一般"), outputMode, Modifier.fillMaxWidth()) { PlaybackSettings.setOutputMode(it) }
                        Text(
                            if (outputMode == OutputMode.BIT_EXACT) "資料原樣交給系統：不套用 ReplayGain、不調整音量。請用 DAC 或系統調音量。"
                            else "允許 ReplayGain：只會調小聲（音量上限 1.0），並用 peak 防止破音。",
                            style = VerbatimTheme.type.caption.copy(lineHeight = 17.sp), color = c.textSecondary,
                        )
                    }
                    RowDivider()
                    MenuRow(
                        null, null, "ReplayGain", listOf(ReplayGainMode.OFF to "關", ReplayGainMode.TRACK to "單曲", ReplayGainMode.ALBUM to "專輯"), rgMode,
                        enabled = outputMode == OutputMode.NORMAL, last = true,
                    ) { PlaybackSettings.setReplayGain(it) }
                }
            }
            item {
                Group("串流與下載", "下載的檔案放在 APP 專屬資料夾，解除安裝 APP 時會一起刪除。" + if (downloads.isNotEmpty()) "已有下載內容時不能換位置。" else "") {
                    MenuRow(
                        Sym.folderOpen, Tile.SKY, "下載位置",
                        listOfNotNull(StorageLocation.SD_CARD.takeIf { hasSd }?.let { it to "SD 卡" }, StorageLocation.INTERNAL to "內部空間"), location,
                        enabled = downloads.isEmpty(),
                    ) { DownloadStore.setLocation(it) }
                    RowDivider()
                    MenuRow(
                        Sym.download, Tile.SKY, "同時下載",
                        listOf(1, 2, 3, 4, 6).map { it to "$it 首" }, parallel,
                    ) { DownloadStore.setParallel(it) }
                    RowDivider()
                    val bytes = downloads.values.filter { it.completed }.sumOf { it.bytes }
                    SettingRow(Sym.downloadDone, Tile.SKY, "已下載", value = if (bytes > 0) formatBytes(bytes) else "無", chevron = true, last = true, onClick = onDownloads)
                }
            }
            if (folders.size > 1) item {
                Group("媒體庫", "關掉的媒體庫不會出現在專輯、藝人與搜尋裡；已下載的內容不受影響。") {
                    folders.forEachIndexed { i, f ->
                        SettingRow(Sym.folderOpen, Tile.AMBER, f.name, last = i == folders.lastIndex, trailing = {
                            Toggle(f.id !in disabled) { on -> LibraryFilter.setEnabled(f.id, on) }
                        }, onClick = null)
                        if (i < folders.lastIndex) RowDivider()
                    }
                }
            }
        }
        item {
            Group("進階", null) {
                SettingRow(Sym.troubleshoot, Tile.MINT, "診斷工具", sub = "Bit-perfect 檢查、輸出鏈路、解碼器", chevron = true, last = true, onClick = onDiagnostics)
            }
        }
        item {
            Group("關於", null) {
                SettingRow(Sym.code, Tile.GRAY, "原始碼", value = "GitHub", chevron = true) { uri.openUri("https://github.com/lumakes-apps/Verbatim") }
                RowDivider()
                SettingRow(Sym.description, Tile.GRAY, "授權", value = "GPL-3.0", chevron = true, last = true) { uri.openUri("https://github.com/lumakes-apps/Verbatim/blob/main/LICENSE") }
            }
        }
        item { Text("Verbatim 原音 · Android ${BuildConfig.VERSION_NAME}", style = VerbatimTheme.type.caption, color = c.textTertiary) }
    }
}

/** 遙控 Mac 時的輸出設定（設計稿「輸出」「播放模式」）：直接改 Mac 那邊的設定。 */
@Composable
private fun MacOutputGroup(mac: MacServer) {
    val c = VerbatimTheme.colors
    val scope = rememberCoroutineScope()
    val client = remember(mac) { MacClient(mac) }
    var refresh by remember { mutableStateOf(0) }
    val output by produceState<com.lumakes.verbatim.data.MacOutput?>(null, client, refresh) { value = runCatching { client.output() }.getOrNull() }
    fun send(action: String, build: org.json.JSONObject.() -> Unit) = scope.launch { runCatching { client.command(action, build) }; refresh++ }
    val o = output ?: return
    Group("Mac 的輸出", "Bit-perfect 模式下 Mac 不套用 ReplayGain、不調音量；獨占時其他 APP 和通知聲不會混進 DAC。") {
        MenuRow(Sym.usb, Tile.LAVENDER, "輸出裝置", o.devices, o.deviceUid.orEmpty()) { uid -> send("device") { put("id", uid) } }
        RowDivider()
        MenuRow(Sym.graphicEq, Tile.LAVENDER, "模式", listOf(true to "Bit-perfect", false to "一般"), o.bitPerfect) { on ->
            send("mode") { put("id", if (on) "bitPerfect" else "normal") }
        }
        RowDivider()
        SettingRow(Sym.lock, Tile.LAVENDER, "獨占輸出", sub = "播放時獨占 DAC", last = true, trailing = {
            Toggle(o.hog) { on -> send("hog") { put("flag", on) } }
        }, onClick = null)
    }
}

/** 目前使用中的伺服器（設計稿 Server Card）：名稱、帳號、連線狀態與延遲。 */
@Composable
private fun ServerCard(config: ServerConfig?, mac: MacServer?, lib: Library, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    val ping by rememberPing(config, mac, lib)
    Row(
        Modifier.fillMaxWidth().quietClickable(onClick).clip(RoundedCornerShape(20.dp)).background(c.surface)
            .border(1.dp, c.separator, RoundedCornerShape(20.dp)).padding(16.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Box(Modifier.size(56.dp).clip(RoundedCornerShape(16.dp)).background(Tile.PINK.bg), contentAlignment = Alignment.Center) {
            Symbol(if (mac != null) Sym.settingsRemote else Sym.dns, 28.dp, tint = Color(0xFF3A1424), weight = 400)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(mac?.name ?: config?.let { hostOf(it.baseUrl) }.orEmpty(), style = VerbatimTheme.type.title.copy(fontSize = 19.sp, letterSpacing = 0.sp), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(
                if (mac != null) "Mac 上的 Verbatim · 遙控播放" else listOfNotNull(config?.user, ping?.version?.let { "Navidrome $it" } ?: "Navidrome").joinToString(" · "),
                style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                val p = ping
                Box(Modifier.size(7.dp).clip(CircleShape).background(when { p == null -> c.textTertiary; p.ok -> SignalQualityColors.ok; else -> Color(0xFFE5484D) }))
                Text(
                    when { p == null -> "連線中…"; p.ok -> "已連線 · ${p.ms} ms"; else -> "連不上" },
                    style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = c.textTertiary,
                )
            }
        }
        Symbol(Sym.chevronRight, 20.dp, tint = c.textTertiary)
    }
}

private object SignalQualityColors { val ok = com.lumakes.verbatim.ui.theme.SignalQuality.LOSSLESS.color }

private class PingResult(val ok: Boolean, val ms: Long, val version: String?, val api: String?)

/** 每 10 秒測一次延遲；Navidrome 用 ping，Mac 用遙控 API 的狀態。 */
@Composable
private fun rememberPing(config: ServerConfig?, mac: MacServer?, lib: Library) = produceState<PingResult?>(null, config, mac) {
    while (true) {
        val start = System.nanoTime()
        value = runCatching {
            if (mac != null) {
                MacClient(mac).state(); PingResult(true, (System.nanoTime() - start) / 1_000_000, null, null)
            } else {
                val client = (lib as? NavidromeLibrary)?.client ?: config?.let { SubsonicClient(it) } ?: error("沒有伺服器")
                val r = client.ping()
                PingResult(true, (System.nanoTime() - start) / 1_000_000, r.optString("serverVersion").ifBlank { null }, r.optString("version").ifBlank { null })
            }
        }.getOrElse { PingResult(false, 0, null, null) }
        delay(10_000)
    }
}

// MARK: 伺服器（設計稿 15b）

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun ServersScreen(
    session: SessionStore,
    config: ServerConfig?,
    activeMac: MacServer?,
    lib: Library,
    bottomInset: Dp,
    onAdd: () -> Unit,
    onBack: () -> Unit,
) {
    val c = VerbatimTheme.colors
    val scope = rememberCoroutineScope()
    val macs by session.macs.collectAsStateWithLifecycle()
    val folders by LibraryFilter.folders.collectAsStateWithLifecycle()
    val ping by rememberPing(config, activeMac, lib)
    var removing by remember { mutableStateOf<MacServer?>(null) }
    var confirmLogout by remember { mutableStateOf(false) }
    var scanMessage by remember { mutableStateOf<String?>(null) }

    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 24.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        item { SubpageTitle("伺服器", onBack) }
        item {
            Group("已加入的伺服器", "Mac 上的 Verbatim 也是一台伺服器：選它之後瀏覽的是 Mac 的媒體庫，聲音從 Mac 接的 DAC 播出。長按 Mac 可以移除。") {
                if (config != null) {
                    SettingRow(Sym.dns, Tile.PINK, hostOf(config.baseUrl), sub = "Navidrome · ${config.user}", height = 64.dp,
                        trailing = { if (activeMac == null) Symbol(Sym.check, 22.dp, tint = c.accent, contentDescription = "使用中") else Symbol(Sym.chevronRight, 20.dp, tint = c.textTertiary) }) { session.useMac(null) }
                    RowDivider()
                }
                macs.forEach { mac ->
                    Box(Modifier.combinedClickable(onClick = { session.useMac(mac.id) }, onLongClick = { removing = mac })) {
                        SettingRow(Sym.settingsRemote, Tile.LAVENDER, mac.name, sub = "Mac 上的 Verbatim · ${mac.address.substringBefore(':')}", height = 64.dp,
                            trailing = { if (activeMac?.id == mac.id) Symbol(Sym.check, 22.dp, tint = c.accent, contentDescription = "使用中") else Symbol(Sym.chevronRight, 20.dp, tint = c.textTertiary) }, onClick = null)
                    }
                    RowDivider()
                }
                SettingRow(Sym.add, Tile.MINT, "加入伺服器", titleColor = c.accent, last = true, onClick = onAdd)
            }
        }
        item {
            Group(activeMac?.name ?: config?.let { hostOf(it.baseUrl) }, null) {
                if (activeMac != null) {
                    MonoRow("位址", activeMac.address)
                    RowDivider()
                    SettingRow(null, null, "延遲", value = ping?.let { if (it.ok) "${it.ms} ms" else "連不上" } ?: "…", last = true, onClick = null)
                } else if (config != null) {
                    MonoRow("伺服器網址", hostOf(config.baseUrl))
                    RowDivider()
                    SettingRow(null, null, "版本", value = ping?.version?.let { "Navidrome $it" } ?: "—", onClick = null)
                    RowDivider()
                    SettingRow(null, null, "API", value = ping?.api?.let { "Subsonic $it" } ?: "—", onClick = null)
                    RowDivider()
                    SettingRow(null, null, "延遲", value = ping?.let { if (it.ok) "${it.ms} ms" else "連不上" } ?: "…", onClick = null)
                    RowDivider()
                    SettingRow(null, null, "媒體庫", value = if (folders.isEmpty()) "—" else "${folders.size} 個", last = true, onClick = null)
                }
            }
        }
        item {
            Group(null, scanMessage) {
                if (activeMac == null && config != null) {
                    SettingRow(Sym.sync, Tile.SKY, "重新整理媒體庫", onClick = {
                        scope.launch {
                            scanMessage = "要求伺服器重新掃描…"
                            scanMessage = runCatching { (lib as? NavidromeLibrary)?.client?.startScan() }
                                .fold({ "伺服器開始掃描了，新加入的歌稍後會出現。" }, { "無法開始掃描：${it.message}（需要管理員帳號）" })
                        }
                    })
                    RowDivider()
                    SettingRow(Sym.logout, Tile.RED, "登出並移除這台伺服器", titleColor = Color(0xFFE5484D), last = true) { confirmLogout = true }
                } else if (activeMac != null) {
                    SettingRow(Sym.logout, Tile.RED, "移除這台 Mac", titleColor = Color(0xFFE5484D), last = true) { removing = activeMac }
                }
            }
        }
    }
    removing?.let { mac ->
        AlertDialog(
            onDismissRequest = { removing = null },
            title = { Text("移除 ${mac.name}？") },
            text = { Text("之後要再遙控這台 Mac，需要重新配對。") },
            confirmButton = { TextButton(onClick = { session.removeMac(mac.id); removing = null }) { Text("移除") } },
            dismissButton = { TextButton(onClick = { removing = null }) { Text("取消") } },
        )
    }
    if (confirmLogout) AlertDialog(
        onDismissRequest = { confirmLogout = false },
        title = { Text("登出 Navidrome？") },
        text = { Text("已下載的歌會保留。") },
        confirmButton = { TextButton(onClick = { confirmLogout = false; session.logout() }) { Text("登出") } },
        dismissButton = { TextButton(onClick = { confirmLogout = false }) { Text("取消") } },
    )
}

private fun hostOf(url: String) = url.removePrefix("https://").removePrefix("http://").trimEnd('/')

/** 圖示底下的粉彩方塊（設計稿 Tile 顏色）。 */
enum class Tile(val bg: Color) {
    PINK(Color(0xFFF7CBD6)), LAVENDER(Color(0xFFE7DDF9)), MINT(Color(0xFFCFF3E4)),
    SKY(Color(0xFFD6E8FD)), AMBER(Color(0xFFFCEBC2)), GRAY(Color(0xFFE9E1E4)), RED(Color(0xFFFBD5D5)),
}

/** 設定分組（設計稿 Group）：13 / 600 的標題、圓角 16 的卡片（左邊留 16）、下面的說明。 */
@Composable
fun Group(title: String?, footer: String?, content: @Composable ColumnScope.() -> Unit) {
    val c = VerbatimTheme.colors
    Column(verticalArrangement = Arrangement.spacedBy(7.dp)) {
        title?.let { Text(it, style = VerbatimTheme.type.caption.weight(600).copy(fontSize = 13.sp, letterSpacing = 0.2.sp), color = c.textTertiary) }
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(c.surface).border(1.dp, c.separator, RoundedCornerShape(16.dp)).padding(start = 16.dp),
            content = content,
        )
        footer?.let { Text(it, style = VerbatimTheme.type.caption.copy(lineHeight = 17.sp), color = c.textTertiary) }
    }
}

@Composable
private fun RowDivider() = Box(Modifier.fillMaxWidth().height(1.dp).background(VerbatimTheme.colors.separator))

/** 設定列（52 高、有說明時 68）：圖示方塊、標題、右邊的值或箭頭。 */
@Composable
fun SettingRow(
    icon: String?, tile: Tile?, title: String, sub: String? = null, value: String? = null, chevron: Boolean = false,
    titleColor: Color = VerbatimTheme.colors.textPrimary, height: Dp? = null, last: Boolean = false,
    trailing: @Composable () -> Unit = {}, onClick: (() -> Unit)?,
) {
    val c = VerbatimTheme.colors
    Row(
        Modifier.fillMaxWidth().heightIn(min = height ?: if (sub != null) 68.dp else 52.dp)
            .then(if (onClick != null) Modifier.quietClickable(onClick) else Modifier).padding(end = 16.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (icon != null && tile != null) Box(Modifier.size(30.dp).clip(RoundedCornerShape(8.dp)).background(tile.bg), contentAlignment = Alignment.Center) {
            Symbol(icon, 18.dp, tint = Color(0xFF3A1424))
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = VerbatimTheme.type.body.copy(fontSize = 16.sp), color = titleColor, maxLines = 1, overflow = TextOverflow.Ellipsis)
            sub?.let { Text(it, style = VerbatimTheme.type.caption, color = c.textSecondary, maxLines = 2, overflow = TextOverflow.Ellipsis) }
        }
        value?.let { Text(it, style = VerbatimTheme.type.body, color = c.textSecondary, maxLines = 1) }
        trailing()
        if (chevron) Symbol(Sym.chevronRight, 20.dp, tint = c.textTertiary)
    }
}

@Composable
private fun MonoRow(title: String, value: String) {
    val c = VerbatimTheme.colors
    Row(Modifier.fillMaxWidth().height(52.dp).padding(end = 16.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(title, style = VerbatimTheme.type.body.copy(fontSize = 16.sp), color = c.textPrimary, modifier = Modifier.weight(1f))
        Text(value, style = VerbatimTheme.mono.copy(fontSize = 13.sp), color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** 值是幾個選項之一的設定列：右邊顯示目前的值＋上下箭頭，點了跳出選單。 */
@Composable
private fun <T> MenuRow(
    icon: String?, tile: Tile?, title: String, options: List<Pair<T, String>>, selected: T,
    enabled: Boolean = true, last: Boolean = false, onSelect: (T) -> Unit,
) {
    val c = VerbatimTheme.colors
    var open by remember { mutableStateOf(false) }
    Box(Modifier.graphicsAlpha(if (enabled) 1f else 0.45f)) {
        SettingRow(icon, tile, title, value = options.firstOrNull { it.first == selected }?.second, last = last,
            trailing = { Symbol(Sym.unfoldMore, 18.dp, tint = c.textTertiary) }, onClick = if (enabled) ({ open = true }) else null)
        DropdownMenu(open, onDismissRequest = { open = false }) {
            options.forEach { (v, label) ->
                DropdownMenuItem(text = { Text(label) }, onClick = { open = false; onSelect(v) },
                    trailingIcon = { if (v == selected) Symbol(Sym.check, 18.dp, tint = c.accent) })
            }
        }
    }
}

private fun Modifier.graphicsAlpha(a: Float) = this.then(Modifier.alpha(a))

/** 分段選擇（field 底、選中的是 surface 底）。 */
@Composable
internal fun <T> Segmented(options: List<Pair<T, String>>, selected: T, modifier: Modifier = Modifier, onSelect: (T) -> Unit) {
    val c = VerbatimTheme.colors
    Row(modifier.clip(RoundedCornerShape(10.dp)).background(c.field).padding(3.dp), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        options.forEach { (value, label) ->
            val on = value == selected
            Box(
                Modifier.weight(1f).height(32.dp).quietClickable { onSelect(value) }.clip(RoundedCornerShape(8.dp))
                    .background(if (on) c.surfaceRaised else Color.Transparent),
                contentAlignment = Alignment.Center,
            ) { Text(label, style = VerbatimTheme.type.body.weight(if (on) 700 else 500).copy(fontSize = 14.sp), color = if (on) c.textPrimary else c.textSecondary) }
        }
    }
}

// MARK: 加入伺服器（第一次打開時也是這一頁）

private enum class ServerType { NAVIDROME, MAC }

@Composable
fun AddServerScreen(session: SessionStore, onDone: () -> Unit, onCancel: (() -> Unit)?) {
    val c = VerbatimTheme.colors
    var type by rememberSaveable { mutableStateOf(ServerType.NAVIDROME) }
    Column(
        Modifier.fillMaxSize().background(c.bg).statusBarsPadding().navigationBarsPadding().imePadding()
            .verticalScroll(rememberScrollState()).padding(horizontal = 20.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        if (onCancel != null) {
            Row(Modifier.fillMaxWidth().height(52.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("取消", style = VerbatimTheme.type.body, color = c.accent, modifier = Modifier.quietClickable(onCancel))
                Text("加入伺服器", style = VerbatimTheme.type.body.weight(700), color = c.textPrimary, textAlign = TextAlign.Center, modifier = Modifier.weight(1f))
                Spacer(Modifier.size(32.dp))
            }
        } else {
            Column(Modifier.padding(top = 36.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("原音", style = VerbatimTheme.type.largeTitle, color = c.textPrimary)
                Text("連線到你的 Navidrome 伺服器，或遙控 Mac 上的 Verbatim。", style = VerbatimTheme.type.body, color = c.textSecondary)
            }
        }
        Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            TypeCard(Sym.dns, Tile.PINK, "Navidrome", "自架的音樂伺服器", type == ServerType.NAVIDROME, Modifier.weight(1f).fillMaxHeight()) { type = ServerType.NAVIDROME }
            TypeCard(Sym.settingsRemote, Tile.LAVENDER, "Mac 上的 Verbatim", "遙控 Mac 播放", type == ServerType.MAC, Modifier.weight(1f).fillMaxHeight()) { type = ServerType.MAC }
        }
        when (type) {
            ServerType.NAVIDROME -> NavidromeForm(onLogin = { session.login(it); onDone() })
            ServerType.MAC -> MacPairingForm(onPaired = { name, address, token -> session.addMac(name, address, token); onDone() })
        }
    }
}

@Composable
private fun TypeCard(icon: String, tile: Tile, title: String, subtitle: String, selected: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    val shape = RoundedCornerShape(18.dp)
    Column(
        modifier.quietClickable(onClick).clip(shape).background(if (selected) c.rowActive else c.surface)
            .border(if (selected) 2.dp else 1.dp, if (selected) c.accent else c.separator, shape).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(Modifier.size(40.dp).clip(RoundedCornerShape(12.dp)).background(tile.bg), contentAlignment = Alignment.Center) {
            Symbol(icon, 22.dp, tint = Color(0xFF3A1424))
        }
        Column {
            Text(title, style = VerbatimTheme.type.body.weight(700), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(subtitle, style = VerbatimTheme.type.caption, color = c.textSecondary)
        }
    }
}

@Composable
private fun NavidromeForm(onLogin: (ServerConfig) -> Unit) {
    val c = VerbatimTheme.colors
    val scope = rememberCoroutineScope()
    var baseUrl by rememberSaveable { mutableStateOf("https://") }
    var user by rememberSaveable { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Field("伺服器網址", baseUrl, { baseUrl = it }, keyboard = KeyboardType.Uri)
        Field("帳號", user, { user = it })
        Field("密碼", password, { password = it }, keyboard = KeyboardType.Password, password = true)
        error?.let { Text(it, style = VerbatimTheme.type.caption, color = Color(0xFFE5484D)) }
        PrimaryButton(if (busy) "連線中…" else "登入", enabled = !busy && user.isNotBlank() && password.isNotEmpty()) {
            val salt = SubsonicAuth.newSalt()
            val config = ServerConfig(baseUrl.trim(), user.trim(), SubsonicAuth.token(password, salt), salt)
            scope.launch {
                busy = true
                error = null
                runCatching { SubsonicClient(config).ping() }
                    .onSuccess { onLogin(config) }
                    .onFailure { error = "連線失敗：${it.message}" }
                busy = false
            }
        }
    }
}

@Composable
private fun MacPairingForm(onPaired: (name: String, address: String, token: String) -> Unit) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var address by rememberSaveable { mutableStateOf("") }
    var code by rememberSaveable { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun finish(addr: String, token: String) = scope.launch {
        runCatching { MacClient.deviceName(addr, token) }
            .onSuccess { onPaired(it, addr, token) }
            .onFailure { error = "連不上這台 Mac：${it.message}" }
        busy = false
    }

    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Column(
            Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(c.field).padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Step("1", "在 Mac 開啟 Verbatim 設定 › 遙控 › 允許用手機遙控")
            Step("2", "按「配對新裝置」，Mac 會顯示六位數字和 QR code")
        }
        PrimaryButton("掃描 Mac 上的 QR code", icon = Sym.qrCodeScanner, enabled = !busy) {
            error = null
            GmsBarcodeScanning.getClient(context).startScan()
                .addOnSuccessListener { barcode ->
                    val parsed = barcode.rawValue?.let(MacClient::parsePairingUrl)
                    if (parsed == null) error = "這不是 Verbatim 的配對 QR code"
                    else { busy = true; finish(parsed.first, parsed.second) }
                }
                .addOnFailureListener { error = "無法開啟掃描：${it.message}" }
        }
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            HorizontalDivider(Modifier.weight(1f), color = c.separator)
            Text("或手動輸入", style = VerbatimTheme.type.caption, color = c.textTertiary)
            HorizontalDivider(Modifier.weight(1f), color = c.separator)
        }
        Field("Mac 的位址", address, { address = it }, placeholder = "192.168.1.20 或 macbook-pro.local", keyboard = KeyboardType.Uri, leading = Sym.laptopMac, mono = true)
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text("配對數字", style = VerbatimTheme.type.caption.weight(600).copy(fontSize = 13.sp), color = c.textSecondary)
            CodeBoxes(code) { code = it.filter(Char::isDigit).take(6) }
            Text("數字 2 分鐘內有效、只能用一次，錯 5 次就作廢。", style = VerbatimTheme.type.caption, color = c.textTertiary)
        }
        error?.let { Text(it, style = VerbatimTheme.type.caption, color = Color(0xFFE5484D)) }
        PrimaryButton(if (busy) "連線中…" else "連線", enabled = !busy && address.isNotBlank() && code.length == 6) {
            val addr = MacClient.normalizeAddress(address)
            busy = true
            error = null
            scope.launch {
                runCatching { MacClient.pair(addr, code) }
                    .onSuccess { finish(addr, it) }
                    .onFailure { error = it.message; busy = false }
            }
        }
    }
}

@Composable
private fun Step(number: String, text: String) {
    val c = VerbatimTheme.colors
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(20.dp).clip(CircleShape).background(c.accent), contentAlignment = Alignment.Center) {
            Text(number, style = VerbatimTheme.type.caption.weight(700).copy(fontSize = 11.sp), color = c.onAccent)
        }
        Text(text, style = VerbatimTheme.type.caption.copy(fontSize = 13.sp, lineHeight = 19.sp), color = c.textPrimary)
    }
}

/** 六格數字（3 + 3，跟 Mac 上顯示的「482 913」一樣）。整排是一個輸入框，點哪一格都可以輸入。 */
@Composable
private fun CodeBoxes(code: String, onChange: (String) -> Unit) {
    val c = VerbatimTheme.colors
    BasicTextField(
        code, onChange, singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword),
        decorationBox = {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                for (i in 0 until 6) {
                    if (i == 3) Box(Modifier.size(10.dp, 2.dp).background(c.textTertiary))
                    val focused = i == code.length
                    Box(
                        Modifier.weight(1f).height(56.dp).clip(RoundedCornerShape(12.dp)).background(c.surface)
                            .border(if (focused) 2.dp else 1.dp, if (focused) c.accent else c.separator, RoundedCornerShape(12.dp)),
                        contentAlignment = Alignment.Center,
                    ) { code.getOrNull(i)?.let { Text(it.toString(), style = VerbatimTheme.mono.copy(fontSize = 24.sp), color = c.textPrimary) } }
                }
            }
        },
    )
}

@Composable
private fun Field(
    label: String, value: String, onChange: (String) -> Unit, placeholder: String? = null,
    keyboard: KeyboardType = KeyboardType.Text, password: Boolean = false, leading: String? = null, mono: Boolean = false,
) {
    val c = VerbatimTheme.colors
    val style: TextStyle = if (mono) VerbatimTheme.mono.copy(fontSize = 14.sp, color = c.textPrimary) else VerbatimTheme.type.body.copy(color = c.textPrimary)
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(label, style = VerbatimTheme.type.caption.weight(600).copy(fontSize = 13.sp), color = c.textSecondary)
        Row(
            Modifier.fillMaxWidth().height(50.dp).clip(RoundedCornerShape(14.dp)).background(c.field)
                .border(1.dp, c.separator, RoundedCornerShape(14.dp)).padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            leading?.let { Symbol(it, 20.dp, tint = c.textTertiary) }
            Box(Modifier.weight(1f)) {
                if (value.isEmpty() && placeholder != null) Text(placeholder, style = style.copy(color = c.textTertiary), maxLines = 1)
                BasicTextField(
                    value, onChange, singleLine = true, textStyle = style, cursorBrush = SolidColor(c.accent),
                    visualTransformation = if (password) PasswordVisualTransformation() else VisualTransformation.None,
                    // 網址、帳號用英文鍵盤，注音輸入法會把字母吃成注音
                    keyboardOptions = KeyboardOptions(keyboardType = keyboard, autoCorrectEnabled = false, hintLocales = LocaleList(Locale("en"))),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun PrimaryButton(label: String, enabled: Boolean, icon: String? = null, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    val fg = if (enabled) c.onAccent else c.textTertiary
    Row(
        Modifier.fillMaxWidth().height(50.dp).then(if (enabled) Modifier.quietClickable(onClick) else Modifier)
            .clip(RoundedCornerShape(25.dp)).background(if (enabled) c.accent else c.field),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically,
    ) {
        icon?.let { Symbol(it, 22.dp, tint = fg); Spacer(Modifier.size(8.dp)) }
        Text(label, style = VerbatimTheme.type.body.weight(700), color = fg)
    }
}
