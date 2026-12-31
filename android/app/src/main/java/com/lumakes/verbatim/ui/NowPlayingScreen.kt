@file:OptIn(androidx.media3.common.util.UnstableApi::class)

package com.lumakes.verbatim.ui

import androidx.compose.runtime.key
import com.lumakes.verbatim.ui.theme.Tokens
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.unit.Dp
import com.lumakes.verbatim.data.Library
import com.lumakes.verbatim.data.MacOutput
import com.lumakes.verbatim.data.PathNode
import com.lumakes.verbatim.data.PlaybackSettings
import com.lumakes.verbatim.playback.UsbDac
import com.lumakes.verbatim.playback.OutputMode
import com.lumakes.verbatim.playback.PlaybackEngine
import com.lumakes.verbatim.playback.usb.UsbExclusive
import com.lumakes.verbatim.playback.usb.chooseEngine
import com.lumakes.verbatim.ui.theme.SignalQuality
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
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
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.AlertDialog
import com.lumakes.verbatim.data.Playlist
import androidx.compose.material3.HorizontalDivider
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.lazy.items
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
    lib: Library,
    loadLyrics: suspend (songId: String, artist: String?, title: String?) -> Lyrics?,
    /** 「更多 > 重新整理封面與歌詞」；遙控 Mac 時是 null（不顯示）。 */
    refreshArtwork: (suspend (songId: String, coverId: String?, artist: String?, title: String?) -> Unit)? = null,
    remoteName: String? = null,
    coverModifier: Modifier = Modifier,
    onClose: () -> Unit,
) {
    val c = VerbatimTheme.colors
    val nav = LocalLibraryNav.current
    val scope = rememberCoroutineScope()
    val meta = state.item?.mediaMetadata
    val art = meta?.artworkUri?.toString()
    val snapshot by PlayerHolder.inspector.snapshot.collectAsStateWithLifecycle()
    val quality = rememberQuality(state)
    var dragTotal by remember { mutableFloatStateOf(0f) }
    var panel by rememberSaveable { mutableStateOf(NowPlayingPanel.COVER) }
    var showRoute by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    var pickingPlaylist by remember { mutableStateOf(false) }
    val mediaId = state.item?.mediaId
    /** 「重新整理封面與歌詞」後 +1，歌詞重新載入。 */
    var lyricsRevision by remember { mutableIntStateOf(0) }
    val lyricsState by produceState<LyricsState>(LyricsState.Loading, mediaId, lyricsRevision) {
        value = LyricsState.Loading
        value = mediaId?.let { runCatching { loadLyrics(it, meta?.artist?.toString(), meta?.title?.toString()) }.getOrNull() }
            ?.let { LyricsState.Loaded(it) } ?: LyricsState.None
    }
    // 喜愛：先照 metadata，按下後立刻反映，不等伺服器
    var starredOverride by remember(mediaId) { mutableStateOf<Boolean?>(null) }
    val starred = starredOverride ?: (meta?.extras?.getBoolean(Queue.EXTRA_STARRED) == true)
    val toggleStar: () -> Unit = {
        val id = mediaId
        if (id != null) {
            starredOverride = !starred
            if (player is RemoteMacPlayer) player.toggleStar() else scope.launch { runCatching { lib.setStarred(id, !starred) } }
        }
    }
    val subtitle = listOfNotNull(meta?.artist?.toString(), meta?.albumTitle?.toString()?.takeIf { it.isNotBlank() }).joinToString(" — ")
    val albumId = meta?.extras?.getString(Queue.EXTRA_ALBUM_ID)

    // 封面在大封面（COVER）與頁首小封面（歌詞／佇列）之間縮放：
    // 兩個位置各放一個佔位，記下位置；切換時隱藏佔位，改由最上層的封面依進度內插位置、大小、圓角。
    val morph = remember { CoverMorph() }
    morph.update(panel)
    LaunchedEffect(panel) { morph.animate() }
    val fadeIn = Modifier.graphicsLayer { alpha = morph.contentAlpha }

    // 直向、橫向共用的區塊
    /** 頂部把手（36×4）：提示可以往下滑收合；點一下也收合。沒有收合鈕，這是畫面上唯一看得到、讀得到的收合方式。 */
    val grabber: @Composable (Modifier) -> Unit = { modifier ->
        Box(modifier.quietClickable(onClose).semantics { contentDescription = "收合" }, contentAlignment = Alignment.Center) {
            Box(Modifier.size(36.dp, 4.dp).clip(CircleShape).background(c.overlayStrong.copy(alpha = 0.2f + c.overlayStrong.alpha)))
        }
    }
    /** 歌名、音質、進度條、播放控制（封面頁）。 */
    val trackInfo: @Composable () -> Unit = {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(meta?.title?.toString().orEmpty(), style = VerbatimTheme.type.title.copy(letterSpacing = (-0.3).sp), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(subtitle, style = VerbatimTheme.type.body, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                (state.error ?: (player as? RemoteMacPlayer)?.statusText?.collectAsStateWithLifecycle()?.value)?.let {
                    Text(it, style = VerbatimTheme.type.caption, color = c.accent)
                }
            }
            Box(Modifier.quietClickable(toggleStar)) {
                Symbol(Sym.favorite, IconSize.toolbar, tint = if (starred) c.accent else c.textSecondary, filled = starred, contentDescription = if (starred) "從喜愛移除" else "加入喜愛")
            }
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
            quality?.let { QualityBadge(it, meta?.extras?.getString(Queue.EXTRA_FORMAT), Modifier.quietClickable { showRoute = true }) }
            OutputChip(remoteName, meta?.extras?.getString(RemoteMacPlayer.EXTRA_DEVICE), snapshot) { showRoute = true }
        }
        ProgressBar(state, player)
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
            // 本機：ShuffleController 會照這一輪播過的歌重排（打開只洗沒播過的，關掉照原順序繞一圈）；遙控：送給 Mac
            Box(Modifier.quietClickable { player.shuffleModeEnabled = !state.shuffle }) { Symbol(Sym.shuffle, IconSize.row, tint = if (state.shuffle) c.accent else c.textSecondary, filled = state.shuffle, contentDescription = "隨機播放") }
            Transport(state, player, big = true)
            Box(Modifier.quietClickable {
                player.repeatMode = when (state.repeatMode) {
                    Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ALL
                    Player.REPEAT_MODE_ALL -> Player.REPEAT_MODE_ONE
                    else -> Player.REPEAT_MODE_OFF
                }
            }) {
                Symbol(if (state.repeatMode == Player.REPEAT_MODE_ONE) Sym.repeatOne else Sym.repeat, IconSize.row,
                    tint = if (state.repeatMode != Player.REPEAT_MODE_OFF) c.accent else c.textSecondary,
                    filled = state.repeatMode != Player.REPEAT_MODE_OFF, contentDescription = "重複")
            }
        }
    }
    val switcher: @Composable (Modifier, Arrangement.Horizontal) -> Unit = { modifier, arrangement ->
        Row(modifier, horizontalArrangement = arrangement, verticalAlignment = Alignment.CenterVertically) {
            BottomButton(Sym.lyrics, "歌詞", panel == NowPlayingPanel.LYRICS) {
                panel = if (panel == NowPlayingPanel.LYRICS) NowPlayingPanel.COVER else NowPlayingPanel.LYRICS
            }
            BottomButton(Sym.route, "訊號路徑", showRoute) { showRoute = true }
            BottomButton(Sym.queue, "播放佇列", panel == NowPlayingPanel.QUEUE) {
                panel = if (panel == NowPlayingPanel.QUEUE) NowPlayingPanel.COVER else NowPlayingPanel.QUEUE
            }
            // 更多：選單錨在這顆按鈕上（下方沒空間時系統會往上開）
            Box {
                BottomButton(Sym.moreHoriz, "更多", menu) { menu = true }
                DropdownMenu(menu, onDismissRequest = { menu = false }) {
                    albumId?.let { id ->
                        DropdownMenuItem(text = { Text("前往專輯") }, leadingIcon = { Symbol(Sym.album, IconSize.row) }, onClick = { menu = false; onClose(); nav.album(id) })
                    }
                    DropdownMenuItem(text = { Text(if (starred) "從喜愛移除" else "加入喜愛") }, leadingIcon = { Symbol(Sym.favorite, IconSize.row, filled = starred) }, onClick = { menu = false; toggleStar() })
                    if (lib.canEditPlaylists && mediaId != null) {
                        DropdownMenuItem(text = { Text("加入播放清單") }, leadingIcon = { Symbol(Sym.add, IconSize.row) }, onClick = { menu = false; pickingPlaylist = true })
                    }
                    if (refreshArtwork != null && mediaId != null) {
                        HorizontalDivider()
                        DropdownMenuItem(text = { Text("重新整理封面與歌詞") }, leadingIcon = { Symbol(Sym.refresh, IconSize.row) }, onClick = {
                            menu = false
                            scope.launch {
                                refreshArtwork(mediaId, CoverCache.coverId(art), meta?.artist?.toString(), meta?.title?.toString())
                                lyricsRevision++
                            }
                        })
                    }
                }
            }
        }
    }
    // 螢幕很矮（手機橫放）時改成左右兩欄（設計稿 L1–L3）
    val config = LocalConfiguration.current
    val landscape = config.screenHeightDp < 480 && config.screenWidthDp > config.screenHeightDp

    Box(
        Modifier
            .fillMaxSize()
            .onGloballyPositioned { morph.root = it }
            .background(Brush.verticalGradient(0f to c.playerTop, 0.45f to c.playerMid, 1f to c.playerBottom))
            .pointerInput(Unit) {
                detectVerticalDragGestures(
                    onDragStart = { dragTotal = 0f },
                    onDragEnd = { if (dragTotal > 160f) onClose() },
                ) { _, dy -> dragTotal += dy }
            },
    ) {
        if (!landscape) Column(Modifier.fillMaxSize().statusBarsPadding().navigationBarsPadding()) {
            if (panel == NowPlayingPanel.COVER) {
                Column(Modifier.weight(1f).padding(start = 24.dp, end = 24.dp, bottom = 32.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                    // 頁首只留把手（歌名、專輯已在封面下方，不再重複）；位置跟歌詞／佇列的把手相同
                    grabber(Modifier.fillMaxWidth().height(20.dp))
                    // 封面佔用剩下的空間並保持正方形；螢幕較矮時縮小，讓下方控制列留在畫面內
                    Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                        val slot = Modifier.aspectRatio(1f, matchHeightConstraintsFirst = true).onGloballyPositioned { morph.big = morph.boundsOf(it) }
                        GestureCover(art, coverModifier.then(slot).then(morph.hideWhileMorphing), player, elevation = Tokens.Effect.cover.dp)
                    }
                    Column(Modifier.fillMaxWidth().then(fadeIn), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                        trackInfo()
                    }
                }
            } else {
                // 歌詞／佇列（設計稿 14、13）：上方小封面＋歌名，中間內容，下方精簡控制列
                Column(Modifier.weight(1f).padding(horizontal = 24.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                    grabber(Modifier.fillMaxWidth().height(20.dp))
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        val slot = Modifier.size(60.dp).onGloballyPositioned { morph.small = morph.boundsOf(it) }
                        // 點小封面回到封面頁（同 iOS、Apple Music）；左右滑照樣切歌
                        GestureCover(art, coverModifier.then(slot).then(morph.hideWhileMorphing), player, elevation = 0.dp,
                            onTap = "回到封面" to { panel = NowPlayingPanel.COVER })
                        Column(Modifier.weight(1f).then(fadeIn), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(meta?.title?.toString().orEmpty(), style = VerbatimTheme.type.headline.weight(800), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(subtitle, style = VerbatimTheme.type.callout, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        // 愛心不加圓形外框，只留圖示
                        Box(Modifier.size(36.dp).then(fadeIn).quietClickable(toggleStar), contentAlignment = Alignment.Center) {
                            Symbol(Sym.favorite, IconSize.toolbar, tint = if (starred) c.accent else c.textPrimary, filled = starred, contentDescription = if (starred) "從喜愛移除" else "加入喜愛")
                        }
                    }
                    val content = Modifier.weight(1f).fillMaxWidth().then(fadeIn)
                    if (panel == NowPlayingPanel.LYRICS) LyricsView(lyricsState, player, if (remoteName != null) remoteName else "Navidrome", content)
                    else QueueView(player, state, content)
                }
                Column(Modifier.fillMaxWidth().padding(start = 24.dp, end = 24.dp, top = 12.dp, bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                    ThinProgress(state)
                    Row(Modifier.fillMaxWidth().padding(horizontal = 40.dp), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Transport(state, player, big = false)
                    }
                }
            }
            // 底部：歌詞、訊號路徑、佇列、更多（三種面板共用）
            switcher(Modifier.fillMaxWidth().height(48.dp).padding(horizontal = 48.dp), Arrangement.SpaceBetween)
            Spacer(Modifier.height(16.dp))
        } else Row(
            // 上方 16 留給把手
            Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).padding(start = 40.dp, end = 40.dp, top = 16.dp, bottom = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(if (panel == NowPlayingPanel.COVER) 44.dp else 48.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (panel == NowPlayingPanel.COVER) {
                // L1：左邊大封面（以高度為準的正方形），下方歌詞／訊號路徑／佇列／更多（跟 L2／L3 同一組切換器）；右邊資訊與控制
                BoxWithConstraints(Modifier.fillMaxHeight()) {
                    val side = maxHeight - 48.dp
                    Column(Modifier.width(side).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically)) {
                        val slot = Modifier.size(side).onGloballyPositioned { morph.big = morph.boundsOf(it) }
                        GestureCover(art, coverModifier.then(slot).then(morph.hideWhileMorphing), player, elevation = Tokens.Effect.cover.dp)
                        switcher(Modifier.fillMaxWidth().height(40.dp).then(fadeIn), Arrangement.SpaceBetween)
                    }
                }
                Column(Modifier.weight(1f).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(12.dp, Alignment.CenterVertically)) {
                    Column(Modifier.fillMaxWidth().then(fadeIn), verticalArrangement = Arrangement.spacedBy(14.dp)) { trackInfo() }
                }
            } else {
                // L2／L3：左欄不放控制鍵也不放進度條，封面本身就是控制（點一下暫停、左右滑切歌）
                // 封面吃掉左欄剩下的高度（扣掉歌名與切換器），左欄寬度跟封面一樣
                BoxWithConstraints(Modifier.fillMaxHeight()) {
                val side = (maxHeight - 120.dp).coerceIn(140.dp, 300.dp)
                Column(Modifier.width(side).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    val slot = Modifier.size(side).onGloballyPositioned { morph.small = morph.boundsOf(it) }
                    GestureCover(art, coverModifier.then(slot).then(morph.hideWhileMorphing), player)
                    Column(Modifier.fillMaxWidth().then(fadeIn), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(meta?.title?.toString().orEmpty(), style = VerbatimTheme.type.sectionTitle, color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(subtitle, style = VerbatimTheme.type.callout, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            }
                            Box(Modifier.quietClickable(toggleStar)) {
                                Symbol(Sym.favorite, IconSize.toolbar, tint = if (starred) c.accent else c.textSecondary, filled = starred, contentDescription = if (starred) "從喜愛移除" else "加入喜愛")
                            }
                        }
                    }
                    Spacer(Modifier.weight(1f))
                    switcher(Modifier.fillMaxWidth().height(40.dp).then(fadeIn), Arrangement.SpaceBetween)
                }
                }
                val content = Modifier.weight(1f).fillMaxHeight().then(fadeIn)
                if (panel == NowPlayingPanel.LYRICS) LyricsView(lyricsState, player, if (remoteName != null) remoteName else "Navidrome", content)
                else QueueView(player, state, content)
            }
        }
        // 橫向：把手放在整個畫面的頂部中間（三種面板都一樣）
        if (landscape) grabber(Modifier.align(Alignment.TopCenter).windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top)).size(96.dp, 16.dp))
        MorphingCover(art, morph)
    }
    if (showRoute) SignalPathSheet(quality, state, player, snapshot) { showRoute = false }
    if (pickingPlaylist && mediaId != null) {
        AddToPlaylistDialog(lib, onPick = { playlist ->
            pickingPlaylist = false
            scope.launch { runCatching { lib.addToPlaylist(playlist.id, listOf(mediaId)) } }
        }, onDismiss = { pickingPlaylist = false })
    }
}

/** 「加入播放清單」：列出可以改的播放清單，點一個就加進去（和 iOS 的子選單一樣，不另外提示）。 */
@Composable
private fun AddToPlaylistDialog(lib: Library, onPick: (Playlist) -> Unit, onDismiss: () -> Unit) {
    val c = VerbatimTheme.colors
    val lists by produceState<Result<List<Playlist>>?>(null, lib) { value = runCatching { lib.playlists().filter { !it.readonly } } }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text("加入播放清單") },
        text = {
            val result = lists
            val items = result?.getOrNull()
            when {
                result == null -> Text("載入中…", color = c.textSecondary)
                items == null -> Text("無法載入播放清單", color = c.textSecondary)
                items.isEmpty() -> Text("沒有可以加入的播放清單", color = c.textSecondary)
                else -> LazyColumn(Modifier.heightIn(max = 360.dp)) {
                    items(items, key = { it.id }) { p ->
                        Text(
                            p.name, style = VerbatimTheme.type.body, color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.fillMaxWidth().quietClickable { onPick(p) }.padding(vertical = 12.dp),
                        )
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = onDismiss) { Text("取消") } },
    )
}

private const val COVER_HINT_KEY = "landscapeCoverHintShown"

/**
 * 橫向歌詞／佇列的封面：點一下播放／暫停（中央閃一下圖示），左右滑切上一首／下一首（封面跟著手指，
 * 滑不夠遠就彈回）。第一次出現時顯示一次操作提示。讀螢幕時提供同樣的三個動作。
 * 有 [onTap]（讀螢幕的名稱 to 動作）時，點一下改做這件事，例如直向歌詞／佇列的小封面點了回到封面頁。
 */
@Composable
private fun GestureCover(art: String?, modifier: Modifier, player: Player, elevation: Dp = Tokens.Effect.cover.dp, onTap: Pair<String, () -> Unit>? = null) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val offset = remember { Animatable(0f) }
    val flash = remember { Animatable(0f) }
    var flashIcon by remember { mutableStateOf(Sym.pause) }
    val prefs = remember { context.getSharedPreferences("ui", android.content.Context.MODE_PRIVATE) }
    var hint by remember { mutableStateOf(!prefs.getBoolean(COVER_HINT_KEY, false)) }
    fun toggle() {
        flashIcon = if (player.isPlaying) Sym.pause else Sym.playArrow
        Util.handlePlayPauseButtonAction(player)
        scope.launch { flash.snapTo(1f); flash.animateTo(0f, tween(650, delayMillis = 150)) }
    }
    // pointerInput 不因 onTap 每次重組都是新的物件而重啟
    val tapAction by rememberUpdatedState(onTap)
    fun tap() = tapAction?.second?.invoke() ?: toggle()
    fun skip(next: Boolean, width: Float) = scope.launch {
        offset.animateTo(if (next) -width else width, tween(160))
        if (next) player.seekToNext() else player.seekToPrevious()
        offset.snapTo(if (next) width * 0.6f else -width * 0.6f)
        offset.animateTo(0f, spring(dampingRatio = 0.85f, stiffness = 420f))
    }
    BoxWithConstraints(modifier) {
        val width = constraints.maxWidth.toFloat()
        // 小封面（直向歌詞頁 60）也能滑，但至少要滑 48dp 才算，避免不小心切歌
        val threshold = maxOf(width * 0.28f, with(LocalDensity.current) { 48.dp.toPx() })
        val flashSize = minOf(64.dp, maxWidth * 0.6f)
        val showHint = hint && maxWidth >= 150.dp
        // 提示只在夠大的封面上顯示，真的顯示過才記下來
        LaunchedEffect(showHint) {
            if (showHint) { delay(4000); hint = false; prefs.edit().putBoolean(COVER_HINT_KEY, true).apply() }
        }
        Box(
            Modifier
                .fillMaxSize()
                .graphicsLayer {
                    translationX = offset.value
                    alpha = 1f - (kotlin.math.abs(offset.value) / width).coerceIn(0f, 1f) * 0.7f
                }
                .semantics {
                    contentDescription = "封面"
                    onClick(onTap?.first ?: "播放／暫停") { tap(); true }
                    customActions = listOf(
                        CustomAccessibilityAction("上一首") { player.seekToPrevious(); true },
                        CustomAccessibilityAction("下一首") { player.seekToNext(); true },
                    )
                }
                .pointerInput(player) { detectTapGestures(onTap = { tap() }) }
                .pointerInput(player) {
                    detectHorizontalDragGestures(
                        onDragEnd = {
                            val v = offset.value
                            when {
                                v < -threshold -> skip(true, width)
                                v > threshold -> skip(false, width)
                                else -> scope.launch { offset.animateTo(0f, spring(dampingRatio = 0.8f, stiffness = 500f)) }
                            }
                        },
                        onDragCancel = { scope.launch { offset.animateTo(0f) } },
                    ) { change, dx -> change.consume(); scope.launch { offset.snapTo(offset.value + dx) } }
                },
        ) {
            CoverArt(art, Modifier.fillMaxSize(), elevation = elevation)
            Box(
                Modifier.align(Alignment.Center).size(flashSize).graphicsLayer { alpha = flash.value; scaleX = 0.85f + 0.15f * flash.value; scaleY = scaleX }
                    .clip(CircleShape).background(Color.Black.copy(alpha = 0.45f)),
                contentAlignment = Alignment.Center,
            ) { Symbol(flashIcon, flashSize * 0.53f, tint = Color.White, filled = true) }
        }
        androidx.compose.animation.AnimatedVisibility(showHint, Modifier.align(Alignment.BottomCenter).padding(bottom = 10.dp),
            enter = androidx.compose.animation.fadeIn(), exit = androidx.compose.animation.fadeOut()) {
            Text("點一下暫停・左右滑動切歌", style = VerbatimTheme.type.caption.weight(600), color = Color.White,
                modifier = Modifier.clip(CircleShape).background(Color.Black.copy(alpha = 0.55f)).padding(horizontal = 10.dp, vertical = 4.dp))
        }
    }
}

