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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.DownloadForOffline
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Laptop
import androidx.compose.material.icons.outlined.Logout
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.material.icons.outlined.SettingsRemote
import androidx.compose.material.icons.outlined.Troubleshoot
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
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

// MARK: 設定

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun SettingsScreen(
    session: SessionStore,
    config: ServerConfig?,
    activeMac: MacServer?,
    bottomInset: Dp,
    onAdd: () -> Unit,
    onDownloads: () -> Unit,
    onDiagnostics: () -> Unit,
    onBack: () -> Unit,
) {
    val c = VerbatimTheme.colors
    val macs by session.macs.collectAsStateWithLifecycle()
    var removing by remember { mutableStateOf<MacServer?>(null) }
    var confirmLogout by remember { mutableStateOf(false) }

    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = WindowInsets.statusBars.asPaddingValues().calculateTopPadding(), bottom = bottomInset + 16.dp),
        verticalArrangement = Arrangement.spacedBy(22.dp),
    ) {
        item {
            Column {
                SubpageBar(onBack = onBack)
                Text("設定", style = VerbatimTheme.type.largeTitle, color = c.textPrimary, modifier = Modifier.padding(top = 4.dp))
            }
        }
        item {
            Group("伺服器", "Mac 上的 Verbatim 也是一台伺服器：選它之後瀏覽的是 Mac 的媒體庫，聲音從 Mac 接的 DAC 播出。長按 Mac 可以移除。") {
                if (config != null) {
                    SettingRow(Icons.Outlined.Dns, Tile.PINK, hostOf(config.baseUrl), "Navidrome · ${config.user}",
                        trailing = { if (activeMac == null) Icon(Icons.Rounded.Check, "使用中", tint = c.accent) }) { session.useMac(null) }
                    Divider()
                }
                macs.forEach { mac ->
                    Box(Modifier.combinedClickable(onClick = { session.useMac(mac.id) }, onLongClick = { removing = mac })) {
                        SettingRow(Icons.Outlined.SettingsRemote, Tile.LAVENDER, mac.name, "Mac 上的 Verbatim · 遙控播放",
                            trailing = { if (activeMac?.id == mac.id) Icon(Icons.Rounded.Check, "使用中", tint = c.accent) }, onClick = null)
                    }
                    Divider()
                }
                SettingRow(Icons.Outlined.Add, Tile.MINT, "加入伺服器或 Mac", null, chevron = true, onClick = onAdd)
            }
        }
        if (activeMac == null && config != null) {
            item { Group("播放", null) { Box(Modifier.padding(16.dp)) { PlaybackSettingsSection() } } }
            item { Group("媒體庫", "關掉的媒體庫不會出現在專輯、藝人與搜尋裡。") { Box(Modifier.padding(16.dp)) { LibrarySection() } } }
            item {
                Group("下載", null) {
                    Box(Modifier.padding(16.dp)) { DownloadLocationSection() }
                    Divider()
                    SettingRow(Icons.Outlined.DownloadForOffline, Tile.SKY, "下載管理", null, chevron = true, onClick = onDownloads)
                }
            }
        }
        item {
            Group("進階", null) {
                SettingRow(Icons.Outlined.Troubleshoot, Tile.AMBER, "診斷工具", "輸出鏈路、解碼器、測試音", chevron = true, onClick = onDiagnostics)
            }
        }
        item {
            Group(null, null) {
                SettingRow(Icons.Outlined.Info, Tile.PINK, "原音 Verbatim", "版本 ${BuildConfig.VERSION_NAME}", onClick = null)
                if (config != null) {
                    Divider()
                    SettingRow(Icons.Outlined.Logout, Tile.RED, "登出 Navidrome", null, titleColor = Color(0xFFE5484D)) { confirmLogout = true }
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

/** 圖示底下的粉彩方塊（iOS 設定的樣子）。 */
enum class Tile(val bg: Color) {
    PINK(Color(0xFFF7CBD6)), LAVENDER(Color(0xFFE4DAFB)), MINT(Color(0xFFCFF3E2)),
    SKY(Color(0xFFD5E6FB)), AMBER(Color(0xFFFCE8B8)), RED(Color(0xFFFBD5D5)),
}

@Composable
fun Group(title: String?, footer: String?, content: @Composable ColumnScope.() -> Unit) {
    val c = VerbatimTheme.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        title?.let { Text(it, style = VerbatimTheme.type.caption.weight(700).copy(fontSize = 13.sp), color = c.textSecondary, modifier = Modifier.padding(start = 16.dp)) }
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(c.surface).border(1.dp, c.separator, RoundedCornerShape(20.dp)), content = content)
        footer?.let { Text(it, style = VerbatimTheme.type.caption, color = c.textTertiary, modifier = Modifier.padding(horizontal = 16.dp)) }
    }
}

@Composable
private fun Divider() = HorizontalDivider(color = VerbatimTheme.colors.separator, modifier = Modifier.padding(start = 62.dp))

@Composable
fun SettingRow(
    icon: ImageVector, tile: Tile, title: String, subtitle: String?, chevron: Boolean = false,
    titleColor: Color = VerbatimTheme.colors.textPrimary, trailing: @Composable () -> Unit = {}, onClick: (() -> Unit)?,
) {
    val c = VerbatimTheme.colors
    Row(
        Modifier.fillMaxWidth().heightIn(min = 58.dp).then(if (onClick != null) Modifier.quietClickable(onClick) else Modifier)
            .padding(horizontal = 14.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Box(Modifier.size(34.dp).clip(RoundedCornerShape(10.dp)).background(tile.bg), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = Color(0xFF3A1424), modifier = Modifier.size(20.dp))
        }
        Column(Modifier.weight(1f)) {
            Text(title, style = VerbatimTheme.type.body.weight(600), color = titleColor, maxLines = 1, overflow = TextOverflow.Ellipsis)
            subtitle?.let { Text(it, style = VerbatimTheme.type.caption, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis) }
        }
        trailing()
        if (chevron) Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = c.textTertiary)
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
            TypeCard(Icons.Outlined.Dns, Tile.PINK, "Navidrome", "自架的音樂伺服器", type == ServerType.NAVIDROME, Modifier.weight(1f).fillMaxHeight()) { type = ServerType.NAVIDROME }
            TypeCard(Icons.Outlined.SettingsRemote, Tile.LAVENDER, "Mac 上的 Verbatim", "遙控 Mac 播放", type == ServerType.MAC, Modifier.weight(1f).fillMaxHeight()) { type = ServerType.MAC }
        }
        when (type) {
            ServerType.NAVIDROME -> NavidromeForm(onLogin = { session.login(it); onDone() })
            ServerType.MAC -> MacPairingForm(onPaired = { name, address, token -> session.addMac(name, address, token); onDone() })
        }
    }
}

