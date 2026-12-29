package com.lumakes.verbatim.playback

import android.content.Context
import android.graphics.Bitmap
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.util.BitmapLoader
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.allowHardware
import coil3.toBitmap
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.MoreExecutors
import com.google.common.util.concurrent.SettableFuture
import java.io.IOException

/**
 * 通知列、鎖定畫面的封面改走 Coil：和 APP 裡的封面共用同一份記憶體＋磁碟快取，
 * 換歌不用再跟伺服器抓，離線時抓過的封面也看得到（Media3 預設的 loader 沒有磁碟快取）。
 */
@OptIn(UnstableApi::class)
class CoilBitmapLoader(private val context: Context) : BitmapLoader {
    override fun supportsMimeType(mimeType: String) = Util.isBitmapFactorySupportedMimeType(mimeType)

    override fun decodeBitmap(data: ByteArray): ListenableFuture<Bitmap> = load(data)

    override fun loadBitmap(uri: Uri): ListenableFuture<Bitmap> = load(uri.toString())

    private fun load(data: Any): ListenableFuture<Bitmap> {
        val future = SettableFuture.create<Bitmap>()
        // 要經過 Binder 傳給系統，不能用 hardware bitmap；1024px 對通知、鎖定畫面都夠
        val request = ImageRequest.Builder(context).data(data).size(1024).allowHardware(false)
            .target(
                onSuccess = { future.set(it.toBitmap()) },
                onError = { future.setException(IOException("封面載入失敗")) },
            )
            .build()
        val disposable = SingletonImageLoader.get(context).enqueue(request)
        future.addListener({ if (future.isCancelled) disposable.dispose() }, MoreExecutors.directExecutor())
        return future
    }
}
