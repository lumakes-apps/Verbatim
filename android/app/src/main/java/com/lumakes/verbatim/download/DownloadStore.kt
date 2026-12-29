package com.lumakes.verbatim.download

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Environment
import android.util.Log
import androidx.annotation.OptIn
import androidx.core.content.ContextCompat
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.cache.CacheDataSink
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.NoOpCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.exoplayer.offline.DefaultDownloadIndex
import androidx.media3.exoplayer.offline.DefaultDownloaderFactory
import androidx.media3.exoplayer.offline.Download
import androidx.media3.exoplayer.offline.DownloadManager
import androidx.media3.exoplayer.offline.DownloadRequest
import androidx.media3.exoplayer.offline.DownloadService
import com.lumakes.verbatim.data.Album
import com.lumakes.verbatim.data.AlbumDetail
import com.lumakes.verbatim.data.LyricsRepository
import com.lumakes.verbatim.data.Playlist
import com.lumakes.verbatim.data.PlaylistDetail
import com.lumakes.verbatim.data.Song
import com.lumakes.verbatim.data.SubsonicUrls
import com.lumakes.verbatim.playback.MediaStorage
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

enum class StorageLocation { SD_CARD, INTERNAL }

data class TrackDownload(
    val meta: DownloadMeta, val state: Int, val percent: Float, val bytes: Long,
    /** 檔案大小（伺服器還沒回應時用曲目資訊的大小估），不知道是 -1。 */
    val total: Long = -1,
    /** 每秒下載的 bytes（最近幾秒的平滑值），只有下載中才有。 */
    val speed: Long = 0,
    /** 加入下載的時間：等待中的歌照這個順序開始。 */
    val queuedAt: Long = 0,
) {
    val completed get() = state == Download.STATE_COMPLETED
    val inProgress get() = state == Download.STATE_QUEUED || state == Download.STATE_DOWNLOADING || state == Download.STATE_RESTARTING
    val downloading get() = state == Download.STATE_DOWNLOADING
    val failed get() = state == Download.STATE_FAILED
}

/**
 * 下載庫：放在 SD 卡（預設，若有插）或內部空間的 APP 專屬目錄，不需要儲存權限。
 * - NoOpCacheEvictor：下載的東西不會被自動刪掉
 * - 不分段（FAT32 單一資料夾檔案數有限，一首歌一個檔）
 * - 下載索引依儲存位置分表，避免切換位置後指到另一個快取
 * - SD 卡被拔掉：暫停下載、播放改走串流；插回來後恢復
 * - 同一首歌只存一份；記錄「主動下載的專輯／清單」，移除時只刪沒有被其他下載引用的歌
 */
@OptIn(UnstableApi::class, ExperimentalCoroutinesApi::class)
object DownloadStore {
    const val DEFAULT_PARALLEL = 2
    const val MAX_PARALLEL = 6
    private const val TAG = "LosslessDownload"
    private lateinit var app: Context
    private val prefs by lazy { app.getSharedPreferences("downloads", Context.MODE_PRIVATE) }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    /** 封面、歌詞這類小檔最多同時 4 個連線（清單可能有上千張封面）。 */
    private val smallFiles = Dispatchers.IO.limitedParallelism(4)

    private var cache: SimpleCache? = null
    private var manager: DownloadManager? = null
    private var progressJob: Job? = null
    private val refreshing = AtomicBoolean(false)
    private val refreshAgain = AtomicBoolean(false)
    private var migratePinned = false

    /** 已存檔的封面 ID（記憶體）：建立大型佇列時每首都要查，不能每次都去 SD 卡 stat（1185 首會卡住主執行緒）。 */
    private val savedCovers = ConcurrentHashMap.newKeySet<String>()
    /** albumId → 該專輯的封面 ID，隨下載清單更新，避免每次查詢都掃過所有下載。 */
    @Volatile private var albumCovers: Map<String, String> = emptyMap()

    private val _location = MutableStateFlow(StorageLocation.INTERNAL)
    val location: StateFlow<StorageLocation> = _location.asStateFlow()

    /** 目前下載庫是否可用（SD 卡模式下卡被拔掉時為 false）。 */
    private val _available = MutableStateFlow(false)
    val available: StateFlow<Boolean> = _available.asStateFlow()

