import SwiftUI

/// 封面：圓角、沒有圖時顯示音符。
struct CoverArtView: View {
    @Environment(AppModel.self) private var model
    let coverID: String?
    var size: CGFloat
    var cornerRadius: CGFloat = 6

    var body: some View {
        AsyncImage(url: coverID.flatMap { model.coverURL(id: $0, size: Int(size * 2)) }) { phase in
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

/// 歌曲表格：雙擊播放（從這首開始播整個列表）。列以索引識別，所以同一首歌重複出現（播放清單）也沒問題。
struct SongTable: View {
    @Environment(AppModel.self) private var model
    let songs: [Song]
    var showsAlbum = true
    var showsTrackNumber = false
    /// 設定時右鍵選單多一個「從播放清單移除」。
    var playlistID: String?
    @State private var selection = Set<Int>()
    @State private var newPlaylistSongs: [Song]?
    @State private var newPlaylistName = ""

    private struct Row: Identifiable {
        let id: Int
        let song: Song
    }

    var body: some View {
        let rows = songs.enumerated().map { Row(id: $0.offset, song: $0.element) }
        Table(rows, selection: $selection) {
            TableColumn("") { row in
                Button {
                    model.setStarred(!model.isStarred(row.song), songs: [row.song])
                } label: {
                    Image(systemName: model.isStarred(row.song) ? "heart.fill" : "heart")
                        .foregroundStyle(model.isStarred(row.song) ? Color.pink : Color.secondary.opacity(0.4))
                }
                .buttonStyle(.borderless)
                .help(model.isStarred(row.song) ? "移除星號" : "加星號")
            }
            .width(20)
            TableColumn("#") { row in
                if model.player.current?.id == row.song.id {
                    Image(systemName: model.player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                        .foregroundStyle(Color.accentColor)
                } else {
                    Text(showsTrackNumber ? (row.song.track.map(String.init) ?? "") : "")
                        .foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .width(28)
            TableColumn("標題") { Text($0.song.title) }
            TableColumn("藝人") { Text($0.song.artist ?? "") }
            TableColumn("專輯") { Text(showsAlbum ? ($0.song.album ?? "") : "") }
                .width(min: showsAlbum ? 80 : 0, ideal: showsAlbum ? 160 : 0)
            TableColumn("評分") { row in
                let r = model.rating(row.song)
                Text(r > 0 ? String(repeating: "★", count: r) : "").foregroundStyle(.secondary).font(.caption)
            }
            .width(min: 40, ideal: 60)
            TableColumn("格式") { Text($0.song.formatLabel).font(.caption.monospaced()).foregroundStyle(.secondary) }
                .width(min: 70, ideal: 100)
            TableColumn("時間") { Text(formatDuration($0.song.duration)).monospacedDigit().foregroundStyle(.secondary) }
                .width(50)
        }
        .contextMenu(forSelectionType: Int.self) { indexes in
            menu(for: indexes)
        } primaryAction: { indexes in
            if let first = indexes.min() { model.player.play(songs, startAt: first) }
        }
        .alert("新增播放清單", isPresented: Binding(get: { newPlaylistSongs != nil }, set: { if !$0 { newPlaylistSongs = nil } })) {
            TextField("名稱", text: $newPlaylistName)
            Button("建立") {
                if let songs = newPlaylistSongs, !newPlaylistName.isEmpty {
                    model.createPlaylist(name: newPlaylistName, songs: songs)
                }
                newPlaylistSongs = nil
            }
            Button("取消", role: .cancel) { newPlaylistSongs = nil }
        }
    }

    @ViewBuilder private func menu(for indexes: Set<Int>) -> some View {
        let picked = indexes.sorted().compactMap { songs.indices.contains($0) ? songs[$0] : nil }
        if !picked.isEmpty {
            Button("播放") { if let first = indexes.min() { model.player.play(songs, startAt: first) } }
            Button("加到佇列") { model.player.enqueue(picked) }
            Divider()
            Menu("加入播放清單") {
                Button("新增播放清單…") {
                    newPlaylistName = ""
                    newPlaylistSongs = picked
                }
                Divider()
                ForEach(model.playlists.filter { $0.readonly != true && $0.id != playlistID }) { list in
                    Button(list.name) { model.addToPlaylist(list.id, songs: picked) }
                }
            }
            if let playlistID {
                Button("從播放清單移除") { model.removeFromPlaylist(playlistID, indexes: indexes.sorted()) }
            }
            Divider()
            let allStarred = picked.allSatisfy { model.isStarred($0) }
            Button(allStarred ? "移除星號" : "加星號") { model.setStarred(!allStarred, songs: picked) }
            Menu("評分") {
                ForEach((0...5).reversed(), id: \.self) { stars in
                    Button(stars == 0 ? "清除評分" : String(repeating: "★", count: stars)) {
                        model.setRating(stars, songs: picked)
                    }
                }
            }
        }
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
