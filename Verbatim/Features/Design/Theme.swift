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

/// 燈號：圓點的顏色就是品質等級。大小用 `Dot`（8／10／14）。
/// 中、大燈代表「正在播放這首」時發光（`glow: true`）；小燈一律不發光（光暈會糊到旁邊的字）；列表、說明、訊號路徑節點是純色。
struct QualityDot: View {
    let quality: SignalQuality?
    var size: CGFloat = Dot.small
    var glow = false

    var body: some View {
        let lit = glow && size > Dot.small
        Circle()
            .fill(quality?.color ?? .gray)
            .frame(width: size, height: size)
            .shadow(color: lit ? (quality?.color ?? .clear).opacity(0.8) : .clear, radius: lit ? size * 0.8 : 0)
    }
}

/// 進度條（方案 A 中性）：已播放＝主要文字色，軌道與緩衝＝分隔線色（緩衝疊一層）。
/// 已播放的部分畫在軌道「裡面」並跟著軌道裁切，所以只有一組圓角；拖拉由外層處理。
struct SeekTrack: View {
    var fraction: Double
    var buffered: Double?
    var height: CGFloat = Seek.track
    var knob: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let f = min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(Sakura.line)
                    if let buffered {
                        Rectangle().fill(Sakura.line).frame(width: w * min(max(buffered, f), 1))
                    }
                    Rectangle().fill(.primary).frame(width: w * f)
                }
                .frame(height: height)
                .clipShape(Capsule())
                if knob > 0 {
                    Circle().fill(.primary)
                        .frame(width: knob, height: knob)
                        .elevation(.fine)
                        .offset(x: min(max(w * f - knob / 2, 0), w - knob))
                }
            }
            .frame(maxHeight: .infinity)
        }
    }
}

extension View {
    /// 陰影三級（tokens.json effect.shadow）：.fine／.float／.cover。
    func elevation(_ level: Elevation) -> some View {
        shadow(color: .black.opacity(level.opacity), radius: level.radius, y: level.y)
    }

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
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: minSize, minHeight: minSize)
            .contentShape(Rectangle())
            .opacity(!isEnabled ? Effect.disabledOpacity : configuration.isPressed ? Effect.pressedOpacity : 1)
    }
}

/// 主要／次要按鈕（設計系統方案 B）：主要是 accent 實心＋onAccent 字，次要是 field 底＋accent 字；
/// 膠囊形、高 ControlHeight.button，停用時是 field 底＋淡字。用法：.buttonStyle(PillButtonStyle(primary: true))
struct PillButtonStyle: ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TypeRole.headline.font.weight(.bold))
            .padding(.horizontal, 20)
            .frame(height: ControlHeight.button)
            .foregroundStyle(!isEnabled ? Sakura.text3 : primary ? Sakura.onAccent : Sakura.accent)
            .background(Capsule().fill(!isEnabled ? Sakura.field : primary ? Sakura.accent : Sakura.field))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? Effect.pressedOpacity : 1)
    }
}

/// 分段選擇器（設計系統方案 A）：field 底，選中的是 surfaceRaised＋細陰影、粗體；各選項等寬撐滿。
/// 系統設定視窗裡的表單照舊用原生的 .pickerStyle(.segmented)。
struct SegmentedControl<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, label in
                let on = value == selection
                Button { selection = value } label: {
                    Text(label)
                        .fontWeight(on ? .bold : .medium)
                        .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        .frame(maxWidth: .infinity, minHeight: ControlHeight.segment)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: Radius.control - 2, style: .continuous)
                                    .fill(Sakura.surfaceRaised)
                                    .elevation(.fine)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: Radius.control - 2))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Sakura.field))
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

/// 播放中的小圖示（波形，跟手機、封面上的標示一致）。
struct PlayingBars: View {
    var body: some View {
        Image(ph: .waveform)
            .font(.system(size: IconSize.inline))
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
