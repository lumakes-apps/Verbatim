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
 * 字型（照設計稿）：內文 Noto Sans TC（含拉丁字母），數字規格用 Roboto Mono，圖示用 Phosphor（Light／Regular／Fill 三個子集）。
 * 都是可變字型：每個字型檔只讀一次，各字重用 Font.Builder(Font) 共用同一份緩衝區。
 */
object AppFonts {
    private lateinit var notoTc: Font
    private lateinit var robotoMono: Font
    private lateinit var symbols: Map<String, Typeface>
    private val cache = HashMap<Int, FontFamily>()
    private var monoFamily: FontFamily? = null

    fun init(context: Context) {
        if (::notoTc.isInitialized) return
        notoTc = Font.Builder(context.resources, R.font.noto_sans_tc).build()
        robotoMono = Font.Builder(context.resources, R.font.roboto_mono).build()
        symbols = mapOf(
            "light" to R.font.phosphor_light,
            "regular" to R.font.phosphor_regular,
            "fill" to R.font.phosphor_fill,
        ).mapValues { (_, res) ->
            Typeface.CustomFallbackBuilder(PlatformFontFamily.Builder(Font.Builder(context.resources, res).build()).build()).build()
        }
    }

    fun family(weight: Int): FontFamily = synchronized(cache) {
        cache.getOrPut(weight) {
            val variant = PlatformFontFamily.Builder(
                Font.Builder(notoTc).setWeight(weight).setFontVariationSettings("'wght' $weight").build(),
            ).build()
            val typeface = Typeface.CustomFallbackBuilder(variant)
                .setSystemFallback("sans-serif")
                .setStyle(FontStyle(weight, FontStyle.FONT_SLANT_UPRIGHT))
                .build()
            FontFamily(ComposeTypeface(typeface))
        }
    }

    fun mono(): FontFamily = monoFamily ?: synchronized(this) {
        val variant = PlatformFontFamily.Builder(Font.Builder(robotoMono).setWeight(400).setFontVariationSettings("'wght' 400").build()).build()
        FontFamily(ComposeTypeface(Typeface.CustomFallbackBuilder(variant).setSystemFallback("sans-serif").build())).also { monoFamily = it }
    }

    /** 圖示字型（Phosphor）：filled 用 Fill；weight 400 以上用 Regular，其餘用 Light。直接用 Canvas 畫，不走文字排版。 */
    fun symbols(weight: Int, filled: Boolean): Typeface =
        symbols.getValue(if (filled) "fill" else if (weight >= 400) "regular" else "light")
}

/**
 * 換字重一律用這個，不要直接 copy(fontWeight = …)：每個 FontFamily 只對應一個字重，
 * fontWeight 要跟實際字重一致，系統才不會再做假粗體。
 */
fun TextStyle.weight(weight: Int): TextStyle = copy(fontFamily = AppFonts.family(weight), fontWeight = FontWeight(weight))
