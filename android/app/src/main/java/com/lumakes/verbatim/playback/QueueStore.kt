package com.lumakes.verbatim.playback

import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.annotation.OptIn
import androidx.core.net.toUri
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * 保存播放佇列，App 被系統關掉後還能從上次的位置繼續（桌面小工具、App 重開、藍牙耳機的播放鍵）。
 *
 * 兩個檔案：queue.json（歌曲清單，佇列有變才重寫）與 queue_state.json（目前第幾首、位置、隨機順序、重複模式，常常更新）。
 * 存的是 MediaItem 本身（網址、標題、封面、extras），還原時不必再跟伺服器要資料。
 */
@OptIn(UnstableApi::class)
object QueueStore {
    private const val TAG = "QueueStore"
    private const val VERSION = 1
    private val io = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val main = Handler(Looper.getMainLooper())
    private lateinit var dir: File
    private var player: ExoPlayer? = null
    private var savedQueueKey: Int? = null
    private var restoring = false

    /** 還原完成（不論有沒有讀到）。小工具的按鈕要等它，否則剛啟動時佇列還是空的。 */
    val restored = kotlinx.coroutines.CompletableDeferred<Unit>()

    /** 播放器建立時呼叫（主執行緒）：讀回上次的佇列（不自動播放），之後開始記錄。 */
    fun attach(context: Context, player: ExoPlayer) {
        dir = context.applicationContext.filesDir
        this.player = player
        player.addListener(object : Player.Listener {
            override fun onEvents(p: Player, events: Player.Events) {
                if (restoring) return
                if (events.containsAny(Player.EVENT_TIMELINE_CHANGED, Player.EVENT_SHUFFLE_MODE_ENABLED_CHANGED)) saveQueueSoon()
                if (events.containsAny(
                        Player.EVENT_MEDIA_ITEM_TRANSITION, Player.EVENT_IS_PLAYING_CHANGED, Player.EVENT_POSITION_DISCONTINUITY,
                        Player.EVENT_REPEAT_MODE_CHANGED, Player.EVENT_SHUFFLE_MODE_ENABLED_CHANGED, Player.EVENT_TIMELINE_CHANGED,
                    )
                ) saveStateSoon()
                if (events.contains(Player.EVENT_IS_PLAYING_CHANGED)) {
                    main.removeCallbacks(checkpoint)
                    if (p.isPlaying) main.postDelayed(checkpoint, CHECKPOINT_MS)
                }
            }
        })
        restore(player)
    }

    // ---------- 還原 ----------

    private fun restore(player: ExoPlayer) {
        io.launch {
            val saved = runCatching { read() }.onFailure { Log.w(TAG, "讀取佇列失敗", it) }.getOrNull()
            if (saved == null) { restored.complete(Unit); return@launch }
            withContext(Dispatchers.Main) {
                // 讀檔期間使用者已經開始播別的：不要蓋掉
                if (player.mediaItemCount > 0) { restored.complete(Unit); return@withContext }
                restoring = true
                try {
                    val (items, state) = saved
                    val index = state.optInt("index", 0).coerceIn(0, items.size - 1)
                    player.setMediaItems(items, index, state.optLong("positionMs", 0).coerceAtLeast(0))
                    player.repeatMode = state.optInt("repeat", Player.REPEAT_MODE_OFF)
                    val shuffle = state.optBoolean("shuffle", false)
                    val order = state.optJSONArray("shuffleOrder")?.let { a -> IntArray(a.length()) { a.getInt(it) } }
                        ?.takeIf { shuffle && it.size == items.size }
                    // 接著用保存的隨機順序，不要重新打亂；沒存到順序才由 ShuffleController 重算
                    if (order != null) ShuffleController.setOrder(player, order)
                    // 目前這首和它前面的（照播放順序）算這一輪播過；要在 ShuffleController 重算隨機順序之前
                    ShuffleController.restorePlayed(player)
                    if (order == null) player.shuffleModeEnabled = shuffle
                    savedQueueKey = queueKey(player)
                    // 不 prepare：等使用者按播放（Util.handlePlayPauseButtonAction／小工具會 prepare），避免一開 App 就連線緩衝
                    Log.i(TAG, "還原佇列 ${items.size} 首，第 ${index + 1} 首、${state.optLong("positionMs") / 1000} 秒")
                } finally {
                    restoring = false
                    restored.complete(Unit)
                }
            }
        }
    }

    private fun read(): Pair<List<MediaItem>, JSONObject>? {
        val q = File(dir, "queue.json").takeIf { it.exists() } ?: return null
        val json = JSONObject(q.readText())
        if (json.optInt("version") != VERSION) return null
        val arr = json.getJSONArray("items")
        val items = (0 until arr.length()).map { itemFromJson(arr.getJSONObject(it)) }
        if (items.isEmpty()) return null
        val state = File(dir, "queue_state.json").takeIf { it.exists() }?.let { JSONObject(it.readText()) } ?: JSONObject()
        return items to state
    }

    /** 給 MediaSession 的播放續播（藍牙耳機、系統媒體控制在 App 沒開時按播放）：回傳上次的佇列。 */
    fun readForResumption(context: Context): Triple<List<MediaItem>, Int, Long>? {
        if (!::dir.isInitialized) dir = context.applicationContext.filesDir
        val (items, state) = runCatching { read() }.getOrNull() ?: return null
        return Triple(items, state.optInt("index", 0).coerceIn(0, items.size - 1), state.optLong("positionMs", 0))
    }

    // ---------- 保存 ----------

