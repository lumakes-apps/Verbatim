@file:OptIn(androidx.media3.common.util.UnstableApi::class)

package com.lumakes.verbatim.ui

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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.automirrored.rounded.ArrowBackIos
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.RowScope
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.unit.sp
import com.lumakes.verbatim.ui.theme.weight
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.media3.common.Player
import androidx.media3.common.util.Util
import com.lumakes.verbatim.playback.Queue
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.Radius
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
        if (pressed) 0.96f else 1f,
        animationSpec = spring(dampingRatio = 0.55f, stiffness = Spring.StiffnessMediumLow),
        label = "press",
    )
    return this
        .graphicsLayer { scaleX = scale; scaleY = scale }
        .clickable(interactionSource = interaction, indication = null, onClick = onClick)
}

@Composable
fun CoverArt(url: String?, modifier: Modifier = Modifier, corner: Dp = Radius.art, elevation: Dp = 0.dp) {
    val shape = RoundedCornerShape(corner)
    Box(
        modifier
            .then(if (elevation > 0.dp) Modifier.shadow(elevation, shape, clip = false) else Modifier)
            .clip(shape)
            .background(VerbatimTheme.colors.surface),
    ) {
        if (url != null) {
            AsyncImage(model = url, contentDescription = null, contentScale = ContentScale.Crop, modifier = Modifier.matchParentSize())
        }
    }
}

@Composable
fun FormatTag(text: String, modifier: Modifier = Modifier, color: Color = VerbatimTheme.colors.textSecondary) {
    Text(
        text,
        style = VerbatimTheme.type.tag,
        color = color,
        modifier = modifier
            .border(1.dp, color.copy(alpha = 0.55f), RoundedCornerShape(5.dp))
            .padding(horizontal = 6.dp, vertical = 2.dp),
    )
}

@Composable
fun Modifier.glass(hazeState: HazeState, shape: Shape): Modifier {
    val c = VerbatimTheme.colors
    return this
        .shadow(20.dp, shape, clip = false, ambientColor = Color(0x2A5A1A33), spotColor = Color(0x2A5A1A33))
        .clip(shape)
        .hazeEffect(state = hazeState, style = HazeStyle(backgroundColor = c.bg, tints = listOf(HazeTint(c.glass)), blurRadius = 40.dp, noiseFactor = 0f))
        .border(1.dp, if (c.dark) Color(0x1FFFFFFF) else Color(0x99FFFFFF), shape)
}

