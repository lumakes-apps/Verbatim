import SwiftUI

/// 分頁列上方的迷你播放器（iOS 26 的 tabViewBottomAccessory，和 Apple Music 同一個位置）。
/// 封面圓形（和膠囊同心）、標題、第二行小品質燈＋藝人；分頁列縮小（inline）時只留封面、標題、播放鍵。
struct MiniPlayer: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        let player = app.player
        let inline = placement == .inline
        HStack(spacing: Space.cards) {
            CoverImage(coverArt: player.current?.coverArt, size: inline ? 28 : 34, circle: true)
            VStack(alignment: .leading, spacing: 0) {
                Text(player.current?.title ?? "").font(.subheadline.weight(.semibold)).lineLimit(1)
                    .accessibilityIdentifier("miniPlayer.title")
                if !inline {
                    HStack(spacing: Space.inline / 2 + 1) {
                        if let quality = player.quality, PlayerStatusText.isNormal(player) {
                            QualityDot(quality: quality)
                        }
                        Text(PlayerStatusText.subtitle(player))
                            .font(.caption)
                            .foregroundStyle(PlayerStatusText.isNormal(player) ? AnyShapeStyle(.secondary) : AnyShapeStyle(Sakura.accent))
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 0)
            Button {
                player.togglePlayPause()
            } label: {
                Image(ph: player.isPlaying ? .pauseFill : .playFill).font(.title3)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(player.isPlaying ? "暫停" : "播放")
            if !inline {
                Button {
                    player.next()
                } label: {
                    Image(ph: .skipForwardFill).font(.title3)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("下一首")
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Space.cards)
        .contentShape(Rectangle())
        .onTapGesture { nav.showsNowPlaying = true }
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("打開正在播放")
    }
}

enum PlayerStatusText {
    /// 第二行：平常是藝人，載入、失敗、輸出中斷時改成狀態。
    @MainActor
    static func subtitle(_ player: PlayerController) -> String {
        switch player.status {
        case .loading(let progress):
            progress.map { "下載中 \(Int($0 * 100))%" } ?? "載入中…"
        case .failed(let message): "播放失敗：\(message)"
        case .deviceLost(let message): message
        default: player.current?.artist ?? ""
        }
    }

    @MainActor
    static func isNormal(_ player: PlayerController) -> Bool {
        switch player.status {
        case .failed, .deviceLost: false
        default: true
        }
    }
}
