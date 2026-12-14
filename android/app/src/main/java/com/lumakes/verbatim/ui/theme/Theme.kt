package com.lumakes.verbatim.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.sp

/**
 * 色票：數值照設計稿 Design/Android/verbatim-android.pen 的變數（櫻粉色票，與 Mac 版 Theme.swift 一致）。
 * 名稱沿用舊的欄位，新增的欄位對應設計稿的 primary-fill、on-primary、glass-rim 等。
 */
@Immutable
data class VerbatimColors(
    val bg: Color,
    val surface: Color,
    val surfaceRaised: Color,
    val textPrimary: Color,
    val textSecondary: Color,
    val textTertiary: Color,
    /** 設計稿 line */
    val separator: Color,
    val accent: Color,
    val accentSoft: Color,
    /** 設計稿 glass-tint */
    val glass: Color,
    val glassRim: Color,
    val ok: Color,
    val onAccent: Color,
    /** 主要按鈕（播放）的底色與上面的字 */
    val primaryFill: Color,
    val onPrimary: Color,
    val rowActive: Color,
    val field: Color,
    /** 正在播放頁的漸層背景（上 → 中 → 下） */
    val playerTop: Color,
    val playerMid: Color,
    val playerBottom: Color,
    /** 播放器上的半透明按鈕、軌道（設計稿深色是 #FFFFFF1A，淺色換成深色半透明） */
    val overlay: Color,
    val overlayStrong: Color,
    val dark: Boolean,
)

private val Light = VerbatimColors(
    bg = Color(0xFFFFF8F9),
    surface = Color(0xFFFFFFFF),
    surfaceRaised = Color(0xFFFFFFFF),
    textPrimary = Color(0xFF1F1418),
    textSecondary = Color(0xFF6E5A62),
    textTertiary = Color(0xFF9C8990),
    separator = Color(0x24782846),
    accent = Color(0xFFA8405F),
    accentSoft = Color(0x1AC95A7A),
    glass = Color(0xE0FFF8F9),
    glassRim = Color(0xCCFFFFFF),
    ok = Color(0xFF0F8A5F),
    onAccent = Color(0xFFFFFFFF),
    primaryFill = Color(0xFFF7CBD6),
    onPrimary = Color(0xFF5A1A33),
    rowActive = Color(0x1AC95A7A),
    field = Color(0x12C95A7A),
    playerTop = Color(0xFFE9D3DD),
    playerMid = Color(0xFFF6E7EC),
    playerBottom = Color(0xFFFFF8F9),
    overlay = Color(0x145A1A33),
    overlayStrong = Color(0x1F5A1A33),
    dark = false,
)

private val Dark = VerbatimColors(
    bg = Color(0xFF110E11),
    surface = Color(0xFF1D171B),
    surfaceRaised = Color(0xFF2A2027),
    textPrimary = Color(0xFFF6EDF0),
    textSecondary = Color(0xFFB9A8AF),
    textTertiary = Color(0xFF7F6F76),
    separator = Color(0x29FFE6EE),
    accent = Color(0xFFF5BDCB),
    accentSoft = Color(0x1FF5BDCB),
    glass = Color(0xE62A2027),
    glassRim = Color(0x24FFFFFF),
    ok = Color(0xFF34D399),
    onAccent = Color(0xFF3A1424),
    primaryFill = Color(0xFFF5BDCB),
    onPrimary = Color(0xFF3A1424),
    rowActive = Color(0x1FF5BDCB),
    field = Color(0x14FFD6E2),
    playerTop = Color(0xFF3A2430),
    playerMid = Color(0xFF1E1519),
    playerBottom = Color(0xFF110E11),
    overlay = Color(0x1AFFFFFF),
    overlayStrong = Color(0x1FFFFFFF),
    dark = true,
)

