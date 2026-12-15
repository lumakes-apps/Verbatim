package com.lumakes.verbatim.widget

import android.content.ComponentName
import android.content.Context
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.lumakes.verbatim.playback.PlaybackService
import com.lumakes.verbatim.playback.PlayerHolder
import com.lumakes.verbatim.playback.Queue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlin.coroutines.resume

/** 小工具按鈕。播放透過 MediaController 連到 PlaybackService，讓服務照常進入前景（通知列、不被系統殺掉）。 */
object WidgetControl {
    private const val TAG = "VerbatimWidget"

    suspend fun run(context: Context, cmd: String) = withContext(Dispatchers.Main) {
        val player = PlayerHolder.get(context)
        // App 剛被叫起來：等保存的佇列讀回來
        kotlinx.coroutines.withTimeoutOrNull(3_000) { com.lumakes.verbatim.playback.QueueStore.restored.await() }
        if (player.mediaItemCount == 0) {
            // process 重開過：佇列是空的，小工具改回「沒有在播放」，點一下就能打開 App
            Log.i(TAG, "佇列是空的，忽略 $cmd")
            WidgetData.refreshWidgets()
            return@withContext
        }
        when (cmd) {
            "toggle" -> withController(context) { c ->
                if (c.playWhenReady && c.playbackState != Player.STATE_ENDED) c.pause()
                else {
                    if (c.playbackState == Player.STATE_IDLE) c.prepare()
                    if (c.playbackState == Player.STATE_ENDED) c.seekToDefaultPosition(0)
                    c.play()
                }
            }
            "next" -> player.seekToNext()
            "prev" -> player.seekToPrevious()
            "shuffle" -> if (player.shuffleModeEnabled) player.shuffleModeEnabled = false else Queue.shuffleFromCurrent(player)
            "repeat" -> player.repeatMode = when (player.repeatMode) {
                Player.REPEAT_MODE_OFF -> Player.REPEAT_MODE_ALL
                Player.REPEAT_MODE_ALL -> Player.REPEAT_MODE_ONE
                else -> Player.REPEAT_MODE_OFF
            }
        }
    }

    private suspend fun withController(receiverContext: Context, block: (MediaController) -> Unit) {
        // 小工具按鈕在 BroadcastReceiver 裡執行，它的 Context 不能 bindService，要用 Application 的
        val context = receiverContext.applicationContext
        val token = SessionToken(context, ComponentName(context, PlaybackService::class.java))
        val future = MediaController.Builder(context, token).buildAsync()
        val controller = suspendCancellableCoroutine { cont ->
            future.addListener({ cont.resume(runCatching { future.get() }.getOrNull()) }, ContextCompat.getMainExecutor(context))
        }
        if (controller == null) {
            Log.w(TAG, "連不上播放服務")
            return
        }
        try { block(controller) } finally { controller.release() }
    }
}
