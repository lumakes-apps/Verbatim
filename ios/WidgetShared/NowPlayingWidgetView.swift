import AppIntents
import SwiftUI
import UIKit
import WidgetKit

// 正在播放小工具的畫面（照 Android 的 NowPlayingWidget：卡片、封面兩種樣式）。
// 小工具和 App 的 debug 截圖頁（WidgetGallery）都畫這一份；背景分開成 NowPlayingWidgetBackground，
// 小工具交給 containerBackground，截圖頁自己墊在下面。

enum NowPlayingStyle: String, Sendable {
    /// 櫻粉底，封面在左
    case card
    /// 封面當背景加暗化漸層，白字
    case cover
}

enum NowPlayingSize: Sendable {
    /// 2×2：封面、歌名、藝人、播放／暫停
    case small
    /// 4×2：再加音質、進度條、隨機／上一首／下一首／重複
    case medium
}

struct NowPlayingWidgetModel {
    var state: NowPlayingSnapshot?
    var cover: UIImage?
    var style: NowPlayingStyle
    var size: NowPlayingSize
    /// 染色、透明外觀（widgetRenderingMode == .accented）：系統把內容換成單色、背景由系統畫。
    var tinted = false

    /// 封面樣式要有歌、背景也畫得出來；否則照卡片畫（Android 沒在播放時也退回卡片）。
    var usesArt: Bool { style == .cover && state != nil && !tinted }
}

struct NowPlayingWidgetBackground: View {
    let model: NowPlayingWidgetModel

    var body: some View {
        if model.usesArt {
            ZStack {
                WidgetPalette.artFallback
                if let cover = model.cover {
                    Image(uiImage: cover).resizable().scaledToFill()
                }
                // 上面淡淡一層給音質膠囊，下面加深給字和按鈕
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.3), location: 0),
                        .init(color: .black.opacity(0.05), location: 0.3),
                        .init(color: .black.opacity(0.72), location: 1),
                    ], startPoint: .top, endPoint: .bottom)
            }
        } else {
            // 和正在播放同一組主題漸層
            LinearGradient(colors: [Sakura.playerTop, Sakura.playerBottom], startPoint: .top, endPoint: .bottom)
        }
    }
}

struct NowPlayingWidgetView: View {
    let model: NowPlayingWidgetModel

    var body: some View {
        if let state = model.state {
            let palette = model.usesArt ? WidgetPalette.art : WidgetPalette.card
            switch (model.size, model.usesArt) {
            case (.small, false): cardSmall(state, palette)
            case (.medium, false): cardMedium(state, palette)
            case (.small, true): artSmall(state, palette)
            case (.medium, true): artMedium(state, palette)
            }
        } else {
            empty
        }
    }

    // MARK: 卡片