    private val _downloads = MutableStateFlow<Map<String, TrackDownload>>(emptyMap())
    val downloads: StateFlow<Map<String, TrackDownload>> = _downloads.asStateFlow()

    /** 使用者在專輯頁按過「下載」的專輯。 */
    private val _pinnedAlbums = MutableStateFlow<Set<String>>(emptySet())
    val pinnedAlbums: StateFlow<Set<String>> = _pinnedAlbums.asStateFlow()

    /** 已下載的播放清單。 */
    private val _playlists = MutableStateFlow<Map<String, DownloadedPlaylist>>(emptyMap())
    val playlists: StateFlow<Map<String, DownloadedPlaylist>> = _playlists.asStateFlow()

    /** 同時下載幾首（每首一條連線）。 */
    private val _parallel = MutableStateFlow(DEFAULT_PARALLEL)
    val parallel: StateFlow<Int> = _parallel.asStateFlow()

    fun setParallel(n: Int) {
        val v = n.coerceIn(1, MAX_PARALLEL)
        _parallel.value = v
        prefs.edit().putInt("parallel", v).apply()
        manager?.maxParallelDownloads = v // 立刻生效：多出來的名額馬上開始下一首，減少的等手上的下載完
    }

    /** 下載失敗的原因（這次開 App 之後發生的；更早的只知道失敗）。 */
    private val _failures = MutableStateFlow<Map<String, String>>(emptyMap())
    val failures: StateFlow<Map<String, String>> = _failures.asStateFlow()

    private fun describe(e: Throwable): String {
        var t: Throwable? = e
        while (t != null) {
            when {
                t is androidx.media3.datasource.HttpDataSource.InvalidResponseCodeException -> return "伺服器回應 ${t.responseCode}"
                t.message?.contains("ENOSPC") == true || t.message?.contains("No space") == true -> return "空間不足"
                t is java.net.UnknownHostException -> return "連不到伺服器"
                t is java.net.SocketTimeoutException -> return "連線逾時"
                t is androidx.media3.datasource.HttpDataSource.HttpDataSourceException -> return "連線中斷"
            }
            t = t.cause
        }
        return "下載失敗"
    }

    /** 重新下載失敗的歌（null = 全部）。 */
    fun retry(context: Context, id: String? = null) {
        val m = manager ?: return
        val targets = m.currentDownloads.filter { it.state == Download.STATE_FAILED && (id == null || it.request.id == id) }
            .ifEmpty {
                // 不在 currentDownloads 裡（App 重開後）：從索引讀
                buildList { m.downloadIndex.getDownloads(Download.STATE_FAILED).use { c -> while (c.moveToNext()) if (id == null || c.download.request.id == id) add(c.download) } }
            }
        if (targets.isEmpty()) return
        targets.forEach { m.addDownload(it.request) } // 失敗的下載再加一次 = 重新排隊
        _failures.value = _failures.value - targets.map { it.request.id }.toSet()
        DownloadService.start(context, VerbatimDownloadService::class.java)
        refresh()
    }

    /** 速度取樣：id → (bytes, 時間, 平滑後的速度) */
    private val samples = HashMap<String, Triple<Long, Long, Double>>()

    private fun speedOf(id: String, bytes: Long, now: Long): Long {
        val prev = samples[id]
        val speed = if (prev == null || now <= prev.second) 0.0 else {
            val inst = (bytes - prev.first).coerceAtLeast(0) * 1000.0 / (now - prev.second)
            if (prev.third == 0.0) inst else prev.third * 0.6 + inst * 0.4
        }
        samples[id] = Triple(bytes, now, speed)
        return speed.toLong()
    }

    /** 只在 Wi‑Fi（不計費網路）下載；行動網路時下載會停在等待中。 */
    private val _wifiOnly = MutableStateFlow(false)
    val wifiOnly: StateFlow<Boolean> = _wifiOnly.asStateFlow()

    fun setWifiOnly(on: Boolean) {
        _wifiOnly.value = on
        prefs.edit().putBoolean("wifiOnly", on).apply()
        manager?.requirements = requirements()
    }

    private fun requirements() = androidx.media3.exoplayer.scheduler.Requirements(
        if (_wifiOnly.value) androidx.media3.exoplayer.scheduler.Requirements.NETWORK_UNMETERED else androidx.media3.exoplayer.scheduler.Requirements.NETWORK,
    )

