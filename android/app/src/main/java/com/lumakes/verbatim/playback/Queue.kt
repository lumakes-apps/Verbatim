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
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.ShuffleOrder.DefaultShuffleOrder
import com.lumakes.verbatim.data.Song
import com.lumakes.verbatim.data.SubsonicUrls
import com.lumakes.verbatim.download.DownloadStore

object Queue {
    const val EXTRA_FORMAT = "format"
    const val EXTRA_STARRED = "starred"
    const val EXTRA_ALBUM_ID = "albumId"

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

    /** 開啟隨機播放，並讓目前這首排第一（見 ShuffleOrder）。 */
    fun shuffleFromCurrent(player: Player, current: Int = player.currentMediaItemIndex) {
        val count = player.mediaItemCount
        if (count == 0) return
        (player as? ExoPlayer)?.setShuffleOrder(DefaultShuffleOrder(ShuffleOrder.startingWith(count, current.coerceIn(0, count - 1)), System.nanoTime()))
        player.shuffleModeEnabled = true
    }

    /** 有下載過的封面就用本機檔（離線也看得到），否則向伺服器要。 */
    fun artworkUrl(urls: SubsonicUrls, coverId: String, size: Int): String =
        DownloadStore.localCover(coverId)?.toURI()?.toString() ?: urls.coverArt(coverId, size)

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /**
     * 整張專輯／整批結果一起放進佇列，ExoPlayer 會預先緩衝下一首，讓同格式曲目無縫銜接。
     * MediaItem 在背景執行緒建立：大型播放清單（實測 1185 首）在主執行緒建立會 ANR。
     */
    fun play(context: Context, urls: SubsonicUrls, songs: List<Song>, startIndex: Int, shuffle: Boolean = false) {
        if (songs.isEmpty()) return
        val player = PlayerHolder.get(context)
        scope.launch {
            val t0 = android.os.SystemClock.elapsedRealtime()
            val items = withContext(Dispatchers.Default) { songs.map { mediaItem(urls, it) } }
            val t1 = android.os.SystemClock.elapsedRealtime()
            player.setMediaItems(items, startIndex, 0L)
            if (shuffle) shuffleFromCurrent(player, startIndex) else player.shuffleModeEnabled = false
            player.prepare()
            player.play()
            android.util.Log.i("Verbatim", "queue ${items.size} items: build ${t1 - t0} ms (background), set ${android.os.SystemClock.elapsedRealtime() - t1} ms (main)")
        }
    }
}