    private func cardSmall(_ s: NowPlayingSnapshot, _ p: WidgetPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                WidgetCover(image: model.cover, size: 64)
                Spacer(minLength: 4)
                WidgetPlayButton(playing: s.isPlaying, size: 40, palette: p, tinted: model.tinted)
            }
            Spacer(minLength: 6)
            info(s, p, titleSize: 15)
        }
    }

    private func cardMedium(_ s: NowPlayingSnapshot, _ p: WidgetPalette) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                WidgetCover(image: model.cover, size: 64)
                VStack(alignment: .leading, spacing: 0) { info(s, p, titleSize: 16) }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 6)
            WidgetProgress(state: s, color: p.text)
            Spacer(minLength: 4)
            controls(s, p)
        }
    }

    // MARK: 封面

    private func artSmall(_ s: NowPlayingSnapshot, _ p: WidgetPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 0) {
                WidgetQualityPill(state: s)
                Spacer(minLength: 4)
                WidgetPlayButton(playing: s.isPlaying, size: 40, palette: p, tinted: model.tinted)
            }
            Spacer(minLength: 6)
            title(s, p, size: 15)
            artist(s, p)
        }
    }

    private func artMedium(_ s: NowPlayingSnapshot, _ p: WidgetPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetQualityPill(state: s)
            Spacer(minLength: 4)
            title(s, p, size: 16)
            artist(s, p)
            Spacer(minLength: 6).frame(maxHeight: 8)
            WidgetProgress(state: s, color: p.text)
            Spacer(minLength: 4).frame(maxHeight: 6)
            controls(s, p)
        }
    }

    // MARK: 沒在播放

    /// 完全沒播過（或 App Group 還沒有資料）：點一下打開 App。
    @ViewBuilder
    private var empty: some View {
        let p = WidgetPalette.card
        let text = VStack(alignment: .leading, spacing: 0) {
            Text("還沒有播放")
                .font(.system(size: 15, weight: .bold)).foregroundStyle(p.text).lineLimit(1)
                .widgetAccentable()
            Text("點一下打開 Verbatim")
                .font(.system(size: 12)).foregroundStyle(p.text2).lineLimit(1)
        }
        if model.size == .small {
            VStack(alignment: .leading, spacing: 0) {
                WidgetCover(image: nil, size: 64)
                Spacer(minLength: 6)
                text
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 12) {
                WidgetCover(image: nil, size: 64)
                text
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity)
        }
    }

    // MARK: 共用的部分

    @ViewBuilder
    private func info(_ s: NowPlayingSnapshot, _ p: WidgetPalette, titleSize: CGFloat) -> some View {
        title(s, p, size: titleSize)
        artist(s, p)
        if s.format != nil || s.qualityColor != nil {
            WidgetQualityLine(state: s, color: p.text2).padding(.top, 4)
        }
    }

    private func title(_ s: NowPlayingSnapshot, _ p: WidgetPalette, size: CGFloat) -> some View {
        Text(s.title)
            .font(.system(size: size, weight: .bold)).foregroundStyle(p.text).lineLimit(1)
            .widgetAccentable()
    }

    @ViewBuilder
    private func artist(_ s: NowPlayingSnapshot, _ p: WidgetPalette) -> some View {
        if let artist = s.artist, !artist.isEmpty {
            Text(artist).font(.system(size: 12)).foregroundStyle(p.text2).lineLimit(1)
        }
    }

    /// 隨機、上一首、播放、下一首、重複，平均分布（照 Android 的 Controls）。
    private func controls(_ s: NowPlayingSnapshot, _ p: WidgetPalette) -> some View {
        let shuffle = s.shuffle
        let repeatOn = s.repeatMode != "off"
        return HStack(spacing: 0) {
            WidgetIconButton(
                intent: ToggleShuffleIntent(), icon: shuffle ? .shuffleFill : .shuffle, size: 20,
                color: shuffle ? p.accent : p.text2, accented: shuffle, label: "隨機播放")
            Spacer(minLength: 0)
            WidgetIconButton(intent: PreviousTrackIntent(), icon: .skipBackFill, size: 24, color: p.text, label: "上一首")
            Spacer(minLength: 0)
            WidgetPlayButton(playing: s.isPlaying, size: 40, palette: p, tinted: model.tinted)
            Spacer(minLength: 0)
            WidgetIconButton(intent: NextTrackIntent(), icon: .skipForwardFill, size: 24, color: p.text, label: "下一首")
            Spacer(minLength: 0)
            WidgetIconButton(
                intent: CycleRepeatIntent(),
                icon: s.repeatMode == "one" ? .repeatOnceFill : repeatOn ? .repeatFill : .repeat, size: 20,
                color: repeatOn ? p.accent : p.text2, accented: repeatOn, label: "重複播放")
        }
    }
}

// MARK: - 元件

struct WidgetPalette {
    let text: Color
    let text2: Color
    let accent: Color
    let playFill: Color
    let playIcon: Color

    static let card = WidgetPalette(
        text: Sakura.text, text2: Sakura.text2, accent: Sakura.accent, playFill: Sakura.text, playIcon: Sakura.bg)
    /// 封面背景上一律白字（Android 的 OnArt）
    static let art = WidgetPalette(
        text: .white, text2: .white.opacity(0.72), accent: .white, playFill: .white, playIcon: artFallback)
    /// 沒有封面時的底色、白色播放鈕上的圖示
    static let artFallback = Color(red: 0x1A / 255, green: 0x12 / 255, blue: 0x18 / 255)
}