    fun init(context: Context) {
        if (::app.isInitialized) return
        app = context.applicationContext
        _parallel.value = prefs.getInt("parallel", DEFAULT_PARALLEL).coerceIn(1, MAX_PARALLEL)
        _wifiOnly.value = prefs.getBoolean("wifiOnly", false)
        val saved = prefs.getString("location", null)?.let { runCatching { StorageLocation.valueOf(it) }.getOrNull() }
        _location.value = saved ?: if (sdCardDir() != null) StorageLocation.SD_CARD else StorageLocation.INTERNAL
        open()
        registerMediaReceiver()
    }

    fun sdCardDir(): File? = app.getExternalFilesDirs(null).filterNotNull().firstOrNull {
        Environment.isExternalStorageRemovable(it) && Environment.getExternalStorageState(it) == Environment.MEDIA_MOUNTED
    }

    private fun dirFor(loc: StorageLocation): File? = when (loc) {
        StorageLocation.SD_CARD -> sdCardDir()?.resolve("downloads")
        StorageLocation.INTERNAL -> File(app.filesDir, "downloads")
    }

    private fun sibling(name: String): File? = dirFor(_location.value)?.parentFile?.resolve(name)
    /** 封面、歌詞、清單放在下載庫旁邊（不能放進 SimpleCache 的資料夾，它會刪掉不認得的檔案）。 */
    private fun coversDir() = sibling("covers")
    private fun lyricsDir() = sibling("lyrics")
    private fun playlistsDir() = sibling("playlists")

    private val pinnedKey get() = "pinnedAlbums:${_location.value.name}"

    private fun open() {
        val dir = dirFor(_location.value)
        if (dir == null) {
            Log.w(TAG, "storage ${_location.value} unavailable")
            _available.value = false
            return
        }
        dir.mkdirs()
        val c = SimpleCache(dir, NoOpCacheEvictor(), MediaStorage.database)
        val writer = CacheDataSource.Factory()
            .setCache(c)
            .setUpstreamDataSourceFactory(MediaStorage.http())
            .setCacheWriteDataSinkFactory(CacheDataSink.Factory().setCache(c).setFragmentSize(C.LENGTH_UNSET.toLong()))
        val m = DownloadManager(
            app,
            DefaultDownloadIndex(MediaStorage.database, _location.value.name),
            // 每首歌的下載都在這個執行緒池上跑：要跟「同時下載」的上限一樣大，否則多出來的會標成下載中卻一直等（實測設 6 只跑 2）
            DefaultDownloaderFactory(writer, Executors.newFixedThreadPool(MAX_PARALLEL)),
        ).apply {
            maxParallelDownloads = _parallel.value
            requirements = requirements()
            addListener(object : DownloadManager.Listener {
                override fun onDownloadChanged(downloadManager: DownloadManager, download: Download, finalException: Exception?) {
                    finalException?.let {
                        Log.w(TAG, "download ${download.request.id} failed", it)
                        _failures.value = _failures.value + (download.request.id to describe(it))
                    }
                    refresh()
                }
                override fun onDownloadRemoved(downloadManager: DownloadManager, download: Download) = refresh()
                override fun onInitialized(downloadManager: DownloadManager) {
                    refresh()
                    resumeUnfinished(downloadManager)
                }
            })
        }
        cache = c
        manager = m
        savedCovers.clear()
        coversDir()?.listFiles { f -> f.name.endsWith(".jpg") && f.length() > 0 }?.forEach { savedCovers += it.name.removeSuffix(".jpg") }
        // 舊版沒有記錄主動下載的專輯：第一次讀到下載清單時，把現有的專輯都當成主動下載的
        migratePinned = !prefs.contains(pinnedKey)
        _pinnedAlbums.value = prefs.getStringSet(pinnedKey, emptySet())!!.toSet()
        _playlists.value = playlistsDir()?.listFiles { f -> f.name.endsWith(".json") }
            ?.mapNotNull { DownloadedPlaylist.decode(it.readText()) }?.associateBy { it.id }.orEmpty()
        _available.value = true
        Log.i(TAG, "download store at $dir")
    }

    fun cacheIfAvailable(): SimpleCache? = if (_available.value) cache else null

    /** 已下載的封面檔；離線時用它，不必連伺服器。 */
    fun localCover(coverId: String?): File? {
        if (coverId == null || !_available.value || coverId !in savedCovers) return null
        return coversDir()?.resolve("$coverId.jpg")
    }

