package com.lumakes.verbatim.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.produceState
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import kotlinx.coroutines.delay

data class PlayerUiState(
    val item: MediaItem? = null,
    val isPlaying: Boolean = false,
    val positionMs: Long = 0,
    val durationMs: Long = 0,
    /** 播放器停在錯誤狀態時給使用者看的訊息；按播放會重新 prepare。 */
    val error: String? = null,
    val shuffle: Boolean = false,
    val repeatMode: Int = Player.REPEAT_MODE_OFF,
)

private fun describe(error: PlaybackException?): String? = when {
    error == null -> null
    error.errorCode in PlaybackException.ERROR_CODE_IO_UNSPECIFIED..PlaybackException.ERROR_CODE_IO_NO_PERMISSION ->
        "無法連線到伺服器，按播放重試"
    else -> "播放失敗，按播放重試"
}

/** 把 Player 的狀態轉成 Compose state；播放中每 0.5 秒更新一次進度。 */
@Composable
fun rememberPlayerUiState(player: Player): State<PlayerUiState> = produceState(PlayerUiState(), player) {
    fun snapshot() = PlayerUiState(
        item = player.currentMediaItem,
        isPlaying = player.isPlaying,
        positionMs = player.currentPosition.coerceAtLeast(0),
        durationMs = player.duration.takeIf { it != C.TIME_UNSET } ?: 0,
        error = describe(player.playerError),
        shuffle = player.shuffleModeEnabled,
        repeatMode = player.repeatMode,
    )
    val listener = object : Player.Listener {
        override fun onEvents(player: Player, events: Player.Events) {
            value = snapshot()
        }
    }
    player.addListener(listener)
    value = snapshot()
    try {
        while (true) {
            delay(500)
            if (player.isPlaying) value = snapshot()
        }
    } finally {
        player.removeListener(listener)
    }
}
