import AppKit
import AudioCore
import SwiftUI

/// 櫻粉色票（方案 B：單一玫瑰色階）。顏色定義在 Design/System/tokens.json，
/// 由 Design/System/gen_tokens.py 產生到 Tokens.swift；每個顏色都會跟著系統深淺色自動切換。
enum Sakura {}

/// 字級：大小、字重、行高。各角色的值在 tokens.json，產生到 Tokens.swift 的 `TypeRole`。
/// 用法：`Text("…").font(TypeRole.headline.font)`
struct TypeStyle {
    let size: CGFloat
    let weight: Font.Weight
    let lineHeight: CGFloat
    var design: Font.Design = .default

    var font: Font { .system(size: size, weight: weight, design: design) }
}

extension Color {
    init(light: NSColor, dark: NSColor) {
        self.init(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            })
    }
}

extension SignalQuality {
    /// 訊號路徑燈號顏色：有語意，不跟品牌色混用。
    var color: Color {
        switch self {
        case .bitPerfect: QualityPalette.bitPerfect
        case .lossless: QualityPalette.lossless
        case .enhanced: QualityPalette.enhanced
        case .highQuality: QualityPalette.highQuality
        case .lowQuality: QualityPalette.lowQuality
        }
    }

    var explanation: String {
        switch self {
        case .bitPerfect: "從伺服器上的檔案到 DAC，資料完全沒有被改動。"
        case .lossless: "資料表示方式有改變，但可以完整還原。"
        case .enhanced: "套用了你開啟的處理（ReplayGain、音量），樣本值會改變。"
        case .highQuality: "路徑中有不可逆的處理（重新取樣、截斷或混音）。"
        case .lowQuality: "路徑中有有損的環節。"
        }
    }
}

/// 燈號：一個發光的圓點，顏色就是品質等級。
struct QualityDot: View {
    let quality: SignalQuality?
    var size: CGFloat = 8

    var body: some View {
        Circle()
            .fill(quality?.color ?? .gray)
            .frame(width: size, height: size)
            .shadow(color: (quality?.color ?? .clear).opacity(0.8), radius: size * 0.8)
    }
}

extension View {
    /// Liquid Glass 外框（帶一點櫻粉）。
    func sakuraGlass<S: Shape>(in shape: S) -> some View {
        glassEffect(.regular.tint(Sakura.glassTint), in: shape)
    }
}

/// 放大、模糊的封面，當背景用（頁首或正在播放）。
/// 圖示按鈕：圖示本身很小，但可點範圍至少 32×32（整塊都算，不只圖示的線條），按下時變淡。
/// 用來取代 `.plain`：`.plain` 只有實際畫出來的像素能點。
struct IconButtonStyle: ButtonStyle {
    var minSize: CGFloat = 32

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: minSize, minHeight: minSize)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.55 : 1)
    }
}

/// 「正在播放」用的圖片尺寸；換歌時 AppModel 會先用同樣的尺寸抓好。
enum NowPlayingArtwork {
    static let coverPixels = 1200
    static let backgroundPixels = 400
}

struct BlurredArtwork: View {
    let coverID: String?
    var blur: CGFloat = 90
    var opacity: Double = 0.6

    var body: some View {
        GeometryReader { geo in
            CachedImage(coverID: coverID, pixels: NowPlayingArtwork.backgroundPixels) { image in
                image.resizable().scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .blur(radius: blur)
                    .saturation(1.4)
                    .opacity(opacity)
            } placeholder: {
                Color.clear
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 播放中的小動畫圖示（三根長條）。
struct PlayingBars: View {
    var body: some View {
        Image(ph: .chartBarFill)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Sakura.accent)
            .accessibilityLabel("播放中")
    }
}

/// 播放器共用的介面狀態：正在播放畫面、訊號路徑面板。
@MainActor @Observable
final class UIState {
    enum NowPlayingTab: String, CaseIterable, Identifiable {
        case lyrics, queue
        var id: String { rawValue }
        var title: String { self == .lyrics ? "歌詞" : "佇列" }
        var symbol: PhosphorName { self == .lyrics ? .quotes : .queue }
    }

    var showsNowPlaying = false
    /// 開啟「新增智慧播放清單」編輯器（側欄與播放清單頁的 ＋ 都會用到，由主視窗統一顯示）。
    var creatingSmartPlaylist = false
    /// 正在播放右側顯示什麼；nil = 都關（封面置中）。
    var nowPlayingTab: NowPlayingTab? = .lyrics

    /// 點已經開著的就關掉，否則切過去。
    func toggleNowPlayingTab(_ tab: NowPlayingTab) {
        withAnimation(.spring(duration: 0.4, bounce: 0.1)) {
            nowPlayingTab = nowPlayingTab == tab ? nil : tab
        }
    }
    var showsSignalPath = false

    enum Destination: Equatable {
        case album(id: String, name: String)
        case artist(id: String, name: String)
    }
    /// 播放列等地方要求內容區前往某頁；MainView 處理後清掉。
    var pendingDestination: Destination?
    /// 剛刪除的播放清單：主視窗離開它的頁面（側欄選取或推入的頁面）。
    var deletedPlaylistID: String?

    func go(to destination: Destination) {
        pendingDestination = destination
        closeNowPlaying()
    }

    func openNowPlaying(_ tab: NowPlayingTab? = nil) {
        if let tab { nowPlayingTab = tab }
        withAnimation(.spring(duration: 0.45, bounce: 0.12)) { showsNowPlaying = true }
    }

    func closeNowPlaying() {
        withAnimation(.spring(duration: 0.4, bounce: 0.05)) { showsNowPlaying = false }
    }
}
