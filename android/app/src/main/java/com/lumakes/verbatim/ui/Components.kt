@file:OptIn(androidx.media3.common.util.UnstableApi::class)

package com.lumakes.verbatim.ui

import androidx.compose.runtime.key
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.RowScope
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.sp
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.statusBars
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import com.lumakes.verbatim.ui.theme.Tokens
import com.lumakes.verbatim.ui.theme.weight
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.offset
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.media3.common.Player
import androidx.media3.common.util.Util
import com.lumakes.verbatim.playback.Queue
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import coil3.compose.AsyncImage
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.HazeStyle
import dev.chrisbanes.haze.HazeTint
import dev.chrisbanes.haze.hazeEffect

/**
 * 不用 Material 的漣漪，改成按下時輕微縮小、放開時彈回（設計稿：彈簧動畫）。
 * 縮放只影響寫在它後面的修飾，所以有背景的元件要把它放在 background / clip 前面。
 */
@Composable
fun Modifier.quietClickable(onClick: () -> Unit): Modifier {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale by animateFloatAsState(
        if (pressed) Tokens.Effect.pressedScale else 1f,
        animationSpec = spring(dampingRatio = 0.55f, stiffness = Spring.StiffnessMediumLow),
        label = "press",
    )
    return this
        .graphicsLayer { scaleX = scale; scaleY = scale }
        .clickable(interactionSource = interaction, indication = null, onClick = onClick)
}

/** 封面圓角：邊長 / 6，夾在 4–16（tokens.json radius.cover）。依實際大小算，動畫縮放時也跟著變。 */
object CoverShape : Shape {
    override fun createOutline(size: androidx.compose.ui.geometry.Size, layoutDirection: androidx.compose.ui.unit.LayoutDirection, density: androidx.compose.ui.unit.Density): androidx.compose.ui.graphics.Outline {
        val r = with(density) { Tokens.Radius.cover(size.minDimension.toDp().value).dp.toPx() }
        return androidx.compose.ui.graphics.Outline.Rounded(
            androidx.compose.ui.geometry.RoundRect(0f, 0f, size.width, size.height, androidx.compose.ui.geometry.CornerRadius(r)),
        )
    }
}

/** 小卡片、按鈕等元件的圓角（tokens.json radius）。 */
object Corner {
    val tag = RoundedCornerShape(Tokens.Radius.tag.dp)
    val control = RoundedCornerShape(Tokens.Radius.control.dp)
    /** 分段選擇器裡的選項：外框 control − 內距 4 */
    val segment = RoundedCornerShape((Tokens.Radius.control - 4).dp)
    val card = RoundedCornerShape(Tokens.Radius.card.dp)
    val sheet = RoundedCornerShape(topStart = Tokens.Radius.sheet.dp, topEnd = Tokens.Radius.sheet.dp)
}

@Composable
fun CoverArt(url: String?, modifier: Modifier = Modifier, shape: Shape = CoverShape, elevation: Dp = 0.dp) {
    Box(
        modifier
            .then(if (elevation > 0.dp) Modifier.shadow(elevation, shape, clip = false) else Modifier)
            .clip(shape)
            .background(VerbatimTheme.colors.field),
    ) {
        if (url != null) {
            // 「重新整理封面與歌詞」之後網址一樣也要重新載入
            key(CoverCache.revision) {
                AsyncImage(model = url, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.matchParentSize())
            }
        }
    }
}


/**
 * 設計稿的玻璃：glass-tint 底色＋背景模糊、glass-rim 細邊、#1F201417 陰影（text 色 12%）。
 * hazeState 為 null 時（沒有可模糊的背景）只畫底色。
 */
@Composable
fun Modifier.glass(hazeState: HazeState?, shape: Shape, shadow: Dp = Tokens.Effect.float.dp): Modifier {
    val c = VerbatimTheme.colors
    val shadowColor = if (c.dark) Color(0x66000000) else Color(0x1F201417)
    return this
        .shadow(shadow, shape, clip = false, ambientColor = shadowColor, spotColor = shadowColor)
        .clip(shape)
        .then(
            if (hazeState != null) Modifier.hazeEffect(state = hazeState, style = HazeStyle(backgroundColor = c.bg, tints = listOf(HazeTint(c.glass)), blurRadius = Tokens.Effect.blur.dp, noiseFactor = 0f))
            else Modifier.background(c.glass),
        )
        .border(1.dp, c.glassRim, shape)
}

