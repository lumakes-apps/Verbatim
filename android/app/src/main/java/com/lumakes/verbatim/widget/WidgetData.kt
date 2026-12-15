package com.lumakes.verbatim.widget

import android.content.Context
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.compose.ui.graphics.Color
import androidx.glance.appwidget.updateAll
import androidx.media3.common.C
import androidx.media3.common.Player
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.request.allowHardware
import coil3.toBitmap
import com.lumakes.verbatim.playback.PlayerHolder
import com.lumakes.verbatim.playback.Queue
import com.lumakes.verbatim.playback.UsbDac
import com.lumakes.verbatim.playback.usb.UsbExclusive
import com.lumakes.verbatim.ui.signalTier
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** 桌面小工具要顯示的內容（只存在記憶體：process 結束後小工具回到「沒有在播放」）。 */
data class NowPlaying(
    val title: String,
    val artist: String,
    val quality: String?,
    val qualityColor: Color,
    val art: Bitmap?,
    val playing: Boolean,
    val shuffle: Boolean,
    val repeatMode: Int,
    /** 0..1；不知道長度時為 null */
    val progress: Float?,
)

object WidgetData {
    private const val TAG = "VerbatimWidget"
    private val _state = MutableStateFlow<NowPlaying?>(null)
    val state: StateFlow<NowPlaying?> = _state.asStateFlow()

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val main = Handler(Looper.getMainLooper())
    private lateinit var app: Context
    private var player: Player? = null
    private val tick = MutableStateFlow(0)
    private var artUri: String? = null
    private var art: Bitmap? = null
    private var artJob: Job? = null

    /** App 啟動時呼叫：讓小工具反映目前狀態（process 重開後佇列是空的 → 顯示「沒有在播放」）。 */
    fun init(context: Context) {
        app = context.applicationContext
        scope.launch {
            // 播放器還沒建立（App 剛被系統叫起來）：先用保存的佇列顯示上次那首，按播放時才建立播放器、接著播
            if (player == null) {
                val saved = withContext(Dispatchers.IO) { com.lumakes.verbatim.playback.QueueStore.readForResumption(app) }
                if (saved != null && player == null) {
                    val item = saved.first[saved.second]
                    val meta = item.mediaMetadata
                    val format = meta.extras?.getString(Queue.EXTRA_FORMAT)
                    loadArt(meta.artworkUri?.toString())
                    _state.value = NowPlaying(
                        title = meta.title?.toString().orEmpty(),
                        artist = meta.artist?.toString().orEmpty(),
                        quality = format?.substringAfter(' ', "")?.takeIf { it.contains('/') } ?: format,
                        qualityColor = signalTier(format, null, null, null).color,
                        art = null, playing = false, shuffle = false, repeatMode = Player.REPEAT_MODE_OFF, progress = null,
                    )
                    savedPreview = true
                }
            }
            refreshWidgets()
        }
    }

    /** 目前顯示的是保存的佇列（播放器還沒建立），封面載入後要更新進去。 */
    private var savedPreview = false

    /** PlayerHolder 建立播放器時接上（主執行緒）。 */
    @OptIn(FlowPreview::class)
    fun attach(player: Player) {
        this.player = player
        player.addListener(object : Player.Listener {
            override fun onEvents(p: Player, events: Player.Events) {
                if (events.containsAny(
                        Player.EVENT_MEDIA_ITEM_TRANSITION, Player.EVENT_MEDIA_METADATA_CHANGED, Player.EVENT_IS_PLAYING_CHANGED,
                        Player.EVENT_PLAYBACK_STATE_CHANGED, Player.EVENT_SHUFFLE_MODE_ENABLED_CHANGED, Player.EVENT_REPEAT_MODE_CHANGED,
                        Player.EVENT_POSITION_DISCONTINUITY, Player.EVENT_TIMELINE_CHANGED,
                    )
                ) bump()
                if (events.contains(Player.EVENT_IS_PLAYING_CHANGED)) scheduleTick()
            }
        })
        // 訊號路徑等級會在開始播放後才算出來（輸出格式、DAC 狀態），一起監聽
        scope.launch {
            combine(tick, PlayerHolder.inspector.snapshot, UsbDac.status, UsbExclusive.active) { _, _, _, _ -> snapshot() }
                .debounce(250)
                .distinctUntilChanged()
                .collect { s ->
                    _state.value = s
                    refreshWidgets()
                }
        }
    }

