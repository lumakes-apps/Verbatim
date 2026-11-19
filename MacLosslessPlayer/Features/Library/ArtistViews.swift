import SwiftUI

struct ArtistListView: View {
    @Environment(AppModel.self) private var model
    @State private var index: [ArtistIndex.Entry] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        LoadingContainer(isLoading: isLoading, error: error, retry: { Task { await load() } }) {
            List {
                ForEach(index, id: \.name) { entry in
                    Section(entry.name) {
                        ForEach(entry.artist ?? []) { artist in
                            NavigationLink(value: artist) {
                                HStack(spacing: 10) {
                                    CoverArtView(coverID: artist.coverArt, size: 32, cornerRadius: 16)
                                    Text(artist.name)
                                    Spacer()
                                    if let count = artist.albumCount {
                                        Text("\(count) 張").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("藝人")
        .task(id: model.servers.currentID) { await load() }
    }

    private func load() async {
        guard let client = model.client else { return }
        isLoading = true
        error = nil
        defer { isLoading = false }
        do {
            index = try await client.artistIndex()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct ArtistDetailView: View {
    @Environment(AppModel.self) private var model
    let artist: Artist
    @State private var detail: Artist?
    @State private var error: String?

    var body: some View {
        LoadingContainer(isLoading: detail == nil, error: error, retry: { Task { await load() } }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 16) {
                        CoverArtView(coverID: detail?.coverArt, size: 96, cornerRadius: 48)
                        VStack(alignment: .leading) {
                            Text(artist.name).font(.largeTitle.weight(.bold))
                            Text("\(detail?.album?.count ?? 0) 張專輯").foregroundStyle(.secondary)
                        }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 200), spacing: 20)], spacing: 24) {
                        ForEach(detail?.album ?? []) { album in
                            NavigationLink(value: album) { AlbumCard(album: album) }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(20)
            }
        }
        .navigationTitle(artist.name)
        .task { await load() }
    }

    private func load() async {
        guard let client = model.client else { return }
        error = nil
        do {
            detail = try await client.artist(id: artist.id)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}