/** 歌曲列右側的格式：編碼一行、規格一行，靠右對齊（FLAC / 24/192）。沒有規格（例如只有 FLAC）就只有一行。 */
@Composable
fun FormatStack(label: String, modifier: Modifier = Modifier) {
    val c = VerbatimTheme.colors
    val style = VerbatimTheme.mono.copy(lineHeight = 13.sp, textAlign = TextAlign.End)
    Column(modifier, horizontalAlignment = Alignment.End) {
        Text(label.substringBefore(' '), style = style, color = c.textTertiary, maxLines = 1)
        label.substringAfter(' ', "").takeIf { it.isNotEmpty() }?.let { Text(it, style = style, color = c.textTertiary, maxLines = 1) }
    }
}

/**
 * 品質燈：圓點顏色就是等級。大小用 Tokens.Dot（8／10／14）。
 * 中、大燈代表「正在播放這首」時發光（glow = true）；小燈一律不發光（光暈會糊到旁邊的字）；列表、說明、訊號路徑節點是純色。
 */
@Composable
fun QualityDot(color: Color, size: Int = Tokens.Dot.small, glow: Boolean = false, modifier: Modifier = Modifier) {
    Box(
        modifier.size(size.dp).then(
            if (glow && size > Tokens.Dot.small) Modifier.drawBehind {
                val r = this.size.minDimension / 2 * 2.6f
                drawCircle(androidx.compose.ui.graphics.Brush.radialGradient(listOf(color.copy(alpha = 0.55f), Color.Transparent), center, r), r)
            } else Modifier
        ).clip(CircleShape).background(color)
    )
}

/** 品質燈號：發光的中燈＋格式，沒有底色（光暈才不會被框住）；只用顏色表示等級，名稱留給讀屏。 */
@Composable
fun QualityBadge(quality: QualityInfo, format: String?, modifier: Modifier = Modifier) {
    val c = VerbatimTheme.colors
    Row(
        modifier.semantics { contentDescription = quality.title }.padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        QualityDot(quality.color, Tokens.Dot.medium, glow = true)
        format?.let { Text(it, style = VerbatimTheme.mono, color = c.textSecondary) }
    }
}

/** 迷你播放列（設計稿 Mini Player）：左右各留 16，膠囊形玻璃卡片、內距 6。 */
@Composable
fun MiniPlayer(state: PlayerUiState, player: Player, hazeState: HazeState, coverModifier: Modifier = Modifier, onOpen: () -> Unit) {
    val item = state.item ?: return
    val c = VerbatimTheme.colors
    val meta = item.mediaMetadata
    val quality = rememberQuality(state)
    Row(
        Modifier
            .fillMaxWidth()
            .quietClickable(onOpen)
            .glass(hazeState, RoundedCornerShape(50)) // 膠囊形
            .padding(6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        CoverArt(meta.artworkUri?.toString(), coverModifier.size(44.dp), shape = CircleShape) // 膠囊外框裡的圓形封面：同心
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(meta.title?.toString().orEmpty(), style = VerbatimTheme.type.headline.weight(700), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (state.error != null) {
                Text(state.error, style = VerbatimTheme.type.caption, color = c.accent, maxLines = 1, overflow = TextOverflow.Ellipsis)
            } else Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                quality?.let { QualityDot(it.color) }
                Text(meta.artist?.toString().orEmpty(), style = VerbatimTheme.type.caption, color = c.textSecondary,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                meta.extras?.getString(Queue.EXTRA_FORMAT)?.let { Text(it, style = VerbatimTheme.mono, color = c.textTertiary, maxLines = 1) }
            }
        }
        // 播放、下一首當成一組，中間不留間距：圖示之間約 27、下一首到右緣約 21，兩者接近才不會覺得下一首貼邊。
        // 下一首是 44 圓、圓心對準右端半圓的圓心，跟左邊封面對稱。
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(40.dp).clip(CircleShape).clickable { Util.handlePlayPauseButtonAction(player) }, contentAlignment = Alignment.Center) {
                Symbol(if (state.isPlaying) Sym.pause else Sym.playArrow, IconSize.toolbar, filled = true, contentDescription = "播放/暫停")
            }
            Box(Modifier.size(44.dp).clip(CircleShape).clickable { player.seekToNext() }, contentAlignment = Alignment.Center) {
                Symbol(Sym.skipNext, IconSize.row, filled = true, contentDescription = "下一首")
            }
        }
    }
}

data class TabItem(val route: String, val label: String, val icon: String)