    private fun bump() { tick.value++ }

    /** 播放中每 15 秒更新一次進度條（小工具不能每秒重畫）。 */
    private val ticker = object : Runnable {
        override fun run() {
            if (player?.isPlaying != true) return
            bump()
            main.postDelayed(this, 15_000)
        }
    }

    private fun scheduleTick() {
        main.removeCallbacks(ticker)
        if (player?.isPlaying == true) main.postDelayed(ticker, 15_000)
    }

    private fun snapshot(): NowPlaying? {
        val p = player ?: return null
        val item = p.currentMediaItem ?: return null
        val meta = item.mediaMetadata
        loadArt(meta.artworkUri?.toString())
        val format = meta.extras?.getString(Queue.EXTRA_FORMAT)
        val tier = signalTier(format, PlayerHolder.inspector.snapshot.value.result, UsbDac.status.value, UsbExclusive.active.value)
        // 「FLAC 24/96」→「24/96」；沒有位元數就顯示格式
        val detail = format?.substringAfter(' ', "")?.takeIf { it.contains('/') } ?: format
        val exclusive = UsbExclusive.active.value != null
        val duration = p.duration.takeIf { it != C.TIME_UNSET && it > 0 }
        // 進度以 1% 為單位，避免每次 tick 都觸發重畫
        val progress = duration?.let { (p.currentPosition.toFloat() / it).coerceIn(0f, 1f) }?.let { Math.round(it * 100) / 100f }
        return NowPlaying(
            title = meta.title?.toString().orEmpty(),
            artist = meta.artist?.toString().orEmpty(),
            // 等級只用燈號顏色表示，文字只留格式
            quality = listOfNotNull(if (exclusive) "獨占" else null, detail).joinToString(" · "),
            qualityColor = tier.color,
            art = art.takeIf { artUri == meta.artworkUri?.toString() },
            playing = p.playWhenReady && p.playbackState != Player.STATE_ENDED,
            shuffle = p.shuffleModeEnabled,
            repeatMode = p.repeatMode,
            progress = progress,
        )
    }

    private fun loadArt(uri: String?) {
        if (uri == artUri) return
        artUri = uri
        art = null
        artJob?.cancel()
        if (uri == null) return
        artJob = scope.launch {
            val bitmap = withContext(Dispatchers.IO) {
                runCatching {
                    // 小工具的圖片要經過 Binder 傳給桌面，太大會失敗；400px 夠 2×3 的大封面用
                    val request = ImageRequest.Builder(app).data(uri).size(400).allowHardware(false).build()
                    (SingletonImageLoader.get(app).execute(request) as? SuccessResult)?.image?.toBitmap()
                }.onFailure { Log.w(TAG, "封面載入失敗", it) }.getOrNull()
            }
            if (artUri == uri) {
                art = bitmap
                if (player == null && savedPreview) {
                    _state.value = _state.value?.copy(art = bitmap)
                    refreshWidgets()
                }
                bump()
            }
        }
    }

    suspend fun refreshWidgets() {
        if (!::app.isInitialized) return
        runCatching {
            NowPlayingWidget4x1().updateAll(app)
            NowPlayingWidget3x2().updateAll(app)
            NowPlayingWidget2x3().updateAll(app)
        }.onFailure { Log.w(TAG, "更新小工具失敗", it) }
    }

    fun refreshWidgetsAsync() { scope.launch { refreshWidgets() } }
}
