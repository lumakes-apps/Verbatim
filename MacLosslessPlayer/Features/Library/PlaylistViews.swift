import SwiftUI

struct PlaylistDetailView: View {
    @Environment(AppModel.self) private var model
    let playlistID: String
    @State private var playlist: Playlist?
    @State private var error: String?
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmingDelete = false

    var body: some View {
        LoadingContainer(isLoading: playlist == nil, error: error, retry: { Task { await load() } }) {
            if let playlist {
                VStack(alignment: .leading, spacing: 0) {
                    header(playlist)
                    SongTable(songs: playlist.entry ?? [], playlistID: playlist.readonly == true ? nil : playlist.id)
                }
            }
        }
        .navigationTitle(playlist?.name ?? "播放清單")
        .task(id: "\(playlistID)-\(model.libraryRevision)") { await load() }
        .alert("重新命名", isPresented: $renaming) {
            TextField("名稱", text: $newName)
            Button("儲存") { if !newName.isEmpty { model.renamePlaylist(playlistID, to: newName) } }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("刪除「\(playlist?.name ?? "")」？", isPresented: $confirmingDelete) {
            Button("刪除播放清單", role: .destructive) { model.deletePlaylist(playlistID) }
        } message: {
            Text("伺服器上的播放清單會被刪除，歌曲本身不受影響。")
        }
    }

    private func header(_ p: Playlist) -> some View {
        HStack(alignment: .bottom, spacing: 20) {
            CoverArtView(coverID: p.coverArt, size: 160, cornerRadius: 10)
            VStack(alignment: .leading, spacing: 6) {
                Text(p.name).font(.largeTitle.weight(.bold)).lineLimit(2)
                Text(
                    ["\(p.songCount ?? 0) 首", p.duration.map { formatDuration($0) }, p.owner.map { "由 \($0) 建立" }]
                        .compactMap { $0 }.joined(separator: " · ")
                )
                .font(.callout).foregroundStyle(.secondary)
                HStack {
                    Button {
                        model.player.play(p.entry ?? [])
                    } label: {
                        Label("播放", systemImage: "play.fill").frame(minWidth: 70)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled((p.entry ?? []).isEmpty)
                    Button {
                        model.player.play((p.entry ?? []).shuffled())
                    } label: {
                        Label("隨機播放", systemImage: "shuffle")
                    }
                    .disabled((p.entry ?? []).isEmpty)
                    DownloadButton(songs: p.entry ?? [], collection: .playlist(id: p.id, name: p.name), coverArt: p.coverArt)
                    if p.readonly != true {
                        Menu {
                            Button("重新命名…") {
                                newName = p.name
                                renaming = true
                            }
                            Button("刪除播放清單…", role: .destructive) { confirmingDelete = true }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                }
                .padding(.top, 6)
            }
            Spacer()
        }
        .padding(20)
    }

    private func load() async {
        guard let client = model.client else { return }
        error = nil
        do {
            playlist = try await client.playlist(id: playlistID)
        } catch is CancellationError {
        } catch SubsonicError.api(let e) where e.code == 70 {
            playlist = nil
            error = "這個播放清單已被刪除"
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// 加了星號的歌曲與專輯（getStarred2）。
struct StarredView: View {
    @Environment(AppModel.self) private var model
    @State private var starred: Starred?
    @State private var error: String?

    var body: some View {
        LoadingContainer(isLoading: starred == nil, error: error, retry: { Task { await load() } }) {
            if let starred {
                VStack(alignment: .leading, spacing: 0) {
                    if let albums = starred.album, !albums.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 20) {
                                ForEach(albums) { album in
                                    NavigationLink(value: album) { AlbumCard(album: album) }.buttonStyle(.plain)
                                }
                            }
                            .padding(20)
                        }
                        .frame(height: 250)
                    }
                    if let songs = starred.song, !songs.isEmpty {
                        SongTable(songs: songs)
                    } else if (starred.album ?? []).isEmpty {
                        ContentUnavailableView("還沒有喜愛的項目", systemImage: "heart", description: Text("在歌曲旁點 ♡ 加星號"))
                    }
                }
            }
        }
        .navigationTitle("喜愛")
        .task(id: "\(model.servers.currentID?.uuidString ?? "")-\(model.libraryRevision)") { await load() }
    }

    private func load() async {
        guard let client = model.client else { return }
        error = nil
        do {
            starred = try await client.starred()
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}