/** 懸浮的玻璃膠囊分頁列（設計稿 Navigation Bar），搜尋是旁邊獨立的 62 圓鈕。 */
@Composable
fun TabBar(tabs: List<TabItem>, current: String?, hazeState: HazeState, searchSelected: Boolean, onSearch: () -> Unit, onSelect: (String) -> Unit) {
    val c = VerbatimTheme.colors
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier
                .weight(1f)
                .height(62.dp)
                .glass(hazeState, CircleShape)
                .padding(4.dp),
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            tabs.forEach { tab ->
                val selected = tab.route == current && !searchSelected
                Column(
                    Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .quietClickable { onSelect(tab.route) }
                        .clip(CircleShape)
                        .background(if (selected) c.rowActive else Color.Transparent)
                        .padding(vertical = 6.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically),
                ) {
                    val tint = if (selected) c.accent else c.textPrimary
                    Symbol(tab.icon, IconSize.toolbar, tint = tint, filled = selected, contentDescription = tab.label)
                    Text(tab.label, style = VerbatimTheme.type.caption.weight(if (selected) 700 else 500).copy(fontSize = 10.sp, lineHeight = 13.sp), color = tint, maxLines = 1)
                }
            }
        }
        Box(
            Modifier.size(62.dp).quietClickable(onSearch).then(
                if (searchSelected) Modifier.shadow(Tokens.Effect.float.dp, CircleShape, clip = false).clip(CircleShape).background(c.primaryFill)
                else Modifier.glass(hazeState, CircleShape),
            ),
            contentAlignment = Alignment.Center,
        ) { Symbol(Sym.search, IconSize.toolbar, tint = if (searchSelected) c.onPrimary else c.textPrimary, contentDescription = "搜尋") }
    }
}

/** 手機橫放（畫面很矮）時為 true：導覽改到左側、內頁改成兩欄。 */
val LocalWide = androidx.compose.runtime.staticCompositionLocalOf { false }

/** 橫向的左側導覽（設計稿 L4–L6 Nav Rail）：直立的玻璃膠囊放分頁，下面獨立一顆搜尋。 */
@Composable
fun NavRail(tabs: List<TabItem>, current: String?, hazeState: HazeState, searchSelected: Boolean, onSearch: () -> Unit, onSelect: (String) -> Unit) {
    val c = VerbatimTheme.colors
    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Column(Modifier.width(64.dp).glass(hazeState, CircleShape).padding(4.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            tabs.forEach { tab ->
                val selected = tab.route == current && !searchSelected
                Column(
                    Modifier.size(56.dp).quietClickable { onSelect(tab.route) }.clip(RoundedCornerShape(24.dp))
                        .background(if (selected) c.rowActive else Color.Transparent),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(2.dp, Alignment.CenterVertically),
                ) {
                    val tint = if (selected) c.accent else c.textPrimary
                    Symbol(tab.icon, IconSize.toolbar, tint = tint, filled = selected, contentDescription = tab.label)
                    Text(tab.label, style = VerbatimTheme.type.caption.weight(if (selected) 700 else 500).copy(fontSize = 10.sp, lineHeight = 13.sp), color = tint, maxLines = 1)
                }
            }
        }
        Box(
            Modifier.size(56.dp).quietClickable(onSearch).then(
                if (searchSelected) Modifier.shadow(Tokens.Effect.float.dp, CircleShape, clip = false).clip(CircleShape).background(c.primaryFill)
                else Modifier.glass(hazeState, CircleShape),
            ),
            contentAlignment = Alignment.Center,
        ) { Symbol(Sym.search, IconSize.toolbar, tint = if (searchSelected) c.onPrimary else c.textPrimary, contentDescription = "搜尋") }
    }
}

/** 頁首的玻璃圓鈕（44，圖示 toolbar）。 */
@Composable
fun GlassIconButton(icon: String, label: String, tint: Color = VerbatimTheme.colors.textPrimary, size: Dp = IconSize.toolbar, onClick: () -> Unit) {
    Box(
        Modifier.size(44.dp).quietClickable(onClick).glass(null, CircleShape),
        contentAlignment = Alignment.Center,
    ) { Symbol(icon, size, tint = tint, contentDescription = label) }
}

/** 好幾個動作併在一起的玻璃膠囊（設計稿 Detail Top Actions）。 */
@Composable
fun GlassActions(actions: List<Triple<String, String, () -> Unit>>, content: @Composable RowScope.() -> Unit = {}) {
    Row(
        Modifier.height(44.dp).glass(null, CircleShape).padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        content()
        actions.forEach { (icon, label, onClick) ->
            Box(Modifier.size(44.dp).clip(CircleShape).clickable(onClick = onClick), contentAlignment = Alignment.Center) {
                Symbol(icon, IconSize.toolbar, contentDescription = label)
            }
        }
    }
}

