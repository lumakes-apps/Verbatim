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
 * 色票：數值在 Design/System/tokens.json，由 gen_tokens.py 產生到 Tokens.kt（與 Mac、遙控網頁同一份）。
 * 名稱沿用舊的欄位：separator = line、textPrimary = text 等。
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
    /** 設計稿 glass-tint */
    val glass: Color,
    val glassRim: Color,
    /** 狀態色：錯誤／刪除、成功／已連線、警告 */
    val danger: Color,
    val success: Color,
    val warning: Color,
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
    bg = Color(Tokens.Light.bg),
    surface = Color(Tokens.Light.surface),
    surfaceRaised = Color(Tokens.Light.surfaceRaised),
    textPrimary = Color(Tokens.Light.text),
    textSecondary = Color(Tokens.Light.text2),
    textTertiary = Color(Tokens.Light.text3),
    separator = Color(Tokens.Light.line),
    accent = Color(Tokens.Light.accent),
    glass = Color(Tokens.Light.glass),
    glassRim = Color(Tokens.Light.glassRim),
    danger = Color(Tokens.Light.danger),
    success = Color(Tokens.Light.success),
    warning = Color(Tokens.Light.warning),
    onAccent = Color(Tokens.Light.onAccent),
    primaryFill = Color(Tokens.Light.primaryFill),
    onPrimary = Color(Tokens.Light.onPrimary),
    rowActive = Color(Tokens.Light.rowActive),
    field = Color(Tokens.Light.field),
    playerTop = Color(Tokens.Light.playerTop),
    playerMid = Color(Tokens.Light.playerMid),
    playerBottom = Color(Tokens.Light.playerBottom),
    overlay = Color(Tokens.Light.overlay),
    overlayStrong = Color(Tokens.Light.overlayStrong),
    dark = false,
)

private val Dark = VerbatimColors(
    bg = Color(Tokens.Dark.bg),
    surface = Color(Tokens.Dark.surface),
    surfaceRaised = Color(Tokens.Dark.surfaceRaised),
    textPrimary = Color(Tokens.Dark.text),
    textSecondary = Color(Tokens.Dark.text2),
    textTertiary = Color(Tokens.Dark.text3),
    separator = Color(Tokens.Dark.line),
    accent = Color(Tokens.Dark.accent),
    glass = Color(Tokens.Dark.glass),
    glassRim = Color(Tokens.Dark.glassRim),
    danger = Color(Tokens.Dark.danger),
    success = Color(Tokens.Dark.success),
    warning = Color(Tokens.Dark.warning),
    onAccent = Color(Tokens.Dark.onAccent),
    primaryFill = Color(Tokens.Dark.primaryFill),
    onPrimary = Color(Tokens.Dark.onPrimary),
    rowActive = Color(Tokens.Dark.rowActive),
    field = Color(Tokens.Dark.field),
    playerTop = Color(Tokens.Dark.playerTop),
    playerMid = Color(Tokens.Dark.playerMid),
    playerBottom = Color(Tokens.Dark.playerBottom),
    overlay = Color(Tokens.Dark.overlay),
    overlayStrong = Color(Tokens.Dark.overlayStrong),
    dark = true,
)

/** 正在播放、歌詞、佇列上的文字色（跟著主題）。 */
object OnArt {
    val primary: Color @Composable get() = LocalColors.current.textPrimary
    val dim: Color @Composable get() = LocalColors.current.textSecondary
    val faint: Color @Composable get() = LocalColors.current.textTertiary
}

/** 訊號路徑品質燈號（語意色，不跟品牌色混用），名稱與說明同 Mac 版 SignalQuality。 */
enum class SignalQuality(val title: String, val color: Color, val explanation: String) {
    BIT_PERFECT("Bit-perfect", Color(Tokens.Quality.bitPerfect), "從伺服器上的檔案到輸出，資料完全沒有被改動。"),
    LOSSLESS("Lossless", Color(Tokens.Quality.lossless), "資料表示方式有改變，但可以完整還原。"),
    ENHANCED("Enhanced", Color(Tokens.Quality.enhanced), "套用了你開啟的處理（ReplayGain、音量），樣本值會改變。"),
    HIGH_QUALITY("High quality", Color(Tokens.Quality.highQuality), "路徑中有不可逆的處理（重新取樣、截斷或混音）。"),
    LOW_QUALITY("Low quality", Color(Tokens.Quality.lowQuality), "路徑中有有損的環節。"),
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
    /** 補充說明 13 */
    val callout: TextStyle,
    /** 次要文字 12 */
    val caption: TextStyle,
    val tag: TextStyle,
)

private val Type by lazy {
    val base = TextStyle()
    VerbatimType(
        // 大小與字重來自 tokens.json（Tokens.Type）；行高先不套，避免改到已調好的中文垂直置中
        largeTitle = base.of(Tokens.Type.largeTitle).copy(letterSpacing = (-0.6).sp),
        sectionTitle = base.of(Tokens.Type.section),
        title = base.of(Tokens.Type.title).copy(letterSpacing = (-0.4).sp),
        headline = base.of(Tokens.Type.headline),
        body = base.of(Tokens.Type.body),
        callout = base.of(Tokens.Type.callout),
        caption = base.of(Tokens.Type.caption),
        tag = base.of(Tokens.Type.tag),
    )
}

private fun TextStyle.of(t: TypeToken) = weight(t.weight).copy(fontSize = t.size.sp)

private val LocalColors = staticCompositionLocalOf { Light }

object VerbatimTheme {
    val colors: VerbatimColors @Composable get() = LocalColors.current
    val type: VerbatimType get() = Type
    /** 格式、取樣率、時間等數字（Roboto Mono 11） */
    val mono: TextStyle get() = TextStyle(fontFamily = AppFonts.mono(), fontSize = Tokens.Type.mono.size.sp)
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
        error = colors.danger,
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
