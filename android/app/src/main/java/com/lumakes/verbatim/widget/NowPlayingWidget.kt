package com.lumakes.verbatim.widget

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.ColorFilter
import androidx.glance.GlanceId
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.LocalSize
import androidx.glance.action.Action
import androidx.glance.action.ActionParameters
import androidx.glance.action.actionParametersOf
import androidx.glance.action.actionStartActivity
import androidx.glance.action.clickable
import androidx.glance.appwidget.GlanceAppWidget
import androidx.glance.appwidget.GlanceAppWidgetManager
import androidx.glance.appwidget.GlanceAppWidgetReceiver
import androidx.glance.appwidget.LinearProgressIndicator
import androidx.glance.appwidget.SizeMode
import androidx.glance.appwidget.action.ActionCallback
import androidx.glance.appwidget.action.actionRunCallback
import androidx.glance.appwidget.cornerRadius
import androidx.glance.appwidget.provideContent
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.ColumnScope
import androidx.glance.layout.ContentScale
import androidx.glance.layout.Row
import androidx.glance.layout.RowScope
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.size
import androidx.glance.layout.width
import androidx.glance.text.FontFamily
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider
import androidx.media3.common.Player
import com.lumakes.verbatim.R
import com.lumakes.verbatim.ui.MainActivity
import androidx.glance.color.ColorProvider as DayNight

enum class WidgetKind { WIDE, PLAYER, TALL }

class NowPlayingWidget4x1 : NowPlayingWidget(WidgetKind.WIDE)
class NowPlayingWidget3x2 : NowPlayingWidget(WidgetKind.PLAYER)
class NowPlayingWidget2x3 : NowPlayingWidget(WidgetKind.TALL)

abstract class NowPlayingReceiver(widget: GlanceAppWidget) : GlanceAppWidgetReceiver() {
    override val glanceAppWidget: GlanceAppWidget = widget
    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        super.onDeleted(context, appWidgetIds)
        WidgetSettings.delete(context, appWidgetIds)
    }
}

class NowPlayingWidget4x1Receiver : NowPlayingReceiver(NowPlayingWidget4x1())
class NowPlayingWidget3x2Receiver : NowPlayingReceiver(NowPlayingWidget3x2())
class NowPlayingWidget2x3Receiver : NowPlayingReceiver(NowPlayingWidget2x3())

abstract class NowPlayingWidget(private val kind: WidgetKind) : GlanceAppWidget() {
    override val sizeMode = SizeMode.Exact

    override suspend fun provideGlance(context: Context, id: GlanceId) {
        val appWidgetId = GlanceAppWidgetManager(context).getAppWidgetId(id)
        provideContent {
            val np by WidgetData.state.collectAsState()
            val version by WidgetSettings.changes.collectAsState()
            val settings = remember(version) { WidgetSettings.load(context, appWidgetId) }
            WidgetBody(kind, settings, np)
        }
    }
}

/** 按鈕：交給 [WidgetControl] 處理。 */
class ControlAction : ActionCallback {
    override suspend fun onAction(context: Context, glanceId: GlanceId, parameters: ActionParameters) {
        parameters[CMD]?.let { WidgetControl.run(context, it) }
    }

    companion object {
        val CMD = ActionParameters.Key<String>("cmd")
    }
}

private fun cmd(name: String): Action = actionRunCallback<ControlAction>(actionParametersOf(ControlAction.CMD to name))

/** 配色（與 APP 同一套櫻粉色）。背景依不透明度調整，文字與按鈕不變。 */
private class Palette(private val theme: WidgetTheme, opacity: Int) {
    private fun c(day: Long, night: Long, alpha: Float = 1f): ColorProvider {
        val d = Color(day).let { it.copy(alpha = it.alpha * alpha) }
        val n = Color(night).let { it.copy(alpha = it.alpha * alpha) }
        return when (theme) {
            WidgetTheme.AUTO -> DayNight(d, n)
            WidgetTheme.DAY -> ColorProvider(d)
            WidgetTheme.NIGHT -> ColorProvider(n)
        }
    }