/** 品質燈號：圓點＋等級名稱，可選加上格式（等寬字）。 */
@Composable
fun QualityBadge(quality: QualityInfo, format: String?, modifier: Modifier = Modifier) {
    val c = VerbatimTheme.colors
    Row(
        modifier.clip(RoundedCornerShape(50)).background(c.surface).border(1.dp, c.separator, RoundedCornerShape(50))
            .padding(horizontal = 12.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Box(Modifier.size(8.dp).clip(CircleShape).background(quality.color))
        Text(quality.title, style = VerbatimTheme.type.caption.weight(700), color = c.textPrimary)
        format?.let { Text(it, style = VerbatimTheme.mono, color = c.textSecondary) }
    }
}

@Composable
fun MiniPlayer(state: PlayerUiState, player: Player, hazeState: HazeState, coverModifier: Modifier = Modifier, onOpen: () -> Unit) {
    val item = state.item ?: return
    val c = VerbatimTheme.colors
    val meta = item.mediaMetadata
    val shape = RoundedCornerShape(22.dp)
    val quality = rememberQuality(state)
    Row(
        Modifier
            .fillMaxWidth()
            .height(64.dp)
            .quietClickable(onOpen)
            .glass(hazeState, shape)
            .padding(start = 9.dp, end = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        CoverArt(meta.artworkUri?.toString(), coverModifier.size(46.dp), corner = 10.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(meta.title?.toString().orEmpty(), style = VerbatimTheme.type.headline.weight(700), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (state.error != null) {
                Text(state.error, style = VerbatimTheme.type.caption, color = c.accent, maxLines = 1, overflow = TextOverflow.Ellipsis)
            } else Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                quality?.let { Box(Modifier.size(7.dp).clip(CircleShape).background(it.color)) }
                Text(meta.artist?.toString().orEmpty(), style = VerbatimTheme.type.caption, color = c.textSecondary,
                    maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                meta.extras?.getString(Queue.EXTRA_FORMAT)?.let { Text(it, style = VerbatimTheme.mono, color = c.textTertiary, maxLines = 1) }
            }
        }
        IconButton(onClick = { Util.handlePlayPauseButtonAction(player) }) {
            Icon(if (state.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, contentDescription = "播放/暫停", tint = c.textPrimary, modifier = Modifier.size(30.dp))
        }
        IconButton(onClick = { player.seekToNext() }) {
            Icon(Icons.Rounded.SkipNext, contentDescription = "下一首", tint = c.textPrimary, modifier = Modifier.size(28.dp))
        }
    }
}

data class TabItem(val route: String, val label: String, val icon: ImageVector)

/** iOS 風格：懸浮的玻璃膠囊分頁列，搜尋是旁邊獨立的圓鈕。 */
@Composable
fun TabBar(tabs: List<TabItem>, current: String?, hazeState: HazeState, searchSelected: Boolean, onSearch: () -> Unit, onSelect: (String) -> Unit) {
    val c = VerbatimTheme.colors
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier
                .weight(1f)
                .height(62.dp)
                .glass(hazeState, RoundedCornerShape(31.dp))
                .padding(5.dp),
        ) {
            tabs.forEach { tab ->
                val selected = tab.route == current && !searchSelected
                Column(
                    Modifier
                        .weight(1f)
                        .fillMaxHeight()
                        .quietClickable { onSelect(tab.route) }
                        .clip(RoundedCornerShape(26.dp))
                        .background(if (selected) c.rowActive else Color.Transparent),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center,
                ) {
                    val tint = if (selected) c.accent else c.textPrimary
                    Icon(tab.icon, contentDescription = tab.label, tint = tint, modifier = Modifier.size(23.dp))
                    Text(tab.label, style = VerbatimTheme.type.caption.weight(if (selected) 700 else 500).copy(fontSize = 10.sp), color = tint)
                }
            }
        }
        Box(
            Modifier.size(62.dp).quietClickable(onSearch).glass(hazeState, CircleShape)
                .background(if (searchSelected) c.rowActive else Color.Transparent),
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.Outlined.Search, "搜尋", tint = if (searchSelected) c.accent else c.textPrimary, modifier = Modifier.size(25.dp)) }
    }
}

/** 頁首右上角的玻璃圓鈕。 */
@Composable
fun GlassIconButton(icon: ImageVector, label: String, tint: Color = VerbatimTheme.colors.textPrimary, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    Box(
        Modifier.size(44.dp).quietClickable(onClick)
            .shadow(10.dp, CircleShape, clip = false, ambientColor = Color(0x1F5A1A33), spotColor = Color(0x1F5A1A33))
            .clip(CircleShape).background(c.glass).border(1.dp, if (c.dark) Color(0x1FFFFFFF) else Color(0x99FFFFFF), CircleShape),
        contentAlignment = Alignment.Center,
    ) { Icon(icon, label, tint = tint, modifier = Modifier.size(21.dp)) }
}

/** iOS 大標題：上面一列右側工具按鈕，下面是大標題。 */
@Composable
fun LargeTitle(title: String, modifier: Modifier = Modifier, actions: @Composable RowScope.() -> Unit = {}) {
    Column(modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().height(48.dp), horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.End), verticalAlignment = Alignment.CenterVertically, content = actions)
        Text(title, style = VerbatimTheme.type.largeTitle, color = VerbatimTheme.colors.textPrimary, modifier = Modifier.padding(top = 4.dp, bottom = 8.dp))
    }
}

/** 子頁面的頁首：左邊返回圓鈕、中間小標題、右邊工具。 */
@Composable
fun SubpageBar(title: String = "", onBack: () -> Unit, actions: @Composable RowScope.() -> Unit = {}) {
    Row(Modifier.fillMaxWidth().height(56.dp), verticalAlignment = Alignment.CenterVertically) {
        GlassIconButton(Icons.AutoMirrored.Rounded.ArrowBackIos, "返回", onClick = onBack)
        Text(title, style = VerbatimTheme.type.headline.weight(700), color = VerbatimTheme.colors.textPrimary,
            modifier = Modifier.weight(1f).padding(horizontal = 12.dp), textAlign = androidx.compose.ui.text.style.TextAlign.Center, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Row(Modifier.width(98.dp), horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.End), content = actions)
    }
}

/** 篩選膠囊（全部、最近加入…）。 */
@Composable
fun FilterChip(label: String, selected: Boolean, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    Row(
        Modifier.quietClickable(onClick).clip(RoundedCornerShape(50))
            .background(if (selected) c.rowActive else Color.Transparent)
            .border(1.dp, if (selected) Color.Transparent else c.separator, RoundedCornerShape(50))
            .padding(horizontal = 14.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (selected) Icon(Icons.Rounded.Check, null, tint = c.accent, modifier = Modifier.size(15.dp))
        Text(label, style = VerbatimTheme.type.caption.weight(if (selected) 700 else 500).copy(fontSize = 13.sp), color = if (selected) c.accent else c.textSecondary)
    }
}

fun formatDuration(seconds: Long): String = "%d:%02d".format(seconds / 60, seconds % 60)

@Composable
fun PlayButton(label: String, icon: ImageVector, modifier: Modifier, primary: Boolean = false, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    val fg = if (primary) c.onAccent else c.accent
    Row(
        modifier.height(48.dp).quietClickable(onClick).clip(RoundedCornerShape(50)).background(if (primary) c.accent else c.rowActive),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = fg, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(6.dp))
        Text(label, style = VerbatimTheme.type.headline.weight(700), color = fg)
    }
}

/** 例：4 小時 21 分、37 分 */
fun formatLongDuration(seconds: Int): String {
    val h = seconds / 3600
    val m = (seconds % 3600) / 60
    return if (h > 0) "$h 小時 $m 分" else "$m 分"
}
