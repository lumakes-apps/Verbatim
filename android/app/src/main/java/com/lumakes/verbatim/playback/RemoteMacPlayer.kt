@file:OptIn(androidx.media3.common.util.UnstableApi::class)

package com.lumakes.verbatim.playback

import android.os.Bundle
import android.os.Looper
import androidx.core.net.toUri
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import com.lumakes.verbatim.data.MacClient
import com.lumakes.verbatim.data.PlayMode
import com.lumakes.verbatim.data.RemoteState
import com.lumakes.verbatim.data.Song
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import org.json.JSONArray

/**
 * 把 Mac 上的 Verbatim 包成一個 Media3 Player：迷你播放器、正在播放、佇列、歌詞都直接沿用，
 * 播放、暫停、跳轉等動作轉成遙控指令送給 Mac，狀態每秒向 Mac 輪詢一次。
 * 佇列只放「目前這首＋接下來的歌」，目前這首固定在第 0 個。
 */
class RemoteMacPlayer(val mac: MacClient) : SimpleBasePlayer(Looper.getMainLooper()) {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var remote: RemoteState? = null

    private val _connected = MutableStateFlow<Boolean?>(null)
    /** null：還沒連過；false：最近一次輪詢失敗。 */
    val connected: StateFlow<Boolean?> = _connected.asStateFlow()

    private val _statusText = MutableStateFlow<String?>(null)
    val statusText: StateFlow<String?> = _statusText.asStateFlow()

    init {
        scope.launch {
            while (true) {
                runCatching { mac.state() }
                    .onSuccess { apply(it) }
                    .onFailure { _connected.value = false }
                delay(1_000)
            }
        }
    }

    private fun apply(state: RemoteState) {
        remote = state
        _connected.value = true
        _statusText.value = state.statusText
        invalidateState()
    }

    /** flag：true =「隨機」鈕、false =「播放」鈕（關掉隨機）、不送 = 點一首歌（照 Mac 目前的隨機開關）。 */
    fun playSongs(songs: List<Song>, startIndex: Int, mode: PlayMode, source: String?) {
        send("play") {
            put("ids", JSONArray(songs.map { it.id }))
            put("index", startIndex)
            when (mode) {
                PlayMode.SHUFFLE -> put("flag", true)
                PlayMode.IN_ORDER -> put("flag", false)
                PlayMode.PICK -> {}
            }
            source?.let { put("context", it) }
        }
    }

    private fun send(action: String, build: org.json.JSONObject.() -> Unit = {}): ListenableFuture<*> {
        val future = SettableFuture.create<Unit>()
        scope.launch {
            runCatching { mac.command(action, build) }
                .onSuccess { remote = it; _connected.value = true; _statusText.value = it.statusText }
                .onFailure { _statusText.value = it.message }
            future.set(Unit)
            invalidateState()
        }
        return future
    }

    override fun getState(): State {
        val commands = Player.Commands.Builder().addAll(
            COMMAND_PLAY_PAUSE, COMMAND_PREPARE, COMMAND_SEEK_TO_NEXT, COMMAND_SEEK_TO_PREVIOUS,
            COMMAND_SEEK_TO_NEXT_MEDIA_ITEM, COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM, COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
            COMMAND_SEEK_TO_MEDIA_ITEM, COMMAND_SET_REPEAT_MODE, COMMAND_SET_SHUFFLE_MODE, COMMAND_GET_CURRENT_MEDIA_ITEM,
            COMMAND_GET_TIMELINE, COMMAND_GET_METADATA, COMMAND_CHANGE_MEDIA_ITEMS, COMMAND_RELEASE,
        ).build()
        val s = remote
        val builder = State.Builder().setAvailableCommands(commands)
        if (s == null || !s.hasSong) {
            return builder.setPlaybackState(STATE_IDLE).build()
        }
        val items = buildList {
            add(itemData("now-${s.songId}", s.songId ?: "now", s.title, s.artist, s.album, s.coverId, s.durationSec, s))
            s.upcoming.forEach { add(itemData("q-${it.index}", "q-${it.index}", it.title, it.artist, null, it.coverId, 0.0, null)) }
        }
        val positionMs = (s.positionSec * 1000).toLong()
        return builder
            .setPlaylist(items)
            .setCurrentMediaItemIndex(0)
            .setPlaybackState(STATE_READY)
            .setPlayWhenReady(s.isPlaying, PLAY_WHEN_READY_CHANGE_REASON_REMOTE)
            .setContentPositionMs(PositionSupplier.getExtrapolating(positionMs, if (s.isPlaying) 1f else 0f))
            .setRepeatMode(
                when (s.repeatMode) {
                    "one" -> REPEAT_MODE_ONE
                    "all" -> REPEAT_MODE_ALL
                    else -> REPEAT_MODE_OFF
                },
            )
            .setShuffleModeEnabled(s.shuffle)
            .build()
    }

