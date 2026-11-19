import AudioCore
import SwiftUI

struct QueueView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        if player.queue.isEmpty {
            ContentUnavailableView("佇列是空的", systemImage: "list.bullet", description: Text("雙擊歌曲開始播放"))
        } else {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { index, song in
                        HStack(spacing: 10) {
                            CoverArtView(coverID: song.coverArt, size: 34, cornerRadius: 4)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(song.title).lineLimit(1)
                                    .fontWeight(index == player.currentIndex ? .semibold : .regular)
                                Text(song.artist ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if index == player.currentIndex {
                                Image(systemName: "speaker.wave.2.fill").foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { player.jump(to: index) }
                        .opacity(index < (player.currentIndex ?? 0) ? 0.5 : 1)
                        .id(index)
                    }
                }
                .onChange(of: player.currentIndex) { _, new in
                    if let new { withAnimation { proxy.scrollTo(new, anchor: .top) } }
                }
            }
        }
    }
}
