package com.lumakes.verbatim.ui

import android.graphics.Color as AndroidColor
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.produceState
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.palette.graphics.Palette
import coil3.SingletonImageLoader
import coil3.request.ImageRequest
import coil3.request.SuccessResult
import coil3.request.allowHardware
import coil3.toBitmap
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Now Playing 預設底色（取不到封面顏色時）。 */
val DefaultArtTint = Color(0xFF151A24)

/**
 * 把封面主色調成適合當深色背景的色調：亮度限制在 0.18–0.32、飽和度稍降，白字疊在上面才清楚。
 * 純函式，方便單元測試。
 */
object ArtTone {
    fun tone(argb: Int): Int {
        val hsv = FloatArray(3)
        AndroidColor.colorToHSV(argb, hsv)
        hsv[1] = (hsv[1] * 0.85f).coerceAtMost(0.75f)
        hsv[2] = hsv[2].coerceIn(0.18f, 0.32f)
        return AndroidColor.HSVToColor(hsv)
    }
}

/** 從封面取色（深鮮豔 → 深柔和 → 鮮豔 → 主色），失敗就用預設底色。 */
@Composable
fun rememberArtTint(url: String?): State<Color> {
    val context = LocalContext.current
    return produceState(DefaultArtTint, url) {
        if (url == null) { value = DefaultArtTint; return@produceState }
        value = withContext(Dispatchers.Default) {
            runCatching {
                val request = ImageRequest.Builder(context).data(url).size(128).allowHardware(false).build()
                val bitmap = (SingletonImageLoader.get(context).execute(request) as? SuccessResult)?.image?.toBitmap() ?: return@runCatching null
                val p = Palette.from(bitmap).maximumColorCount(16).generate()
                val swatch = p.darkVibrantSwatch ?: p.darkMutedSwatch ?: p.vibrantSwatch ?: p.dominantSwatch ?: return@runCatching null
                Color(ArtTone.tone(swatch.rgb))
            }.getOrNull() ?: DefaultArtTint
        }
    }
}
