@file:OptIn(androidx.media3.common.util.UnstableApi::class)

package com.lumakes.verbatim.playback

import android.content.Context
import android.os.Bundle
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import androidx.core.net.toUri
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import com.lumakes.verbatim.data.PlayMode
import com.lumakes.verbatim.data.Song
import com.lumakes.verbatim.data.SubsonicUrls
import com.lumakes.verbatim.download.DownloadStore

object Queue {
    const val EXTRA_FORMAT = "format"
    const val EXTRA_STARRED = "starred"
    const val EXTRA_ALBUM_ID = "albumId"
    /** 隨機用的藝人鍵（SmartShuffle.artistKeys），多個用換行分隔。 */
    const val EXTRA_ARTIST_KEYS = "artistKeys"
    /** 上次播放（epoch 毫秒），隨機的「少重複」用。 */
    const val EXTRA_PLAYED = "played"

    fun mediaItem(urls: SubsonicUrls, song: Song): MediaItem =
        MediaItem.Builder()
            .setUri(urls.stream(song.id))
            .setMediaId(song.id)
            .setCustomCacheKey(song.id) // URL 帶 token/salt，重新登入會變；用歌曲 ID 當快取鍵
            .setMediaMetadata(
                MediaMetadata.Builder()
                    .setTitle(song.title)
                    .setArtist(song.artist)
                    .setAlbumTitle(song.album)
                    .setArtworkUri(
                        (DownloadStore.localCover(song.coverArt) ?: DownloadStore.localAlbumCover(song.albumId))?.toURI()?.toString()?.toUri()
                            ?: song.coverArt?.let { urls.coverArt(it, 600).toUri() },
                    )
                    .setExtras(Bundle().apply {
                        song.bitDepth?.let { putInt(OutputInspector.EXTRA_BIT_DEPTH, it) }
                        song.formatLabel?.let { putString(EXTRA_FORMAT, it) }
                        putBoolean(EXTRA_STARRED, song.starred)
                        song.albumId?.let { putString(EXTRA_ALBUM_ID, it) }
                        SmartShuffle.artistKeys(song.artistIds, song.artistId, song.artist).takeIf { it.isNotEmpty() }
                            ?.let { putString(EXTRA_ARTIST_KEYS, it.joinToString("\n")) }
                        song.played?.let { putLong(EXTRA_PLAYED, it) }
                        song.replayGain?.let { rg ->
                            rg.trackGain?.let { putFloat(ReplayGainController.EXTRA_TRACK_GAIN, it) }
                            rg.trackPeak?.let { putFloat(ReplayGainController.EXTRA_TRACK_PEAK, it) }
                            rg.albumGain?.let { putFloat(ReplayGainController.EXTRA_ALBUM_GAIN, it) }
                            rg.albumPeak?.let { putFloat(ReplayGainController.EXTRA_ALBUM_PEAK, it) }
                        }
                    })
                    .build(),
            )
            .build()

    /** 有下載過的封面就用本機檔（離線也看得到），否則向伺服器要。 */
    fun artworkUrl(urls: SubsonicUrls, coverId: String, size: Int): String =
        DownloadStore.localCover(coverId)?.toURI()?.toString() ?: urls.coverArt(coverId, size)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /**
     * 整張專輯／整批結果一起放進佇列，ExoPlayer 會預先緩衝下一首，讓同格式曲目無縫銜接。
     * MediaItem 在背景執行緒建立：大型播放清單（實測 1185 首）在主執行緒建立會 ANR。
     * 隨機怎麼處理見 [PlayMode]（docs/SHUFFLE.md「已決定」第 2、3 條）。
     */
    fun play(context: Context, urls: SubsonicUrls, songs: List<Song>, startIndex: Int, mode: PlayMode) {
        if (songs.isEmpty()) return
        val player = PlayerHolder.get(context)
        scope.launch {
            val shuffle = mode == PlayMode.SHUFFLE || (mode == PlayMode.PICK && player.shuffleModeEnabled)
            val queueIds = (0 until player.mediaItemCount).map { player.getMediaItemAt(it).mediaId }
            // 隨機開著時點同一份清單裡的歌：不換佇列、播過的紀錄留著，那首插到目前這首後面立刻播，其他歌的打亂順序不變。
            // 同一份清單只看歌一樣、不看順序：關掉再打開隨機後，原順序（時間軸）是從某首繞一圈的，跟清單頁的順序不同
            if (mode == PlayMode.PICK && player.shuffleModeEnabled && songs.map { it.id }.sorted() == queueIds.sorted()) {
                val order = QueueEdit.shuffledOrder(player)
                val current = player.currentMediaItemIndex
                val picked = ShuffleOrders.find(order, current, queueIds, songs[startIndex].id)
                ShuffleController.setOrder(player, ShuffleOrders.playNext(order, current, picked))
                player.seekTo(picked, 0L)
                player.prepare()
                player.play()
                return@launch
            }
            val t0 = android.os.SystemClock.elapsedRealtime()
            val (items, order) = withContext(Dispatchers.Default) {
                val items = songs.map { mediaItem(urls, it) }
                val tracks = if (shuffle) items.map(ShuffleController::track) else emptyList()
                items to when {
                    mode == PlayMode.SHUFFLE -> ShuffleOrders.all(tracks)
                    shuffle -> ShuffleOrders.startingWith(tracks, startIndex)
                    else -> null
                }
            }
            val t1 = android.os.SystemClock.elapsedRealtime()
            // 隨機關著時點同一份清單（歌曲 ID 和順序都一樣）還是同一輪；其他情況新一輪開始
            if (!(mode == PlayMode.PICK && !shuffle && songs.map { it.id } == queueIds)) ShuffleController.newRound()
            player.setMediaItems(items, order?.first() ?: startIndex, 0L)
            if (order != null) ShuffleController.setOrder(player, order) else ShuffleController.setInOrder(player)
            player.prepare()
            player.play()
            android.util.Log.i("Verbatim", "queue ${items.size} items: build ${t1 - t0} ms (background), set ${android.os.SystemClock.elapsedRealtime() - t1} ms (main)")
        }
    }
}
