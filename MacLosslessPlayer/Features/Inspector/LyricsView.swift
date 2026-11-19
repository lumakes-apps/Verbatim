import SwiftUI

/// 同步歌詞：目前這行亮、其他行淡，自動捲動；點一行跳到那個時間。沒有時間軸的歌詞只顯示文字。
struct LyricsView: View {
    @Environment(AppModel.self) private var model
    @State private var timeline: LyricsTimeline?
    @State private var loadedSongID: String?
    @State private var isLoading = false

    var body: some View {
        let player = model.player
        Group {
            if let song = player.current {
                if isLoading, loadedSongID != song.id {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let timeline, !timeline.lines.isEmpty {
                    lyrics(timeline, current: timeline.index(at: player.position))
                } else {
                    ContentUnavailableView("沒有歌詞", systemImage: "quote.bubble", description: Text(song.title))
                }
            } else {
                ContentUnavailableView("歌詞", systemImage: "quote.bubble", description: Text("開始播放後顯示歌詞"))
            }
        }
        .task(id: player.current?.id) {
            guard let song = player.current else { return }
            isLoading = true
            let result = await model.lyrics(for: song)
            guard player.current?.id == song.id else { return }
            timeline = result
            loadedSongID = song.id
            isLoading = false
        }
    }

    private func lyrics(_ timeline: LyricsTimeline, current: Int?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(timeline.lines.enumerated()), id: \.offset) { index, line in
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(lineStyle(index: index, current: current, synced: timeline.synced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { if let t = line.time { model.player.seek(to: t) } }
                            .id(index)
                    }
                }
                .padding(16)
                .padding(.bottom, 200)
            }
            .onChange(of: current) { _, new in
                guard let new else { return }
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(new, anchor: UnitPoint(x: 0, y: 0.35)) }
            }
        }
    }

    private func lineStyle(index: Int, current: Int?, synced: Bool) -> HierarchicalShapeStyle {
        guard synced else { return .primary }
        return index == current ? .primary : .tertiary
    }
}
