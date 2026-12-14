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
fun Modifier.glass(hazeState: HazeState, shape: RoundedCornerShape): Modifier {
    val c = VerbatimTheme.colors
    return this
        .shadow(18.dp, shape, clip = false, ambientColor = Color(0x22000000), spotColor = Color(0x22000000))
        .clip(shape)
        .hazeEffect(state = hazeState, style = HazeStyle(backgroundColor = c.bg, tints = listOf(HazeTint(c.glass)), blurRadius = 24.dp, noiseFactor = 0f))
        .border(1.dp, Color(0x33FFFFFF), shape)
}

@Composable
fun MiniPlayer(state: PlayerUiState, player: Player, hazeState: HazeState, coverModifier: Modifier = Modifier, onOpen: () -> Unit) {
    val item = state.item ?: return
    val c = VerbatimTheme.colors
    val meta = item.mediaMetadata
    val shape = RoundedCornerShape(16.dp)
    Row(
        Modifier
            .fillMaxWidth()
            .height(60.dp)
            .quietClickable(onOpen)
            .glass(hazeState, shape)
            .padding(8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        CoverArt(meta.artworkUri?.toString(), coverModifier.size(44.dp), corner = 8.dp)
        Column(Modifier.weight(1f)) {
            Text(meta.title?.toString().orEmpty(), style = VerbatimTheme.type.headline, color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            val format = meta.extras?.getString(Queue.EXTRA_FORMAT)
            Text(
                state.error ?: listOfNotNull(meta.artist?.toString(), format).joinToString(" · "),
                style = VerbatimTheme.type.caption, color = if (state.error != null) c.accent else c.textSecondary,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
        }
        IconButton(onClick = { Util.handlePlayPauseButtonAction(player) }) {
            Icon(if (state.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, contentDescription = "播放/暫停", tint = c.textPrimary)
        }
        IconButton(onClick = { player.seekToNext() }) {
            Icon(Icons.Rounded.SkipNext, contentDescription = "下一首", tint = c.textPrimary)
        }
    }
}

data class TabItem(val route: String, val label: String, val icon: ImageVector)

@Composable
fun TabBar(tabs: List<TabItem>, current: String?, hazeState: HazeState, onSelect: (String) -> Unit) {
    val c = VerbatimTheme.colors
    val shape = RoundedCornerShape(29.dp)
    Row(
        Modifier
            .fillMaxWidth()
            .height(58.dp)
            .glass(hazeState, shape)
            .padding(6.dp),
    ) {
        tabs.forEach { tab ->
            val selected = tab.route == current
            Column(
                Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .quietClickable { onSelect(tab.route) }
                    .clip(RoundedCornerShape(23.dp))
                    .background(if (selected) c.accentSoft else Color.Transparent),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.Center,
            ) {
                val tint = if (selected) c.accent else c.textSecondary
                Icon(tab.icon, contentDescription = tab.label, tint = tint, modifier = Modifier.size(21.dp))
                Text(tab.label, style = VerbatimTheme.type.caption.copy(fontSize = VerbatimTheme.type.tag.fontSize), color = tint)
            }
        }
    }
}

fun formatDuration(seconds: Long): String = "%d:%02d".format(seconds / 60, seconds % 60)

@Composable
fun PlayButton(label: String, icon: ImageVector, modifier: Modifier, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    Row(
        modifier.height(44.dp).quietClickable(onClick).clip(RoundedCornerShape(12.dp)).background(c.surface),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, null, tint = c.accent, modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(6.dp))
        Text(label, style = VerbatimTheme.type.headline, color = c.accent)
    }
}

/** 例：4 小時 21 分、37 分 */
fun formatLongDuration(seconds: Int): String {
    val h = seconds / 3600
    val m = (seconds % 3600) / 60
    return if (h > 0) "$h 小時 $m 分" else "$m 分"
}
