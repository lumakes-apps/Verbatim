import SwiftUI

// 字級：系統字＋Dynamic Type，用設計系統的角色名稱對應（tokens.json 的 type，大小取最接近的系統樣式）。
// 不設行高：中文字套行高會往下偏（Android 的教訓）。
extension Font {
    /// 內頁標題：專輯名、歌名（手機 26/800）
    static let vTitle = Font.title2.bold()
    /// 區塊標題（20/800）
    static let vSection = Font.title3.bold()
    /// 卡片標題（15/600）
    static let vHeadline = Font.subheadline.weight(.semibold)
    /// 補充說明：專輯資訊行、設定說明（13）
    static let vCallout = Font.footnote
    /// 小字（12）
    static let vCaption = Font.caption
    /// 格式、取樣率：檔案本身的事實用等寬字（11）
    static let vMono = Font.caption2.monospaced()
}

extension Image {
    /// 工具列（按鈕、選單）用的圖示：工具列交給 UIKit 畫，用名稱指定的自訂符號會整個不見，要先轉成 UIImage。
    /// 一定要 template 模式，不然深色模式下圖示是黑的（不跟前景色）。
    static func toolbar(_ ph: Ph) -> Image {
        Image(uiImage: UIImage(ph: ph).withRenderingMode(.alwaysTemplate))
    }
}

extension View {
    /// 陰影三級（tokens.json 的 effect.shadow）。
    func elevation(_ level: Elevation) -> some View {
        shadow(color: .black.opacity(level.opacity), radius: level.radius, y: level.y)
    }
}

/// 自訂卡片的按下效果：縮小 96%，不變色（Android 的定案）。系統按鈕、清單列不用加。
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? Effect.pressedScale : 1)
            .animation(.spring(duration: 0.25), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}
