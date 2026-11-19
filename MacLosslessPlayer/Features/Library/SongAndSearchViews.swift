import SwiftUI

/// 所有歌曲：Navidrome 的 search3 接受空字串查詢，用 songOffset 分頁。
struct SongListView: View {
    @Environment(AppModel.self) private var model
    @State private var songs: [Song] = []
    @State private var isLoading = true
    @State private var hasMore = true
    @State private var error: String?
    private let pageSize = 200

    var body: some View {
        LoadingContainer(isLoading: isLoading && songs.isEmpty, error: error, retry: { Task { await load(reset: true) } }) {
            VStack(spacing: 0) {
                SongTable(songs: songs)
                if hasMore {
                    Divider()
                    HStack {
                        Text("已載入 \(songs.count) 首").foregroundStyle(.secondary)
                        Spacer()
                        Button("載入更多") { Task { await load(reset: false) } }.disabled(isLoading)
                    }
                    .padding(8)
                }
            }
        }
        .navigationTitle("歌曲")
        .task(id: model.servers.currentID) { await load(reset: true) }
    }

    private func load(reset: Bool) async {
        guard let client = model.client else { return }
        isLoading = true
        if reset { error = nil }
        defer { isLoading = false }
        do {
            let page =
                try await client.search(
                    "", artistCount: 0, albumCount: 0, songCount: pageSize, songOffset: reset ? 0 : songs.count
                ).song ?? []
            songs = reset ? page : songs + page
            hasMore = page.count == pageSize
        } catch is CancellationError {
        } catch {
            if songs.isEmpty { self.error = error.localizedDescription }
        }
    }
}

struct SearchResultsView: View {
    @Environment(AppModel.self) private var model
    let query: String
    @State private var result: SearchResult?
    @State private var error: String?

    var body: some View {
        Group {
            if let error {
                ContentUnavailableView("搜尋失敗", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if let result {
                if (result.artist ?? []).isEmpty, (result.album ?? []).isEmpty, (result.song ?? []).isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    results(result)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("搜尋「\(query)」")
        .task(id: query) {
            // 停止打字 300ms 後才查詢
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let client = model.client else { return }
            do {
                result = try await client.search(query)
                error = nil
            } catch is CancellationError {
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func results(_ r: SearchResult) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let artists = r.artist, !artists.isEmpty {
                        Text("藝人").font(.title3.weight(.semibold))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 16) {
                                ForEach(artists) { artist in
                                    NavigationLink(value: artist) {
                                        VStack {
                                            CoverArtView(coverID: artist.coverArt, size: 90, cornerRadius: 45)
                                            Text(artist.name).font(.caption).lineLimit(1)
                                        }
                                        .frame(width: 100)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if let albums = r.album, !albums.isEmpty {
                        Text("專輯").font(.title3.weight(.semibold))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 20) {
                                ForEach(albums) { album in
                                    NavigationLink(value: album) { AlbumCard(album: album) }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if let songs = r.song, !songs.isEmpty {
                        Text("歌曲").font(.title3.weight(.semibold))
                    }
                }
                .padding(20)
            }
            .frame(maxHeight: (r.song ?? []).isEmpty ? .infinity : 420)
            if let songs = r.song, !songs.isEmpty {
                SongTable(songs: songs)
            }
        }
    }
}
