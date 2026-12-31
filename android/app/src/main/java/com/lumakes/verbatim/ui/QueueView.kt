package com.lumakes.verbatim.ui

import com.lumakes.verbatim.ui.theme.Tokens
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.withFrameNanos
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.TextButton
import androidx.compose.material3.Icon
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.SwipeToDismissBoxValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import com.lumakes.verbatim.playback.QueueEdit
import com.lumakes.verbatim.playback.RemoteMacPlayer
import com.lumakes.verbatim.download.DownloadStore
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.height
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.unit.sp
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.OnArt
import com.lumakes.verbatim.ui.theme.weight

private data class QueueEntry(val index: Int, val item: MediaItem) {
    // 同一首歌可能在佇列裡出現兩次，所以用 MediaItem 物件本身區分；移動後 index 會變，key 不會
    val key = "${item.mediaId}@${System.identityHashCode(item)}"
}

/** 依實際播放順序（含隨機順序）列出目前這首與接下來的曲目。 */
private fun upcoming(player: Player): List<QueueEntry> {
    val timeline = player.currentTimeline
    if (timeline.isEmpty) return emptyList()
    val result = ArrayList<QueueEntry>(player.mediaItemCount)
    var i = player.currentMediaItemIndex
    while (i != C.INDEX_UNSET && result.size < player.mediaItemCount) {
        result += QueueEntry(i, player.getMediaItemAt(i))
        i = timeline.getNextWindowIndex(i, Player.REPEAT_MODE_OFF, player.shuffleModeEnabled)
    }
    return result
}

private val RowSpacing = 2.dp

/**
 * 佇列：點一首就跳過去播（中間的歌算播過，見 QueueEdit.playFromUpcoming）；右側把手拖曳調整順序；往左滑移除。
 * 拖曳過程只改畫面上的順序，放開時才一次套用到 player，避免拖到一半佇列被重排。
 */