/** 主分頁的頁首：上面 44 高的工具列（按鈕靠右），下面 34 / 800 的大標題，間距 4。 */
@Composable
fun LargeTitle(title: String, modifier: Modifier = Modifier, actions: @Composable RowScope.() -> Unit = {}) {
    // 橫向：高度很珍貴，標題縮成 26 跟工具放同一行（設計稿 L5、L6）
    if (LocalWide.current) {
        Row(modifier.fillMaxWidth().height(52.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, style = VerbatimTheme.type.title.copy(lineHeight = 32.sp),
                color = VerbatimTheme.colors.textPrimary, modifier = Modifier.weight(1f))
            actions()
        }
        return
    }
    Column(modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(Modifier.fillMaxWidth().height(44.dp), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End), verticalAlignment = Alignment.CenterVertically, content = actions)
        Text(title, style = VerbatimTheme.type.largeTitle.copy(lineHeight = 42.sp), color = VerbatimTheme.colors.textPrimary)
    }
}

/** 子頁面的工具列（52 高）：左邊返回圓鈕、右邊工具。 */
@Composable
fun SubpageBar(onBack: () -> Unit, modifier: Modifier = Modifier, actions: @Composable RowScope.() -> Unit = {}) {
    Row(modifier.fillMaxWidth().height(52.dp), verticalAlignment = Alignment.CenterVertically) {
        GlassIconButton(Sym.arrowBackIosNew, "返回", size = IconSize.toolbar, onClick = onBack)
        Spacer(Modifier.weight(1f))
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically, content = actions)
    }
}

/** 設定類子頁的頁首：返回鈕在工具列，下面是大標題（設計稿 15b、16…）。 */
@Composable
fun SubpageTitle(title: String, onBack: () -> Unit, actions: @Composable RowScope.() -> Unit = {}) {
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(Modifier.fillMaxWidth().height(44.dp), verticalAlignment = Alignment.CenterVertically) {
            GlassIconButton(Sym.arrowBackIosNew, "返回", size = IconSize.toolbar, onClick = onBack)
            Spacer(Modifier.weight(1f))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), content = actions)
        }
        Text(title, style = VerbatimTheme.type.largeTitle.copy(lineHeight = 42.sp), color = VerbatimTheme.colors.textPrimary)
    }
}

/** 篩選膠囊（34 高）：選中是 primary-fill 底＋勾勾，沒選是 line 細框。 */
@Composable
fun FilterChip(label: String, selected: Boolean, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    Row(
        Modifier.height(34.dp).quietClickable(onClick).clip(CircleShape)
            .background(if (selected) c.primaryFill else Color.Transparent)
            .border(1.dp, if (selected) Color.Transparent else c.separator, CircleShape)
            .padding(horizontal = 14.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (selected) Symbol(Sym.check, IconSize.inline, tint = c.onPrimary)
        Text(label, style = VerbatimTheme.type.callout.weight(if (selected) 700 else 500), color = if (selected) c.onPrimary else c.textSecondary)
    }
}

/** 區塊標題（20 / 800），可點時右邊接一個小箭頭，最右邊放說明。 */
@Composable
fun SectionHeader(title: String, modifier: Modifier = Modifier, meta: String? = null, size: Int = 20, onClick: (() -> Unit)? = null) {
    val c = VerbatimTheme.colors
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Row(
            if (onClick != null) Modifier.quietClickable(onClick) else Modifier,
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(title, style = VerbatimTheme.type.sectionTitle.copy(fontSize = size.sp), color = c.textPrimary)
            if (onClick != null) Symbol(Sym.chevronRight, IconSize.row, tint = c.textTertiary)
        }
        Spacer(Modifier.weight(1f))
        meta?.let { Text(it, style = VerbatimTheme.type.caption, color = c.textTertiary) }
    }
}

fun formatDuration(seconds: Long): String = "%d:%02d".format(seconds / 60, seconds % 60)

/**
 * 主要／次要按鈕（設計系統方案 B）：主要是 accent 實心＋onAccent 字，次要是 field 底＋accent 字；膠囊形，高度 ControlHeight.button。
 * 停用時是 field 底＋淡字。
 */
