package com.lumakes.verbatim.ui

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.core.net.toUri
import coil3.SingletonImageLoader
import com.lumakes.verbatim.data.SubsonicUrls
import com.lumakes.verbatim.download.DownloadStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.URLEncoder

/** 正在播放「重新整理封面與歌詞」的封面部分：把一張封面從 Coil 的記憶體、磁碟快取拿掉，重新向伺服器要。 */
object CoverCache {
    /** 重新整理後 +1：CoverArt、正在播放的大封面用它當 key，網址一樣也重新載入。 */
    var revision by mutableIntStateOf(0)
        private set

    /** 程式裡向伺服器要的封面尺寸（px）；以前開 APP 時存進磁碟快取的，每一種都要拿掉。 */
    private val sizes = listOf(120, 200, 300, 400, 600, 800)

    /** artworkUri（伺服器的 getCoverArt 網址，或下載的 covers/<id>.jpg）→ 封面 ID。 */
    fun coverId(artworkUri: String?): String? {
        val uri = artworkUri?.toUri() ?: return null
        return if (uri.scheme == "file") uri.lastPathSegment?.removeSuffix(".jpg") else uri.getQueryParameter("id")
    }

    suspend fun refresh(context: Context, urls: SubsonicUrls, coverId: String) {
        DownloadStore.refreshCover(urls, coverId)
        val loader = SingletonImageLoader.get(context)
        val keys = sizes.map { urls.coverArt(coverId, it) }.toMutableSet()
        DownloadStore.localCover(coverId)?.let { keys += it.toURI().toString() }
        // 這次開 APP 載過的其他尺寸（網址參數順序固定：…&id=<id>&size=…）
        val idParam = "&id=${URLEncoder.encode(coverId, "UTF-8")}&"
        loader.memoryCache?.let { cache ->
            cache.keys.filter { it.key in keys || ("/rest/getCoverArt?" in it.key && idParam in it.key) }.forEach {
                keys += it.key
                cache.remove(it)
            }
        }
        withContext(Dispatchers.IO) { loader.diskCache?.let { cache -> keys.forEach(cache::remove) } }
        revision++
    }
}
