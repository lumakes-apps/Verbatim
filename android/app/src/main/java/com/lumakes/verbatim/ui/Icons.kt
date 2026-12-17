package com.lumakes.verbatim.ui

import com.lumakes.verbatim.ui.theme.Tokens
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.lumakes.verbatim.ui.theme.AppFonts
import com.lumakes.verbatim.ui.theme.VerbatimTheme

/**
 * 畫一個 Phosphor 圖示（字形見 [Sym]）。一般用 Light；[filled] 用 Fill；[weight] 400 以上或 16dp 以下用 Regular，
 * 小尺寸的 Light 線條太細。
 *
 * 不用 Text 排版：直接把字形畫進 [size] 的正方形。Phosphor 字型的設計框是整個 em（1024），
 * 上緣 960、下緣 -64，所以基線放在正方形高度的 960/1024 處，圖示就剛好填滿正方形，跟設計稿位置一樣。
 */
/** 圖示大小（方案 B），數值來自 tokens.json（Tokens.Icon）。 */
object IconSize {
    /** 行內小圖：列表右側箭頭、勾選、狀態 */
    val inline = Tokens.Icon.inline.dp
    /** 列表動作：愛心、下載、更多、隨機、循環、選單 */
    val row = Tokens.Icon.row.dp
    /** 工具與導覽：頁首按鈕、分頁列、搜尋 */
    val toolbar = Tokens.Icon.toolbar.dp
    /** 播放控制：上一首、下一首 */
    val transport = Tokens.Icon.transport.dp
    /** 主播放鍵 */
    val hero = Tokens.Icon.hero.dp
}

@Composable
fun Symbol(
    glyph: String,
    size: Dp = 22.dp,
    tint: Color = VerbatimTheme.colors.textPrimary,
    weight: Int = if (size <= 16.dp) 400 else 300,
    filled: Boolean = false,
    modifier: Modifier = Modifier,
    contentDescription: String? = null,
) {
    val typeface = remember(weight, filled) { AppFonts.symbols(weight, filled) }
    val paint = remember(typeface) { android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply { this.typeface = typeface } }
    Canvas(
        modifier.size(size).then(if (contentDescription != null) Modifier.semantics { this.contentDescription = contentDescription } else Modifier),
    ) {
        paint.color = tint.toArgb()
        paint.textSize = this.size.height
        drawContext.canvas.nativeCanvas.drawText(glyph, 0f, this.size.height * 960f / 1024f, paint)
    }
}
