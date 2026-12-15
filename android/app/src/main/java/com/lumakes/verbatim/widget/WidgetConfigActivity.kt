package com.lumakes.verbatim.widget

import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.appwidget.GlanceAppWidgetManager
import com.lumakes.verbatim.R
import com.lumakes.verbatim.ui.Segmented
import com.lumakes.verbatim.ui.Toggle
import com.lumakes.verbatim.ui.quietClickable
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import kotlinx.coroutines.launch

/** 加入小工具、或長按小工具「重新設定」時打開：背景不透明度、樣式、顏色、進度條。 */
class WidgetConfigActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val id = intent?.extras?.getInt(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
            ?: AppWidgetManager.INVALID_APPWIDGET_ID
        // 沒按完成就離開 = 取消加入
        setResult(RESULT_CANCELED, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
        if (id == AppWidgetManager.INVALID_APPWIDGET_ID) { finish(); return }
        val provider = AppWidgetManager.getInstance(this).getAppWidgetInfo(id)?.provider?.className.orEmpty()
        val kind = when {
            provider.endsWith("4x1Receiver") -> WidgetKind.WIDE
            provider.endsWith("2x3Receiver") -> WidgetKind.TALL
            else -> WidgetKind.PLAYER
        }
        enableEdgeToEdge()
        setContent {
            VerbatimTheme {
                val scope = rememberCoroutineScope()
                ConfigScreen(kind, WidgetSettings.load(this, id)) { s ->
                    WidgetSettings.save(this, id, s)
                    scope.launch {
                        runCatching {
                            val glanceId = GlanceAppWidgetManager(this@WidgetConfigActivity).getGlanceIdBy(id)
                            when (kind) {
                                WidgetKind.WIDE -> NowPlayingWidget4x1()
                                WidgetKind.PLAYER -> NowPlayingWidget3x2()
                                WidgetKind.TALL -> NowPlayingWidget2x3()
                            }.update(this@WidgetConfigActivity, glanceId)
                        }
                        setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
                        finish()
                    }
                }
            }
        }
    }
}

