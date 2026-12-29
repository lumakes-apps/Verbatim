import AudioCore
import SwiftUI

/// 封面面板：方形大封面（吃掉剩下的高度，矮螢幕自動縮小）→ 歌名＋「藝人 — 專輯」＋愛心 → 品質列 → 進度條 → 控制列。
struct NowPlayingCoverPanel: View {
    @Environment(AppModel.self) private var app
    /// 切換面板、封面縮放中：大封面先藏起來（由 NowPlayingView 最上層的封面代畫）
    let hidesCover: Bool
    let openSignalPath: () -> Void

    var body: some View {
        let player = app.player
        VStack(spacing: 20) {
            GeometryReader { geo in
                GestureCover(coverArt: player.current?.coverArt, side: min(geo.size.width, geo.size.height))
                    .nowPlayingCoverSlot(.big, hidden: hidesCover)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            if let song = player.current {
                TitleRow(song: song)
            }
            QualityRow(action: openSignalPath)
            NowPlayingSeekBar()
            // 隨機、重複放兩側，上一首／播放／下一首在中間（Android 的排法）
            HStack(spacing: 0) {
                NowPlayingShuffleButton()
                Spacer()
                NowPlayingSkipButton(forward: false)
                Spacer()
                NowPlayingPlayButton()
                Spacer()
                NowPlayingSkipButton(forward: true)
                Spacer()
                NowPlayingRepeatButton()
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 32)
    }
}

/// 歌名（title）＋「藝人 — 專輯」，右邊愛心。播放失敗、裝置拔除時第二行改成錯誤訊息。
private struct TitleRow: View {
    @Environment(AppModel.self) private var app
    let song: Song

    var body: some View {
        let player = app.player
        HStack(spacing: Space.cards) {
            VStack(alignment: .leading, spacing: 4) {
                Text(song.title).font(.vTitle).lineLimit(1)
                    .accessibilityIdentifier("nowPlaying.title")
                if PlayerStatusText.isNormal(player) {
                    Text(NowPlayingText.subtitle(song)).foregroundStyle(Sakura.text2).lineLimit(1)
                } else {
                    Text(PlayerStatusText.subtitle(player)).foregroundStyle(Sakura.danger).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !TestTones.isTestTone(song) {
                NowPlayingStarButton(song: song)
            }
        }
    }
}

/// 品質列：大燈（發光，代表正在播放這首）＋等寬格式，右邊輸出裝置。整列點一下打開訊號路徑。
private struct QualityRow: View {
    @Environment(AppModel.self) private var app
    let action: () -> Void

    var body: some View {
        let player = app.player
        let output = NowPlayingText.output(player)
        Button(action: action) {
            HStack(spacing: Space.inline) {
                if let quality = player.quality {
                    QualityDot(quality: quality, size: Dot.large, glow: true)
                }
                if let format = NowPlayingText.format(song: player.current, track: player.track) {
                    Text(format).font(.vMono.weight(.semibold))
                }
                // 實測輸出速率不符＝播放速度錯誤，是要處理的問題，不只是等級
                if player.outputRateWarning != nil {
                    Image(ph: .warningFill).foregroundStyle(Sakura.danger)
                }
                Spacer(minLength: Space.inline)
                if !output.isEmpty {
                    Label {
                        Text(output).lineLimit(1)
                    } icon: {
                        Image(ph: .speakerHifi)
                    }
                    .font(.vCallout)
                }
            }
            .foregroundStyle(Sakura.text2)
            .frame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("打開訊號路徑")
    }
}

/// 大封面：點一下播放／暫停（中央短暫顯示圖示），左右滑切上一首／下一首（封面跟著手指，不夠遠就彈回）。
/// 第一次出現時顯示一次操作提示（Android 的做法）。
private struct GestureCover: View {
    @Environment(AppModel.self) private var app
    let coverArt: String?
    let side: CGFloat

    @State private var offset: CGFloat = 0
    @State private var flashIcon = Ph.pauseFill
    @State private var flashCount = 0
    @State private var showsHint = false
    @AppStorage("nowPlaying.coverHintShown") private var hintShown = false

    var body: some View {
        // 至少要滑 48pt 才算，避免不小心切歌
        let threshold = max(side * 0.28, 48)
        CoverImage(coverArt: coverArt, size: side, pixels: NowPlayingView.coverPixels)
            // 沒有封面時預設圖是半透明的：墊一層不透明的底、先合成再加陰影，陰影才是方形的，不會變成音符的影子
            .background(RoundedRectangle(cornerRadius: Radius.cover(side)).fill(Sakura.surface))
            .compositingGroup()
            .elevation(.cover)
            .overlay { flash }
            .overlay(alignment: .bottom) {
                if showsHint {
                    Text("點一下暫停・左右滑動切歌")
                        .font(.vCaption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, Space.inline)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(.black.opacity(0.55)))
                        .padding(.bottom, Space.inline)
                        .transition(.opacity)
                }
            }
            .offset(x: offset)
            .opacity(1 - min(abs(offset) / max(side, 1), 1) * 0.7)
            .contentShape(Rectangle())
            .onTapGesture { toggle() }
            // 左右滑用 UIKit 的 pan：SwiftUI 的 DragGesture（gesture、simultaneousGesture 都一樣）會吃掉往下拖，
            // 系統 zoom 轉場的往下拖關閉就不會動（UI 測試實測）。這個 pan 一開始是垂直方向就不接，交給系統。
            .gesture(
                HorizontalPan { dx in
                    offset = dx
                } ended: {
                    if offset < -threshold {
                        skip(forward: true)
                    } else if offset > threshold {
                        skip(forward: false)
                    } else {
                        withAnimation(.spring(duration: 0.3, bounce: 0.2)) { offset = 0 }
                    }
                }
            )
            .accessibilityElement()
            .accessibilityLabel("封面")
            .accessibilityIdentifier("nowPlaying.cover")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggle() }
            .accessibilityAction(named: "上一首") { app.player.previous() }
            .accessibilityAction(named: "下一首") { app.player.next() }
            .task(id: side >= 150) { await showHintOnce() }
            .task(id: app.player.currentIndex) { await prefetchNeighbors() }
            #if DEBUG
            .task(id: side) { if let f = DebugLaunch.coverOffset { offset = side * f } }
            .task {
                guard DebugLaunch.coverSkip else { return }
                try? await Task.sleep(for: .seconds(3))
                skip(forward: true)
            }
            #endif
    }

    private var flash: some View {
        let size = min(64, side * 0.6)
        return Circle().fill(.black.opacity(0.45))
            .frame(width: size, height: size)
            .overlay { Image(ph: flashIcon).font(.system(size: size * 0.53)).foregroundStyle(.white) }
            .keyframeAnimator(initialValue: 0.0, trigger: flashCount) { view, value in
                view.opacity(value).scaleEffect(0.85 + 0.15 * value)
            } keyframes: { _ in
                KeyframeTrack {
                    LinearKeyframe(1, duration: 0.05)
                    LinearKeyframe(1, duration: 0.15)
                    CubicKeyframe(0, duration: 0.65)
                }
            }
            .allowsHitTesting(false)
    }

    private func toggle() {
        flashIcon = app.player.isPlaying ? .pauseFill : .playFill
        app.player.togglePlayPause()
        flashCount += 1
    }

    /// 上一首、下一首的封面先載進記憶體：滑動換歌時新封面一滑進來就有圖，不用等滑進來才開始載。
    private func prefetchNeighbors() async {
        let player = app.player
        guard let i = player.currentIndex else { return }
        for j in [i + 1, i - 1] where player.queue.indices.contains(j) {
            guard !Task.isCancelled else { return }
            if let url = app.coverURL(player.queue[j].coverArt, size: NowPlayingView.coverPixels) {
                _ = await ImageStore.shared.load(url)
            }
        }
    }

    /// 封面先滑出去、換歌，再從另一邊滑回來。
    private func skip(forward: Bool) {
        withAnimation(.easeIn(duration: 0.16)) {
            offset = forward ? -side : side
        } completion: {
            if forward { app.player.next() } else { app.player.previous() }
            offset = forward ? side * 0.6 : -side * 0.6
            withAnimation(Self.slideIn) { offset = 0 }
        }
    }

    private static var slideIn: Animation {
        #if DEBUG
        if DebugLaunch.coverSkip { return .linear(duration: 20) }
        #endif
        return .spring(duration: 0.35, bounce: 0.15)
    }

    /// 提示只在夠大的封面上顯示，真的顯示滿 4 秒才記下來。
    private func showHintOnce() async {
        guard !hintShown, side >= 150 else { return }
        withAnimation { showsHint = true }
        do {
            try await Task.sleep(for: .seconds(4))
        } catch {
            return
        }
        withAnimation { showsHint = false }
        hintShown = true
    }
}

/// 只接水平方向的 pan：開始時（移動超過 UIKit 的門檻）水平位移比垂直大才開始，否則直接失敗，
/// 讓同一個觸控交給系統 zoom 轉場的往下拖關閉。開始之後就一路跟著水平位移，被系統取消時當作位移 0。
private struct HorizontalPan: UIGestureRecognizerRepresentable {
    let changed: (CGFloat) -> Void
    let ended: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let dx = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .changed: changed(dx)
        case .ended: ended()
        case .cancelled:
            changed(0)
            ended()
        default: break
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let t = pan.translation(in: pan.view)
            return abs(t.x) > abs(t.y)
        }
    }
}
