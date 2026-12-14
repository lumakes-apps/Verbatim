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

/** 對應 docs/design.pen 的 color token（light / dark 兩套）。 */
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
)

private val Light = VerbatimColors(
    bg = Color(0xFFFFFFFF),
    surface = Color(0xFFF3F2F0),
    surfaceRaised = Color(0xFFFFFFFF),
    textPrimary = Color(0xFF121212),
    textSecondary = Color(0xFF6F6E73),
    textTertiary = Color(0xFFA9A8AD),
    separator = Color(0xFFE7E6E3),
    accent = Color(0xFFC8742A),
    accentSoft = Color(0x1FC8742A),
    glass = Color(0xC7FFFFFF),
    ok = Color(0xFF2E9A5B),
)

private val Dark = VerbatimColors(
    bg = Color(0xFF0B0B0C),
    surface = Color(0xFF1A1A1C),
    surfaceRaised = Color(0xFF232326),
    textPrimary = Color(0xFFF5F5F7),
    textSecondary = Color(0xFF9C9BA1),
    textTertiary = Color(0xFF5F5E63),
    separator = Color(0xFF2A2A2D),
    accent = Color(0xFFF0A04B),
    accentSoft = Color(0x26F0A04B),
    glass = Color(0xC71C1C1E),
    ok = Color(0xFF4CC27F),
)

/** Now Playing / 歌詞頁疊在模糊封面上的文字色，不隨主題變。 */
object OnArt {
    val primary = Color(0xFFFFFFFF)
    val dim = Color(0x8CFFFFFF)
    val faint = Color(0x40FFFFFF)
    val okTint = Color(0xFF6FD69A)
}

/** 對應 design.pen 的 TYPE token。 */
@Immutable
data class LosslessType(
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
    LosslessType(
        largeTitle = base.weight(700).copy(fontSize = 30.sp, letterSpacing = (-0.6).sp),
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
    val type: LosslessType get() = Type
}

@Composable
fun VerbatimTheme(dark: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val colors = if (dark) Dark else Light
    // Material 3 元件（TextField、Slider 等）也吃同一套顏色，避免出現預設的紫色。
    val scheme = (if (dark) darkColorScheme() else lightColorScheme()).copy(
        primary = colors.accent,
        onPrimary = Color.White,
        background = colors.bg,
        surface = colors.bg,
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