/** 上一首、播放／暫停、下一首。大的在封面頁（68），小的在歌詞／佇列頁（60）。 */
@Composable
private fun Transport(state: PlayerUiState, player: Player, big: Boolean) {
    val c = VerbatimTheme.colors
    val skip = IconSize.transport
    Box(Modifier.size(skip + 16.dp).clip(CircleShape).clickable { player.seekToPrevious() }, contentAlignment = Alignment.Center) {
        Symbol(Sym.skipPrevious, skip, filled = true, contentDescription = "上一首")
    }
    // 跟 Mac 版一樣用中性色，不用品牌粉
    Box(
        Modifier.size(if (big) 68.dp else 60.dp).quietClickable { Util.handlePlayPauseButtonAction(player) }.clip(CircleShape).background(c.textPrimary),
        contentAlignment = Alignment.Center,
    ) { Symbol(if (state.isPlaying) Sym.pause else Sym.playArrow, if (big) IconSize.hero else 26.dp, tint = c.bg, filled = true, contentDescription = "播放/暫停") }
    Box(Modifier.size(skip + 16.dp).clip(CircleShape).clickable { player.seekToNext() }, contentAlignment = Alignment.Center) {
        Symbol(Sym.skipNext, skip, filled = true, contentDescription = "下一首")
    }
}

