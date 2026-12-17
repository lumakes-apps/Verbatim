import SwiftUI

/// 同步歌詞：目前這行亮、唱過的更淡，自動捲動；點一行跳到那個時間。沒有時間軸的歌詞只顯示文字。
struct LyricsView: View {
    @Environment(AppModel.self) private var model
    var large = false
    @State private var timeline: LyricsTimeline?
    @State private var loadedSongID: String?
    @State private var isLoading = false

    var body: some View {
        let player = model.player
        Group {
            if let song = player.current {
                if isLoading, loadedSongID != song.id {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let timeline, !timeline.groups.isEmpty {
                    // 位置每 0.25 秒才更新一次；換句時間改用推算的即時位置，播放中約每 50ms 重算
                    TimelineView(.animation(minimumInterval: 0.05, paused: !player.isPlaying)) { context in
                        lyrics(timeline, current: timeline.index(at: player.livePosition(at: context.date)))
                    }
                } else {
                    ContentUnavailableView {
                        Label("沒有歌詞", ph: .quotes)
                    } description: {
                        Text(song.title)
                    } actions: {
                        Button("重新載入") { Task { await load(song, refresh: true) } }
                    }
                }
            } else {
                ContentUnavailableView("歌詞", image: PhosphorName.quotesLight.asset, description: Text("開始播放後顯示歌詞"))
            }
        }
        .contextMenu {
            if let song = player.current {
                Button("重新載入歌詞") { Task { await load(song, refresh: true) } }
            }
        }
        .task(id: player.current?.id) {
            guard let song = player.current else { return }
            await load(song)
        }
    }

    private func load(_ song: Song, refresh: Bool = false) async {
        isLoading = true
        loadedSongID = nil
        let result = await model.lyrics(for: song, refresh: refresh)
        guard model.player.current?.id == song.id else { return }
        timeline = result
        loadedSongID = song.id
        isLoading = false
    }

    private func lyrics(_ timeline: LyricsTimeline, current: Int?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                // 不同時間點之間拉開距離；同一時間點的幾行（原文＋翻譯）維持緊密的行距一起顯示
                VStack(alignment: .leading, spacing: large ? 44 : 22) {
                    ForEach(Array(timeline.groups.enumerated()), id: \.offset) { index, group in
                        // 每一行都用同一個（最大的）字級排版，換行位置因此固定；非目前的行只用縮放變小，
                        // 切換時不會重新換行、也不會跳動。以左側為中心縮放，字的左緣不動。
                        VStack(alignment: .leading, spacing: large ? 6 : 4) {
                            ForEach(Array(group.lines.enumerated()), id: \.offset) { _, text in
                                Text(text.isEmpty ? "♪" : text)
                                    .font(.system(size: large ? 36 : 20, weight: .bold))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .scaleEffect(scale(index: index, current: current), anchor: .leading)
                        .foregroundStyle(style(index: index, current: current, synced: timeline.synced))
                        .contentShape(Rectangle())
                        .onTapGesture { if let t = group.time { model.player.seek(to: t) } }
                        .animation(.spring(duration: 0.25, bounce: 0.1), value: current)
                        .id(index)
                    }
                }
                .padding(.vertical, large ? 160 : 16) // scale-ok：大歌詞上下留白，讓第一行能捲到中間
                .padding(.horizontal, large ? 0 : 16)
            }
            .scrollIndicators(.never)
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0), .init(color: .black, location: 0.12),
                        .init(color: .black, location: 0.8), .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
            )
            .onChange(of: current) { _, new in
                guard let new else { return }
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(new, anchor: UnitPoint(x: 0, y: 0.35)) }
            }
            .onAppear { if let current { proxy.scrollTo(current, anchor: UnitPoint(x: 0, y: 0.35)) } }
        }
    }

    /// 目前這行原尺寸，其他行縮到約 0.84 倍（看起來約 30pt）。從大縮小，文字永遠清楚、也不會超出欄寬。
    private func scale(index: Int, current: Int?) -> CGFloat {
        guard large else { return 1 }
        // 沒有「目前這行」（未同步的歌詞、或第一句還沒開始）時，每一行都用縮小後的尺寸
        return index == current ? 1 : 0.84
    }

    private func style(index: Int, current: Int?, synced: Bool) -> HierarchicalShapeStyle {
        guard synced, let current else { return synced ? .tertiary : .primary }
        if index == current { return .primary }
        return index < current ? .quaternary : .tertiary
    }
}
