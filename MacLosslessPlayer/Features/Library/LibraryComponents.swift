import SwiftUI

/// 封面：圓角、沒有圖時顯示音符。
struct CoverArtView: View {
    @Environment(AppModel.self) private var model
    let coverID: String?
    var size: CGFloat
    var cornerRadius: CGFloat = 6

    var body: some View {
        AsyncImage(url: coverID.flatMap { model.client?.coverArtURL(id: $0, size: Int(size * 2)) }) { phase in
            if let image = phase.image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "music.note").font(.system(size: size * 0.3)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

struct AlbumCard: View {
    let album: Album

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CoverArtView(coverID: album.coverArt, size: 170, cornerRadius: 8)
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
            Text(album.name).font(.callout.weight(.medium)).lineLimit(1)
            Text(album.artist ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 170)
    }
}

/// 載入中／錯誤的共用外框。
struct LoadingContainer<Content: View>: View {
    let isLoading: Bool
    let error: String?
    let retry: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        if let error {
            ContentUnavailableView {
                Label("載入失敗", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            } actions: {
                Button("重試", action: retry)
            }
        } else if isLoading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            content()
        }
    }
}

/// 歌曲表格：雙擊播放（從這首開始播整個列表）。
struct SongTable: View {
    @Environment(AppModel.self) private var model
    let songs: [Song]
    var showsAlbum = true
    var showsTrackNumber = false
    @State private var selection = Set<Song.ID>()

    var body: some View {
        Table(songs, selection: $selection) {
            TableColumn("#") { song in
                if model.player.current?.id == song.id {
                    Image(systemName: model.player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                        .foregroundStyle(Color.accentColor)
                } else {
                    Text(showsTrackNumber ? (song.track.map(String.init) ?? "") : "")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .width(28)
            TableColumn("標題", value: \.title)
            TableColumn("藝人") { Text($0.artist ?? "") }
            TableColumn("專輯") { Text(showsAlbum ? ($0.album ?? "") : "") }
                .width(min: showsAlbum ? 80 : 0, ideal: showsAlbum ? 160 : 0)
            TableColumn("格式") { Text($0.formatLabel).font(.caption.monospaced()).foregroundStyle(.secondary) }
                .width(min: 70, ideal: 100)
            TableColumn("時間") { Text(formatDuration($0.duration)).monospacedDigit().foregroundStyle(.secondary) }
                .width(50)
        }
        .contextMenu(forSelectionType: Song.ID.self) { ids in
            Button("播放") { play(ids) }
            Button("加到佇列") { model.player.enqueue(songs.filter { ids.contains($0.id) }) }
        } primaryAction: { ids in
            play(ids)
        }
    }

    private func play(_ ids: Set<Song.ID>) {
        guard let index = songs.firstIndex(where: { ids.contains($0.id) }) else { return }
        model.player.play(songs, startAt: index)
    }
}

func formatDuration(_ seconds: Int?) -> String {
    guard let seconds else { return "" }
    return formatTime(TimeInterval(seconds))
}

func formatTime(_ t: TimeInterval) -> String {
    guard t.isFinite, t >= 0 else { return "0:00" }
    let s = Int(t)
    return s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
