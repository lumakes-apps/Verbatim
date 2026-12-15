package com.lumakes.verbatim.playback

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.database.StandaloneDatabaseProvider
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.LeastRecentlyUsedCacheEvictor
import androidx.media3.datasource.cache.SimpleCache
import com.lumakes.verbatim.download.DownloadStore
import java.io.File

/** 共用的資料庫與串流快取；SimpleCache 同一個資料夾只能有一個實例，所以集中在這裡建立一次。 */
@OptIn(UnstableApi::class)
object MediaStorage {
    const val STREAM_CACHE_BYTES = 4L * 1024 * 1024 * 1024 // 4 GB，無損檔很大

    lateinit var database: StandaloneDatabaseProvider
        private set
    lateinit var streamCache: SimpleCache
        private set

    fun init(context: Context) {
        if (::database.isInitialized) return
        database = StandaloneDatabaseProvider(context)
        streamCache = SimpleCache(File(context.cacheDir, "media"), LeastRecentlyUsedCacheEvictor(STREAM_CACHE_BYTES), database)
    }

    /** 串流暫存（聽過的歌）佔用的空間。 */
    fun streamCacheBytes(): Long = streamCache.cacheSpace

    /** 清掉串流暫存（不影響已下載的歌）。正在播放的那首若還在讀，會留下來。 */
    fun clearStreamCache() {
        for (key in streamCache.keys.toList()) runCatching { streamCache.removeResource(key) }
    }

    fun http(): DataSource.Factory = DefaultHttpDataSource.Factory().setUserAgent("Verbatim")

    /**
     * 播放用：下載庫（唯讀）→ 串流快取（LRU）→ HTTP。
     * 每次建立 DataSource 時才決定要不要加下載庫那一層，SD 卡不在時就直接走串流。
     * 下載庫讀取失敗（例如 SD 卡被拔掉）會忽略快取、改從上游讀。
     */
    fun playbackFactory(): DataSource.Factory = DataSource.Factory {
        val stream = CacheDataSource.Factory().setCache(streamCache).setUpstreamDataSourceFactory(http())
        val downloads = DownloadStore.cacheIfAvailable() ?: return@Factory stream.createDataSource()
        CacheDataSource.Factory()
            .setCache(downloads)
            .setUpstreamDataSourceFactory(stream)
            .setCacheWriteDataSinkFactory(null)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
            .createDataSource()
    }
}