@Composable
fun VerbatimButton(label: String, modifier: Modifier = Modifier, icon: String? = null, primary: Boolean = true, enabled: Boolean = true, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    val bg = if (!enabled) c.field else if (primary) c.accent else c.field
    val fg = if (!enabled) c.textTertiary else if (primary) c.onAccent else c.accent
    Row(
        modifier.height(Tokens.ControlHeight.button.dp).clip(CircleShape).background(bg)
            .then(if (enabled) Modifier.quietClickable(onClick) else Modifier),
        horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) {
            // 圖示跟 15sp 的字一樣高：實心播放鍵 18dp（三角形約 15dp 高），線條圖示 20dp。
            // Phosphor 的播放三角形在框裡偏右（為了放在圓鈕裡看起來置中），這裡往左拉回，跟文字的間距才會一致。
            val play = icon == Sym.playArrow
            val size = if (play) 18.dp else 20.dp
            Symbol(icon, size, tint = fg, filled = play, modifier = Modifier.offset(x = if (play) -size * 24f / 256f else 0.dp))
        }
        Text(label, style = VerbatimTheme.type.headline.weight(700), color = fg)
    }
}

/** 播放／隨機：播放是主要按鈕，隨機是次要按鈕。 */
@Composable
fun PlayButton(label: String, icon: String, modifier: Modifier, primary: Boolean = false, onClick: () -> Unit) =
    VerbatimButton(label, modifier, icon = icon, primary = primary, onClick = onClick)

/** 分段選擇器（設計系統方案 A）：field 底，選中的是 surfaceRaised＋細陰影、粗體；fill 時各選項等寬撐滿，否則依文字寬。 */
@Composable
fun <T> Segmented(
    options: List<Pair<T, String>>, selected: T, modifier: Modifier = Modifier,
    enabled: Boolean = true, fill: Boolean = true, onSelect: (T) -> Unit,
) {
    val c = VerbatimTheme.colors
    Row(modifier.clip(Corner.control).background(c.field).padding(4.dp), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        options.forEach { (value, label) ->
            val on = value == selected
            Box(
                (if (fill) Modifier.weight(1f) else Modifier).height(Tokens.ControlHeight.segment.dp)
                    .then(if (on) Modifier.shadow(Tokens.Effect.fine.dp, Corner.segment) else Modifier)
                    .clip(Corner.segment)
                    .background(if (on) c.surfaceRaised else Color.Transparent)
                    .then(if (enabled) Modifier.quietClickable { onSelect(value) } else Modifier)
                    .then(if (fill) Modifier else Modifier.padding(horizontal = 12.dp)),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    label, style = VerbatimTheme.type.callout.weight(if (on) 700 else 500), maxLines = 1,
                    color = if (!enabled) c.textTertiary else if (on) c.textPrimary else c.textSecondary,
                )
            }
        }
    }
}

/** 例：4 小時 21 分、37 分鐘 */
fun formatLongDuration(seconds: Int): String {
    val h = seconds / 3600
    val m = (seconds % 3600) / 60
    return if (h > 0) "$h 小時 $m 分" else "$m 分鐘"
}

/** 右側 A–Z 索引（9 / 700，目前字母用 accent）。手指按住滑動時跟著跳。 */
@Composable
fun AlphabetIndex(letters: List<String>, current: String?, modifier: Modifier = Modifier, onLetter: (String) -> Unit) {
    val c = VerbatimTheme.colors
    var height by remember { androidx.compose.runtime.mutableIntStateOf(1) }
    fun pick(y: Float) {
        val i = (y / height * letters.size).toInt().coerceIn(0, letters.lastIndex)
        onLetter(letters[i])
    }
    Column(
        modifier
            .padding(vertical = 6.dp)
            .onHeight { height = it }
            .pointerInput(letters) {
                detectVerticalDragGestures(onDragStart = { pick(it.y) }) { change, _ -> pick(change.position.y) }
            }
            .pointerInput(letters) { detectTapGestures { pick(it.y) } },
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        letters.forEach { l ->
            Text(l, style = VerbatimTheme.type.caption.weight(700).copy(fontSize = 9.sp, lineHeight = 11.sp),
                color = if (l == current) c.accent else c.textTertiary, modifier = Modifier.width(16.dp), textAlign = TextAlign.Center)
        }
    }
}

private fun Modifier.onHeight(onHeight: (Int) -> Unit) = onSizeChanged { onHeight(it.height.coerceAtLeast(1)) }

/** 頁面最上方要讓出的狀態列高度。 */
@Composable
fun statusBarTop(): Dp = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()

/** 列表的分隔線（line 色、1px）。 */
@Composable
fun Divider(modifier: Modifier = Modifier) {
    Box(modifier.fillMaxWidth().height(1.dp).background(VerbatimTheme.colors.separator))
}