@Composable
private fun ConfigScreen(kind: WidgetKind, initial: WidgetSettings, onDone: (WidgetSettings) -> Unit) {
    val c = VerbatimTheme.colors
    var s by remember { mutableStateOf(initial) }
    Column(Modifier.fillMaxSize().background(c.bg).statusBarsPadding().navigationBarsPadding().padding(horizontal = 20.dp)) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(18.dp)) {
            Column(Modifier.padding(top = 16.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text("小工具設定", style = VerbatimTheme.type.largeTitle.copy(fontSize = 30.sp), color = c.textPrimary)
                Text("之後長按小工具也能回來調整", style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = c.textSecondary)
            }
            Preview(kind, s)
            ConfigGroup {
                Column(Modifier.padding(top = 14.dp, end = 16.dp, bottom = 8.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(if (s.style == WidgetStyle.ART) "封面變暗" else "背景不透明度", style = VerbatimTheme.type.body.copy(fontSize = 16.sp), color = c.textPrimary, modifier = Modifier.weight(1f))
                        Text("${s.opacity}%", style = VerbatimTheme.mono.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold), color = c.accent)
                    }
                    Slider(
                        value = s.opacity.toFloat(), onValueChange = { s = s.copy(opacity = Math.round(it / 5f) * 5) }, valueRange = 0f..100f,
                        colors = SliderDefaults.colors(thumbColor = c.accent, activeTrackColor = c.accent, inactiveTrackColor = c.field),
                    )
                    Row {
                        Text(if (s.style == WidgetStyle.ART) "不變暗" else "透明", style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = c.textTertiary, modifier = Modifier.weight(1f))
                        Text(if (s.style == WidgetStyle.ART) "最暗" else "不透明", style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = c.textTertiary)
                    }
                }
                Divider()
                Labeled("樣式") {
                    Segmented(listOf(WidgetStyle.CARD to "卡片", WidgetStyle.ART to "封面背景"), s.style, Modifier.fillMaxWidth()) { s = s.copy(style = it) }
                }
                if (s.style == WidgetStyle.CARD) {
                    Divider()
                    Labeled("顏色") {
                        Segmented(WidgetTheme.entries.map { it to it.label }, s.theme, Modifier.fillMaxWidth()) { s = s.copy(theme = it) }
                    }
                }
                if (kind == WidgetKind.PLAYER) {
                    Divider()
                    Row(Modifier.fillMaxWidth().height(52.dp).padding(end = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("顯示進度條", style = VerbatimTheme.type.body.copy(fontSize = 16.sp), color = c.textPrimary, modifier = Modifier.weight(1f))
                        Toggle(s.progress) { s = s.copy(progress = it) }
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
        }
        Box(
            Modifier.padding(vertical = 16.dp).fillMaxWidth().height(52.dp).clip(RoundedCornerShape(26.dp)).background(c.primaryFill).quietClickable { onDone(s) },
            contentAlignment = Alignment.Center,
        ) { Text("完成", style = VerbatimTheme.type.body.copy(fontSize = 16.sp, fontWeight = FontWeight.Bold), color = c.onPrimary) }
    }
}

@Composable
private fun ConfigGroup(content: @Composable ColumnScope.() -> Unit) {
    val c = VerbatimTheme.colors
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(c.surface).padding(start = 16.dp), content = content)
}

@Composable
private fun Divider() = Box(Modifier.fillMaxWidth().height(1.dp).background(VerbatimTheme.colors.separator))

@Composable
private fun Labeled(label: String, content: @Composable () -> Unit) {
    Column(Modifier.padding(top = 14.dp, end = 16.dp, bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(label, style = VerbatimTheme.type.body.copy(fontSize = 16.sp), color = VerbatimTheme.colors.textPrimary)
        content()
    }
}

// ---------- 預覽（照小工具的版面用 Compose 畫，近似即可） ----------

@Composable
private fun Preview(kind: WidgetKind, s: WidgetSettings) {
    val np by WidgetData.state.collectAsState()
    val dark = when (s.theme) { WidgetTheme.AUTO -> isSystemInDarkTheme(); WidgetTheme.DAY -> false; WidgetTheme.NIGHT -> true }
    val wall = if (dark) listOf(Color(0xFF2B1B2A), Color(0xFF120E18)) else listOf(Color(0xFFF9D9E3), Color(0xFFE7D3F2))
    val (w, h) = when (kind) { WidgetKind.WIDE -> 340.dp to 80.dp; WidgetKind.PLAYER -> 270.dp to 184.dp; WidgetKind.TALL -> 176.dp to 284.dp }
    Box(
        Modifier.fillMaxWidth().height(h + 64.dp).clip(RoundedCornerShape(24.dp)).background(Brush.linearGradient(wall)),
        contentAlignment = Alignment.Center,
    ) {
        Box(Modifier.size(w, h).clip(RoundedCornerShape(26.dp))) {
            if (s.style == WidgetStyle.ART) ArtPreview(kind, s, np) else CardPreview(kind, s, np, dark)
        }
    }
}

private class PreviewColors(dark: Boolean) {
    val bg = if (dark) Color(0xFF1D171B) else Color.White
    val text = if (dark) Color(0xFFF6EDF0) else Color(0xFF1F1418)
    val text2 = if (dark) Color(0xFFB9A8AF) else Color(0xFF6E5A62)
    val accent = if (dark) Color(0xFFF5BDCB) else Color(0xFFA8405F)
    val track = if (dark) Color(0x29FFE6EE) else Color(0x24782846)
    val playIcon = if (dark) Color(0xFF110E11) else Color(0xFFFFF8F9)
    val placeholder = if (dark) Color(0x14FFD6E2) else Color(0x12C95A7A)
}

@Composable
private fun CardPreview(kind: WidgetKind, s: WidgetSettings, np: NowPlaying?, dark: Boolean) {
    val c = PreviewColors(dark)
    Box(Modifier.fillMaxSize().background(c.bg.copy(alpha = s.opacity / 100f))) {
        when (kind) {
            WidgetKind.WIDE -> Row(Modifier.fillMaxSize().padding(start = 10.dp, end = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                PCover(np, 60.dp, 16.dp, c)
                Spacer(Modifier.width(12.dp))
                Column(Modifier.weight(1f)) { PInfo(np, c.text, c.text2) }
                PIcon(R.drawable.wg_prev, c.text); PPlay(np, 44.dp, c.text, c.playIcon); PIcon(R.drawable.wg_next, c.text)
            }
            WidgetKind.PLAYER -> Column(Modifier.fillMaxSize().padding(14.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    PCover(np, 76.dp, 18.dp, c); Spacer(Modifier.width(12.dp)); Column { PInfo(np, c.text, c.text2) }
                }
                Spacer(Modifier.weight(1f))
                if (s.progress) {
                    Box(Modifier.fillMaxWidth().height(4.dp).clip(CircleShape).background(c.track)) {
                        Box(Modifier.fillMaxWidth(np?.progress ?: 0.4f).height(4.dp).background(c.accent))
                    }
                    Spacer(Modifier.weight(1f))
                }
                PControls(np, c.text, c.text2, c.playIcon, full = true)
            }
            WidgetKind.TALL -> Column(Modifier.fillMaxSize().padding(12.dp)) {
                Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { PCover(np, 136.dp, 18.dp, c) }
                Spacer(Modifier.height(10.dp))
                Column(Modifier.padding(horizontal = 4.dp)) { PInfo(np, c.text, c.text2) }
                Spacer(Modifier.weight(1f))
                PControls(np, c.text, c.text2, c.playIcon, full = false)
            }
        }
    }
}

@Composable
private fun ArtPreview(kind: WidgetKind, s: WidgetSettings, np: NowPlaying?) {
    val white = Color.White
    Box(Modifier.fillMaxSize().background(Color(0xFF1A1218))) {
        np?.art?.let { Image(it.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop) }
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.85f * s.opacity / 100f)))))
        if (kind == WidgetKind.WIDE) Row(Modifier.fillMaxSize().padding(start = 16.dp, end = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) { PInfo(np, white, white.copy(alpha = 0.72f)) }
            PIcon(R.drawable.wg_prev, white); PPlay(np, 44.dp, white, Color(0xFF1A1218)); PIcon(R.drawable.wg_next, white)
        } else Column(Modifier.fillMaxSize().padding(14.dp)) {
            Spacer(Modifier.weight(1f))
            PInfo(np, white, white.copy(alpha = 0.72f))
            Spacer(Modifier.height(8.dp))
            PControls(np, white, white.copy(alpha = 0.72f), Color(0xFF1A1218), full = kind == WidgetKind.PLAYER)
        }
    }
}