/** 正在播放、歌詞、佇列上的文字色（跟著主題）。 */
object OnArt {
    val primary: Color @Composable get() = LocalColors.current.textPrimary
    val dim: Color @Composable get() = LocalColors.current.textSecondary
    val faint: Color @Composable get() = LocalColors.current.textTertiary
    val okTint: Color @Composable get() = LocalColors.current.ok
}

/** 訊號路徑品質燈號（語意色，不跟品牌色混用），名稱與說明同 Mac 版 SignalQuality。 */
enum class SignalQuality(val title: String, val color: Color, val explanation: String) {
    BIT_PERFECT("Bit-perfect", Color(0xFFA78BFA), "從伺服器上的檔案到輸出，資料完全沒有被改動。"),
    LOSSLESS("Lossless", Color(0xFF34D399), "資料表示方式有改變，但可以完整還原。"),
    ENHANCED("Enhanced", Color(0xFF60A5FA), "套用了你開啟的處理（ReplayGain、音量），樣本值會改變。"),
    HIGH_QUALITY("High quality", Color(0xFFFBBF24), "路徑中有不可逆的處理（重新取樣、截斷或混音）。"),
    LOW_QUALITY("Low quality", Color(0xFFF87171), "路徑中有有損的環節。"),
}

@Immutable
data class VerbatimType(
    /** 頁面大標題 34 / 800 */
    val largeTitle: TextStyle,
    /** 區塊標題 20 / 800 */
    val sectionTitle: TextStyle,
    /** 內頁標題 26 / 800 */
    val title: TextStyle,
    /** 列表主文字 15 / 600 */
    val headline: TextStyle,
    val body: TextStyle,
    /** 次要文字 12 */
    val caption: TextStyle,
    val tag: TextStyle,
)

private val Type by lazy {
    val base = TextStyle()
    VerbatimType(
        largeTitle = base.weight(800).copy(fontSize = 34.sp, letterSpacing = (-0.6).sp),
        sectionTitle = base.weight(800).copy(fontSize = 20.sp),
        title = base.weight(800).copy(fontSize = 26.sp, letterSpacing = (-0.4).sp),
        headline = base.weight(600).copy(fontSize = 15.sp),
        body = base.weight(400).copy(fontSize = 15.sp),
        caption = base.weight(400).copy(fontSize = 12.sp),
        tag = base.weight(700).copy(fontSize = 11.sp),
    )
}

private val LocalColors = staticCompositionLocalOf { Light }

object VerbatimTheme {
    val colors: VerbatimColors @Composable get() = LocalColors.current
    val type: VerbatimType get() = Type
    /** 格式、取樣率、時間等數字（Roboto Mono 11） */
    val mono: TextStyle get() = TextStyle(fontFamily = AppFonts.mono(), fontSize = 11.sp)
}

@Composable
fun VerbatimTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val colors = if (dark) Dark else Light
    // Material 3 元件（對話框等）也吃同一套顏色與字型，避免出現預設的紫色與 Roboto。
    val scheme = (if (dark) darkColorScheme() else lightColorScheme()).copy(
        primary = colors.accent,
        onPrimary = colors.onAccent,
        background = colors.bg,
        surface = colors.surface,
        surfaceVariant = colors.surface,
        surfaceContainerHigh = colors.surfaceRaised,
        onBackground = colors.textPrimary,
        onSurface = colors.textPrimary,
        onSurfaceVariant = colors.textSecondary,
        outline = colors.separator,
        error = Color(0xFFE5484D),
    )
    val t = Typography()
    val family = AppFonts.family(400)
    val typography = Typography(
        headlineSmall = t.headlineSmall.weight(800),
        titleLarge = t.titleLarge.weight(700),
        bodyLarge = t.bodyLarge.copy(fontFamily = family),
        bodyMedium = t.bodyMedium.copy(fontFamily = family),
        labelLarge = t.labelLarge.weight(600),
    )
    CompositionLocalProvider(LocalColors provides colors) {
        MaterialTheme(colorScheme = scheme, typography = typography, content = content)
    }
}
