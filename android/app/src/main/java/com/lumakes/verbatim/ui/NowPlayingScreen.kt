@file:OptIn(androidx.media3.common.util.UnstableApi::class)

package com.lumakes.verbatim.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.layout
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.platform.LocalContext
import coil3.request.ImageRequest
import coil3.size.Size as CoilSize
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.lerp
import androidx.compose.ui.util.lerp
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlin.math.roundToInt
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Lyrics
import androidx.compose.material.icons.rounded.Repeat
import androidx.compose.material.icons.rounded.RepeatOne
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material.icons.automirrored.rounded.QueueMusic
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.SkipNext
import androidx.compose.material.icons.rounded.SkipPrevious
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.outlined.Lyrics
import androidx.compose.material.icons.outlined.Route
import androidx.compose.material.icons.outlined.Laptop
import androidx.compose.material.icons.outlined.Speaker
import androidx.compose.material.icons.automirrored.outlined.QueueMusic
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.TextButton
import com.lumakes.verbatim.playback.RemoteMacPlayer
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.media3.common.MimeTypes
import androidx.media3.common.Player
import androidx.media3.common.util.Util
import com.lumakes.verbatim.data.Lyrics
import com.lumakes.verbatim.playback.BitExactEvaluator
import com.lumakes.verbatim.playback.OutputSnapshot
import com.lumakes.verbatim.playback.PlayerHolder
import com.lumakes.verbatim.playback.Queue
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.OnArt
import com.lumakes.verbatim.ui.theme.weight
import coil3.compose.AsyncImage

