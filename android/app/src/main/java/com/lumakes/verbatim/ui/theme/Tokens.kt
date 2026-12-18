// 由 Design/System/gen_tokens.py 依 tokens.json 產生，不要手改。
package com.lumakes.verbatim.ui.theme

/** 色票（ARGB）。App 的 VerbatimColors 與桌面小工具都從這裡取值。 */
object Tokens {
    object Light {
        const val bg = 0xFFFFF8F9L
        const val surface = 0xFFFFFFFFL
        const val surfaceRaised = 0xFFFFFFFFL
        const val text = 0xFF201417L
        const val text2 = 0xFF705A5FL
        const val text3 = 0xFF988387L
        const val line = 0x24793148L
        const val accent = 0xFFA64061L
        const val onAccent = 0xFFFFFFFFL
        const val primaryFill = 0xFFFDC9D5L
        const val onPrimary = 0xFF512532L
        const val field = 0x12D25A80L
        const val rowHover = 0x0DD25A80L
        const val rowActive = 0x1AD25A80L
        const val rowSelected = 0x29D25A80L
        const val glass = 0xE0FFF8F9L
        const val glassTint = 0x1AFDC9D5L
        const val glassRim = 0xCCFFFFFFL
        const val overlay = 0x14512532L
        const val overlayStrong = 0x1F512532L
        const val playerTop = 0xFFEED0D7L
        const val playerMid = 0xFFF6E6EAL
        const val playerBottom = 0xFFFFF8F9L
        const val danger = 0xFFC92F33L
        const val success = 0xFF177C52L
        const val warning = 0xFFA06604L
    }
    object Dark {
        const val bg = 0xFF130C0EL
        const val surface = 0xFF201619L
        const val surfaceRaised = 0xFF2B1F22L
        const val text = 0xFFF5ECEEL
        const val text2 = 0xFFC0ABAFL
        const val text3 = 0xFF8E7A7FL
        const val line = 0x29FFE6ECL
        const val accent = 0xFFFDC9D5L
        const val onAccent = 0xFF2B191EL
        const val primaryFill = 0xFFE27E9AL
        const val onPrimary = 0xFF18070CL
        const val field = 0x14FDC9D5L
        const val rowHover = 0x0DFDC9D5L
        const val rowActive = 0x1FFDC9D5L
        const val rowSelected = 0x2EFDC9D5L
        const val glass = 0xE62B1F22L
        const val glassTint = 0x0FFDC9D5L
        const val glassRim = 0x24FFFFFFL
        const val overlay = 0x1AFFFFFFL
        const val overlayStrong = 0x1FFFFFFFL
        const val playerTop = 0xFF3F252CL
        const val playerMid = 0xFF1F1316L
        const val playerBottom = 0xFF130C0EL
        const val danger = 0xFFF68482L
        const val success = 0xFF61D19AL
        const val warning = 0xFFF1BF4EL
    }
    object Quality {
        const val bitPerfect = 0xFFA78BFAL
        const val lossless = 0xFF34D399L
        const val enhanced = 0xFF60A5FAL
        const val highQuality = 0xFFFBBF24L
        const val lowQuality = 0xFFF87171L
    }
    /** 字級（手機）：大小 sp、字重、行高 sp。 */
    object Type {
        /** 頁面標題（首頁、專輯、藝人） */
        val largeTitle = TypeToken(34, 800, 41)
        /** 內頁標題（專輯名、藝人名） */
        val title = TypeToken(26, 800, 31)
        /** 區塊標題 */
        val section = TypeToken(20, 800, 24)
        /** 列表標題、卡片標題 */
        val headline = TypeToken(15, 600, 22)
        /** 內文 */
        val body = TypeToken(15, 400, 22)
        /** 補充說明（專輯資訊列、設定說明） */
        val callout = TypeToken(13, 400, 19)
        /** 次要文字（列表副標、時間） */
        val caption = TypeToken(12, 400, 17)
        /** 小標籤、眉標 */
        val tag = TypeToken(11, 700, 16)
        /** 數字、格式、取樣率（等寬） */
        val mono = TypeToken(11, 400, 16, mono = true)
    }
    /** 圖示大小（手機，dp）。 */
    object Icon {
        /** 行內小圖：列表右側箭頭、勾選、狀態 */
        const val inline = 14
        /** 列表動作：愛心、下載、更多、隨機、循環 */
        const val row = 20
        /** 工具與導覽：頁首按鈕、分頁列、側欄、搜尋 */
        const val toolbar = 24
        /** 播放控制：上一首、下一首 */
        const val transport = 28
        /** 主播放鍵：圓形播放鈕裡的三角形 */
        const val hero = 32
    }
    /** 間距（手機，dp）。刻度：2 4 6 8 10 12 14 16 20 24 32 40 48；刻度外的值不要用。 */
    object Space {
        /** 頁面左右留白 */
        const val page = 20
        /** 區塊之間 */
        const val section = 24
        /** 卡片、格子之間 */
        const val cards = 12
        /** 列表列的上下內距 */
        const val row = 14
        /** 圖示與文字之間 */
        const val inline = 10
        /** 標題與副標之間 */
        const val tight = 2
    }
    /** 圓角（手機，dp）。刻度：4 8 12 16 24＋膠囊。 */
    object Radius {
        /** 標籤、品質燈 */
        const val tag = 4
        /** 按鈕、輸入框、選擇器 */
        const val control = 12
        /** 卡片、群組 */
        const val card = 16
        /** 底部面板、彈出視窗 */
        const val sheet = 24
        /** 封面：邊長 / 6，四捨五入，夾在 4–16 */
        fun cover(size: Float): Float = Math.round(size / 6f).toFloat().coerceIn(4f, 16f)
    }
    /** 元件高度（手機，dp）。 */
    object ControlHeight {
        /** 分段選擇器裡每個選項的高度（外框再加內距 4／2） */
        const val segment = 32
        /** 主要／次要按鈕（播放、隨機、連線、完成） */
        const val button = 48
    }
    /** 進度條（方案 A 中性）：已播放＝主要文字色，軌道與緩衝＝分隔線色（緩衝疊一層），剩餘時間用「−」（U+2212）。 */
    object Seek {
        /** 一般進度條的軌道高度 */
        const val track = 4
        /** 細版（迷你播放器、歌詞／佇列頁底下） */
        const val thin = 3
        /** 拖拉圓點（一般） */
        const val knob = 16
        /** 拖拉圓點（迷你播放器） */
        const val knobMini = 8
    }
    /** 品質燈（方案 C）：三種大小；中、大燈代表「正在播放這首」時發光（光暈半徑＝大小 × 0.8）；小燈一律不發光（光暈會糊到旁邊的字）；列表、說明、訊號路徑節點是純色。 */
    object Dot {
        /** 標籤、列表、迷你播放器、說明 */
        const val small = 8
        /** 播放列、訊號路徑節點 */
        const val medium = 10
        /** 正在播放主燈、訊號路徑總結 */
        const val large = 14
    }
    /** 列表列（方案 C）：精簡（一行字）、標準（封面＋兩行字）、大（音樂庫的藝人、歌單、下載；藝人頭像圓形）。 */
    object RowSize {
        /** 一行字：專輯曲目、設定、選單 */
        const val compact = 52
        /** 封面＋兩行字：歌曲、佇列、搜尋結果 */
        const val standard = 56
        /** 大封面：音樂庫的藝人、歌單、下載 */
        const val large = 72
        /** 標準列的封面 */
        const val coverStandard = 44
        /** 大列的封面／頭像 */
        const val coverLarge = 56
    }
    /** 效果：陰影三級（方案 A）、按下與停用（方案 C：手機按下縮小，Mac 與網頁按下變淡，停用一律變淡）、毛玻璃模糊一個值。 陰影是 elevation（dp）。 */
    object Effect {
        /** 細：滑桿圓點、分段選中、開關圓點 */
        const val fine = 2
        /** 浮起：播放列、迷你播放器、選單、提示、浮動按鈕 */
        const val float = 12
        /** 封面：專輯頁、正在播放、藝人頁的大封面 */
        const val cover = 24
        /** 毛玻璃背後的模糊（網頁 px、手機 dp）；Mac 用系統材質 */
        const val blur = 24
        /** 手機：按下縮小 */
        const val pressedScale = 0.96f
        /** 停用（三平台） */
        const val disabledOpacity = 0.45f
    }
}

data class TypeToken(val size: Int, val weight: Int, val lineHeight: Int, val mono: Boolean = false)
