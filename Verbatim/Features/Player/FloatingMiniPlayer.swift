import AppKit
import SwiftUI

/// 浮動迷你播放器：永遠在最上層、可拖到任何位置的小長方形。
/// 平常顯示封面、標題與目前這句歌詞；滑鼠移上去時標題換成進度條（原地替換，視窗大小不變），
/// 封面上浮出播放／暫停。拖進度條時歌詞預覽目標時間的句子，放開才 seek。
struct FloatingMiniPlayer: View {
    static let windowID = "mini-player"
    static let size = CGSize(width: 340, height: 64)

    @Environment(AppModel.self) private var model
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(\.openWindow) private var openWindow
    @State private var isHovering = false
    /// 拖動進度條中的目標時間；nil = 沒在拖。
    @State private var scrubTime: TimeInterval?
    @State private var timeline: LyricsTimeline?
    @State private var showsSignalPath = false

    private var player: PlayerController { model.player }
    /// 拖動時滑鼠可能離開視窗，仍維持展開狀態。
    private var expanded: Bool { isHovering || scrubTime != nil }

    var body: some View {
        HStack(spacing: 10) {
            cover
            VStack(alignment: .leading, spacing: 2) {
                if !expanded {
                    Text(titleLine)
                        .font(TypeRole.caption.font)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .transition(.opacity)
                }
                // 位置每 0.25 秒才更新；歌詞換句用推算的即時位置，播放中約每 50ms 重算
                TimelineView(.animation(minimumInterval: 0.05, paused: !player.isPlaying)) { context in
                    lyricLine(at: scrubTime ?? player.livePosition(at: context.date))
                }
                if expanded {
                    MiniScrubber(
                        position: player.position, duration: player.duration,
                        enabled: player.track != nil, scrubTime: $scrubTime
                    ) { player.seek(to: $0) }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            qualityButton
        }
        .padding(8)
        .frame(width: Self.size.width, height: Self.size.height)
        .onAppear { MiniPlayerPresence.shared.isOpen = true }
        .onDisappear { MiniPlayerPresence.shared.isOpen = false }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous).strokeBorder(.white.opacity(0.08)))
        // 跟系統子母畫面一樣：Hover 時左上角關閉、右上角回到主視窗
        .overlay(alignment: .topLeading) {
            if expanded {
                cornerButton(.xBold, help: "關閉迷你播放器（⇧⌘M）") { dismissWindow(id: Self.windowID) }
            }
        }
        .overlay(alignment: .topTrailing) {
            if expanded {
                cornerButton(.arrowsOutBold, help: "回到主視窗（或雙擊）", action: showMainWindow)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous))
        .animation(.easeInOut(duration: 0.18), value: expanded)
        .onHover { isHovering = $0 }
        // 拖背景移動視窗、雙擊回到主視窗；進度條自己的拖動手勢優先
        .gesture(WindowDragGesture())
        .simultaneousGesture(TapGesture(count: 2).onEnded(showMainWindow))
        .allowsWindowActivationEvents(true)
        .contextMenu {
            Button("顯示主視窗", action: showMainWindow)
            Button("關閉迷你播放器") { dismissWindow(id: Self.windowID) }
        }
        .task(id: player.current?.id) {
            timeline = nil
            guard let song = player.current else { return }
            let result = await model.lyrics(for: song)
            guard player.current?.id == song.id else { return }
            timeline = result
        }
    }

