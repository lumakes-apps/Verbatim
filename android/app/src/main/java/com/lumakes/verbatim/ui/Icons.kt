package com.lumakes.verbatim.ui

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
 * 設計稿的圖示：Material Symbols Rounded（打包的子集，見 res/font/material_symbols_rounded.ttf）。
 * 要加新圖示時，記得一起把字型子集重新產生（third_party/material-symbols）。
 */
object Sym {
    const val add = "\uE145"
    const val addCircle = "\uE990"
    const val album = "\uE019"
    const val allInclusive = "\uEB3D"
    const val arrowBackIosNew = "\uE2EA"
    const val artist = "\uE01A"
    const val cancel = "\uE888"
    const val check = "\uE668"
    const val checkCircle = "\uF0BE"
    const val chevronRight = "\uE5CC"
    const val close = "\uE5CD"
    const val cloudOff = "\uE2C1"
    const val code = "\uE86F"
    const val database = "\uF20E"
    const val description = "\uE873"
    const val dns = "\uE875"
    const val doNotDisturbOn = "\uF08F"
    const val download = "\uF090"
    const val downloadDone = "\uF091"
    const val dragHandle = "\uE25D"
    const val edit = "\uF097"
    const val fastForward = "\uE01F"
    const val favorite = "\uE87E"
    const val graphicEq = "\uE1B8"
    const val headphones = "\uF01F"
    const val info = "\uE88E"
    const val keyboardArrowDown = "\uE313"
    const val keyboardArrowUp = "\uE316"
    const val laptopMac = "\uE320"
    const val lock = "\uE899"
    const val lyrics = "\uEC0B"
    const val moreHoriz = "\uE5D3"
    const val notifications = "\uE7F5"
    const val pause = "\uE034"
    const val person = "\uF0D3"
    const val playArrow = "\uE037"
    const val playlistAdd = "\uE03B"
    const val playlistPlay = "\uE05F"
    const val qrCodeScanner = "\uF206"
    const val queueMusic = "\uE03D"
    const val repeat = "\uE040"
    const val repeatOne = "\uE041"
    const val route = "\uEACD"
    const val search = "\uEF7A"
    const val settings = "\uE8B8"
    const val settingsRemote = "\uE8C7"
    const val shuffle = "\uE043"
    const val signalCellularAlt = "\uE202"
    const val skipNext = "\uE044"
    const val skipPrevious = "\uE045"
    const val sort = "\uE164"
    const val autoAwesome = "\uE65F"
    const val speaker = "\uE32D"
    const val sync = "\uE627"
    const val unfoldMore = "\uE5D7"
    const val update = "\uE923"
    const val usb = "\uE1E0"
    const val usbOff = "\uE4FA"
    const val visibility = "\uE8F4"
    const val warning = "\uF083"
    const val wifi = "\uE63E"
    const val star = "\uF09A"
    const val delete = "\uE92E"
    const val logout = "\uE9BA"
    const val troubleshoot = "\uE1D2"
    const val history = "\uE8B3"
    const val trendingUp = "\uE8E5"
    const val folderOpen = "\uE2C8"
    const val error = "\uF8B6"
    const val refresh = "\uE5D5"
    const val image = "\uE3F4"
    const val copy = "\uE14D"
    const val memory = "\uE322"
    const val timer = "\uE425"
    const val verified = "\uEF76"
    const val audioFile = "\uEB82"
    const val developerBoard = "\uE30D"
    const val bolt = "\uEA0B"
    const val restartAlt = "\uF053"
    const val arrowForward = "\uE5C8"
    const val tune = "\uE429"
    const val equalizer = "\uE01D"
    const val home = "\uE9B2"
}

/**
 * 設計稿預設線條 300；18dp 以下的小圖示用 400 才不會太細。
 *
 * 不用 Text 排版：字型的行高（ascent 1056／descent -96）跟圖示的設計框（0–960）不一樣，
 * 文字排版的置中會讓圖示上下偏一點。這裡直接把字形畫進 [size] 的正方形：
 * 設計框的寬高都等於 [size]，基線在正方形底部，跟 Material Symbols 在設計稿裡的位置完全一樣。
 */
@Composable
fun Symbol(
    glyph: String,
    size: Dp = 22.dp,
    tint: Color = VerbatimTheme.colors.textPrimary,
    weight: Int = if (size <= 18.dp) 400 else 300,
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
        drawContext.canvas.nativeCanvas.drawText(glyph, 0f, this.size.height, paint)
    }
}
