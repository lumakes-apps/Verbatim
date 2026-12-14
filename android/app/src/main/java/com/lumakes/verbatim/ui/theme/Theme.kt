package com.lumakes.verbatim.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** 櫻粉色票，與 Mac 版 Theme.swift（Sakura）一致；設計稿 Design/Android/verbatim-android.pen。 */
@Immutable
data class VerbatimColors(
    val bg: Color,
    val surface: Color,
    val surfaceRaised: Color,
    val textPrimary: Color,
    val textSecondary: Color,
    val textTertiary: Color,
    val separator: Color,
    val accent: Color,
    val accentSoft: Color,
    val glass: Color,
    val ok: Color,
    /** 強調色上的字（主要按鈕）。 */
    val onAccent: Color,
    /** 播放中／選取的列、選取的分頁。 */
    val rowActive: Color,
    /** 淺色填色（輸入框、標籤、卡片）。 */
    val field: Color,
    /** 正在播放頁的漸層背景（上 → 下）。 */
    val playerTop: Color,
    val playerBottom: Color,
    val dark: Boolean,
)

private val Light = VerbatimColors(
    bg = Color(0xFFFFF8F9),
    surface = Color(0xFFFFFFFF),
    surfaceRaised = Color(0xFFFFFFFF),
    textPrimary = Color(0xFF231A1F),
    textSecondary = Color(0xFF7A6870),
    textTertiary = Color(0xFFAE9AA3),
    separator = Color(0x24782846),
    accent = Color(0xFFA8405F),
    accentSoft = Color(0x1AC95A7A),
    glass = Color(0xE0FFF8F9),
    ok = Color(0xFF34D399),
    onAccent = Color(0xFFFFFFFF),
    rowActive = Color(0x1AC95A7A),
    field = Color(0x12C95A7A),
    playerTop = Color(0xFFF3D9E1),
    playerBottom = Color(0xFFFFF8F9),
    dark = false,
)

private val Dark = VerbatimColors(
    bg = Color(0xFF110E11),
    surface = Color(0xFF1E181C),
    surfaceRaised = Color(0xFF2A2027),
    textPrimary = Color(0xFFF7EEF1),
    textSecondary = Color(0xFFB7A6AE),
    textTertiary = Color(0xFF7D6C74),
    separator = Color(0x29FFE6EE),
    accent = Color(0xFFF5BDCB),
    accentSoft = Color(0x1FF5BDCB),
    glass = Color(0xE62A2027),
    ok = Color(0xFF34D399),
    onAccent = Color(0xFF3A1424),
    rowActive = Color(0x1FF5BDCB),
    field = Color(0x14FFD6E2),
    playerTop = Color(0xFF3A2430),
    playerBottom = Color(0xFF110E11),
    dark = true,
)

/**
 * 正在播放、歌詞、佇列上的文字色。原本疊在模糊封面上固定用白色；
 * 改成櫻粉漸層背景後跟著主題走。
 */
object OnArt {
    val primary: Color @Composable get() = LocalColors.current.textPrimary
    val dim: Color @Composable get() = LocalColors.current.textSecondary
    val faint: Color @Composable get() = LocalColors.current.textTertiary.copy(alpha = 0.6f)
    val okTint: Color @Composable get() = LocalColors.current.ok
}

/** 訊號路徑品質燈號（語意色，不跟品牌色混用），與 Mac 版 SignalQuality 相同。 */
enum class SignalQuality(val title: String, val color: Color, val explanation: String) {
    BIT_PERFECT("Bit-perfect", Color(0xFFA78BFA), "從伺服器上的檔案到輸出，資料完全沒有被改動。"),
    LOSSLESS("無損", Color(0xFF34D399), "資料表示方式有改變，但可以完整還原。"),
    ENHANCED("已調整", Color(0xFF60A5FA), "套用了你開啟的處理（ReplayGain、音量），樣本值會改變。"),
    HIGH_QUALITY("高音質", Color(0xFFFBBF24), "路徑中有不可逆的處理（重新取樣、截斷或混音）。"),
    LOW_QUALITY("有損", Color(0xFFF87171), "路徑中有有損的環節。"),
}

/** 對應 design.pen 的 TYPE token。 */
@Immutable
data class VerbatimType(
    val largeTitle: TextStyle,
    val sectionTitle: TextStyle,
    val title: TextStyle,
    val headline: TextStyle,
    val body: TextStyle,
    val caption: TextStyle,
    val tag: TextStyle,
)

private val Type by lazy {
    val base = TextStyle()
    VerbatimType(
        largeTitle = base.weight(700).copy(fontSize = 34.sp, letterSpacing = (-0.6).sp),
        sectionTitle = base.weight(650).copy(fontSize = 19.sp, letterSpacing = (-0.3).sp),
        title = base.weight(700).copy(fontSize = 21.sp, letterSpacing = (-0.4).sp),
        headline = base.weight(600).copy(fontSize = 15.sp),
        body = base.weight(400).copy(fontSize = 15.sp),
        caption = base.weight(500).copy(fontSize = 12.sp),
        tag = base.weight(700).copy(fontSize = 9.5.sp, letterSpacing = 0.7.sp),
    )
}

object Spacing {
    val xs = 4.dp
    val sm = 8.dp
    val md = 12.dp
    val lg = 16.dp
    val xl = 24.dp
    val xxl = 32.dp
}

object Radius {
    val art = 10.dp
    val card = 14.dp
}

private val LocalColors = staticCompositionLocalOf { Light }

object VerbatimTheme {
    val colors: VerbatimColors @Composable get() = LocalColors.current
    val type: VerbatimType get() = Type
    /** 格式、取樣率等數字用等寬字。 */
    val mono: TextStyle get() = TextStyle(fontFamily = androidx.compose.ui.text.font.FontFamily.Monospace, fontSize = 11.sp)
}

@Composable
fun VerbatimTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val colors = if (dark) Dark else Light
    // Material 3 元件（TextField、Slider 等）也吃同一套顏色，避免出現預設的紫色。
    val scheme = (if (dark) darkColorScheme() else lightColorScheme()).copy(
        primary = colors.accent,
        onPrimary = colors.onAccent,
        background = colors.bg,
        surface = colors.surface,
        surfaceVariant = colors.surface,
        onBackground = colors.textPrimary,
        onSurface = colors.textPrimary,
        onSurfaceVariant = colors.textSecondary,
        outline = colors.separator,
        error = Color(0xFFD64545),
    )
    CompositionLocalProvider(LocalColors provides colors) {
        MaterialTheme(colorScheme = scheme, content = content)
    }
}