    /** Navidrome 的歌曲封面 ID（mf-…）和專輯封面 ID（al-…）不同；歌曲沒有本機封面時改用所屬專輯的。 */
    fun localAlbumCover(albumId: String?): File? = albumId?.let { albumCovers[it] }?.let(::localCover)

    /** 已下載的歌詞（subsonic-response 原始 JSON）；離線時讀這個。 */
    fun localLyrics(songId: String): String? {
        if (!_available.value) return null
        return lyricsDir()?.resolve("$songId.json")?.takeIf { it.isFile }?.readText()
    }

    /** 播放時抓到歌詞（LyricsRepository）：這首已下載就存進下載庫（之前下載、當時沒存到歌詞的也補上），回傳有沒有存。 */
    fun storeLyricsIfDownloaded(songId: String, json: String): Boolean {
        if (_downloads.value[songId]?.completed != true) return false
        val dir = lyricsDir() ?: return false
        return runCatching { dir.mkdirs(); dir.resolve("$songId.json").writeText(json) }.isSuccess
    }

    /** 重新整理後伺服器說沒有歌詞：下載庫裡的舊歌詞也刪掉。 */
    fun deleteLyrics(songId: String) {
        lyricsDir()?.resolve("$songId.json")?.delete()
    }

    /** 下載時把歌詞一起存下來；伺服器沒有逐句歌詞時改存純文字歌詞（LyricsRepository.fetch）。 */
    private fun saveLyrics(urls: SubsonicUrls, songs: List<Song>) {
        val dir = lyricsDir() ?: return
        scope.launch(smallFiles) {
            dir.mkdirs()
            songs.distinctBy { it.id }.forEach { song ->
                val target = dir.resolve("${song.id}.json")
                if (target.isFile) return@forEach
                runCatching {
                    // 沒有歌詞的歌也不存檔，之後有網路時仍會向伺服器要
                    LyricsRepository.fetch(urls, song.id, song.artist, song.title)?.let { target.writeText(it.toString()) }
                }.onFailure { Log.w(TAG, "lyrics ${song.id} failed", it) }
            }
        }
    }

    private fun saveCover(urls: SubsonicUrls, coverId: String, size: Int = 800) {
        if (coverId in savedCovers) return
        scope.launch(smallFiles) { writeCover(urls, coverId, size) }
    }

    /** 正在播放「重新整理封面與歌詞」：已下載的封面重新下載；沒下載過的不動，失敗時保留舊檔。 */
    suspend fun refreshCover(urls: SubsonicUrls, coverId: String) {
        if (coverId !in savedCovers) return
        withContext(smallFiles) { writeCover(urls, coverId, 800) }
    }

    /** 先寫 .part，完整下載完才換掉正式檔，中斷不會留下半張圖。 */
    private fun writeCover(urls: SubsonicUrls, coverId: String, size: Int) {
        val dir = coversDir() ?: return
        runCatching {
            dir.mkdirs()
            val target = dir.resolve("$coverId.jpg")
            val tmp = dir.resolve("$coverId.part")
            val conn = java.net.URL(urls.coverArt(coverId, size)).openConnection() as java.net.HttpURLConnection
            conn.setRequestProperty("User-Agent", "Verbatim")
            try {
                // Subsonic 出錯時會用 200 回 JSON／XML：不能當成圖片存，蓋掉原本的封面
                if (conn.responseCode != 200 || conn.contentType?.let { "json" in it || "xml" in it } == true) error("HTTP ${conn.responseCode} ${conn.contentType}")
                conn.inputStream.use { input -> tmp.outputStream().use { input.copyTo(it) } }
            } finally {
                conn.disconnect()
            }
            if (tmp.renameTo(target)) savedCovers += coverId
        }.onFailure { Log.w(TAG, "cover $coverId failed", it) }
    }

    fun requireManager(): DownloadManager = checkNotNull(manager) { "下載庫無法使用" }

    fun usage(): Pair<Long, Long>? {
        val c = cache ?: return null
        val dir = dirFor(_location.value) ?: return null
        return c.cacheSpace to dir.usableSpace
    }

    /** 還沒下載的部分大約要多少空間（用 Navidrome 提供的檔案大小）。 */
    fun bytesToDownload(songs: List<Song>): Long =
        songs.distinctBy { it.id }.filter { _downloads.value[it.id]?.completed != true }.sumOf { it.sizeBytes ?: 0L }

