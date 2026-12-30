@file:OptIn(androidx.media3.common.util.UnstableApi::class)

package com.lumakes.verbatim.playback

import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ShuffleOrder.DefaultShuffleOrder

/**
 * 隨機模式：用 ExoPlayer 的 shuffle mode，隨機順序換成我們算的（ShuffleOrders、SmartShuffle）。
 *
 * 記住這一輪播過的歌（docs/SHUFFLE.md「修訂（2026-12-27）」），不管怎麼切換隨機，接下來的歌只會因為真的播過才變少。
 * 不管從哪裡打開、關掉隨機（App 的按鈕、小工具、系統媒體控制、藍牙），最後都是播放器的 shuffleModeEnabled 改變，這裡聽到就：
 * - 打開：隨機順序換成「播過的＋目前這首＋還沒播過的打亂」，不會退回 ExoPlayer 預設的亂數。
 * - 關掉：時間軸重排成「播過的＋目前這首＋原順序從下一首繞一圈、還沒播過的」，不是 ExoPlayer 預設的「從目前這首的位置接著播」。
 * 要套用自己算好的順序（「隨機」鈕、點歌、還原佇列）用 [setOrder]，換新清單照順序播用 [setInOrder]。
 * 重複全部時每一輪重新打亂（見 ShuffleOrders.planRound）。全部在主執行緒。
 */
object ShuffleController {
    /** [setOrder]／[setInOrder] 剛切換隨機：順序已經設好，不要重算、不要重排。 */
    private var prepared = false
    /** 重複全部：最後一首播放中、等著換到下一輪。 */
    private var plan: ShuffleOrders.RoundPlan? = null
    private var lastIndex = C.INDEX_UNSET
    /** 這一輪播過的歌：歌曲 ID → 播過幾份。 */
    private val played = HashMap<String, Int>()

    fun attach(player: ExoPlayer) {
        player.addListener(object : Player.Listener {
            override fun onShuffleModeEnabledChanged(shuffleModeEnabled: Boolean) {
                if (prepared) { prepared = false; return }
                val count = player.mediaItemCount
                if (count == 0) return
                val current = player.currentMediaItemIndex.coerceIn(0, count - 1)
                if (shuffleModeEnabled) apply(player, ShuffleOrders.enable(tracks(player), current, played))
                // ExoPlayer 這時已經改照時間軸走，但隨機順序還在，QueueEdit.shuffledOrder 拿得到剛才實際播放的順序
                else reorder(player, ShuffleOrders.disable(QueueEdit.shuffledOrder(player), current, ids(player), played))
            }

            override fun onMediaItemTransition(mediaItem: MediaItem?, reason: Int) {
                // 單曲重複又從頭播：沒有換歌
                if (mediaItem == null || reason == Player.MEDIA_ITEM_TRANSITION_REASON_REPEAT) return
                // 重複全部從最後一首換到第一首（自動換曲或按下一首）：新一輪，播過的紀錄清空。換清單不算（Queue.play 自己決定）
                if (reason != Player.MEDIA_ITEM_TRANSITION_REASON_PLAYLIST_CHANGED && player.repeatMode == Player.REPEAT_MODE_ALL) {
                    val order = playbackOrder(player)
                    if (order.size > 1 && lastIndex == order.last() && player.currentMediaItemIndex == order.first()) played.clear()
                }
                markPlayed(player)
            }

            override fun onEvents(p: Player, events: Player.Events) {
                if (events.containsAny(
                        Player.EVENT_MEDIA_ITEM_TRANSITION, Player.EVENT_TIMELINE_CHANGED,
                        Player.EVENT_SHUFFLE_MODE_ENABLED_CHANGED, Player.EVENT_REPEAT_MODE_CHANGED,
                    )
                ) checkRound(player, events.contains(Player.EVENT_MEDIA_ITEM_TRANSITION))
            }
        })
    }

    /** 套用算好的隨機順序（[order] 是佇列索引的排列）；隨機還沒開就順便打開。 */
    fun setOrder(player: ExoPlayer, order: IntArray) {
        apply(player, order)
        if (!player.shuffleModeEnabled) {
            prepared = true
            player.shuffleModeEnabled = true
        }
    }

    /** 換了新清單、照清單順序播（「播放」鈕、隨機關著時點歌）：關掉隨機，佇列不重排。 */
    fun setInOrder(player: ExoPlayer) {
        if (player.shuffleModeEnabled) {
            prepared = true
            player.shuffleModeEnabled = false
        }
    }

    /** 新一輪（點別的清單、按「播放」「隨機」鈕）：播過的紀錄清空。在換佇列之前呼叫，換上來的第一首會在換曲時記成播過。 */
    fun newRound() = played.clear()

