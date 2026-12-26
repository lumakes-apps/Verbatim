import AudioCore
import SwiftUI

/// 正在播放的三種面板。歌詞、佇列在原地換掉封面面板，再按一次切換鈕回到封面。
enum NowPlayingPanel {
    case cover, lyrics, queue
}

/// 全螢幕的正在播放（RootView 用 fullScreenCover＋從迷你播放器放大的 zoom 轉場打開，往下拖關閉）。
/// 背景是主題漸層（不依封面取色，Android 定案），控制一律中性色。
struct NowPlayingView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var panel = NowPlayingPanel.cover
    @State private var showsSignalPath = false
    /// 封面縮放中：兩個位置的封面都藏起來，改由最上層的 `MorphingCover` 畫。
    @State private var morphing = false
    /// 等著要換的面板。先藏好封面、下一輪才換面板：被移除的面板會停在最後一次的樣子淡出，
    /// 同一輪就換的話，它會帶著沒藏起來的大封面淡出（原地留一張重影）。
    @State private var pendingPanel: NowPlayingPanel?
    /// 連續切換時只讓最後一次的動畫結束縮放。
    @State private var morphCount = 0

    /// 正在播放的封面一律跟伺服器要最大那一級（大封面本來就是這級）：小封面、縮放中的封面用同一張圖，
    /// 不會因為尺寸不同換網址、先閃一下預設圖再跳出圖片。
    static let coverPixels = 1200

    /// 封面縮放（位置、大小、圓角、陰影）。
    private static let morphAnimation = Animation.spring(duration: 0.4, bounce: 0.1)

    /// 面板內容的換場：舊的 0.12 秒淡出、新的等 0.12 秒再淡入，兩邊的文字、控制列不會疊在一起。
    /// 歌詞 ↔ 佇列也用這個。只有淡入淡出，「減少動態效果」時照用。
    static var contentTransition: AnyTransition {
        .asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.24).delay(0.12)),
            removal: .opacity.animation(.easeOut(duration: 0.12)))
    }

    var body: some View {
        VStack(spacing: 0) {
            NowPlayingGrabber(collapse: collapse)
            // 兩個面板疊在同一格（換場時舊的淡出、新的淡入）
            ZStack {
                if panel == .cover {
                    NowPlayingCoverPanel(hidesCover: morphing, openSignalPath: openSignalPath)
                        .transition(Self.contentTransition)
                } else {
                    DetailPanel(panel: panel, hidesCover: morphing) { select(.cover) }
                        .transition(Self.contentTransition)
                }
            }
            .frame(maxHeight: .infinity)
            PanelSwitcher(panel: panel, showsSignalPath: showsSignalPath, select: select, openSignalPath: openSignalPath)
        }
        .padding(.horizontal, Space.section)
        .overlayPreferenceValue(NowPlayingCoverSlotKey.self) { slots in
            // 封面停在目前面板的位置；換面板時跟著同一個 spring 移到新位置。平常透明，只有縮放時看得到。
            GeometryReader { proxy in
                if let anchor = slots[panel == .cover ? .big : .small] ?? slots.values.first {
                    MorphingCover(
                        coverArt: app.player.current?.coverArt, rect: proxy[anchor], elevation: panel == .cover ? 1 : 0
                    )
                    .opacity(morphing ? 1 : 0)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .foregroundStyle(Sakura.text)
        .background {
            LinearGradient(
                stops: [
                    .init(color: Sakura.playerTop, location: 0), .init(color: Sakura.playerMid, location: 0.45),
                    .init(color: Sakura.playerBottom, location: 1),
                ], startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
        }
        // VoiceOver 的「返回」手勢（兩指 Z 字）也能收合
        .accessibilityAction(.escape) { collapse() }
        .sheet(isPresented: $showsSignalPath) { SignalPathSheet() }
        // 佇列被清空（例如換伺服器）就沒有東西可以顯示了
        .onChange(of: app.player.current == nil) { _, empty in
            if empty { nav.showsNowPlaying = false }
        }
        // select() 那一輪已經把封面藏好、最上層的封面停在原位，這一輪才換面板，封面跟著縮放過去
        .onChange(of: pendingPanel) { _, next in
            guard let next else { return }
            pendingPanel = nil
            morphCount += 1
            let count = morphCount
            // .removed：spring 完全停下才換回原位置的封面，不會差一兩點跳一下
            withAnimation(Self.morphAnimation, completionCriteria: .removed) {
                panel = next
            } completion: {
                if count == morphCount { morphing = false }
            }
        }
        .task { await debugLaunch() }
    }

    private func collapse() { nav.showsNowPlaying = false }

    private func openSignalPath() { showsSignalPath = true }

    /// 點開著的那個面板回到封面。封面面板 ↔ 歌詞／佇列時封面從原位置縮放到新位置（Android 的 CoverMorph），
    /// 其他內容淡出淡入；歌詞 ↔ 佇列封面不動，只換內容。「減少動態效果」時封面跟著面板淡入淡出，不縮放。
    private func select(_ target: NowPlayingPanel) {
        let next = panel == target ? NowPlayingPanel.cover : target
        if reduceMotion || (next == .cover) == (panel == .cover) {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : Self.morphAnimation) { panel = next }
        } else {
            morphing = true
            pendingPanel = next
        }
    }

    /// Debug 啟動參數 VERBATIM_DEBUG_NOWPLAYING=lyrics｜queue｜signal：直接切到某個面板或打開訊號路徑（模擬器不能點）。
    private func debugLaunch() async {
        #if DEBUG
        switch DebugLaunch.nowPlaying {
        case "lyrics": panel = .lyrics
        case "queue": panel = .queue
        case "signal":
            // 等 fullScreenCover 的轉場跑完，才能再疊一層 sheet
            try? await Task.sleep(for: .milliseconds(800))
            showsSignalPath = true
        default: break
        }
        #endif
    }
}

/// 頂部中間的把手：提示可以往下滑收合（系統 zoom 轉場的拖曳關閉）。本身是按鈕，點一下也收合；
/// 畫面上沒有收合鈕，這是唯一看得見、讀屏讀得到的收合方式。
private struct NowPlayingGrabber: View {
    let collapse: () -> Void

    var body: some View {
        Button(action: collapse) {
            Capsule()
                .fill(Sakura.text3)
                .frame(width: 36, height: 5)
                // 只有 5pt 高，點擊範圍放大
                .frame(width: 120, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("收合")
        .accessibilityIdentifier("nowPlaying.grabber")
    }
}

/// 封面的兩個位置：封面面板的大封面、歌詞／佇列頁首的小封面。
enum NowPlayingCoverSlot {
    case big, small
}

/// 兩個位置的封面各自回報範圍，`NowPlayingView` 最上層的 `MorphingCover` 據此定位。
struct NowPlayingCoverSlotKey: PreferenceKey {
    static var defaultValue: [NowPlayingCoverSlot: Anchor<CGRect>] { [:] }

    static func reduce(
        value: inout [NowPlayingCoverSlot: Anchor<CGRect>], nextValue: () -> [NowPlayingCoverSlot: Anchor<CGRect>]
    ) {
        value.merge(nextValue()) { $1 }
    }
}

extension View {
    /// 標記成正在播放某個位置的封面：回報範圍給縮放用的封面；縮放時藏起來（不移除，圖片不用重新載入）。
    func nowPlayingCoverSlot(_ slot: NowPlayingCoverSlot, hidden: Bool) -> some View {
        opacity(hidden ? 0 : 1)
            .anchorPreference(key: NowPlayingCoverSlotKey.self, value: .bounds) { [slot: $0] }
    }
}

/// 切換面板時畫在最上層的封面（Android 的 MorphingCover）：位置、大小、圓角、陰影跟著同一個 spring 一起內插。
/// 一直都在（透明、停在目前面板的封面位置），圖片早就載好，縮放一開始就有圖。
private struct MorphingCover: View, Animatable {
    let coverArt: String?
    var rect: CGRect
    /// 陰影：1 = 大封面的 .elevation(.cover)，0 = 小封面（沒有陰影）
    var elevation: Double

    nonisolated var animatableData: AnimatablePair<CGRect.AnimatableData, Double> {
        get { AnimatablePair(rect.animatableData, elevation) }
        set {
            rect.animatableData = newValue.first
            elevation = newValue.second
        }
    }

    var body: some View {
        let side = max(rect.width, 1)
        let level = Elevation.cover
        // 和 GestureCover 一樣先墊底色再合成，沒有封面時陰影才是方形的；圓角由 CoverImage 依目前邊長算
        CoverImage(coverArt: coverArt, size: side, pixels: NowPlayingView.coverPixels)
            .background(RoundedRectangle(cornerRadius: Radius.cover(side)).fill(Sakura.surface))
            .compositingGroup()
            .shadow(
                color: .black.opacity(level.opacity * elevation), radius: level.radius * elevation,
                y: level.y * elevation
            )
            .position(x: rect.midX, y: rect.midY)
    }
}

/// 歌詞、佇列面板：上方小封面（60）＋歌名＋愛心，中間內容，下方細進度條（不能拖）＋小一號控制。
private struct DetailPanel: View {
    @Environment(AppModel.self) private var app
    let panel: NowPlayingPanel
    let hidesCover: Bool
    let backToCover: () -> Void

    var body: some View {
        let player = app.player
        VStack(spacing: 16) {
            if let song = player.current {
                HStack(spacing: Space.cards) {
                    // 點小封面回到封面面板（同 Apple Music）
                    Button(action: backToCover) {
                        CoverImage(coverArt: song.coverArt, size: 60, pixels: NowPlayingView.coverPixels)
                            .nowPlayingCoverSlot(.small, hidden: hidesCover)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("回到封面")
                    VStack(alignment: .leading, spacing: Space.tight) {
                        Text(song.title).font(.headline).lineLimit(1)
                            .accessibilityIdentifier("nowPlaying.headerTitle")
                        Text(NowPlayingText.subtitle(song)).font(.vCallout).foregroundStyle(Sakura.text2).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !TestTones.isTestTone(song) {
                        NowPlayingStarButton(song: song)
                    }
                }
            }
            // 歌詞 ↔ 佇列疊在同一格：舊的先淡出、新的再淡入（不疊字）
            ZStack(alignment: .top) {
                if panel == .lyrics {
                    NowPlayingLyrics().transition(NowPlayingView.contentTransition)
                } else {
                    NowPlayingQueue().transition(NowPlayingView.contentTransition)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            VStack(spacing: 20) {
                NowPlayingThinProgress()
                HStack(spacing: 0) {
                    NowPlayingSkipButton(forward: false)
                    Spacer()
                    NowPlayingPlayButton(size: 60)
                    Spacer()
                    NowPlayingSkipButton(forward: true)
                }
                .padding(.horizontal, 40)
            }
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .padding(.top, 4)
    }
}

/// 底部切換：歌詞／訊號路徑／播放佇列／更多四顆 44 圓鈕平均分布，開啟時用 Fill 圖示和淡淡的底色。一直都在。
/// 「更多」是原本頂部列的選單（前往專輯、前往藝人、喜愛），選單開著時系統讀不到狀態，所以沒有開啟樣式。
private struct PanelSwitcher: View {
    @Environment(AppModel.self) private var app
    let panel: NowPlayingPanel
    let showsSignalPath: Bool
    let select: (NowPlayingPanel) -> Void
    let openSignalPath: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            button(panel == .lyrics ? .quotesFill : .quotes, "歌詞", id: "lyrics", active: panel == .lyrics) {
                select(.lyrics)
            }
            button(showsSignalPath ? .pathFill : .path, "訊號路徑", id: "signalPath", active: showsSignalPath,
                action: openSignalPath)
            button(panel == .queue ? .queueFill : .queue, "播放佇列", id: "queue", active: panel == .queue) {
                select(.queue)
            }
            Menu {
                if let song = app.player.current { NowPlayingMenuItems(song: song) }
            } label: {
                icon(.dotsThree, active: false)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            // 從底部往上開時系統會把順序倒過來；固定由上往下，和 Android 一致
            .menuOrder(.fixed)
            .accessibilityLabel("更多")
            .accessibilityIdentifier("nowPlaying.more")
            .frame(maxWidth: .infinity)
        }
        .frame(height: 48)
        .padding(.bottom, 8)
    }

    private func button(_ ph: Ph, _ label: String, id: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { icon(ph, active: active) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityIdentifier("nowPlaying.\(id)")
            .frame(maxWidth: .infinity)
    }

    private func icon(_ ph: Ph, active: Bool) -> some View {
        Image(ph: ph)
            .font(.system(size: IconSize.toolbar))
            .foregroundStyle(active ? Sakura.text : Sakura.text2)
            .frame(width: 44, height: 44)
            .background { if active { Circle().fill(Sakura.overlayStrong) } }
            .contentShape(Circle())
    }
}