    val bg = c(0xFFFFFFFF, 0xFF1D171B, opacity / 100f)
    val placeholder = c(0x12C95A7A, 0x14FFD6E2)
    val text = c(0xFF1F1418, 0xFFF6EDF0)
    val text2 = c(0xFF6E5A62, 0xFFB9A8AF)
    val accent = c(0xFFA8405F, 0xFFF5BDCB)
    val track = c(0x24782846, 0x29FFE6EE)
    val playBg = text
    val playIcon = c(0xFFFFF8F9, 0xFF110E11)
}

/** 封面背景樣式：一律白字。 */
private object OnArt {
    val text = ColorProvider(Color.White)
    val text2 = ColorProvider(Color.White.copy(alpha = 0.72f))
    val track = ColorProvider(Color.White.copy(alpha = 0.25f))
    val pill = ColorProvider(Color.Black.copy(alpha = 0.4f))
    val playIcon = ColorProvider(Color(0xFF1A1218))
    val fallback = ColorProvider(Color(0xFF1A1218))
}

private val openApp: Action get() = actionStartActivity<MainActivity>()

@Composable
private fun WidgetBody(kind: WidgetKind, s: WidgetSettings, np: NowPlaying?) {
    val art = s.style == WidgetStyle.ART && np != null
    val pal = Palette(s.theme, s.opacity)
    val root = GlanceModifier.fillMaxSize().cornerRadius(android.R.dimen.system_app_widget_background_radius).clickable(openApp)
    if (art) {
        Box(root.background(OnArt.fallback)) {
            np.art?.let { Image(ImageProvider(it), null, GlanceModifier.fillMaxSize(), contentScale = ContentScale.Crop) }
            // 不透明度控制暗角的深淺：0% = 只有封面
            Image(ImageProvider(R.drawable.wg_scrim), null, s.opacity / 100f, GlanceModifier.fillMaxSize(), contentScale = ContentScale.FillBounds)
            ArtContent(kind, s, np)
        }
    } else {
        Box(root.background(pal.bg)) { CardContent(kind, s, np, pal) }
    }
}

// ---------- 卡片 ----------

@Composable
private fun CardContent(kind: WidgetKind, s: WidgetSettings, np: NowPlaying?, pal: Palette) {
    val size = LocalSize.current
    val c = Colors(pal.text, pal.text2, pal.accent, pal.track, pal.playBg, pal.playIcon)
    when (kind) {
        WidgetKind.WIDE -> {
            val cover = minOf(size.height - 20.dp, 64.dp)
            Row(GlanceModifier.fillMaxSize().padding(start = 10.dp, end = 10.dp), verticalAlignment = Alignment.CenterVertically) {
                Cover(np, cover, 16.dp, pal)
                Spacer(GlanceModifier.width(12.dp))
                Column(GlanceModifier.defaultWeight()) { Info(np, c, 15, 12) }
                if (size.width >= 250.dp && np != null) {
                    SmallButton(R.drawable.wg_prev, "上一首", "prev", c.text)
                }
                PlayButton(np, 44.dp, c)
                if (size.width >= 250.dp && np != null) {
                    SmallButton(R.drawable.wg_next, "下一首", "next", c.text)
                }
            }
        }
        WidgetKind.PLAYER -> Column(GlanceModifier.fillMaxSize().padding(14.dp)) {
            val cover = minOf(76.dp, size.height * 0.42f)
            Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Cover(np, cover, 18.dp, pal)
                Spacer(GlanceModifier.width(12.dp))
                Column(GlanceModifier.defaultWeight()) { Info(np, c, 16, 12) }
            }
            Spacer(GlanceModifier.defaultWeight())
            if (s.progress && np?.progress != null) {
                LinearProgressIndicator(np.progress, GlanceModifier.fillMaxWidth().height(4.dp).cornerRadius(2.dp), color = c.accent, backgroundColor = c.track)
                Spacer(GlanceModifier.defaultWeight())
            }
            Controls(np, c, full = size.width >= 200.dp)
        }
        WidgetKind.TALL -> Column(GlanceModifier.fillMaxSize().padding(12.dp)) {
            // 封面盡量大，但要留位置給文字和按鈕
            val cover = minOf(size.width - 24.dp, size.height - 140.dp).coerceAtLeast(48.dp)
            Box(GlanceModifier.fillMaxWidth(), contentAlignment = Alignment.Center) { Cover(np, cover, 18.dp, pal) }
            Spacer(GlanceModifier.height(10.dp))
            Column(GlanceModifier.fillMaxWidth().padding(horizontal = 4.dp)) { Info(np, c, 15, 12) }
            Spacer(GlanceModifier.defaultWeight())
            Controls(np, c, full = false)
        }
    }
}