    /** 還原保存的佇列之後呼叫（隨機順序設好、還沒打開隨機之前）：照播放順序，目前這首和它前面的都算播過。 */
    fun restorePlayed(player: ExoPlayer) {
        if (player.mediaItemCount == 0) return
        played.clear()
        played.putAll(ShuffleOrders.history(playbackOrder(player), player.currentMediaItemIndex, ids(player)))
    }

    /** 在「接下來」清單點了 [index]、跳過去之前呼叫：目前這首和它中間滑過的歌算播過（點的那首在換曲時記）。 */
    fun skipTo(player: ExoPlayer, index: Int) {
        val ids = ids(player)
        for (i in ShuffleOrders.skipped(playbackOrder(player), player.currentMediaItemIndex, index)) {
            ShuffleOrders.markPlayed(played, ids[i], ids.count { it == ids[i] })
        }
    }

    private fun apply(player: ExoPlayer, order: IntArray) {
        player.setShuffleOrder(DefaultShuffleOrder(order, System.nanoTime()))
    }

    private fun markPlayed(player: ExoPlayer) {
        val id = player.currentMediaItem?.mediaId ?: return
        ShuffleOrders.markPlayed(played, id, (0 until player.mediaItemCount).count { player.getMediaItemAt(it).mediaId == id })
    }

    /**
     * 時間軸排成 [target]（現在的索引照新順序排）。目前這首的 MediaItem 不動，只換掉它後面、前面兩段（兩次 replaceMediaItems），
     * 所以目前這首不會中斷、不算換曲（播放紀錄、scrobble 不受影響）；ExoPlayer 會依新的時間軸重新預載下一首，無縫銜接照常。
     * 不一首一首 moveMediaItem：播過的歌多時要搬幾百次，每次都會通知所有 listener（含 MediaSession 同步給系統的佇列）。
     */
    private fun reorder(player: ExoPlayer, target: IntArray) {
        if (target.indices.all { target[it] == it }) return
        val current = player.currentMediaItemIndex
        val at = target.indexOf(current)
        val items = target.map(player::getMediaItemAt)
        player.replaceMediaItems(current + 1, target.size, items.subList(at + 1, target.size))
        player.replaceMediaItems(0, current, items.subList(0, at))
    }

    private fun checkRound(player: ExoPlayer, transitioned: Boolean) {
        val current = player.currentMediaItemIndex
        val previous = lastIndex
        lastIndex = current
        if (!player.shuffleModeEnabled || player.repeatMode != Player.REPEAT_MODE_ALL || player.mediaItemCount < 2) return
        val order = QueueEdit.shuffledOrder(player)
        val p = plan
        val planned = p != null && order.contentEquals(p.bridge)
        // 第 2 步：從最後一首換到下一輪的第一首（自動換曲或按下一首）→ 換成下一輪的順序
        if (planned && transitioned && previous == p!!.bridge.last() && current == p.first) {
            plan = null
            apply(player, p.round)
            return
        }
        // 第 1 步：最後一首開始播，算好下一輪，讓預載拿到下一輪的第一首（順序被改過就重算）
        if (!planned) {
            plan = ShuffleOrders.planRound(tracks(player), order, current)?.also { apply(player, it.bridge) }
        }
    }

    /** 實際播放的順序：隨機時是隨機順序，否則就是時間軸。 */
    private fun playbackOrder(player: ExoPlayer): IntArray =
        if (player.shuffleModeEnabled) QueueEdit.shuffledOrder(player) else IntArray(player.mediaItemCount) { it }

    private fun ids(player: Player): List<String> = (0 until player.mediaItemCount).map { player.getMediaItemAt(it).mediaId }

    private fun tracks(player: Player): List<ShuffleTrack> = (0 until player.mediaItemCount).map { track(player.getMediaItemAt(it)) }

    /** MediaItem 的 extras 轉回打亂要用的資料（見 Queue.mediaItem）；舊版存的佇列沒有藝人鍵，就用藝人名稱。 */
    fun track(item: MediaItem): ShuffleTrack {
        val extras = item.mediaMetadata.extras
        val artistKeys = extras?.getString(Queue.EXTRA_ARTIST_KEYS)?.split('\n')
            ?: SmartShuffle.artistKeys(emptyList(), null, item.mediaMetadata.artist?.toString())
        val fromServer = extras?.takeIf { it.containsKey(Queue.EXTRA_PLAYED) }?.getLong(Queue.EXTRA_PLAYED)
        val played = listOfNotNull(fromServer, ScrobbleReporter.lastPlayed(item.mediaId)).maxOrNull()
        return ShuffleTrack(item.mediaId, artistKeys, extras?.getString(Queue.EXTRA_ALBUM_ID), played)
    }
}
