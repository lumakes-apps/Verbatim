import SwiftUI

/// 專輯牆（getAlbumList2），捲到底自動載入下一頁。
struct AlbumGridView: View {
    @Environment(AppModel.self) private var model
    let title: String
    let type: AlbumListType

    @State private var albums: [Album] = []
    @State private var isLoading = true
    @State private var hasMore = true
    @State private var error: String?
    private let pageSize = 60

    var body: some View {
        LoadingContainer(isLoading: isLoading && albums.isEmpty, error: error, retry: reload) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 200), spacing: 20)], spacing: 24) {
                    ForEach(albums) { album in
                        NavigationLink(value: album) { AlbumCard(album: album) }
                            .buttonStyle(.plain)
                            .onAppear { if album.id == albums.last?.id { loadMore() } }
                    }
                }
                .padding(20)
            }
        }
        .navigationTitle(title)
        .task(id: "\(type.rawValue)-\(model.servers.currentID?.uuidString ?? "")") { await load(reset: true) }
    }

    private func reload() { Task { await load(reset: true) } }
    private func loadMore() {
        guard hasMore, !isLoading else { return }
        Task { await load(reset: false) }
    }

    private func load(reset: Bool) async {
        guard let client = model.client else { return }
        isLoading = true
        if reset { error = nil }
        defer { isLoading = false }
        do {
            let page = try await client.albumList(type, size: pageSize, offset: reset ? 0 : albums.count)
            albums = reset ? page : albums + page
            hasMore = page.count == pageSize
        } catch is CancellationError {
        } catch {
            if albums.isEmpty { self.error = error.localizedDescription }
        }
    }
}

struct AlbumDetailView: View {
    @Environment(AppModel.self) private var model
    let album: Album
    @State private var detail: Album?
    @State private var error: String?

    var body: some View {
        LoadingContainer(isLoading: detail == nil, error: error, retry: { Task { await load() } }) {
            if let detail {
                VStack(alignment: .leading, spacing: 0) {
                    header(detail)
                    SongTable(songs: detail.song ?? [], showsAlbum: false, showsTrackNumber: true)
                }
            }
        }
        .navigationTitle(album.name)
        .task { await load() }
    }

    private func header(_ a: Album) -> some View {
        HStack(alignment: .bottom, spacing: 20) {
            CoverArtView(coverID: a.coverArt, size: 180, cornerRadius: 10)
                .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
            VStack(alignment: .leading, spacing: 6) {
                Text(a.name).font(.largeTitle.weight(.bold)).lineLimit(2)
                if let artistID = a.artistId, let name = a.artist {
                    NavigationLink(value: Artist(id: artistID, name: name, albumCount: nil, coverArt: nil, album: nil)) {
                        Text(name).font(.title3)
                    }
                    .buttonStyle(.link)
                }
                Text(summary(a)).font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button {
                        model.player.play(a.song ?? [])
                    } label: {
                        Label("播放", systemImage: "play.fill").frame(minWidth: 70)
                    }
                    .buttonStyle(.borderedProminent)
                    Button {
                        model.player.play((a.song ?? []).shuffled())
                    } label: {
                        Label("隨機播放", systemImage: "shuffle")
                    }
                    DownloadButton(songs: a.song ?? [], collection: .album(id: a.id, name: a.name), coverArt: a.coverArt)
                    let starred = model.isStarred(album: a, serverValue: a.starred != nil)
                    Button {
                        model.setStarred(!starred, album: a)
                    } label: {
                        Image(systemName: starred ? "heart.fill" : "heart")
                            .foregroundStyle(starred ? Color.pink : Color.primary)
                    }
                    .help(starred ? "移除星號" : "加星號")
                }
                .padding(.top, 6)
            }
            Spacer()
        }
        .padding(20)
    }

    private func summary(_ a: Album) -> String {
        let songs = a.song ?? []
        let formats = Set(songs.map(\.formatLabel)).sorted()
        var parts: [String] = []
        if let year = a.year, year > 0 { parts.append(String(year)) }
        if let genre = a.genre, !genre.isEmpty { parts.append(genre) }
        parts.append("\(songs.count) 首")
        if let d = a.duration { parts.append(formatDuration(d)) }
        if !formats.isEmpty { parts.append(formats.joined(separator: "、")) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard let client = model.client else { return }
        error = nil
        do {
            detail = try await client.album(id: album.id)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}
