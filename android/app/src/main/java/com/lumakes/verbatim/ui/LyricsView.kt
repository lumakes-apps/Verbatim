package com.lumakes.verbatim.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.animateScrollBy
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.media3.common.Player
import com.lumakes.verbatim.data.Lyrics
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.OnArt
import kotlinx.coroutines.delay

/** 歌詞的三種狀態：載入中、沒有歌詞、有歌詞。 */
sealed interface LyricsState {
    data object Loading : LyricsState
    data object None : LyricsState
    data class Loaded(val lyrics: Lyrics) : LyricsState
}

@Composable
fun LyricsView(state: LyricsState, player: Player, source: String, modifier: Modifier = Modifier) {
    when (state) {
        LyricsState.Loading -> Message("載入歌詞中…", modifier)
        LyricsState.None -> Message("這首歌沒有歌詞", modifier)
        is LyricsState.Loaded -> SyncedLyrics(state.lyrics, player, source, modifier)
    }
}

@Composable
private fun Message(text: String, modifier: Modifier) {
    Box(modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Text(text, style = VerbatimTheme.type.body, color = OnArt.dim)
    }
}

@Composable
private fun SyncedLyrics(lyrics: Lyrics, player: Player, source: String, modifier: Modifier) {
    // 歌詞需要比進度條更細的更新頻率，這裡自己每 100 ms 讀一次位置。
    // 只在「目前這行」換了的時候才重組，不讓整個歌詞每 100 ms 重排一次。
    var position by remember { mutableLongStateOf(player.currentPosition) }
    LaunchedEffect(player) {
        while (true) {
            position = player.currentPosition
            delay(100)
        }
    }
    // 提早換行：動畫要跑 LYRIC_MS，提早這麼多開始，動畫「跑完」的時候剛好是這句的時間點。
    // 另外補上每 100 ms 才讀一次位置造成的平均延遲。
    val current by remember(lyrics) { derivedStateOf { lyrics.indexAt(position + LYRIC_LEAD_MS) } }
    val listState = rememberLazyListState()
    val density = LocalDensity.current
    LaunchedEffect(current) {
        // 使用者正在手動捲動時不搶
        if (current < 0 || listState.isScrollInProgress) return@LaunchedEffect
        val info = listState.layoutInfo
        val viewport = info.viewportSize.height.toFloat()
        // 以「這句的中心」對齊：矮的區域（橫向）接近中間，高的區域（直向）在上方三分之一
        val ratio = if (with(density) { viewport.toDp() } < 440.dp) 0.42f else 0.33f
        val target = info.visibleItemsInfo.firstOrNull { it.index == current }
        if (target == null) {
            // 不在畫面上（剛打開或跳很遠）：直接定位，不做長距離捲動（行高先用單行估計）
            val estimate = with(density) { 66.dp.toPx() }
            listState.scrollToItem(current, -(viewport * ratio - estimate / 2).toInt())
        } else {
            // 跟字級、顏色變化用同一條曲線、同樣長度，整體才會一起動
            val desiredTop = viewport * ratio - target.size / 2f
            listState.animateScrollBy(target.offset - desiredTop, LYRIC_TWEEN)
        }
    }
    // 跟 Mac 版一樣：每行都以最大字級排版，目前這行原尺寸，其他行縮小（從左邊縮，不會左右跳）
    // 設計稿：目前這行 32 / 800，其他行 26（= 0.8125 倍）、25% 不透明
    val lineStyle = VerbatimTheme.type.title.copy(fontSize = 32.sp, lineHeight = 40.sp, letterSpacing = (-0.4).sp)
    val translationStyle = VerbatimTheme.type.title.copy(fontSize = 22.sp, lineHeight = 29.sp, letterSpacing = 0.sp)
    LazyColumn(modifier.fadingEdges(), state = listState, contentPadding = PaddingValues(top = 28.dp, bottom = 240.dp)) {
        itemsIndexed(lyrics.lines) { i, line ->
            val target = when {
                !lyrics.synced -> OnArt.primary.copy(alpha = 0.85f)
                i == current -> OnArt.primary
                else -> OnArt.primary.copy(alpha = 0.25f)
            }
            val color by animateColorAsState(target, tween(LYRIC_MS, easing = FastOutSlowInEasing), label = "lyric")
            val scale by animateFloatAsState(if (!lyrics.synced || i == current) 1f else 0.8125f, LYRIC_TWEEN, label = "lyricScale")
            Column(
                Modifier
                    .fillMaxWidth()
                    .graphicsLayer { scaleX = scale; scaleY = scale; transformOrigin = androidx.compose.ui.graphics.TransformOrigin(0f, 0.5f) }
                    .then(
                        // 點一句就跳到那一句的時間點
                        if (lyrics.synced && line.startMs != null) Modifier.quietClickable {
                            player.seekTo((line.startMs - lyrics.offsetMs).coerceAtLeast(0))
                        } else Modifier,
                    )
                    .padding(vertical = 13.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(line.text.ifBlank { "♪" }, style = lineStyle, color = color)
                // 翻譯：跟原文一起亮，字小一號
                line.translations.filter { it.isNotBlank() }.forEach { Text(it, style = translationStyle, color = color) }
            }
        }
        item {
            Row(Modifier.padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Symbol(Sym.sync, 14.dp, tint = OnArt.faint)
                Text((if (lyrics.synced) "同步歌詞" else "歌詞") + " · 來自 $source", style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = OnArt.faint)
            }
        }
    }
}

private const val LYRIC_MS = 550
private const val LYRIC_LEAD_MS = LYRIC_MS + 50L
private val LYRIC_TWEEN = tween<Float>(LYRIC_MS, easing = FastOutSlowInEasing)

/** 上下邊緣淡出，捲動中的歌詞不會硬切在標題列或控制列下方。 */
private fun Modifier.fadingEdges(): Modifier = this
    .graphicsLayer(compositingStrategy = CompositingStrategy.Offscreen)
    .drawWithContent {
        drawContent()
        drawRect(
            Brush.verticalGradient(0f to Color.Transparent, 0.12f to Color.Black, 0.82f to Color.Black, 1f to Color.Transparent),
            blendMode = BlendMode.DstIn,
        )
    }
