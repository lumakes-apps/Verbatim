// 由 Design/System/gen_tokens.py 依 tokens.json 產生，不要手改。
import SwiftUI
import UIKit

/// 色票（淺色／深色自動切換）。
enum Sakura {
    /// 視窗／頁面底色
    static let bg = Color(light: rgb(0xFFF8F9, 1), dark: rgb(0x130C0E, 1))
    /// 卡片
    static let surface = Color(light: rgb(0xFFFFFF, 1), dark: rgb(0x201619, 1))
    /// 卡片上再疊一層（選中的分段、對話框）
    static let surfaceRaised = Color(light: rgb(0xFFFFFF, 1), dark: rgb(0x2B1F22, 1))
    static let text = Color(light: rgb(0x201417, 1), dark: rgb(0xF5ECEE, 1))
    /// 次要文字
    static let text2 = Color(light: rgb(0x705A5F, 1), dark: rgb(0xC0ABAF, 1))
    /// 第三層文字、提示
    static let text3 = Color(light: rgb(0x988387, 1), dark: rgb(0x8E7A7F, 1))
    /// 分隔線、外框
    static let line = Color(light: rgb(0x793148, 0.14), dark: rgb(0xFFE6EC, 0.16))
    /// 強調色：連結、選中、開啟狀態
    static let accent = Color(light: rgb(0xA64061, 1), dark: rgb(0xFDC9D5, 1))
    static let onAccent = Color(light: rgb(0xFFFFFF, 1), dark: rgb(0x2B191E, 1))
    /// 主要按鈕（播放）底色；深色模式跟強調色分開
    static let primaryFill = Color(light: rgb(0xFDC9D5, 1), dark: rgb(0xE27E9A, 1))
    static let onPrimary = Color(light: rgb(0x512532, 1), dark: rgb(0x18070C, 1))
    /// 輸入欄、標籤底
    static let field = Color(light: rgb(0xD25A80, 0.07), dark: rgb(0xFDC9D5, 0.08))
    static let rowHover = Color(light: rgb(0xD25A80, 0.05), dark: rgb(0xFDC9D5, 0.05))
    /// 播放中的列
    static let rowActive = Color(light: rgb(0xD25A80, 0.1), dark: rgb(0xFDC9D5, 0.12))
    static let rowSelected = Color(light: rgb(0xD25A80, 0.16), dark: rgb(0xFDC9D5, 0.18))
    /// 手機玻璃卡片的底
    static let glass = Color(light: rgb(0xFFF8F9, 0.88), dark: rgb(0x2B1F22, 0.9))
    /// Mac Liquid Glass 的染色
    static let glassTint = Color(light: rgb(0xFDC9D5, 0.1), dark: rgb(0xFDC9D5, 0.06))
    static let glassRim = Color(light: rgb(0xFFFFFF, 0.8), dark: rgb(0xFFFFFF, 0.14))
    /// 播放頁上的半透明按鈕
    static let overlay = Color(light: rgb(0x512532, 0.08), dark: rgb(0xFFFFFF, 0.1))
    static let overlayStrong = Color(light: rgb(0x512532, 0.12), dark: rgb(0xFFFFFF, 0.12))
    /// 手機正在播放的漸層：上
    static let playerTop = Color(light: rgb(0xEED0D7, 1), dark: rgb(0x3F252C, 1))
    static let playerMid = Color(light: rgb(0xF6E6EA, 1), dark: rgb(0x1F1316, 1))
    static let playerBottom = Color(light: rgb(0xFFF8F9, 1), dark: rgb(0x130C0E, 1))
    /// 錯誤、刪除、連不上
    static let danger = Color(light: rgb(0xC92F33, 1), dark: rgb(0xF68482, 1))
    /// 成功、已連線
    static let success = Color(light: rgb(0x177C52, 1), dark: rgb(0x61D19A, 1))
    static let warning = Color(light: rgb(0xA06604, 1), dark: rgb(0xF1BF4E, 1))
}

/// 訊號品質燈號（深淺色相同）。
enum QualityPalette {
    static let bitPerfect = Color(uiColor: rgb(0xA78BFA, 1))
    static let lossless = Color(uiColor: rgb(0x34D399, 1))
    static let enhanced = Color(uiColor: rgb(0x60A5FA, 1))
    static let highQuality = Color(uiColor: rgb(0xFBBF24, 1))
    static let lowQuality = Color(uiColor: rgb(0xF87171, 1))
}

/// 圖示大小（手機，pt）。12 以下用 Regular，播放與開啟狀態用 Fill，其他用 Light。
enum IconSize {
    /// 行內小圖：列表右側箭頭、勾選、狀態
    static let inline: CGFloat = 14
    /// 列表動作：愛心、下載、更多、隨機、循環
    static let row: CGFloat = 20
    /// 工具與導覽：頁首按鈕、分頁列、側欄、搜尋
    static let toolbar: CGFloat = 24
    /// 播放控制：上一首、下一首
    static let transport: CGFloat = 28
    /// 主播放鍵：圓形播放鈕裡的三角形
    static let hero: CGFloat = 32
}