    private var cover: some View {
        CoverArtView(coverID: player.current?.coverArt, size: Self.size.height - 16)
            .overlay {
                if expanded {
                    Button(action: player.togglePlayPause) {
                        Image(ph: player.isPlaying ? .pauseFill : .playFill)
                            .font(.system(size: IconSize.transport))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: Radius.cover(Self.size.height - 16), style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(player.current == nil)
                    .transition(.opacity)
                }
            }
    }

    /// Hover 時浮在視窗角落的小圓鈕。
    private func cornerButton(_ symbol: PhosphorName, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(ph: symbol)
                .font(.system(size: 8))
                .foregroundStyle(.primary)
                .frame(width: 16, height: 16)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(.primary.opacity(0.15)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(4)
        .help(help)
        .transition(.opacity)
    }

    /// 只放一顆燈號；點開是訊號路徑面板（輸出、取樣率、模式、音量都在裡面）。
    private var qualityButton: some View {
        Button {
            showsSignalPath.toggle()
        } label: {
            QualityDot(quality: player.quality, size: 8)
                .frame(width: 20, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(player.track == nil)
        .popover(isPresented: $showsSignalPath, arrowEdge: .bottom) {
            SignalPathPanel().frame(width: 400)
        }
        .help(player.quality?.title ?? "檢查中")
    }

    private var titleLine: String {
        guard let song = player.current else { return "Verbatim" }
        return [song.title, song.artist].compactMap { $0 }.joined(separator: " · ")
    }

    /// 同步歌詞時顯示 time 這一刻（播放中或拖動目標）的那句；沒有同步歌詞就退回曲目資訊。
    private func lyricText(at time: TimeInterval) -> String {
        guard let song = player.current else { return "沒有播放中的歌曲" }
        if let timeline, timeline.synced {
            guard let index = timeline.index(at: time), let text = timeline.groups[index].lines.first, !text.isEmpty
            else { return "♪" }
            return text
        }
        // 沒有歌詞：平常第一行已有標題，這行放專輯；展開時標題被替換掉，這行改放標題
        if expanded { return song.title }
        return [song.album, song.artist].compactMap { $0 }.first ?? song.title
    }

    private func lyricLine(at time: TimeInterval) -> some View {
        let lyricText = lyricText(at: time)
        return Text(lyricText)
            .font(TypeRole.headline.font)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .id(lyricText)
            .transition(.push(from: .bottom))
            .animation(.spring(duration: 0.2, bounce: 0.1), value: lyricText)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()
    }

    /// 迷你播放器是否開著（⇧⌘M 與播放列按鈕用來切換開／關）。
    static var isOpen: Bool {
        NSApp.windows.contains { $0.identifier?.rawValue.hasPrefix(windowID) == true && $0.isVisible }
    }

    /// 開著就關、關著就開。
    static func toggle(open: OpenWindowAction, dismiss: DismissWindowAction) {
        if isOpen { dismiss(id: windowID) } else { open(id: windowID) }
    }

    /// 主視窗縮到 Dock 就還原，被關掉了就重新開一個。
    /// SwiftUI 的 NSWindow identifier 是「scene id 開頭」再加流水號（例如 main-AppWindow-1），所以比對前綴。
    private func showMainWindow() {
        NSApp.activate()
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix(VerbatimApp.mainWindowID) == true }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openWindow(id: VerbatimApp.mainWindowID)
        }
    }
}

/// 迷你播放器現在開著沒，給播放列的開關按鈕顯示狀態（開著用實心圖示）。
/// 由迷你播放器自己出現／消失時更新；`FloatingMiniPlayer.isOpen` 是直接查視窗，不會觸發畫面更新。
@MainActor @Observable
final class MiniPlayerPresence {
    static let shared = MiniPlayerPresence()
    var isOpen = false
}

/// 迷你播放器的進度條：線細、可點範圍高；拖動中只回報目標時間，放開才呼叫 onCommit。
private struct MiniScrubber: View {
    let position: TimeInterval
    let duration: TimeInterval
    let enabled: Bool
    @Binding var scrubTime: TimeInterval?
    let onCommit: (TimeInterval) -> Void

    var body: some View {
        let shown = scrubTime ?? position
        let total = max(duration, 0.01)
        HStack(spacing: 6) {
            Text(formatTime(shown))
            GeometryReader { geo in
                let fraction = min(max(shown / total, 0), 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(.primary.opacity(0.8)).frame(width: geo.size.width * fraction)
                    Circle()
                        .fill(.primary)
                        .frame(width: scrubTime == nil ? 7 : 9)
                        .offset(x: geo.size.width * fraction - (scrubTime == nil ? 3.5 : 4.5))
                }
                .frame(height: 3)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard enabled else { return }
                            scrubTime = min(max(value.location.x / geo.size.width, 0), 1) * total
                        }
                        .onEnded { _ in
                            if let t = scrubTime { onCommit(t) }
                            scrubTime = nil
                        }
                )
            }
            .frame(height: 12)
            Text("-" + formatTime(max(total - shown, 0)))
        }
        .font(TypeRole.mono.font)
        .foregroundStyle(.secondary)
    }
}