    fun freeBytes(): Long? = dirFor(_location.value)?.usableSpace

    fun downloadAlbum(context: Context, urls: SubsonicUrls, detail: AlbumDetail) {
        if (!_available.value) return
        setPinned(_pinnedAlbums.value + detail.album.id)
        detail.album.coverArt?.let { saveCover(urls, it) }
        saveLyrics(urls, detail.songs)
        addAll(context, urls, detail.songs.map { it to detail.album })
    }

    /**
     * 下載整個播放清單：清單資訊存成 playlists/<id>.json；每首歌用所屬專輯的資訊建下載紀錄；
     * 每張專輯存一張封面（600 px），清單封面另存一張。
     */
    fun downloadPlaylist(context: Context, urls: SubsonicUrls, detail: PlaylistDetail) {
        if (!_available.value) return
        val p = detail.playlist
        val record = DownloadedPlaylist(p.id, p.name, p.owner, p.coverArt, detail.songs.map { it.id })
        playlistsDir()?.let { dir -> dir.mkdirs(); dir.resolve("${p.id}.json").writeText(record.encode()) }
        _playlists.value = _playlists.value + (p.id to record)
        p.coverArt?.let { saveCover(urls, it) }

        val albumCover = detail.songs.groupBy { it.albumId }.mapValues { (_, s) -> s.firstNotNullOfOrNull { it.coverArt } }
        albumCover.values.filterNotNull().forEach { saveCover(urls, it, size = 600) }
        saveLyrics(urls, detail.songs)
        addAll(context, urls, detail.songs.distinctBy { it.id }.map { song ->
            song to Album(song.albumId ?: "", song.album.orEmpty(), song.artist, albumCover[song.albumId], null, null, null, null)
        })
    }

    /** 直接交給同一個 process 的 DownloadManager，最後只啟動一次服務（不必每首送一個 intent）。已完成的不重送。 */
    private fun addAll(context: Context, urls: SubsonicUrls, items: List<Pair<Song, Album>>) {
        val m = manager ?: return
        items.filter { (song, _) -> _downloads.value[song.id]?.completed != true }.forEach { (song, album) ->
            m.addDownload(
                DownloadRequest.Builder(song.id, Uri.parse(urls.stream(song.id)))
                    .setCustomCacheKey(song.id) // 跟播放時的 MediaItem.customCacheKey 一致，播放才找得到
                    .setData(DownloadMeta.of(song, album).encode())
                    .build(),
            )
        }
        DownloadService.start(context, VerbatimDownloadService::class.java)
    }

    fun removeAlbum(context: Context, albumId: String) {
        setPinned(_pinnedAlbums.value - albumId)
        val candidates = _downloads.value.values.filter { it.meta.albumId == albumId }.map { it.meta.song.id }
        removeSongs(context, candidates, _playlists.value.values)
    }

    fun removePlaylist(context: Context, playlistId: String) {
        val record = _playlists.value[playlistId] ?: return
        _playlists.value = _playlists.value - playlistId
        playlistsDir()?.resolve("$playlistId.json")?.delete()
        record.coverArt?.let { id -> localCover(id)?.delete(); savedCovers -= id }
        removeSongs(context, record.songIds, _playlists.value.values)
    }

    private fun removeSongs(context: Context, candidates: Collection<String>, otherPlaylists: Collection<DownloadedPlaylist>) {
        val downloads = _downloads.value
        val ids = DownloadedPlaylist.removable(candidates, { downloads[it]?.meta?.albumId }, _pinnedAlbums.value, otherPlaylists)
        ids.forEach { id ->
            lyricsDir()?.resolve("$id.json")?.delete()
            DownloadService.sendRemoveDownload(context, VerbatimDownloadService::class.java, id, false)
        }
        Log.i(TAG, "remove ${ids.size}/${candidates.size} songs (others still referenced)")
    }

    private fun setPinned(value: Set<String>) {
        _pinnedAlbums.value = value
        prefs.edit().putStringSet(pinnedKey, value).apply()
    }

