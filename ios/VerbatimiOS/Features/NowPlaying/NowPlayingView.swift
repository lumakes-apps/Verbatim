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
    @State private var panel = NowPlayingPanel.cover
    @State private var showsSignalPath = false
    @Namespace private var coverSpace

    /// 大封面和歌詞、佇列頁首的小封面共用這個 id，切換面板時封面縮放過去。
    static let coverID = "cover"

    var body: some View {
        VStack(spacing: 0) {
            NowPlayingGrabber(collapse: collapse)
            Group {
                if panel == .cover {
                    NowPlayingCoverPanel(coverSpace: coverSpace, openSignalPath: openSignalPath)
                } else {
                    DetailPanel(panel: panel, coverSpace: coverSpace) { select(.cover) }
                }
            }
            .frame(maxHeight: .infinity)
            PanelSwitcher(panel: panel, showsSignalPath: showsSignalPath, select: select, openSignalPath: openSignalPath)
        }
        .padding(.horizontal, Space.section)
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
        .task { await debugLaunch() }
    }

    private func collapse() { nav.showsNowPlaying = false }

    private func openSignalPath() { showsSignalPath = true }

    /// 點開著的那個面板回到封面。
    private func select(_ target: NowPlayingPanel) {
        withAnimation(.spring(duration: 0.4, bounce: 0.1)) {
            panel = panel == target ? .cover : target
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

/// 歌詞、佇列面板：上方小封面（60）＋歌名＋愛心，中間內容，下方細進度條（不能拖）＋小一號控制。
private struct DetailPanel: View {
    @Environment(AppModel.self) private var app
    let panel: NowPlayingPanel
    let coverSpace: Namespace.ID
    let backToCover: () -> Void

    var body: some View {
        let player = app.player
        VStack(spacing: 16) {
            if let song = player.current {
                HStack(spacing: Space.cards) {
                    // 點小封面回到封面面板（同 Apple Music）
                    Button(action: backToCover) {
                        CoverImage(coverArt: song.coverArt, size: 60)
                            .matchedGeometryEffect(id: NowPlayingView.coverID, in: coverSpace)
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
            Group {
                if panel == .lyrics {
                    NowPlayingLyrics()
                } else {
                    NowPlayingQueue()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(.opacity)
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