/// 間距（手機，pt）。刻度：2 4 6 8 10 12 14 16 20 24 32 40 48；刻度外的值不要用。
enum Space {
    /// 頁面左右留白
    static let page: CGFloat = 20
    /// 區塊之間
    static let section: CGFloat = 24
    /// 卡片、格子之間
    static let cards: CGFloat = 12
    /// 列表列的上下內距
    static let row: CGFloat = 14
    /// 圖示與文字之間
    static let inline: CGFloat = 10
    /// 標題與副標之間
    static let tight: CGFloat = 2
}

/// 圓角（手機，pt）。刻度：4 8 12 16 24＋膠囊。
enum Radius {
    /// 標籤、品質燈
    static let tag: CGFloat = 4
    /// 按鈕、輸入框、選擇器
    static let control: CGFloat = 12
    /// 卡片、群組
    static let card: CGFloat = 16
    /// 底部面板、彈出視窗
    static let sheet: CGFloat = 24
    /// 封面：邊長 / 6，四捨五入，夾在 4–16
    static func cover(_ size: CGFloat) -> CGFloat {
        min(max((size / 6).rounded(), 4), 16)
    }
}

/// 元件高度（手機，pt）。
enum ControlHeight {
    /// 分段選擇器裡每個選項的高度（外框再加內距 4／2）
    static let segment: CGFloat = 32
    /// 主要／次要按鈕（播放、隨機、連線、完成）
    static let button: CGFloat = 48
}

/// 進度條（方案 A 中性）：已播放＝主要文字色，軌道與緩衝＝分隔線色（緩衝疊一層），剩餘時間用「−」（U+2212）。
enum Seek {
    /// 一般進度條的軌道高度
    static let track: CGFloat = 4
    /// 細版（迷你播放器、歌詞／佇列頁底下）
    static let thin: CGFloat = 3
    /// 拖拉圓點（一般）
    static let knob: CGFloat = 16
    /// 拖拉圓點（迷你播放器）
    static let knobMini: CGFloat = 8
}

/// 品質燈（方案 C）：三種大小；中、大燈代表「正在播放這首」時發光（光暈半徑＝大小 × 0.8）；小燈一律不發光（光暈會糊到旁邊的字）；列表、說明、訊號路徑節點是純色。
enum Dot {
    /// 標籤、列表、迷你播放器、說明
    static let small: CGFloat = 8
    /// 播放列、訊號路徑節點
    static let medium: CGFloat = 10
    /// 正在播放主燈、訊號路徑總結
    static let large: CGFloat = 14
}

/// 列表列（方案 C）：精簡（一行字）、標準（封面＋兩行字）、大（音樂庫的藝人、歌單、下載；藝人頭像圓形）。
enum RowSize {
    /// 一行字：專輯曲目、設定、選單
    static let compact: CGFloat = 52
    /// 封面＋兩行字：歌曲、佇列、搜尋結果
    static let standard: CGFloat = 56
    /// 大封面：音樂庫的藝人、歌單、下載
    static let large: CGFloat = 72
    /// 標準列的封面
    static let coverStandard: CGFloat = 44
    /// 大列的封面／頭像
    static let coverLarge: CGFloat = 56
}

/// 效果：陰影三級（方案 A）、按下與停用（方案 C：手機按下縮小，Mac 與網頁按下變淡，停用一律變淡）、毛玻璃模糊一個值。
enum Effect {
    /// 手機：按下縮小
    static let pressedScale: Double = 0.96
    /// 停用（三平台）
    static let disabledOpacity: Double = 0.45
}

/// 陰影三級。用法：.elevation(.cover)（SwiftUI 的 radius ≈ CSS blur / 2）
enum Elevation {
    /// 細：滑桿圓點、分段選中、開關圓點
    case fine
    /// 浮起：播放列、迷你播放器、選單、提示、浮動按鈕
    case float
    /// 封面：專輯頁、正在播放、藝人頁的大封面
    case cover

    var y: CGFloat {
        switch self {
        case .fine: 1
        case .float: 6
        case .cover: 18
        }
    }

    var radius: CGFloat {
        switch self {
        case .fine: 1.5
        case .float: 10
        case .cover: 20
        }
    }

    var opacity: Double {
        switch self {
        case .fine: 0.25
        case .float: 0.18
        case .cover: 0.3
        }
    }
}

extension Color {
    fileprivate init(light: UIColor, dark: UIColor) {
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
}

private func rgb(_ hex: Int, _ alpha: CGFloat) -> UIColor {
    UIColor(
        red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}