@Composable
private fun TypeCard(icon: ImageVector, tile: Tile, title: String, subtitle: String, selected: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    val shape = RoundedCornerShape(18.dp)
    Column(
        modifier.quietClickable(onClick).clip(shape).background(if (selected) c.rowActive else c.surface)
            .border(if (selected) 2.dp else 1.dp, if (selected) c.accent else c.separator, shape).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(Modifier.size(40.dp).clip(RoundedCornerShape(12.dp)).background(tile.bg), contentAlignment = Alignment.Center) {
            Icon(icon, null, tint = Color(0xFF3A1424), modifier = Modifier.size(22.dp))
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
        PrimaryButton("掃描 Mac 上的 QR code", icon = Icons.Outlined.QrCodeScanner, enabled = !busy) {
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
        Field("Mac 的位址", address, { address = it }, placeholder = "192.168.1.20 或 macbook-pro.local", keyboard = KeyboardType.Uri, leading = Icons.Outlined.Laptop, mono = true)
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
    keyboard: KeyboardType = KeyboardType.Text, password: Boolean = false, leading: ImageVector? = null, mono: Boolean = false,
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
            leading?.let { Icon(it, null, tint = c.textTertiary, modifier = Modifier.size(20.dp)) }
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
private fun PrimaryButton(label: String, enabled: Boolean, icon: ImageVector? = null, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    val fg = if (enabled) c.onAccent else c.textTertiary
    Row(
        Modifier.fillMaxWidth().height(50.dp).then(if (enabled) Modifier.quietClickable(onClick) else Modifier)
            .clip(RoundedCornerShape(25.dp)).background(if (enabled) c.accent else c.field),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically,
    ) {
        icon?.let { Icon(it, null, tint = fg, modifier = Modifier.size(22.dp)); Spacer(Modifier.size(8.dp)) }
        Text(label, style = VerbatimTheme.type.body.weight(700), color = fg)
    }
}
