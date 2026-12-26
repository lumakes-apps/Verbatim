import SwiftUI

/// Debug 用的小工具截圖頁（VERBATIM_DEBUG_WIDGETS=card｜cover｜tinted）。模擬器不能用指令把小工具加到主畫面，
/// 所以把小工具同一份畫面（WidgetShared/NowPlayingWidgetView）照 iPhone 16 Pro Max 的尺寸縮小排在一起，給 shot.sh 截圖。
/// 資料和小工具一樣讀 App Group 的 nowplaying.json＋cover.jpg（每秒重讀），播放中／暫停由同一份資料改出來；
/// 還沒有資料時用範例（模式後面加 -sample 一律用範例：長歌名、FLAC 24/192，檢查會不會擠）。
/// tinted 只是近似：真正的染色由系統處理，要在手機上看。
struct WidgetGallery: View {
    let mode: String
    @State private var saved: NowPlayingSnapshot?
    @State private var cover: UIImage?

    private let scale: CGFloat = 0.72
    private var tinted: Bool { mode.hasPrefix("tinted") }
    private var style: NowPlayingStyle { mode.hasPrefix("cover") ? .cover : .card }
    private var sampleOnly: Bool { mode.hasSuffix("-sample") }

    var body: some View {
        let state = (sampleOnly ? nil : saved) ?? Self.sample
        VStack(alignment: .leading, spacing: 8) {
            Text("\(tinted ? "染色（近似）" : style == .cover ? "封面" : "卡片")・\(saved == nil || sampleOnly ? "範例資料" : "App Group 資料")")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(Variant.allCases, id: \.self) { variant in
                labeled(variant.title) { widget(.medium, variant.apply(state)) }
            }
            HStack(alignment: .top, spacing: 8) {
                ForEach(Variant.allCases, id: \.self) { variant in
                    labeled(variant.title) { widget(.small, variant.apply(state)) }
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.secondarySystemBackground))
        .task {
            while !Task.isCancelled {
                saved = NowPlayingSnapshot.load()
                cover = saved?.coverArt != nil ? WidgetShared.coverURL.flatMap { UIImage(contentsOfFile: $0.path) } : nil
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func labeled(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            content()
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func widget(_ size: NowPlayingSize, _ state: NowPlayingSnapshot?) -> some View {
        let model = NowPlayingWidgetModel(state: state, cover: cover, style: style, size: size, tinted: tinted)
        let width: CGFloat = size == .small ? 170 : 364
        return NowPlayingWidgetView(model: model)
            .padding(16)  // 系統的 content margins
            .frame(width: width, height: 170)
            .background {
                if tinted { Color(white: 0.22) } else { NowPlayingWidgetBackground(model: model) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .grayscale(tinted ? 1 : 0)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: width * scale, height: 170 * scale, alignment: .topLeading)
    }

    private enum Variant: CaseIterable {
        case playing, paused, empty

        var title: String {
            switch self {
            case .playing: "播放中"
            case .paused: "暫停"
            case .empty: "沒在播放"
            }
        }

        func apply(_ s: NowPlayingSnapshot) -> NowPlayingSnapshot? {
            var s = s
            let now = Date.now
            let position = s.isPlaying ? min(s.position + now.timeIntervalSince(s.updatedAt), s.duration) : s.position
            switch self {
            case .playing:
                s.isPlaying = true
                // 進度停在 0 看不出進度條：至少從三分之一開始
                s.position = max(position, s.duration / 3)
            case .paused:
                s.isPlaying = false
                s.position = max(position, s.duration / 3)
            case .empty:
                return nil
            }
            s.updatedAt = now
            return s
        }
    }

    private static let sample = NowPlayingSnapshot(
        songID: "sample", title: "一首歌名很長很長的範例歌曲（Live at Budokan）", artist: "範例藝人 feat. 另一位藝人",
        album: "範例專輯", isPlaying: true, position: 60, duration: 240, updatedAt: .now, quality: "bitPerfect",
        qualityColor: "#A78BFA", format: "FLAC 24/192",
        shuffle: true, repeatMode: "all", coverArt: nil)
}