    /** 離線時用下載紀錄組出專輯；沒有任何已完成的曲目就回傳 null。 */
    fun offlineAlbum(albumId: String): AlbumDetail? {
        val tracks = _downloads.value.values.filter { it.meta.albumId == albumId && it.completed }
        if (tracks.isEmpty()) return null
        val m = tracks.first().meta
        val songs = tracks.map { it.meta.song }.sortedWith(compareBy({ it.discNumber ?: 1 }, { it.track ?: Int.MAX_VALUE }))
        return AlbumDetail(Album(m.albumId, m.albumName, m.albumArtist, m.albumCover, songs.size, songs.sumOf { it.durationSec ?: 0 }, null, null), songs)
    }

    /** 離線時用下載紀錄組出播放清單（依原本順序，只含已下載完的曲目）。 */
    fun offlinePlaylist(playlistId: String): PlaylistDetail? {
        val record = _playlists.value[playlistId] ?: return null
        val songs = record.songIds.mapNotNull { id -> _downloads.value[id]?.takeIf { it.completed }?.meta?.song }
        if (songs.isEmpty()) return null
        return PlaylistDetail(Playlist(record.id, record.name, songs.size, songs.sumOf { it.durationSec ?: 0 }, record.owner, record.coverArt, null), songs)
    }

    /** 下載庫是空的才能換位置（不搬檔案，避免 SD 卡與內部空間之間大量複製）。 */
    fun setLocation(loc: StorageLocation): Boolean {
        if (loc == _location.value) return true
        if (_downloads.value.isNotEmpty()) return false
        if (loc == StorageLocation.SD_CARD && sdCardDir() == null) return false
        manager?.release(); cache?.release()
        manager = null; cache = null
        _location.value = loc
        prefs.edit().putString("location", loc.name).apply()
        open()
        return true
    }

    /**
     * 重新讀取下載索引。上千首時解析很花時間，所以在背景執行；
     * 執行中又被要求時只記一個「再跑一次」，不會疊加。
     */
    private fun refresh() {
        if (!refreshing.compareAndSet(false, true)) { refreshAgain.set(true); return }
        val m = manager ?: run { refreshing.set(false); return }
        val current = m.currentDownloads.associateBy { it.request.id } // 只能在主執行緒讀
        scope.launch {
            val previous = _downloads.value
            val now = android.os.SystemClock.elapsedRealtime()
            val map = withContext(Dispatchers.IO) {
                val result = HashMap<String, TrackDownload>()
                m.downloadIndex.getDownloads().use { cursor ->
                    while (cursor.moveToNext()) {
                        val d = current[cursor.download.request.id] ?: cursor.download
                        // 曲目資訊不會變，沿用上次解析的結果
                        val meta = previous[d.request.id]?.meta ?: DownloadMeta.decode(d.request.data) ?: continue
                        val total = d.contentLength.takeIf { it > 0 } ?: meta.song.sizeBytes ?: -1
                        val speed = if (d.state == Download.STATE_DOWNLOADING) speedOf(d.request.id, d.bytesDownloaded, now) else { samples.remove(d.request.id); 0 }
                        result[d.request.id] = TrackDownload(meta, d.state, d.percentDownloaded.coerceAtLeast(0f), d.bytesDownloaded, total, speed, d.startTimeMs)
                    }
                }
                result
            }
            albumCovers = map.values.mapNotNull { t -> t.meta.albumCover?.let { t.meta.albumId to it } }.toMap()
            _downloads.value = map
            if (migratePinned) {
                migratePinned = false
                setPinned(map.values.map { it.meta.albumId }.toSet())
            }
            if (map.values.none { it.inProgress }) cancelResumeNotice()
            if (map.values.any { it.inProgress } && progressJob?.isActive != true) {
                progressJob = scope.launch { while (isActive) { delay(1000); refresh(); if (_downloads.value.values.none { it.inProgress }) break } }
            }
            refreshing.set(false)
            if (refreshAgain.getAndSet(false)) refresh()
        }
    }

    /**
     * DownloadManager 建立時是暫停的，要等 DownloadService 啟動才會恢復。App 重開時把上次沒下載完的接著下載：
     * - App 在前景：啟動下載服務（通知列顯示進度，離開 App 也繼續）
     * - App 在背景被叫起來（開機、小工具、耳機鍵）：系統不准啟動服務，先在 App 內直接下載，並發通知讓使用者點一下交給服務
     * - App 更新後由 [DownloadResumeReceiver] 以前景服務重新啟動（系統允許）
     * - 系統回收時下載服務是 START_STICKY，系統會自己重啟它
     */
    private fun resumeUnfinished(m: DownloadManager) {
        val pending = pendingCount(m)
        if (pending == 0) return
        Log.i(TAG, "接續上次沒下載完的 $pending 首")
        val started = runCatching { DownloadService.start(app, VerbatimDownloadService::class.java) }
            .onFailure { Log.i(TAG, "App 在背景，先在 App 內繼續下載：${it.javaClass.simpleName}") }
            .isSuccess
        if (started) {
            serviceStarted = true
            cancelResumeNotice()
        } else {
            m.resumeDownloads()
            showResumeNotice(pending)
        }
    }

