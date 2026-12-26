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
 * 不管從哪裡打開隨機（App 的按鈕、小工具、系統媒體控制、藍牙），最後都是播放器的 shuffleModeEnabled 變成 true，
 * 這裡聽到就把順序換成「目前這首不動、只打亂接下來的」，不會退回 ExoPlayer 預設的亂數。
 * 要套用自己算好的順序（「隨機」鈕、點歌、還原佇列）用 [setOrder]。
 * 重複全部時每一輪重新打亂（見 ShuffleOrders.planRound）。全部在主執行緒。
 */
object ShuffleController {
    /** [setOrder] 剛打開隨機：順序已經設好，不要重算。 */
    private var prepared = false
    /** 重複全部：最後一首播放中、等著換到下一輪。 */
    private var plan: ShuffleOrders.RoundPlan? = null
    private var lastIndex = C.INDEX_UNSET

    fun attach(player: ExoPlayer) {
        player.addListener(object : Player.Listener {
            override fun onShuffleModeEnabledChanged(shuffleModeEnabled: Boolean) {
                if (!shuffleModeEnabled) return
                if (prepared) { prepared = false; return }
                val count = player.mediaItemCount
                if (count == 0) return
                apply(player, ShuffleOrders.enable(tracks(player), player.currentMediaItemIndex.coerceIn(0, count - 1)))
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

    private fun apply(player: ExoPlayer, order: IntArray) {
        player.setShuffleOrder(DefaultShuffleOrder(order, System.nanoTime()))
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
