package com.lumakes.verbatim.playback

import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ShuffleOrder.DefaultShuffleOrder

/**
 * 佇列編輯：調整「接下來播放」的順序、移除單首。
 * 位置一律以「目前這首之後的第幾首」表示（1 = 下一首），跟佇列畫面看到的順序一致。
 */
object QueueEdit {

    fun <T> move(list: List<T>, from: Int, to: Int): List<T> {
        if (from == to) return list
        val result = list.toMutableList()
        result.add(to, result.removeAt(from))
        return result
    }

    /** 隨機播放時的完整播放順序（可能包含已經播過、排在目前這首之前的曲目）。 */
    fun shuffledOrder(player: Player): IntArray {
        val timeline = player.currentTimeline
        if (timeline.isEmpty) return IntArray(0)
        val order = ArrayList<Int>(timeline.windowCount)
        var i = timeline.getFirstWindowIndex(true)
        while (i != C.INDEX_UNSET && order.size < timeline.windowCount) {
            order += i
            i = timeline.getNextWindowIndex(i, Player.REPEAT_MODE_OFF, true)
        }
        return order.toIntArray()
    }

    /** 在播放順序 [order] 裡，把 [current] 之後第 [from] 首移到第 [to] 首。 */
    fun moveAfter(order: IntArray, current: Int, from: Int, to: Int): IntArray {
        val base = order.indexOf(current)
        require(base >= 0 && from >= 1 && to >= 1 && base + from < order.size && base + to < order.size)
        return move(order.toList(), base + from, base + to).toIntArray()
    }

    /**
     * 照順序播放時直接移動 media item；隨機播放時改寫隨機順序，播放清單本身不動。
     * 兩種做法都不會中斷目前這首。
     */
    fun moveUpcoming(player: Player, from: Int, to: Int) {
        if (from == to) return
        val current = player.currentMediaItemIndex
        if (player.shuffleModeEnabled) {
            val exo = player as? ExoPlayer ?: return
            val order = moveAfter(shuffledOrder(player), current, from, to)
            exo.setShuffleOrder(DefaultShuffleOrder(order, System.nanoTime()))
        } else {
            player.moveMediaItem(current + from, current + to)
        }
    }

    /**
     * 在「接下來」清單點一首（[index] 是 media item 的索引，docs/SHUFFLE.md「修訂（2026-12-27）」）：
     * 下一首之後的歌先移到目前這首後面再播，中間的歌留著（不算播過）；點下一首就直接跳過去。
     * 隨機播放時改寫隨機順序（原順序不動，跟拖曳一樣），照順序播放時移動 media item。
     * 遙控 Mac 時不在這裡移動，交給 Mac 的 jump。
     */
    fun playFromUpcoming(player: Player, index: Int) {
        val current = player.currentMediaItemIndex
        var target = index
        val exo = player as? ExoPlayer
        if (exo != null && index != current) {
            if (player.shuffleModeEnabled) {
                val order = shuffledOrder(player)
                if (order.indexOf(index) > order.indexOf(current) + 1) {
                    exo.setShuffleOrder(DefaultShuffleOrder(ShuffleOrders.playNext(order, current, index), System.nanoTime()))
                }
            } else if (index > current + 1) {
                player.moveMediaItem(index, current + 1)
                target = current + 1
            }
        }
        player.seekTo(target, 0)
        player.play()
    }

    /** 復原移除需要的資料：原位置、原 MediaItem，隨機播放時還有移除前的隨機順序。 */
    class Removal(val index: Int, val item: MediaItem, val shuffleOrder: IntArray?, val countAfter: Int)

    /** 移除佇列中的一首（[index] 是 media item 的索引）；目前正在播的那首不移除。 */
    fun remove(player: Player, index: Int): Removal? {
        if (index == player.currentMediaItemIndex || index !in 0 until player.mediaItemCount) return null
        val item = player.getMediaItemAt(index)
        val order = if (player.shuffleModeEnabled) shuffledOrder(player) else null
        player.removeMediaItem(index)
        return Removal(index, item, order, player.mediaItemCount)
    }

    /**
     * 放回原位置。隨機播放時 ExoPlayer 會把新加入的曲目插到隨機位置，所以要把移除前的隨機順序設回去。
     * 移除後佇列又被改過（數量對不上）就不復原，避免放錯位置。
     */
    fun undo(player: Player, removal: Removal): Boolean {
        if (player.mediaItemCount != removal.countAfter || removal.index > player.mediaItemCount) return false
        // 放回一個新的 MediaItem 物件（內容相同）：佇列畫面用物件區分列，
        // 若沿用舊物件，會接手剛被滑掉、還在淡出的那一列的「已移除」狀態，又被移除一次
        player.addMediaItem(removal.index, removal.item.buildUpon().build())
        val order = removal.shuffleOrder
        if (order != null && player.shuffleModeEnabled && order.size == player.mediaItemCount) {
            (player as? ExoPlayer)?.setShuffleOrder(DefaultShuffleOrder(order, System.nanoTime()))
        }
        return true
    }
}