private class Colors(
    val text: ColorProvider, val text2: ColorProvider, val accent: ColorProvider,
    val track: ColorProvider, val playBg: ColorProvider, val playIcon: ColorProvider,
)

@Composable
private fun Cover(np: NowPlaying?, size: Dp, radius: Dp, pal: Palette) {
    val m = GlanceModifier.size(size).cornerRadius(radius)
    val bitmap = np?.art
    if (bitmap != null) {
        Image(ImageProvider(bitmap), "封面", m, contentScale = ContentScale.Crop)
    } else {
        Box(m.background(pal.placeholder), contentAlignment = Alignment.Center) {
            Image(ImageProvider(R.drawable.wg_album), null, GlanceModifier.size(size * 0.42f), colorFilter = ColorFilter.tint(pal.accent))
        }
    }
}

@Composable
private fun Info(np: NowPlaying?, c: Colors, titleSp: Int, subSp: Int) {
    Text(np?.title ?: "原音", maxLines = 1, style = TextStyle(color = c.text, fontSize = titleSp.sp, fontWeight = FontWeight.Bold))
    Text(np?.artist?.ifEmpty { null } ?: if (np == null) "點一下打開 App" else "", maxLines = 1, style = TextStyle(color = c.text2, fontSize = subSp.sp))
    if (np?.quality != null) {
        Spacer(GlanceModifier.height(3.dp))
        QualityLine(np, c.text2)
    }
}

@Composable
private fun QualityLine(np: NowPlaying, color: ColorProvider) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(GlanceModifier.size(7.dp).cornerRadius(4.dp).background(ColorProvider(np.qualityColor))) {}
        if (np.quality.isNullOrEmpty()) return@Row
        Spacer(GlanceModifier.width(5.dp))
        Text(np.quality, maxLines = 1, style = TextStyle(color = color, fontSize = 10.5.sp, fontFamily = FontFamily.Monospace))
    }
}

@Composable
private fun PlayButton(np: NowPlaying?, size: Dp, c: Colors) {
    Box(
        GlanceModifier.size(size).cornerRadius(size / 2).background(c.playBg).clickable(if (np == null) openApp else cmd("toggle")),
        contentAlignment = Alignment.Center,
    ) {
        Image(
            ImageProvider(if (np?.playing == true) R.drawable.wg_pause else R.drawable.wg_play),
            if (np?.playing == true) "暫停" else "播放",
            GlanceModifier.size(size * 0.45f), colorFilter = ColorFilter.tint(c.playIcon),
        )
    }
}

@Composable
private fun SmallButton(icon: Int, label: String, command: String, tint: ColorProvider, size: Dp = 22.dp) {
    Box(GlanceModifier.size(40.dp).cornerRadius(20.dp).clickable(cmd(command)), contentAlignment = Alignment.Center) {
        Image(ImageProvider(icon), label, GlanceModifier.size(size), colorFilter = ColorFilter.tint(tint))
    }
}