@Composable
fun NowPlayingScreen(
    state: PlayerUiState,
    player: Player,
    loadLyrics: suspend (String) -> Lyrics?,
    remoteName: String? = null,
    coverModifier: Modifier = Modifier,
    onClose: () -> Unit,
) {
    val c = VerbatimTheme.colors
    val meta = state.item?.mediaMetadata
    val art = meta?.artworkUri?.toString()
    val snapshot by PlayerHolder.inspector.snapshot.collectAsStateWithLifecycle()
    val quality = rememberQuality(state)
    var dragTotal by remember { mutableFloatStateOf(0f) }
    var panel by rememberSaveable { mutableStateOf(NowPlayingPanel.COVER) }
    var showRoute by remember { mutableStateOf(false) }
    val mediaId = state.item?.mediaId
    val lyricsState by produceState<LyricsState>(LyricsState.Loading, mediaId) {
        value = LyricsState.Loading
        value = mediaId?.let { runCatching { loadLyrics(it) }.getOrNull() }?.let { LyricsState.Loaded(it) } ?: LyricsState.None
    }

    // 封面在大封面（COVER）與頁首小封面（歌詞／佇列）之間縮放：
    // 兩個位置各放一個佔位，記下位置；切換時隱藏佔位，改由最上層的封面依進度內插位置、大小、圓角。
    val morph = remember { CoverMorph() }
    morph.update(panel)
    LaunchedEffect(panel) { morph.animate() }
    val fadeIn = Modifier.graphicsLayer { alpha = morph.contentAlpha }

    Box(
        Modifier
            .fillMaxSize()
            .onGloballyPositioned { morph.root = it }
            .background(Brush.verticalGradient(0f to c.playerTop, 0.55f to c.playerBottom, 1f to c.playerBottom))
            .pointerInput(Unit) {
                detectVerticalDragGestures(
                    onDragStart = { dragTotal = 0f },
                    onDragEnd = { if (dragTotal > 160f) onClose() },
                ) { _, dy -> dragTotal += dy }
            },
    ) {
        Column(
            Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(horizontal = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            // 頁首：收合、來源、更多
            Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                GlassIconButton(Icons.Rounded.KeyboardArrowDown, "收合", onClick = onClose)
                Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(if (remoteName != null) "正在遙控" else "正在播放", style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = c.textSecondary)
                    Text(remoteName ?: meta?.albumTitle?.toString().orEmpty(), style = VerbatimTheme.type.caption.weight(700).copy(fontSize = 14.sp),
                        color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                GlassIconButton(Icons.Outlined.Route, "訊號路徑") { showRoute = true }
            }
            if (panel != NowPlayingPanel.COVER) {
                // 歌詞／佇列模式：上方小封面＋歌名，中間內容，下方精簡控制列
                Row(Modifier.fillMaxWidth().padding(top = 20.dp), verticalAlignment = Alignment.CenterVertically) {
                    val slot = Modifier.size(56.dp).onGloballyPositioned { morph.small = morph.boundsOf(it) }
                    CoverArt(art, coverModifier.then(slot).then(morph.hideWhileMorphing), corner = 10.dp)
                    Spacer(Modifier.width(14.dp))
                    Column(Modifier.weight(1f).then(fadeIn)) {
                        Text(meta?.title?.toString().orEmpty(), style = VerbatimTheme.type.headline.weight(700), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(meta?.artist?.toString().orEmpty(), style = VerbatimTheme.type.caption, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                val content = Modifier.weight(1f).fillMaxWidth().then(fadeIn)
                // 歌詞自己有淡出邊緣
                if (panel == NowPlayingPanel.LYRICS) LyricsView(lyricsState, player, content)
                else QueueView(player, content.fadingEdges())
            } else {
                // 封面佔用剩下的空間並保持正方形；螢幕較矮時縮小，讓下方控制列留在畫面內
                Box(Modifier.weight(1f).fillMaxWidth().padding(top = 22.dp, bottom = 26.dp), contentAlignment = Alignment.Center) {
                    val slot = Modifier.aspectRatio(1f, matchHeightConstraintsFirst = true).onGloballyPositioned { morph.big = morph.boundsOf(it) }
                    CoverArt(art, coverModifier.then(slot).then(morph.hideWhileMorphing), corner = 22.dp, elevation = 28.dp)
                }
                Column(Modifier.fillMaxWidth().then(fadeIn)) {
                    Text(meta?.title?.toString().orEmpty(), style = VerbatimTheme.type.title.copy(fontSize = 26.sp), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(meta?.artist?.toString().orEmpty(), style = VerbatimTheme.type.body.copy(fontSize = 16.sp), color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    (state.error ?: (player as? RemoteMacPlayer)?.statusText?.collectAsStateWithLifecycle()?.value)?.let {
                        Text(it, style = VerbatimTheme.type.caption, color = c.accent, modifier = Modifier.padding(top = 4.dp))
                    }
                    Row(Modifier.padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        quality?.let { QualityBadge(it, meta?.extras?.getString(Queue.EXTRA_FORMAT), Modifier.quietClickable { showRoute = true }) }
                        OutputChip(remoteName, meta?.extras?.getString(RemoteMacPlayer.EXTRA_DEVICE), snapshot)
                    }
                    ProgressBar(state, player)
                }
            }
            // 主要控制：隨機、上一首、播放／暫停、下一首、重複
            Row(
                Modifier.fillMaxWidth().padding(top = if (panel != NowPlayingPanel.COVER) 8.dp else 18.dp),
                horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically,
            ) {
                ActionButton(Icons.Rounded.Shuffle, if (state.shuffle) "隨機播放：開" else "隨機播放：關", state.shuffle) {
                    if (state.shuffle) player.shuffleModeEnabled = false else Queue.shuffleFromCurrent(player)
                }
                IconButton(onClick = { player.seekToPrevious() }, modifier = Modifier.size(60.dp)) {
                    Icon(Icons.Rounded.SkipPrevious, "上一首", tint = c.textPrimary, modifier = Modifier.size(42.dp))
                }
                // 跟 Mac 版一樣用中性色，不用品牌粉
                Box(
                    Modifier.size(76.dp).quietClickable { Util.handlePlayPauseButtonAction(player) }.clip(CircleShape).background(c.textPrimary),
                    contentAlignment = Alignment.Center,
                ) { Icon(if (state.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, "播放/暫停", tint = c.bg, modifier = Modifier.size(40.dp)) }
                IconButton(onClick = { player.seekToNext() }, modifier = Modifier.size(60.dp)) {
                    Icon(Icons.Rounded.SkipNext, "下一首", tint = c.textPrimary, modifier = Modifier.size(42.dp))
                }
                ActionButton(
                    if (state.repeatMode == Player.REPEAT_MODE_ONE) Icons.Rounded.RepeatOne else Icons.Rounded.Repeat,
                    when (state.repeatMode) { Player.REPEAT_MODE_ONE -> "重複：單曲"; Player.REPEAT_MODE_ALL -> "重複：全部"; else -> "重複：關" },
                    state.repeatMode != Player.REPEAT_MODE_OFF,
                ) {
                    player.repeatMode = when (state.repeatMode) {
                        Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ALL
                        Player.REPEAT_MODE_ALL -> Player.REPEAT_MODE_ONE
                        else -> Player.REPEAT_MODE_OFF
                    }
                }
            }
            // 底部：歌詞、佇列，左右拉開留出呼吸空間
            Row(
                Modifier.fillMaxWidth().padding(top = 26.dp, bottom = 14.dp, start = 36.dp, end = 36.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                ActionButton(Icons.Outlined.Lyrics, "歌詞", panel == NowPlayingPanel.LYRICS) {
                    panel = if (panel == NowPlayingPanel.LYRICS) NowPlayingPanel.COVER else NowPlayingPanel.LYRICS
                }
                ActionButton(Icons.Outlined.Route, "訊號路徑", showRoute) { showRoute = true }
                ActionButton(Icons.AutoMirrored.Outlined.QueueMusic, "播放佇列", panel == NowPlayingPanel.QUEUE) {
                    panel = if (panel == NowPlayingPanel.QUEUE) NowPlayingPanel.COVER else NowPlayingPanel.QUEUE
                }
            }
        }
        MorphingCover(art, morph)
    }
    if (showRoute) SignalPathDialog(quality, remoteName, snapshot) { showRoute = false }
}

/** 上下邊緣淡出（歌詞、佇列捲動時不會硬切）。 */
private fun Modifier.fadingEdges() = graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
    .drawWithContent {
        drawContent()
        drawRect(
            Brush.verticalGradient(0f to Color.Transparent, 0.08f to Color.Black, 0.86f to Color.Black, 1f to Color.Transparent),
            blendMode = BlendMode.DstIn,
        )
    }

@Composable
private fun OutputChip(remoteName: String?, remoteDevice: String?, snapshot: OutputSnapshot) {
    val c = VerbatimTheme.colors
    val label = when {
        remoteName != null -> listOfNotNull("Mac", remoteDevice).joinToString(" · ")
        snapshot.output != null -> outputLabel(snapshot.output.encoding, snapshot.output.sampleRate)
        else -> return
    }
    Row(
        Modifier.clip(RoundedCornerShape(50)).background(c.surface).border(1.dp, c.separator, RoundedCornerShape(50)).padding(horizontal = 12.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Icon(if (remoteName != null) Icons.Outlined.Laptop else Icons.Outlined.Speaker, null, tint = c.textSecondary, modifier = Modifier.size(15.dp))
        Text(label, style = VerbatimTheme.type.caption.weight(600), color = c.textPrimary, maxLines = 1)
    }
}

@Composable
private fun SignalPathDialog(quality: QualityInfo?, remoteName: String?, snapshot: OutputSnapshot, onDismiss: () -> Unit) {
    val c = VerbatimTheme.colors
    AlertDialog(
        onDismissRequest = onDismiss,
        confirmButton = { TextButton(onClick = onDismiss) { Text("好") } },
        title = {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                quality?.let { Box(Modifier.size(12.dp).clip(CircleShape).background(it.color)) }
                Text(quality?.title ?: "訊號路徑")
            }
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                quality?.explanation?.let { Text(it, style = VerbatimTheme.type.body) }
                if (remoteName != null) {
                    Text("聲音由「$remoteName」播出，等級是 Mac 那邊判斷的結果。", style = VerbatimTheme.type.caption, color = c.textSecondary)
                } else {
                    val src = snapshot.source
                    val out = snapshot.output
                    if (src != null) Text("來源　" + sourceLabel(src.mimeType, src.bitDepth, src.sampleRate), style = VerbatimTheme.mono.copy(fontSize = 13.sp), color = c.textPrimary)
                    if (out != null) Text("輸出　" + outputLabel(out.encoding, out.sampleRate), style = VerbatimTheme.mono.copy(fontSize = 13.sp), color = c.textPrimary)
                    snapshot.result?.reasons?.forEach { Text("・$it", style = VerbatimTheme.type.caption, color = c.textSecondary) }
                    Text("這裡檢查的是 APP 交給系統的資料；系統之後的路徑要用 dumpsys media.audio_flinger 確認。", style = VerbatimTheme.type.caption, color = c.textTertiary)
                }
            }
        },
    )
}

/**
 * 切換面板時從原位置縮放到新位置的封面。平常也一直組合著（透明、停在目前位置），
 * 圖片先以原始尺寸載好，動畫一開始就有圖，不會先閃一下空白。
 */
@Composable
private fun MorphingCover(art: String?, morph: CoverMorph) {
    val context = LocalContext.current
    val request = remember(art) { art?.let { ImageRequest.Builder(context).data(it).size(CoilSize.ORIGINAL).build() } }
    Box(
        Modifier
            .layout { measurable, _ ->
                val to = morph.target
                val from = morph.from.takeIf { morph.morphing } ?: to
                if (from == null || to == null) return@layout layout(0, 0) {}
                val p = morph.progress
                val w = lerp(from.width, to.width, p).roundToInt().coerceAtLeast(1)
                val h = lerp(from.height, to.height, p).roundToInt().coerceAtLeast(1)
                val placeable = measurable.measure(Constraints.fixed(w, h))
                layout(w, h) { placeable.place(lerp(from.left, to.left, p).roundToInt(), lerp(from.top, to.top, p).roundToInt()) }
            }
            .graphicsLayer { alpha = if (morph.morphing) 1f else 0f },
    ) {
        val big = (if (morph.toCover) morph.progress else 1f - morph.progress).coerceIn(0f, 1f)
        val corner = lerp(8.dp, 12.dp, big)
        val shape = RoundedCornerShape(corner)
        Box(
            Modifier.fillMaxSize()
                .shadow(lerp(0.dp, 24.dp, big), shape, clip = false)
                .clip(shape)
                .background(VerbatimTheme.colors.surface),
        ) {
            if (request != null) AsyncImage(request, null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        }
    }
}

private class CoverMorph {
    var root: LayoutCoordinates? = null
    var big by mutableStateOf<Rect?>(null)
    var small by mutableStateOf<Rect?>(null)
    var from by mutableStateOf<Rect?>(null)
    var toCover by mutableStateOf(true)
    var morphing by mutableStateOf(false)
    private var alphaOverride by mutableStateOf<Float?>(null)
    private var progressOverride by mutableStateOf<Float?>(null)
    private val anim = Animatable(1f)
    private val alpha = Animatable(1f)
    private var last: NowPlayingPanel? = null
    private var pending = false

    val progress get() = progressOverride ?: anim.value
    val contentAlpha get() = alphaOverride ?: alpha.value
    /** 目標位置即時讀取：新面板第一次排版後才知道小封面在哪。 */
    val target get() = if (toCover) big else small

    /** 動畫期間隱藏原位置的封面（不移除，圖片才不用重新載入）。 */
    val hideWhileMorphing = Modifier.graphicsLayer { alpha = if (morphing) 0f else 1f }

    fun boundsOf(c: LayoutCoordinates): Rect? = root?.takeIf { it.isAttached && c.isAttached }?.localBoundingBoxOf(c)

    /**
     * 在 composition 一開始呼叫（讀取任何狀態之前）：面板一變就在同一個 frame 隱藏佔位、把新內容設成透明，
     * 不會先閃一下新位置的封面。動畫本身由 [animate] 在 effect 裡跑。
     */
    fun update(panel: NowPlayingPanel) {
        val previous = last
        if (previous == panel) return
        last = panel
        if (previous == null) toCover = panel == NowPlayingPanel.COVER
        // 第一次顯示、或歌詞↔佇列（封面位置相同）不做縮放
        if (previous == null || (previous == NowPlayingPanel.COVER) == (panel == NowPlayingPanel.COVER)) return
        // 動畫進行中又切回去：從目前畫面上的位置開始
        val current = if (morphing) from?.let { f -> target?.let { t -> lerpRect(f, t, anim.value) } } else null
        toCover = panel == NowPlayingPanel.COVER
        from = current ?: if (toCover) small else big
        morphing = from != null
        alphaOverride = 0f
        progressOverride = 0f // effect 還沒把動畫歸零前，這一個 frame 先停在起點
        pending = true
    }

    suspend fun animate() = coroutineScope {
        if (!pending) return@coroutineScope
        pending = false
        morphing = from != null
        launch {
            alpha.snapTo(0f)
            alphaOverride = null
            alpha.animateTo(1f, tween(durationMillis = 260, delayMillis = 120))
        }
        if (!morphing) { progressOverride = null; return@coroutineScope }
        try {
            anim.snapTo(0f)
            progressOverride = null
            anim.animateTo(1f, spring(dampingRatio = 0.86f, stiffness = 380f))
        } finally {
            if (!pending) morphing = false
        }
    }

    private fun lerpRect(a: Rect, b: Rect, t: Float) =
        Rect(lerp(a.left, b.left, t), lerp(a.top, b.top, t), lerp(a.right, b.right, t), lerp(a.bottom, b.bottom, t))
}

enum class NowPlayingPanel { COVER, LYRICS, QUEUE }

@Composable
private fun ActionButton(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, active: Boolean, onClick: () -> Unit) {
    Box(
        Modifier.size(44.dp).quietClickable(onClick).clip(RoundedCornerShape(50)).background(if (active) VerbatimTheme.colors.rowActive else Color.Transparent),
        contentAlignment = Alignment.Center,
    ) { Icon(icon, label, tint = if (active) VerbatimTheme.colors.accent else VerbatimTheme.colors.textSecondary, modifier = Modifier.size(24.dp)) }
}

@Composable
private fun ProgressBar(state: PlayerUiState, player: Player) {
    var dragging by remember { mutableStateOf<Float?>(null) }
    val duration = state.durationMs.coerceAtLeast(1)
    val fraction = dragging ?: (state.positionMs.toFloat() / duration).coerceIn(0f, 1f)
    val trackHeight by animateDpAsState(if (dragging != null) 9.dp else 5.dp, label = "track")
    Column(Modifier.fillMaxWidth().padding(top = 18.dp)) {
        // 細線進度條（設計稿樣式）；點擊或拖曳跳轉，拖曳時軌道變粗
        BoxWithConstraints(
            Modifier
                .fillMaxWidth()
                .height(24.dp)
                .pointerInput(duration) {
                    detectTapGestures { player.seekTo((it.x / size.width * duration).toLong()) }
                }
                .pointerInput(duration) {
                    detectHorizontalDragGestures(
                        onDragStart = { dragging = (it.x / size.width).coerceIn(0f, 1f) },
                        onDragEnd = { dragging?.let { f -> player.seekTo((f * duration).toLong()) }; dragging = null },
                        onDragCancel = { dragging = null },
                    ) { change, _ -> dragging = (change.position.x / size.width).coerceIn(0f, 1f) }
                },
            contentAlignment = Alignment.CenterStart,
        ) {
            Box(Modifier.fillMaxWidth().height(trackHeight).clip(RoundedCornerShape(50)).background(VerbatimTheme.colors.textPrimary.copy(alpha = 0.12f)))
            Box(Modifier.width(maxWidth * fraction).height(trackHeight).clip(RoundedCornerShape(50)).background(VerbatimTheme.colors.textPrimary))
            Box(Modifier.padding(start = (maxWidth * fraction - 8.dp).coerceAtLeast(0.dp)).size(16.dp).shadow(3.dp, CircleShape).clip(CircleShape).background(VerbatimTheme.colors.textPrimary))
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            val pos = (fraction * duration).toLong() / 1000
            val style = VerbatimTheme.mono
            Text(formatDuration(pos), style = style, color = OnArt.dim)
            Text("-" + formatDuration((duration / 1000 - pos).coerceAtLeast(0)), style = style, color = OnArt.dim)
        }
    }
}

private fun sourceLabel(mime: String?, bits: Int?, rate: Int?): String {
    val codec = when (mime) {
        MimeTypes.AUDIO_FLAC -> "FLAC"
        MimeTypes.AUDIO_MPEG -> "MP3"
        MimeTypes.AUDIO_AAC -> "AAC"
        else -> mime?.substringAfter('/')?.uppercase() ?: "?"
    }
    val r = rate?.let { khz(it) }
    return listOfNotNull(codec, if (bits != null && r != null) "$bits/$r" else r).joinToString(" ")
}

private fun outputLabel(encoding: Int, rate: Int): String {
    val enc = BitExactEvaluator.encodingName(encoding).removePrefix("PCM ")
    return "$enc · ${khz(rate)} kHz"
}

private fun khz(rate: Int): String {
    val k = rate / 1000.0
    return if (k % 1.0 == 0.0) k.toInt().toString() else "%.1f".format(k)
}