    private val saveQueue = Runnable { writeQueue() }
    private val saveState = Runnable { writeState() }
    private val checkpoint = object : Runnable {
        override fun run() {
            writeState()
            if (player?.isPlaying == true) main.postDelayed(this, CHECKPOINT_MS)
        }
    }

    private fun saveQueueSoon() { main.removeCallbacks(saveQueue); main.postDelayed(saveQueue, 500) }
    private fun saveStateSoon() { main.removeCallbacks(saveState); main.postDelayed(saveState, 300) }

    /** 佇列內容的指紋：沒變就不重寫大檔案。 */
    private fun queueKey(p: Player): Int {
        var h = p.mediaItemCount
        for (i in 0 until p.mediaItemCount) h = h * 31 + p.getMediaItemAt(i).mediaId.hashCode()
        return h
    }

    private fun writeQueue() {
        val p = player ?: return
        val key = queueKey(p)
        if (key == savedQueueKey) return
        savedQueueKey = key
        // 在主執行緒取出資料（Player 只能在主執行緒讀），序列化和寫檔丟到背景
        val items = (0 until p.mediaItemCount).map { p.getMediaItemAt(it) }
        io.launch {
            runCatching {
                val arr = JSONArray()
                items.forEach { arr.put(itemToJson(it)) }
                atomicWrite("queue.json", JSONObject().put("version", VERSION).put("items", arr).toString())
            }.onFailure { Log.w(TAG, "保存佇列失敗", it) }
        }
        writeState()
    }

    private fun writeState() {
        val p = player ?: return
        if (p.mediaItemCount == 0) {
            io.launch { File(dir, "queue.json").delete(); File(dir, "queue_state.json").delete() }
            savedQueueKey = 0
            return
        }
        val state = JSONObject()
            .put("index", p.currentMediaItemIndex)
            .put("positionMs", p.currentPosition.coerceAtLeast(0))
            .put("shuffle", p.shuffleModeEnabled)
            .put("repeat", p.repeatMode)
        if (p.shuffleModeEnabled) state.put("shuffleOrder", JSONArray(shuffleOrder(p).toList()))
        io.launch { runCatching { atomicWrite("queue_state.json", state.toString()) } }
    }

    /** 目前的隨機順序（照 timeline 走一遍）。 */
    private fun shuffleOrder(p: Player): IntArray {
        val t = p.currentTimeline
        if (t.isEmpty) return IntArray(0)
        val out = ArrayList<Int>(t.windowCount)
        var i = t.getFirstWindowIndex(true)
        while (i != C.INDEX_UNSET && out.size < t.windowCount) {
            out += i
            i = t.getNextWindowIndex(i, Player.REPEAT_MODE_OFF, true)
        }
        return out.toIntArray()
    }

    private fun atomicWrite(name: String, text: String) {
        val tmp = File(dir, "$name.tmp")
        tmp.writeText(text)
        tmp.renameTo(File(dir, name))
    }

    // ---------- MediaItem ↔ JSON ----------

    private fun itemToJson(item: MediaItem): JSONObject {
        val m = item.mediaMetadata
        val o = JSONObject().put("id", item.mediaId)
        item.localConfiguration?.let { lc ->
            o.put("uri", lc.uri.toString())
            lc.customCacheKey?.let { o.put("cacheKey", it) }
        }
        m.title?.let { o.put("title", it.toString()) }
        m.artist?.let { o.put("artist", it.toString()) }
        m.albumTitle?.let { o.put("album", it.toString()) }
        m.artworkUri?.let { o.put("art", it.toString()) }
        m.extras?.let { b ->
            val e = JSONObject()
            for (k in b.keySet()) {
                @Suppress("DEPRECATION")
                when (val v = b.get(k)) {
                    is Int -> e.put(k, JSONObject().put("i", v))
                    is Long -> e.put(k, JSONObject().put("l", v))
                    is Float -> e.put(k, JSONObject().put("f", v.toDouble()))
                    is Double -> e.put(k, JSONObject().put("d", v))
                    is Boolean -> e.put(k, JSONObject().put("b", v))
                    is String -> e.put(k, JSONObject().put("s", v))
                }
            }
            o.put("extras", e)
        }
        return o
    }

    private fun itemFromJson(o: JSONObject): MediaItem {
        val extras = o.optJSONObject("extras")?.let { e ->
            Bundle().apply {
                for (k in e.keys()) {
                    val v = e.getJSONObject(k)
                    when {
                        v.has("i") -> putInt(k, v.getInt("i"))
                        v.has("l") -> putLong(k, v.getLong("l"))
                        v.has("f") -> putFloat(k, v.getDouble("f").toFloat())
                        v.has("d") -> putDouble(k, v.getDouble("d"))
                        v.has("b") -> putBoolean(k, v.getBoolean("b"))
                        v.has("s") -> putString(k, v.getString("s"))
                    }
                }
            }
        }
        return MediaItem.Builder()
            .setMediaId(o.getString("id"))
            .apply { if (o.has("uri")) setUri(o.getString("uri")) }
            .apply { if (o.has("cacheKey")) setCustomCacheKey(o.getString("cacheKey")) }
            .setMediaMetadata(
                MediaMetadata.Builder()
                    .setTitle(o.optString("title").ifEmpty { null })
                    .setArtist(o.optString("artist").ifEmpty { null })
                    .setAlbumTitle(o.optString("album").ifEmpty { null })
                    .setArtworkUri(o.optString("art").ifEmpty { null }?.toUri())
                    .setExtras(extras)
                    .build(),
            )
            .build()
    }

    private const val CHECKPOINT_MS = 15_000L
}