/// 封面（沒有圖時是淡粉底＋光碟圖示）。染色外觀下轉成單色再染（系統規則）。
struct WidgetCover: View {
    let image: UIImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable()
                    .widgetAccentedRenderingMode(.accentedDesaturated)
                    .scaledToFill()
            } else {
                ZStack {
                    Sakura.field
                    Image(ph: .disc).font(.system(size: size * 0.42)).foregroundStyle(Sakura.accent)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Radius.cover(size)))
        .accessibilityHidden(true)
    }
}

/// 圓形播放／暫停鈕：中性色（文字色底、背景色圖示）。
/// 染色外觀下顏色都會變成同一色，實心圓會把圖示蓋掉，所以改成淡底＋實心圖示。
struct WidgetPlayButton: View {
    let playing: Bool
    let size: CGFloat
    let palette: WidgetPalette
    var tinted = false

    var body: some View {
        Button(intent: TogglePlayPauseIntent()) {
            ZStack {
                Circle().fill(tinted ? palette.playFill.opacity(0.2) : palette.playFill)
                Image(ph: playing ? .pauseFill : .playFill)
                    .font(.system(size: size * 0.45))
                    .foregroundStyle(tinted ? palette.playFill : palette.playIcon)
            }
            .frame(width: size, height: size)
            .widgetAccentable()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(playing ? "暫停" : "播放")
    }
}

struct WidgetIconButton<Intent: AppIntent>: View {
    let intent: Intent
    let icon: Ph
    let size: CGFloat
    let color: Color
    var accented = false
    let label: String

    var body: some View {
        Button(intent: intent) {
            Image(ph: icon)
                .font(.system(size: size))
                .foregroundStyle(color)
                .frame(width: 36, height: 36)
                .contentShape(Circle())
                .widgetAccentable(accented)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// 品質燈＋格式（FLAC 24/96）。等級只用顏色表示（和 App 一樣）。
struct WidgetQualityLine: View {
    let state: NowPlayingSnapshot
    let color: Color
    var showsFormat = true

    var body: some View {
        HStack(spacing: 5) {
            if let hex = state.qualityColor, let dot = Color(hex: hex) {
                Circle().fill(dot).frame(width: Dot.small, height: Dot.small)
            }
            if showsFormat, let format = state.format {
                Text(format).font(.system(size: 11).monospaced()).foregroundStyle(color).lineLimit(1)
            }
        }
    }
}

/// 封面樣式左上角的音質膠囊（Android 的 QualityPill）。
struct WidgetQualityPill: View {
    let state: NowPlayingSnapshot

    var body: some View {
        if state.format != nil || state.qualityColor != nil {
            // 小尺寸旁邊有播放鈕：放不下格式（例如 FLAC 24/192）就只留燈
            ViewThatFits(in: .horizontal) {
                pill(WidgetQualityLine(state: state, color: .white))
                if state.qualityColor != nil {
                    pill(WidgetQualityLine(state: state, color: .white, showsFormat: false))
                }
            }
        }
    }

    private func pill(_ line: some View) -> some View {
        line
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.4), in: Capsule())
    }
}

/// 進度條：播放中交給系統的計時（給開始、結束時間，系統自己往前走，不用一直更新 timeline）；暫停時固定。
struct WidgetProgress: View {
    let state: NowPlayingSnapshot
    let color: Color

    var body: some View {
        Group {
            if state.isPlaying, state.duration > 0, state.endDate > Date.now {
                ProgressView(timerInterval: state.startDate...state.endDate, countsDown: false) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
            } else {
                ProgressView(value: min(state.position, max(state.duration, 0)), total: max(state.duration, 1))
            }
        }
        .progressViewStyle(.linear)
        .tint(color)
        .widgetAccentable()
        .accessibilityLabel("播放進度")
    }
}

extension Color {
    /// #RRGGBB
    init?(hex: String) {
        guard hex.hasPrefix("#"), hex.count == 7, let value = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255)
    }
}