/** 底部控制列；full = 加上隨機與重複。 */
@Composable
private fun Controls(np: NowPlaying?, c: Colors, full: Boolean) {
    Row(GlanceModifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        if (np == null) {
            Spacer(GlanceModifier.defaultWeight()); PlayButton(null, 44.dp, c); Spacer(GlanceModifier.defaultWeight())
            return@Row
        }
        if (full) {
            SmallButton(R.drawable.wg_shuffle, "隨機播放", "shuffle", if (np.shuffle) c.accent else c.text2, 20.dp)
            Gap()
        } else Gap()
        SmallButton(R.drawable.wg_prev, "上一首", "prev", c.text, 24.dp)
        Gap()
        PlayButton(np, 46.dp, c)
        Gap()
        SmallButton(R.drawable.wg_next, "下一首", "next", c.text, 24.dp)
        if (full) {
            Gap()
            SmallButton(
                if (np.repeatMode == Player.REPEAT_MODE_ONE) R.drawable.wg_repeat_one else R.drawable.wg_repeat, "重複播放", "repeat",
                if (np.repeatMode == Player.REPEAT_MODE_OFF) c.text2 else c.accent, 20.dp,
            )
        } else Gap()
    }
}

@Composable
private fun RowScope.Gap() = Spacer(GlanceModifier.defaultWeight())

// ---------- 封面背景 ----------

@Composable
private fun ArtContent(kind: WidgetKind, s: WidgetSettings, np: NowPlaying) {
    val size = LocalSize.current
    val c = Colors(OnArt.text, OnArt.text2, OnArt.text, OnArt.track, OnArt.text, OnArt.playIcon)
    when (kind) {
        WidgetKind.WIDE -> Row(GlanceModifier.fillMaxSize().padding(start = 16.dp, end = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(GlanceModifier.defaultWeight()) { ArtInfo(np, 15, pill = false) }
            if (size.width >= 250.dp) SmallButton(R.drawable.wg_prev, "上一首", "prev", c.text)
            PlayButton(np, 44.dp, c)
            if (size.width >= 250.dp) SmallButton(R.drawable.wg_next, "下一首", "next", c.text)
        }
        else -> Column(GlanceModifier.fillMaxSize().padding(14.dp)) {
            QualityPill(np)
            Spacer(GlanceModifier.defaultWeight())
            ArtInfo(np, if (kind == WidgetKind.TALL) 16 else 17, pill = false)
            if (kind == WidgetKind.PLAYER && s.progress && np.progress != null) {
                Spacer(GlanceModifier.height(10.dp))
                LinearProgressIndicator(np.progress, GlanceModifier.fillMaxWidth().height(4.dp).cornerRadius(2.dp), color = c.text, backgroundColor = c.track)
            }
            Spacer(GlanceModifier.height(8.dp))
            Controls(np, c, full = kind == WidgetKind.PLAYER && size.width >= 200.dp)
        }
    }
}

@Composable
private fun ColumnScope.ArtInfo(np: NowPlaying, titleSp: Int, pill: Boolean) {
    Text(np.title, maxLines = 1, style = TextStyle(color = OnArt.text, fontSize = titleSp.sp, fontWeight = FontWeight.Bold))
    Text(np.artist, maxLines = 1, style = TextStyle(color = OnArt.text2, fontSize = 12.sp))
    if (!pill && np.quality != null && LocalSize.current.height < 100.dp) {
        Spacer(GlanceModifier.height(3.dp))
        QualityLine(np, OnArt.text2)
    }
}

@Composable
private fun QualityPill(np: NowPlaying) {
    if (np.quality == null) return
    Box(GlanceModifier.cornerRadius(11.dp).background(OnArt.pill).padding(horizontal = 9.dp, vertical = 4.dp)) {
        QualityLine(np, OnArt.text)
    }
}