    @Volatile private var serviceStarted = false

    /** App 回到前景：之前在背景只能在 App 內下載的，現在交給下載服務。 */
    fun onAppForeground() {
        val m = manager ?: return
        if (!serviceStarted && m.isInitialized) resumeUnfinished(m)
    }

    private fun pendingCount(m: DownloadManager) =
        m.currentDownloads.count { it.state == Download.STATE_QUEUED || it.state == Download.STATE_DOWNLOADING || it.state == Download.STATE_RESTARTING }

    /** 下載庫準備好（讀完索引）後執行；已經好了就馬上執行。給 [DownloadResumeReceiver] 用。 */
    fun whenReady(block: (pending: Int) -> Unit) {
        val m = manager ?: return block(0)
        if (m.isInitialized) block(pendingCount(m))
        else m.addListener(object : DownloadManager.Listener {
            override fun onInitialized(downloadManager: DownloadManager) {
                downloadManager.removeListener(this)
                block(pendingCount(downloadManager))
            }
        })
    }

    /** App 更新後（系統允許從這個廣播啟動前景服務）：直接交給下載服務。 */
    fun resumeWithForegroundService(context: Context) {
        runCatching { DownloadService.startForeground(context, VerbatimDownloadService::class.java) }
            .onSuccess { serviceStarted = true; cancelResumeNotice(); Log.i(TAG, "更新後接著下載") }
            .onFailure { Log.w(TAG, "更新後無法啟動下載服務", it) }
    }

    private const val RESUME_NOTICE_ID = 2002

    private fun showResumeNotice(pending: Int) {
        val nm = app.getSystemService(android.app.NotificationManager::class.java) ?: return
        if (!nm.areNotificationsEnabled()) return
        nm.createNotificationChannel(android.app.NotificationChannel("downloads", app.getString(com.lumakes.verbatim.R.string.download_channel), android.app.NotificationManager.IMPORTANCE_LOW))
        val open = android.app.PendingIntent.getActivity(
            app, 0, Intent(app, com.lumakes.verbatim.ui.MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            android.app.PendingIntent.FLAG_IMMUTABLE or android.app.PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val n = android.app.Notification.Builder(app, "downloads")
            .setSmallIcon(com.lumakes.verbatim.R.drawable.ic_stat_download)
            .setContentTitle("還有 $pending 首沒下載完")
            .setContentText("正在背景繼續下載；點一下打開原音，關掉 App 也會繼續")
            .setContentIntent(open)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .build()
        nm.notify(RESUME_NOTICE_ID, n)
    }

    private fun cancelResumeNotice() {
        app.getSystemService(android.app.NotificationManager::class.java)?.cancel(RESUME_NOTICE_ID)
    }

    private fun registerMediaReceiver() {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (_location.value != StorageLocation.SD_CARD) return
                when (intent.action) {
                    Intent.ACTION_MEDIA_EJECT, Intent.ACTION_MEDIA_UNMOUNTED, Intent.ACTION_MEDIA_BAD_REMOVAL -> {
                        Log.w(TAG, "SD card removed: ${intent.action}")
                        manager?.pauseDownloads()
                        _available.value = false
                    }
                    Intent.ACTION_MEDIA_MOUNTED -> {
                        Log.i(TAG, "SD card mounted")
                        if (manager == null) open() else { _available.value = true; manager?.resumeDownloads() }
                    }
                }
            }
        }
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_MEDIA_EJECT); addAction(Intent.ACTION_MEDIA_UNMOUNTED)
            addAction(Intent.ACTION_MEDIA_BAD_REMOVAL); addAction(Intent.ACTION_MEDIA_MOUNTED)
            addDataScheme("file")
        }
        ContextCompat.registerReceiver(app, receiver, filter, ContextCompat.RECEIVER_EXPORTED)
    }
}