@Composable
private fun PCover(np: NowPlaying?, size: Dp, radius: Dp, c: PreviewColors) {
    val m = Modifier.size(size).clip(RoundedCornerShape(radius))
    val art = np?.art
    if (art != null) Image(art.asImageBitmap(), null, m, contentScale = ContentScale.Crop)
    else Box(m.background(c.placeholder), contentAlignment = Alignment.Center) {
        Image(painterResource(R.drawable.wg_album), null, Modifier.size(size * 0.42f), colorFilter = ColorFilter.tint(c.accent))
    }
}

@Composable
private fun PInfo(np: NowPlaying?, text: Color, text2: Color) {
    Text(np?.title ?: "雨夜電車", color = text, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
    Text(np?.artist ?: "夜行列車", color = text2, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    Row(Modifier.padding(top = 3.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(7.dp).clip(CircleShape).background(np?.qualityColor ?: Color(0xFFA78BFA)))
        Spacer(Modifier.width(5.dp))
        Text(np?.quality ?: "24/96", color = text2, fontSize = 10.sp, fontFamily = FontFamily.Monospace, maxLines = 1)
    }
}

@Composable
private fun PIcon(icon: Int, tint: Color, size: Dp = 22.dp) {
    Box(Modifier.size(36.dp), contentAlignment = Alignment.Center) {
        Image(painterResource(icon), null, Modifier.size(size), colorFilter = ColorFilter.tint(tint))
    }
}

@Composable
private fun PPlay(np: NowPlaying?, size: Dp, bg: Color, icon: Color) {
    Box(Modifier.size(size).clip(CircleShape).background(bg), contentAlignment = Alignment.Center) {
        Image(painterResource(if (np?.playing == false) R.drawable.wg_play else R.drawable.wg_pause), null, Modifier.size(size * 0.45f), colorFilter = ColorFilter.tint(icon))
    }
}

@Composable
private fun PControls(np: NowPlaying?, text: Color, text2: Color, playIcon: Color, full: Boolean) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
        if (full) PIcon(R.drawable.wg_shuffle, text2, 20.dp)
        PIcon(R.drawable.wg_prev, text, 24.dp)
        PPlay(np, 46.dp, text, playIcon)
        PIcon(R.drawable.wg_next, text, 24.dp)
        if (full) PIcon(R.drawable.wg_repeat, text2, 20.dp)
    }
}