/** 底部的切換鈕（44 圓形），選中時有淡淡的底色。 */
@Composable
private fun BottomButton(icon: String, label: String, active: Boolean, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    Box(
        Modifier.size(44.dp).quietClickable(onClick).clip(CircleShape).background(if (active) c.overlayStrong else Color.Transparent),
        contentAlignment = Alignment.Center,
    ) { Symbol(icon, IconSize.toolbar, tint = if (active) c.textPrimary else c.textSecondary, filled = active, contentDescription = label) }
}

/** 輸出（沒有底色，跟左邊的格式排成一行資訊）：遙控 Mac 時是「遙控 Mac 名稱 · Mac 的輸出裝置」；接 USB DAC 時是 DAC 收到的格式；其他是交給系統的格式。 */
@Composable
private fun OutputChip(remoteName: String?, remoteDevice: String?, snapshot: OutputSnapshot, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    val dac by UsbDac.status.collectAsStateWithLifecycle()
    val exclusive by UsbExclusive.active.collectAsStateWithLifecycle()
    // 接 USB DAC 且已指定格式：顯示 DAC 實際收到的格式
    val dacApplied = dac?.applied?.takeIf { remoteName == null && it.matched }
    val x = exclusive?.takeIf { remoteName == null }
    val label = when {
        // 頁首拿掉後，遙控哪台 Mac 只在這裡看得到，名稱放前面（太長時截掉的是後面的裝置名）
        remoteName != null -> listOfNotNull("遙控 $remoteName", remoteDevice?.takeIf { it != remoteName }).joinToString(" · ")
        x != null -> "獨占 · ${x.bitDepth}/${khz(x.sampleRate)}"
        dacApplied != null -> "${dacApplied.bitDepth}-bit · ${khz(dacApplied.sampleRate)} kHz"
        snapshot.output != null -> outputLabel(snapshot.output.encoding, snapshot.output.sampleRate)
        else -> return
    }
    Row(
        Modifier.quietClickable(onClick).padding(vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Symbol(when { remoteName != null -> Sym.laptopMac; dac != null || x != null -> Sym.usb; else -> Sym.speaker }, IconSize.inline, tint = c.textSecondary)
        Text(label, style = VerbatimTheme.type.callout, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** 訊號路徑（設計稿 05）：等級、輸出設定、每一段的時間軸、燈號說明。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SignalPathSheet(quality: QualityInfo?, state: PlayerUiState, player: Player, snapshot: OutputSnapshot, onDismiss: () -> Unit) {
    val c = VerbatimTheme.colors
    val scope = rememberCoroutineScope()
    val remote = player as? RemoteMacPlayer
    // 遙控時每 2 秒向 Mac 要一次訊號路徑
    var output by remember { mutableStateOf<MacOutput?>(null) }
    var refresh by remember { mutableIntStateOf(0) }
    if (remote != null) LaunchedEffect(remote, refresh) {
        while (true) { runCatching { remote.mac.output() }.onSuccess { output = it }; delay(2_000) }
    }
    val localMode by PlaybackSettings.outputMode.collectAsStateWithLifecycle()
    val dac by UsbDac.status.collectAsStateWithLifecycle()
    val engine by PlaybackSettings.engine.collectAsStateWithLifecycle()
    val exclusive by UsbExclusive.active.collectAsStateWithLifecycle()
    val dacVolume by UsbExclusive.volume.collectAsStateWithLifecycle()
    val context = LocalContext.current
    fun send(action: String, build: org.json.JSONObject.() -> Unit) = scope.launch {
        runCatching { remote?.mac?.command(action, build) }; refresh++
    }
    val meta = state.item?.mediaMetadata

    val tierTitle = output?.quality ?: quality?.title ?: "訊號路徑"
    val tierColor = output?.qualityColor?.let(::hexColor) ?: quality?.color ?: c.textTertiary
    val explanation = output?.explanation ?: quality?.explanation
    val nodes: List<PathNode> = if (remote != null) output?.nodes.orEmpty() else localNodes(meta, snapshot, quality, dac, exclusive, dacVolume)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        // 不要停在「半開」：一滑、一按返回就直接關掉
        sheetState = androidx.compose.material3.rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = c.bg, shape = Corner.sheet,
        dragHandle = { Box(Modifier.padding(top = 10.dp).size(36.dp, 4.dp).clip(CircleShape).background(c.textTertiary)) },
    ) {
        LazyColumn(
            Modifier.fillMaxWidth(),
            contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 14.dp, bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            item {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        QualityDot(tierColor, Tokens.Dot.large, glow = true)
                        Text(tierTitle, style = VerbatimTheme.type.title.copy(letterSpacing = 0.sp), color = c.textPrimary)
                    }
                    explanation?.let { Text(it, style = VerbatimTheme.type.body, color = c.textSecondary) }
                }
            }
            item {
                Column(Modifier.fillMaxWidth().clip(Corner.card).background(c.field).padding(horizontal = 14.dp, vertical = 4.dp)) {
                    var devices by remember { mutableStateOf(false) }
                    ControlRow("輸出") {
                        val o = output
                        if (o != null) Box {
                            Row(Modifier.quietClickable { devices = true }, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                                Text(o.devices.firstOrNull { it.first == o.deviceUid }?.second ?: "—", style = VerbatimTheme.type.headline.weight(700), color = c.accent, maxLines = 1)
                                Symbol(Sym.unfoldMore, IconSize.inline, tint = c.accent)
                            }
                            DropdownMenu(devices, onDismissRequest = { devices = false }) {
                                o.devices.forEach { (uid, name) ->
                                    DropdownMenuItem(text = { Text(name) }, onClick = { devices = false; send("device") { put("id", uid) } },
                                        trailingIcon = { if (uid == o.deviceUid) Symbol(Sym.check, IconSize.inline, tint = c.accent) })
                                }
                            }
                        } else Text(exclusive?.takeIf { remote == null }?.deviceName ?: snapshot.output?.let { outputLabel(it.encoding, it.sampleRate) } ?: "—", maxLines = 1, style = VerbatimTheme.type.headline.weight(700), color = c.accent)
                    }
                    if (remote == null && (dac != null || exclusive != null)) ControlRow("獨占 USB") {
                        Toggle(engine == PlaybackEngine.CUSTOM) { on -> chooseEngine(context, if (on) PlaybackEngine.CUSTOM else PlaybackEngine.OFFICIAL) }
                    }
                    dacVolume?.takeIf { remote == null }?.let { v ->
                        ControlRow("DAC 音量") {
                            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                VolumeStep("−", "調小聲") { UsbExclusive.adjustVolume(-1) }
                                Text(if (v.index == 0) "最小" else "%.0f dB".format(v.db),
                                    style = VerbatimTheme.type.headline.weight(700), color = c.accent,
                                    modifier = Modifier.width(64.dp), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                                VolumeStep("+", "調大聲") { UsbExclusive.adjustVolume(1) }
                            }
                        }
                    }
                    if (remote != null || exclusive == null) ControlRow("播放模式") {
                        val bitPerfect = if (remote != null) output?.bitPerfect ?: true else localMode == OutputMode.BIT_EXACT
                        Segmented(listOf(true to "Bit-perfect", false to "一般"), bitPerfect, fill = false) { v ->
                            if (remote != null) send("mode") { put("id", if (v) "bitPerfect" else "normal") }
                            else PlaybackSettings.setOutputMode(if (v) OutputMode.BIT_EXACT else OutputMode.NORMAL)
                        }
                    }
                    if (remote != null) ControlRow("獨占 USB") {
                        Toggle(output?.hog == true) { on -> send("hog") { put("flag", on) } }
                    }
                }
            }
            item {
                Column {
                    nodes.forEachIndexed { i, node ->
                        Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            Column(Modifier.width(14.dp).fillMaxHeight(), horizontalAlignment = Alignment.CenterHorizontally) {
                                Box(Modifier.height(22.dp), contentAlignment = Alignment.Center) {
                                    QualityDot(node.color?.let(::hexColor) ?: tierColor, Tokens.Dot.medium)
                                }
                                if (i < nodes.lastIndex) Box(Modifier.width(2.dp).weight(1f).background(c.separator))
                            }
                            Column(Modifier.weight(1f).padding(bottom = 14.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(node.title, style = VerbatimTheme.type.headline.weight(700).copy(lineHeight = 22.sp), color = c.textPrimary)
                                node.lines.forEach { Text(it, style = VerbatimTheme.type.caption, color = c.textSecondary) }
                                node.notes.forEach { Text(it, style = VerbatimTheme.type.caption, color = c.accent) }
                            }
                        }
                    }
                }
            }
            item {
                Column(Modifier.fillMaxWidth().drawBehind {
                    drawLine(c.separator, androidx.compose.ui.geometry.Offset.Zero, androidx.compose.ui.geometry.Offset(size.width, 0f), 1.dp.toPx())
                }.padding(top = 14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("整條路徑取最差的一級", style = VerbatimTheme.type.caption.weight(600), color = c.textTertiary)
                    SignalQuality.entries.chunked(3).forEach { row ->
                        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                            row.forEach { q ->
                                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                    QualityDot(q.color)
                                    Text(q.title, style = VerbatimTheme.type.caption.weight(600), color = c.textSecondary)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** DAC 音量的 −／+ 小圓鈕（32）。 */
@Composable
private fun VolumeStep(label: String, description: String, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    Box(
        Modifier.size(32.dp).clip(CircleShape).background(c.surface).clickable(onClick = onClick)
            .semantics { contentDescription = description },
        contentAlignment = Alignment.Center,
    ) { Text(label, style = VerbatimTheme.type.body.weight(700).copy(fontSize = 18.sp), color = c.textPrimary) }
}

@Composable
private fun ControlRow(label: String, content: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().height(48.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = VerbatimTheme.type.body, color = VerbatimTheme.colors.textSecondary, modifier = Modifier.weight(1f))
        content()
    }
}

/** 設計稿的開關（52×32，開的時候 accent 底）。 */
@Composable
fun Toggle(on: Boolean, onChange: (Boolean) -> Unit) {
    val c = VerbatimTheme.colors
    val x by animateDpAsState(if (on) 20.dp else 0.dp, label = "toggle")
    Box(
        Modifier.size(52.dp, 32.dp).clip(CircleShape).background(if (on) c.accent else c.overlayStrong.copy(alpha = 0.12f + c.overlayStrong.alpha))
            .clickable { onChange(!on) }.padding(4.dp),
    ) { Box(Modifier.padding(start = x).size(24.dp).shadow(Tokens.Effect.fine.dp, CircleShape).clip(CircleShape).background(if (on) c.onAccent else Color.White)) }
}

/** 手機自己播時的訊號路徑：來源 → 處理 → 交給系統。 */
private fun localNodes(
    meta: androidx.media3.common.MediaMetadata?, snapshot: OutputSnapshot, quality: QualityInfo?, dac: UsbDac.Status?,
    exclusive: UsbExclusive.Active?, volume: UsbExclusive.Volume?,
): List<PathNode> {
    val hex = quality?.color?.let { "#%06X".format(0xFFFFFF and it.toArgb()) }
    val src = snapshot.source
    val out = snapshot.output
    val reasons = snapshot.result?.reasons.orEmpty()
    val sourceNode = PathNode("來源", listOfNotNull(listOfNotNull(meta?.title?.toString(), meta?.artist?.toString()).joinToString(" — "),
        src?.let { sourceLabel(it.mimeType, it.bitDepth, it.sampleRate) }), emptyList(), hex)
    if (exclusive != null) {
        val x = exclusive
        val fmt = "${x.bitDepth}-bit · ${khz(x.sampleRate)} kHz"
        return listOf(
            sourceNode,
            PathNode("處理", listOf("沒有處理（不套用 ReplayGain、不調整音量）"), emptyList(), hex),
            PathNode(
                "Verbatim USB 驅動",
                listOf(
                    when {
                        x.sourceBits == x.bitDepth -> "直接送到 DAC：$fmt（跟來源相同，不重新取樣）"
                        x.exact -> "直接送到 DAC：$fmt（${x.sourceBits}-bit 補 0 放進 ${x.bitDepth}-bit，數值不變）"
                        else -> "直接送到 DAC：$fmt（DAC 最高 ${x.bitDepth}-bit，來源 ${x.sourceBits}-bit 會截掉低位）"
                    },
                    "不經過 Android 混音器；其他 App 的聲音不會混進來",
                ),
                listOfNotNull(if (x.idle) "暫停超過 1 分鐘，DAC 暫時交還系統；繼續播放時再接管" else null),
                hex,
            ),
            PathNode("USB DAC", listOfNotNull(x.deviceName, volume?.let { "硬體音量 %.1f dB（用手機音量鍵調整）".format(it.db) }), emptyList(), hex),
        )
    }
    return listOfNotNull(
        sourceNode,
        PathNode("處理", if (reasons.isEmpty()) listOf("沒有處理（音量 1.0）") else reasons, emptyList(), hex),
        out?.let {
            PathNode("Android 音訊", listOf("交給系統：" + outputLabel(it.encoding, it.sampleRate)),
                (if (dac == null) listOf("系統之後的路徑要用 dumpsys media.audio_flinger 確認") else emptyList()), hex)
        },
        dac?.let { d -> PathNode("USB DAC", listOf(d.name) + dacLines(d), dacNotes(d), hex) },
    )
}

private fun dacLines(d: UsbDac.Status): List<String> {
    val a = d.applied
    return when {
        d.unsupported -> listOf("由系統決定格式（Android 14 以上才能指定）")
        a == null -> listOf("由系統決定格式")
        a.matched -> listOf("以 ${a.bitDepth}-bit · ${khz(a.sampleRate)} kHz 開啟（跟來源相同，不重新取樣）") +
            listOfNotNull(a.measured?.let { "實測播放速度 ×%.3f（正常）".format(it) })
        a.clockFault -> listOf("這台 DAC 在 ${khz(a.sampleRate)} kHz 播放速度不對，改由系統轉換取樣率") +
            listOfNotNull(a.measured?.let { "實測播放速度 ×%.3f".format(it) })
        else -> listOf("DAC 不支援 ${khz(a.sampleRate)} kHz，由系統轉換")
    }
}

private fun dacNotes(d: UsbDac.Status): List<String> = listOfNotNull(
    if (!d.volumeAtMax) "手機音量沒有開到最大：系統會調整音量，數值會改變。建議手機音量開滿，用 DAC 調音量" else null,
    if (d.applied != null && !d.unsupported) "仍經過 Android 混音器；有其他 App 同時出聲時會混在一起" else null,
)

private fun hexColor(hex: String): Color? = runCatching { Color(android.graphics.Color.parseColor(hex)) }.getOrNull()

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
        val shape = CoverShape // 圓角跟著大小變
        Box(
            Modifier.fillMaxSize()
                .shadow(lerp(0.dp, 24.dp, big), shape, clip = false)
                .clip(shape)
                .background(VerbatimTheme.colors.surface),
        ) {
            if (request != null) key(CoverCache.revision) { AsyncImage(request, null, contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize()) }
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

/** 進度條（設計稿 Progress）：4 高的軌道、已緩衝、已播放、16 的圓點；點擊或拖曳跳轉。 */
@Composable
private fun ProgressBar(state: PlayerUiState, player: Player) {
    val c = VerbatimTheme.colors
    var dragging by remember { mutableStateOf<Float?>(null) }
    val duration = state.durationMs.coerceAtLeast(1)
    val fraction = dragging ?: (state.positionMs.toFloat() / duration).coerceIn(0f, 1f)
    val buffered = (player.bufferedPosition.toFloat() / duration).coerceIn(fraction, 1f)
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        BoxWithConstraints(
            Modifier
                .fillMaxWidth()
                .height(16.dp)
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
            // 進度條（方案 A 中性）：已播放＝主要文字色，軌道與緩衝＝分隔線色（緩衝疊一層）
            val track = Tokens.Seek.track.dp
            val knob = Tokens.Seek.knob.dp
            Box(Modifier.fillMaxWidth().height(track).clip(CircleShape).background(c.separator)) {
                Box(Modifier.fillMaxWidth(buffered).fillMaxHeight().background(c.separator))
                Box(Modifier.fillMaxWidth(fraction).fillMaxHeight().background(c.textPrimary))
            }
            Box(Modifier.padding(start = (maxWidth * fraction - knob / 2).coerceIn(0.dp, maxWidth - knob)).size(knob).shadow(Tokens.Effect.fine.dp, CircleShape).clip(CircleShape).background(c.textPrimary))
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            val pos = (fraction * duration).toLong() / 1000
            Text(formatDuration(pos), style = VerbatimTheme.type.caption, color = c.textSecondary)
            Text("−" + formatDuration((duration / 1000 - pos).coerceAtLeast(0)), style = VerbatimTheme.type.caption, color = c.textSecondary)
        }
    }
}

/** 歌詞／佇列頁底下的細進度條（不能拖）。 */
@Composable
private fun ThinProgress(state: PlayerUiState) {
    val c = VerbatimTheme.colors
    val fraction = (state.positionMs.toFloat() / state.durationMs.coerceAtLeast(1)).coerceIn(0f, 1f)
    Box(Modifier.fillMaxWidth().height(Tokens.Seek.thin.dp).clip(CircleShape).background(c.separator)) {
        Box(Modifier.fillMaxWidth(fraction).fillMaxHeight().background(c.textPrimary))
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