    private fun itemData(
        uid: String, mediaId: String, title: String?, artist: String?, album: String?, coverId: String?,
        durationSec: Double, quality: RemoteState?,
    ): MediaItemData {
        val extras = Bundle().apply {
            quality?.format?.let { putString(Queue.EXTRA_FORMAT, it) }
            quality?.quality?.let { putString(EXTRA_QUALITY, it) }
            quality?.qualityColor?.let { putString(EXTRA_QUALITY_COLOR, it) }
            quality?.device?.takeIf { it.isNotBlank() }?.let { putString(EXTRA_DEVICE, it) }
            quality?.let { putBoolean(Queue.EXTRA_STARRED, it.starred) }
        }
        val item = MediaItem.Builder()
            .setMediaId(mediaId)
            .setMediaMetadata(
                MediaMetadata.Builder()
                    .setTitle(title)
                    .setArtist(artist)
                    .setAlbumTitle(album)
                    .setArtworkUri(mac.coverUrl(coverId, 600)?.toUri())
                    .setExtras(extras)
                    .build(),
            )
            .build()
        return MediaItemData.Builder(uid)
            .setMediaItem(item)
            .setIsSeekable(true)
            .setDurationUs(if (durationSec > 0) (durationSec * 1_000_000).toLong() else androidx.media3.common.C.TIME_UNSET)
            .build()
    }

    override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> =
        if (playWhenReady == remote?.isPlaying) Futures.immediateVoidFuture() else send("toggle")

    override fun handlePrepare(): ListenableFuture<*> = Futures.immediateVoidFuture()

    override fun handleSeek(mediaItemIndex: Int, positionMs: Long, seekCommand: Int): ListenableFuture<*> = when (seekCommand) {
        COMMAND_SEEK_TO_NEXT, COMMAND_SEEK_TO_NEXT_MEDIA_ITEM -> send("next")
        COMMAND_SEEK_TO_PREVIOUS, COMMAND_SEEK_TO_PREVIOUS_MEDIA_ITEM -> send("previous")
        else -> {
            val target = if (mediaItemIndex > 0) remote?.upcoming?.getOrNull(mediaItemIndex - 1) else null
            if (target != null) send("jump") { put("index", target.index) }
            else send("seek") { put("value", positionMs.coerceAtLeast(0) / 1000.0) }
        }
    }

    // Mac 的重複模式只能依序切換（關 → 全部 → 單曲）
    override fun handleSetRepeatMode(repeatMode: Int): ListenableFuture<*> = send("repeat")

    override fun handleSetShuffleModeEnabled(shuffleModeEnabled: Boolean): ListenableFuture<*> =
        send("shuffle") { put("flag", shuffleModeEnabled) }

    override fun handleRemoveMediaItems(fromIndex: Int, toIndex: Int): ListenableFuture<*> {
        val targets = (fromIndex until toIndex).mapNotNull { if (it > 0) remote?.upcoming?.getOrNull(it - 1)?.index else null }
        // 從後面刪回來，前面的位置才不會跟著變
        targets.sortedDescending().forEach { index -> send("remove") { put("index", index) } }
        return Futures.immediateVoidFuture()
    }

    /** 目前這首加入／移出喜愛。 */
    fun toggleStar() { send("star") }

    /** 清掉接下來要播的歌。 */
    fun clearUpcoming() { send("clear") }

    /** 佇列總共還有幾首（upcoming 只帶前 100 首）。 */
    val upcomingCount: Int get() = remote?.upcomingCount ?: 0

    override fun handleRelease(): ListenableFuture<*> {
        scope.cancel()
        return Futures.immediateVoidFuture()
    }

    companion object {
        const val EXTRA_QUALITY = "remoteQuality"
        const val EXTRA_QUALITY_COLOR = "remoteQualityColor"
        /** Mac 目前的輸出裝置（DAC）名稱。 */
        const val EXTRA_DEVICE = "remoteDevice"
    }
}
