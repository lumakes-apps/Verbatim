package com.lumakes.verbatim.ui.theme

import android.content.Context
import android.graphics.Typeface
import android.graphics.fonts.Font
import android.graphics.fonts.FontStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import com.lumakes.verbatim.R
import androidx.compose.ui.text.font.Typeface as ComposeTypeface
import android.graphics.fonts.FontFamily as PlatformFontFamily

/**
 * 字型備援鏈：Inter（拉丁字母）→ Noto Sans TC（中文）→ 系統字型（韓文、日文假名等）。
 * N7 系統只有 NotoSansCJK-Regular，沒有粗體中文，所以自己打包 Noto Sans TC 可變字型。
 * 每個字型檔只讀一次，各字重用 Font.Builder(Font)（API 31）共用同一份緩衝區。
 */
object AppFonts {
    private lateinit var inter: Font
    private lateinit var notoTc: Font
    private val cache = HashMap<Int, FontFamily>()

    fun init(context: Context) {
        if (::inter.isInitialized) return
        inter = Font.Builder(context.resources, R.font.inter).build()
        notoTc = Font.Builder(context.resources, R.font.noto_sans_tc).build()
    }

    fun family(weight: Int): FontFamily = synchronized(cache) {
        cache.getOrPut(weight) {
            fun variant(base: Font) = PlatformFontFamily.Builder(
                Font.Builder(base).setWeight(weight).setFontVariationSettings("'wght' $weight").build(),
            ).build()
            val typeface = Typeface.CustomFallbackBuilder(variant(inter))
                .addCustomFallback(variant(notoTc))
                .setSystemFallback("sans-serif")
                .setStyle(FontStyle(weight, FontStyle.FONT_SLANT_UPRIGHT))
                .build()
            FontFamily(ComposeTypeface(typeface))
        }
    }
}

/**
 * 換字重一律用這個，不要直接 copy(fontWeight = …)：每個 FontFamily 只對應一個字重，
 * fontWeight 要跟實際字重一致，系統才不會再做假粗體。
 */
fun TextStyle.weight(weight: Int): TextStyle = copy(fontFamily = AppFonts.family(weight), fontWeight = FontWeight(weight))
