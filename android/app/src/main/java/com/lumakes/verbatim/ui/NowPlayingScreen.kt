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
    coverModifier: Modifier = Modifier,
    onClose: () -> Unit,
) {
    val meta = state.item?.mediaMetadata
    val art = meta?.artworkUri?.toString()
    val snapshot by PlayerHolder.inspector.snapshot.collectAsStateWithLifecycle()
    var dragTotal by remember { mutableFloatStateOf(0f) }
    // 依封面取色，換歌時平滑過渡
    val artTint by rememberArtTint(art)
    val tint by animateColorAsState(artTint, animationSpec = tween(700), label = "artTint")
    var panel by rememberSaveable { mutableStateOf(NowPlayingPanel.COVER) }
    val mediaId = state.item?.mediaId
    val lyricsState by produceState<LyricsState>(LyricsState.Loading, mediaId) {
        value = LyricsState.Loading
        value = mediaId?.let { loadLyrics(it) }?.let { LyricsState.Loaded(it) } ?: LyricsState.None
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
            .background(tint)
            .pointerInput(Unit) {
                detectVerticalDragGestures(
                    onDragStart = { dragTotal = 0f },
                    onDragEnd = { if (dragTotal > 160f) onClose() },
                ) { _, dy -> dragTotal += dy }
            },
    ) {
        // 背景：放大＋模糊的封面（Modifier.blur 需要 API 31，N7 剛好支援），再疊暗色漸層
        if (art != null) {
            AsyncImage(
                art, null, contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize().graphicsLayer { scaleX = 1.6f; scaleY = 1.6f }.blur(90.dp),
            )
        }
        Box(
            Modifier.fillMaxSize().background(
                // 上方透出模糊封面，往下逐漸疊上封面色調，底部收到接近黑色
                Brush.verticalGradient(0f to tint.copy(alpha = 0.30f), 0.55f to tint.copy(alpha = 0.78f), 1f to Color(0xF0090B10)),
            ),
        )
        Column(
            Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding().padding(horizontal = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Box(Modifier.padding(top = 6.dp).size(38.dp, 5.dp).clip(RoundedCornerShape(3.dp)).background(OnArt.faint).quietClickable(onClose))
            if (panel != NowPlayingPanel.COVER) {
                // 歌詞／佇列模式（設計稿 04）：上方小封面＋歌名，中間內容，下方精簡控制列
                Row(Modifier.fillMaxWidth().padding(top = 22.dp), verticalAlignment = Alignment.CenterVertically) {
                    val slot = Modifier.size(52.dp).onGloballyPositioned { morph.small = morph.boundsOf(it) }
                    CoverArt(art, coverModifier.then(slot).then(morph.hideWhileMorphing), corner = 8.dp)
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f).then(fadeIn)) {
                        Text(meta?.title?.toString().orEmpty(), style = VerbatimTheme.type.headline, color = OnArt.primary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(meta?.artist?.toString().orEmpty(), style = VerbatimTheme.type.caption, color = OnArt.dim, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
                if (panel == NowPlayingPanel.LYRICS) LyricsView(lyricsState, player, Modifier.weight(1f).fillMaxWidth().then(fadeIn))
                else QueueView(player, Modifier.weight(1f).fillMaxWidth().then(fadeIn))
            } else {
                // 封面佔用剩下的空間並保持正方形；螢幕較矮時縮小，讓下方控制列與歌詞按鈕留在畫面內
                Box(Modifier.weight(1f).fillMaxWidth().padding(top = 22.dp, bottom = 22.dp), contentAlignment = Alignment.Center) {
                    val slot = Modifier.aspectRatio(1f, matchHeightConstraintsFirst = true).onGloballyPositioned { morph.big = morph.boundsOf(it) }
                    CoverArt(art, coverModifier.then(slot).then(morph.hideWhileMorphing), corner = 12.dp, elevation = 24.dp)
                }
                Column(Modifier.fillMaxWidth().then(fadeIn), horizontalAlignment = Alignment.CenterHorizontally) {
                    Column(Modifier.fillMaxWidth()) {
                        Text(meta?.title?.toString().orEmpty(), style = VerbatimTheme.type.title, color = OnArt.primary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(meta?.artist?.toString().orEmpty(), style = VerbatimTheme.type.body, color = OnArt.dim, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        state.error?.let { Text(it, style = VerbatimTheme.type.caption, color = Color(0xFFFFB27A), modifier = Modifier.padding(top = 4.dp)) }
                    }
                    ProgressBar(state, player)
                    OutputChain(snapshot)
                }
            }
            Row(
                Modifier.fillMaxWidth().padding(top = if (panel != NowPlayingPanel.COVER) 8.dp else 26.dp, start = 20.dp, end = 20.dp),
                horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = { player.seekToPrevious() }, modifier = Modifier.size(56.dp)) {
                    Icon(Icons.Rounded.SkipPrevious, "上一首", tint = OnArt.primary, modifier = Modifier.size(40.dp))
                }
                IconButton(onClick = { Util.handlePlayPauseButtonAction(player) }, modifier = Modifier.size(72.dp)) {
                    Icon(if (state.isPlaying) Icons.Rounded.Pause else Icons.Rounded.PlayArrow, "播放/暫停", tint = OnArt.primary, modifier = Modifier.size(56.dp))
                }
                IconButton(onClick = { player.seekToNext() }, modifier = Modifier.size(56.dp)) {
                    Icon(Icons.Rounded.SkipNext, "下一首", tint = OnArt.primary, modifier = Modifier.size(40.dp))
                }
            }
            // 底部操作：歌詞、隨機、重複、佇列
            Row(
                Modifier.fillMaxWidth().padding(top = 18.dp, bottom = 12.dp, start = 8.dp, end = 8.dp),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                ActionButton(Icons.Rounded.Lyrics, "歌詞", panel == NowPlayingPanel.LYRICS) {
                    panel = if (panel == NowPlayingPanel.LYRICS) NowPlayingPanel.COVER else NowPlayingPanel.LYRICS
                }
                ActionButton(Icons.Rounded.Shuffle, if (state.shuffle) "隨機播放：開" else "隨機播放：關", state.shuffle) {
                    if (state.shuffle) player.shuffleModeEnabled = false else Queue.shuffleFromCurrent(player)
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
                ActionButton(Icons.AutoMirrored.Rounded.QueueMusic, "播放佇列", panel == NowPlayingPanel.QUEUE) {
                    panel = if (panel == NowPlayingPanel.QUEUE) NowPlayingPanel.COVER else NowPlayingPanel.QUEUE
                }
            }
        }
        MorphingCover(art, morph)
    }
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
        Modifier.size(40.dp).quietClickable(onClick).clip(RoundedCornerShape(50)).background(if (active) Color(0x33FFFFFF) else Color.Transparent),
        contentAlignment = Alignment.Center,
    ) { Icon(icon, label, tint = if (active) OnArt.primary else OnArt.dim, modifier = Modifier.size(22.dp)) }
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
            Box(Modifier.fillMaxWidth().height(trackHeight).clip(RoundedCornerShape(50)).background(OnArt.faint))
            Box(Modifier.width(maxWidth * fraction).height(trackHeight).clip(RoundedCornerShape(50)).background(Color(0xD9FFFFFF)))
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            val pos = (fraction * duration).toLong() / 1000
            val style = VerbatimTheme.type.caption.weight(600).copy(fontSize = 11.sp)
            Text(formatDuration(pos), style = style, color = OnArt.dim)
            Text("-" + formatDuration((duration / 1000 - pos).coerceAtLeast(0)), style = style, color = OnArt.dim)
        }
    }
}

/** 輸出鏈路：來源格式 → 實際交給 AudioTrack 的格式，加上 APP 端的 bit-exact 判定。 */
@Composable
private fun OutputChain(snapshot: OutputSnapshot) {
    val src = snapshot.source ?: return
    val out = snapshot.output ?: return
    val result = snapshot.result
    val pill = Modifier.clip(RoundedCornerShape(50)).padding(0.dp)
    Row(Modifier.padding(top = 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(
            pill.background(Color(0x1AFFFFFF)).padding(horizontal = 10.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(sourceLabel(src.mimeType, src.bitDepth, src.sampleRate), style = VerbatimTheme.type.tag.copy(fontSize = 11.sp), color = OnArt.primary)
            Icon(Icons.AutoMirrored.Rounded.ArrowForward, null, tint = OnArt.dim, modifier = Modifier.size(12.dp))
            Text(outputLabel(out.encoding, out.sampleRate), style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = OnArt.dim)
        }
        // 只有 ReplayGain 造成的改動時，標示增益值，而不是籠統的「已轉換」
        val rgOnly = result?.verdict == BitExactEvaluator.Verdict.DEGRADED && result.reasons.all { it.startsWith("軟體音量") }
        if (rgOnly) {
            Text(
                "ReplayGain %.1f dB".format(20 * kotlin.math.log10(snapshot.volume.toDouble())),
                style = VerbatimTheme.type.tag.copy(fontSize = 11.sp), color = OnArt.dim,
                modifier = pill.background(Color(0x1AFFFFFF)).padding(horizontal = 10.dp, vertical = 5.dp),
            )
            return@Row
        }
        when (result?.verdict) {
            BitExactEvaluator.Verdict.BIT_EXACT -> Row(
                pill.background(Color(0x264CC27F)).padding(horizontal = 10.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Icon(Icons.Rounded.Check, null, tint = OnArt.okTint, modifier = Modifier.size(12.dp))
                Spacer(Modifier.width(4.dp))
                Text("Bit-exact", style = VerbatimTheme.type.tag.copy(fontSize = 11.sp), color = OnArt.okTint)
            }
            BitExactEvaluator.Verdict.DEGRADED -> Text(
                "已轉換", style = VerbatimTheme.type.tag.copy(fontSize = 11.sp), color = Color(0xFFFF8A80),
                modifier = pill.background(Color(0x26FF5252)).padding(horizontal = 10.dp, vertical = 5.dp),
            )
            else -> Unit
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