@Composable
fun QueueView(player: Player, state: PlayerUiState, modifier: Modifier = Modifier) {
    var entries by remember(player) { mutableStateOf(upcoming(player)) }
    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onEvents(player: Player, events: Player.Events) {
                if (events.containsAny(
                        Player.EVENT_TIMELINE_CHANGED, Player.EVENT_MEDIA_ITEM_TRANSITION,
                        Player.EVENT_SHUFFLE_MODE_ENABLED_CHANGED, Player.EVENT_REPEAT_MODE_CHANGED,
                    )
                ) entries = upcoming(player)
            }
        }
        player.addListener(listener)
        entries = upcoming(player)
        onDispose { player.removeListener(listener) }
    }

    // 拖曳中的暫存順序與位移
    var dragList by remember { mutableStateOf<List<QueueEntry>?>(null) }
    var dragKey by remember { mutableStateOf<String?>(null) }
    var dragFrom by remember { mutableIntStateOf(-1) }
    var dragOffset by remember { mutableFloatStateOf(0f) }
    var rowStep by remember { mutableFloatStateOf(0f) } // 一列高度＋間距（px）
    val density = LocalDensity.current
    val spacingPx = with(density) { RowSpacing.toPx() }
    val edgePx = with(density) { 72.dp.toPx() }
    val maxSpeedPx = with(density) { 10.dp.toPx() }
    val listState = rememberLazyListState()
    var undo by remember { mutableStateOf<QueueEdit.Removal?>(null) }

    fun startDrag(key: String) {
        dragList = entries
        dragKey = key
        dragFrom = entries.indexOfFirst { it.key == key }
        dragOffset = 0f
    }

    fun drag(dy: Float) {
        var list = dragList ?: return
        if (rowStep <= 0f) return
        dragOffset += dy
        var pos = list.indexOfFirst { it.key == dragKey }
        // 超過半列就跟鄰居交換；第 0 列是正在播放，不能換過去
        while (dragOffset > rowStep / 2 && pos < list.lastIndex) {
            list = QueueEdit.move(list, pos, pos + 1); pos++; dragOffset -= rowStep
        }
        while (dragOffset < -rowStep / 2 && pos > 1) {
            list = QueueEdit.move(list, pos, pos - 1); pos--; dragOffset += rowStep
        }
        dragList = list
    }

    fun endDrag() {
        val list = dragList
        val to = list?.indexOfFirst { it.key == dragKey } ?: -1
        if (list != null && dragFrom >= 1 && to >= 1 && to != dragFrom && list.size == entries.size) {
            QueueEdit.moveUpcoming(player, dragFrom, to)
            entries = upcoming(player)
            undo = null // 佇列順序變了，舊的復原資料不再可靠
        }
        dragList = null; dragKey = null; dragFrom = -1; dragOffset = 0f
    }

    // 拖到列表上下緣時自動捲動；捲多少就把同樣距離加回拖曳位移，讓這一列停在手指下
    LaunchedEffect(dragKey) {
        if (dragKey == null) return@LaunchedEffect
        while (isActive) {
            withFrameNanos { }
            val info = listState.layoutInfo
            val item = info.visibleItemsInfo.firstOrNull { it.key == dragKey } ?: continue
            val top = item.offset + dragOffset
            val bottom = top + item.size
            val speed = when {
                bottom > info.viewportEndOffset - edgePx -> ((bottom - info.viewportEndOffset + edgePx) / edgePx).coerceIn(0f, 1f) * maxSpeedPx
                top < info.viewportStartOffset + edgePx -> -((info.viewportStartOffset + edgePx - top) / edgePx).coerceIn(0f, 1f) * maxSpeedPx
                else -> 0f
            }
            if (speed != 0f) {
                val used = listState.scrollBy(speed)
                if (used != 0f) drag(used)
            }
        }
    }

    LaunchedEffect(undo) {
        if (undo != null) { delay(5_000); undo = null }
    }

    val shown = dragList ?: entries
    val downloads by DownloadStore.downloads.collectAsStateWithLifecycle()
    val remote = player as? RemoteMacPlayer
    val upcomingCount = remote?.upcomingCount?.takeIf { it > 0 } ?: (shown.size - 1).coerceAtLeast(0)
    // 若確認期間換歌、改變順序或切換播放裝置，取消原本的清除。
    var confirmsClear by remember(player, entries, upcomingCount) { mutableStateOf(false) }
    if (confirmsClear) AlertDialog(
        onDismissRequest = { confirmsClear = false },
        title = { Text("清除接下來的 $upcomingCount 首歌？") },
        text = { Text("目前播放的歌曲和前面播過的歌都會保留。") },
        confirmButton = {
            TextButton(onClick = {
                confirmsClear = false
                if (remote != null) {
                    remote.clearUpcoming()
                } else if (entries == upcoming(player)) {
                    val indices = entries.drop(1).map { it.index }
                    for (range in QueueEdit.removalRanges(indices)) {
                        player.removeMediaItems(range.first, range.last + 1)
                    }
                }
                undo = null
                entries = upcoming(player)
            }) { Text("清除") }
        },
        dismissButton = { TextButton(onClick = { confirmsClear = false }) { Text("取消") } },
    )
    Column(modifier, verticalArrangement = Arrangement.spacedBy(16.dp)) {
    // 隨機、重複（設計稿 Mode Toggles）
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        ModeToggle(Sym.shuffle, "隨機", state.shuffle, Modifier.weight(1f)) { player.shuffleModeEnabled = !state.shuffle }
        ModeToggle(
            if (state.repeatMode == Player.REPEAT_MODE_ONE) Sym.repeatOne else Sym.repeat,
            when (state.repeatMode) { Player.REPEAT_MODE_ONE -> "單曲重複"; Player.REPEAT_MODE_ALL -> "重複"; else -> "重複" },
            state.repeatMode != Player.REPEAT_MODE_OFF, Modifier.weight(1f),
        ) {
            player.repeatMode = when (state.repeatMode) {
                Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ALL
                Player.REPEAT_MODE_ALL -> Player.REPEAT_MODE_ONE
                else -> Player.REPEAT_MODE_OFF
            }
        }
    }
    Row(verticalAlignment = Alignment.Bottom) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text("接下來播放", style = VerbatimTheme.type.sectionTitle, color = OnArt.primary)
            Text("$upcomingCount 首", style = VerbatimTheme.type.caption, color = OnArt.dim)
        }
        if (upcomingCount > 0) Text("清除", style = VerbatimTheme.type.headline, color = VerbatimTheme.colors.accent,
            modifier = Modifier.quietClickable { confirmsClear = true })
    }
    Box(Modifier.weight(1f).fillMaxWidth()) {
    LazyColumn(Modifier.fillMaxSize().queueFade(), state = listState, contentPadding = PaddingValues(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(RowSpacing)) {
        if (shown.size <= 1) {
            item { Text("接下來沒有歌了", style = VerbatimTheme.type.body, color = OnArt.dim, modifier = Modifier.padding(top = 8.dp)) }
            return@LazyColumn
        }
        items(shown.drop(1), key = { it.key }) { entry ->
            val dragging = entry.key == dragKey
            Box(
                Modifier
                    .animateItem(placementSpec = if (dragging || dragKey == null) null else androidx.compose.animation.core.spring())
                    .zIndex(if (dragging) 1f else 0f)
                    .graphicsLayer { if (dragging) { translationY = dragOffset; scaleX = 1.02f; scaleY = 1.02f } }
                    .onSizeChanged { rowStep = it.height + spacingPx },
            ) {
                RemovableRow(
                    enabled = dragKey == null,
                    onRemove = {
                        undo = QueueEdit.remove(player, entry.index)
                        entries = upcoming(player)
                    },
                ) {
                    QueueRow(
                        entry, downloaded = downloads[entry.item.mediaId]?.completed == true, dragging = dragging,
                        handle = Modifier.pointerInput(entry.key) {
                            detectDragGestures(
                                onDragStart = { startDrag(entry.key) },
                                onDragEnd = { endDrag() },
                                onDragCancel = { endDrag() },
                            ) { change, amount -> change.consume(); drag(amount.y) }
                        },
                        onClick = { QueueEdit.playFromUpcoming(player, entry.index) },
                    )
                }
            }
        }
    }
    val removed = undo
    androidx.compose.animation.AnimatedVisibility(
        removed != null, Modifier.align(Alignment.BottomCenter).padding(bottom = 8.dp),
        enter = fadeIn() + slideInVertically { it / 2 }, exit = fadeOut() + slideOutVertically { it / 2 },
    ) {
        // 消失動畫期間 undo 已經是 null，保留最後一筆來顯示
        val last = remember { mutableStateOf(removed) }
        if (removed != null) last.value = removed
        val shownRemoval = last.value ?: return@AnimatedVisibility
        UndoBar(shownRemoval.item.mediaMetadata.title?.toString().orEmpty()) {
            if (QueueEdit.undo(player, shownRemoval)) entries = upcoming(player)
            undo = null
        }
    }
    }
    }
}

@Composable
private fun ModeToggle(icon: String, label: String, active: Boolean, modifier: Modifier, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    val fg = if (active) c.onAccent else OnArt.primary
    Row(
        modifier.height(40.dp).quietClickable(onClick).clip(CircleShape).background(if (active) c.accent else c.overlay),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.CenterHorizontally),
    ) {
        Symbol(icon, IconSize.inline, tint = fg, filled = active)
        Text(label, style = VerbatimTheme.type.callout.weight(700), color = fg)
    }
}

/** 列表上緣淡出（捲動時不會硬切在標題下方）。 */
private fun Modifier.queueFade() = graphicsLayer { compositingStrategy = androidx.compose.ui.graphics.CompositingStrategy.Offscreen }
    .drawWithContent {
        drawContent()
        drawRect(Brush.verticalGradient(0f to Color.Transparent, 0.04f to Color.Black, 0.9f to Color.Black, 1f to Color.Transparent), blendMode = androidx.compose.ui.graphics.BlendMode.DstIn)
    }

@Composable
private fun UndoBar(title: String, onUndo: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clip(Corner.control)
            .background(Color(0xE61C1C1E))
            .padding(start = 16.dp, end = 4.dp, top = 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text("已移除〈$title〉", style = VerbatimTheme.type.caption, color = OnArt.primary, maxLines = 1,
            overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
        Text("復原", style = VerbatimTheme.type.body.weight(600), color = OnArt.primary,
            modifier = Modifier.quietClickable(onUndo).padding(horizontal = 14.dp, vertical = 10.dp))
    }
}

/** 往左滑移除；滑動時只在露出來的區域畫紅底，不會透到半透明的列上。 */
@Composable
private fun RemovableRow(enabled: Boolean, onRemove: () -> Unit, content: @Composable () -> Unit) {
    val state = rememberSwipeToDismissBoxState()
    val density = LocalDensity.current
    SwipeToDismissBox(
        state = state,
        enableDismissFromStartToEnd = false,
        gesturesEnabled = enabled,
        onDismiss = { if (it == SwipeToDismissBoxValue.EndToStart) onRemove() },
        backgroundContent = {
            val revealed = with(density) { (-runCatching { state.requireOffset() }.getOrDefault(0f)).coerceAtLeast(0f).toDp() }
            Box(Modifier.fillMaxSize()) {
                Box(
                    Modifier.align(Alignment.CenterEnd).fillMaxHeight().width(revealed)
                        .clip(RoundedCornerShape(8.dp)).background(VerbatimTheme.colors.danger),
                    contentAlignment = Alignment.Center,
                ) {
                    if (revealed > 40.dp) Symbol(Sym.delete, IconSize.row, tint = Color.White, contentDescription = "移除")
                }
            }
        },
    ) { content() }
}

@Composable
private fun QueueRow(entry: QueueEntry, downloaded: Boolean, dragging: Boolean = false, handle: Modifier? = null, onClick: () -> Unit) {
    val meta = entry.item.mediaMetadata
    val line = VerbatimTheme.colors.overlay
    Row(
        Modifier
            .fillMaxWidth()
            .height(Tokens.RowSize.standard.dp)
            .quietClickable(onClick)
            .background(if (dragging) VerbatimTheme.colors.overlayStrong else Color.Transparent)
            .drawBehind { drawLine(color = line, start = androidx.compose.ui.geometry.Offset(0f, size.height), end = androidx.compose.ui.geometry.Offset(size.width, size.height), strokeWidth = 1f) },
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        CoverArt(meta.artworkUri?.toString(), Modifier.size(Tokens.RowSize.coverStandard.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(meta.title?.toString().orEmpty(), style = VerbatimTheme.type.headline, color = OnArt.primary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(listOfNotNull("已下載".takeIf { downloaded }, meta.artist?.toString()).joinToString(" · "),
                style = VerbatimTheme.type.caption, color = OnArt.dim, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        if (handle != null) {
            // 把手放大觸控區，拖曳手勢在這裡吃掉，不會觸發列表捲動或關閉 Now Playing
            Box(handle.size(44.dp), contentAlignment = Alignment.CenterEnd) {
                Symbol(Sym.dragHandle, IconSize.row, tint = OnArt.faint, contentDescription = "拖曳排序")
            }
        }
    }
}
