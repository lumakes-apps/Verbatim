import SwiftUI

struct PlaylistDetailView: View {
    @Environment(AppModel.self) private var model
    let playlistID: String
    @State private var playlist: Playlist?
    @State private var error: String?
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmingDelete = false
    /// 智慧播放清單的規則（Navidrome 原生 API）；一般清單或讀不到時是 nil。
    @State private var smart: NavidromeNativeClient.PlaylistInfo?
    @State private var editingRules = false

    var body: some View {
        LoadingContainer(isLoading: playlist == nil, error: error, retry: { Task { await load() } }) {
            if let playlist {
                let songs = playlist.entry ?? []
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        DetailHeader(
                            coverID: playlist.coverArt, kind: "播放清單", title: playlist.name,
                            meta: ["\(playlist.songCount ?? 0) 首", playlist.duration.map { "\($0 / 60) 分鐘" }, playlist.owner.map { "由 \($0) 建立" }]
                                .compactMap { $0 }.joined(separator: " · "),
                            songs: songs
                        ) {
                            EmptyView()
                        } actions: {
                            DownloadButton(songs: songs, collection: .playlist(id: playlist.id, name: playlist.name), coverArt: playlist.coverArt)
                            if let smart, smart.rules != nil, canEdit(smart) {
                                Button { editingRules = true } label: { Image(systemName: "pencil") }
                                    .buttonStyle(CircleIconButtonStyle())
                                    .help("編輯智慧播放清單")
                            }
                            if playlist.readonly != true {
                                Menu {
                                    Button("重新命名…") {
                                        newName = playlist.name
                                        renaming = true
                                    }
                                    Button("刪除播放清單…", role: .destructive) { confirmingDelete = true }
                                } label: {
                                    Image(systemName: "ellipsis")
                                }
                                .menuStyle(.button)
                                .buttonStyle(CircleIconButtonStyle())
                                .menuIndicator(.hidden)
                                .fixedSize()
                            }
                        }
                        TrackList(
                            songs: songs, showsAlbum: true, showsCover: true,
                            playlistID: playlist.readonly == true ? nil : playlist.id)
                            .padding(.horizontal, 32)
                            .padding(.bottom, 24)
                    }
                }
                .ignoresSafeArea(edges: .top)
            }
        }
        .navigationTitle(playlist?.name ?? "播放清單")
        .task(id: "\(playlistID)-\(model.libraryRevision)") { await load() }
        .alert("重新命名", isPresented: $renaming) {
            TextField("名稱", text: $newName)
            Button("儲存") { if !newName.isEmpty { model.renamePlaylist(playlistID, to: newName) } }
            Button("取消", role: .cancel) {}
        }
        .sheet(isPresented: $editingRules) {
            if let smart, let rules = smart.rules {
                SmartPlaylistEditor(name: smart.name, criteria: rules) { name, criteria in
                    await saveRules(name: name, criteria: criteria)
                }
            }
        }
        .confirmationDialog("刪除「\(playlist?.name ?? "")」？", isPresented: $confirmingDelete) {
            Button("刪除播放清單", role: .destructive) { model.deletePlaylist(playlistID) }
        } message: {
            Text("伺服器上的播放清單會被刪除，歌曲本身不受影響。")
        }
    }

    /// 只有自己的清單、而且不是由資料夾裡 .nsp 檔管理的才能改（改了會在下次掃描被檔案蓋回去）。
    private func canEdit(_ info: NavidromeNativeClient.PlaylistInfo) -> Bool {
        !info.isFileManaged && (info.ownerName == nil || info.ownerName == model.native?.credentials.username)
    }

    private func saveRules(name: String, criteria: SmartCriteria) async -> String? {
        guard let native = model.native else { return "尚未連線" }
        do {
            try await native.updateSmartPlaylist(id: playlistID, name: name, rules: criteria)
        } catch {
            return "儲存失敗：\(error.localizedDescription)"
        }
        // Navidrome 會依新規則重新計算歌曲；重新載入這一頁和側欄（名稱可能改了）
        await load()
        await model.refreshPlaylists()
        return nil
    }

    private func load() async {
        guard let client = model.client else { return }
        error = nil
        do {
            playlist = try await client.playlist(id: playlistID)
            // 唯讀的清單多半是智慧播放清單：另外向原生 API 拿規則；拿不到（非 Navidrome、API 變了）就只顯示歌曲
            if playlist?.readonly == true, let native = model.native {
                smart = try? await native.playlist(id: playlistID)
            } else {
                smart = nil
            }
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

/// 所有播放清單，以卡片格狀排列（跟專輯牆一樣）。
struct PlaylistGridView: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @State private var creating = false
    @State private var newName = ""

    var body: some View {
        let lists = model.playlists
        Group {
            if lists.isEmpty {
                ContentUnavailableView {
                    Label("還沒有播放清單", systemImage: "music.note.list")
                } description: {
                    Text("在歌曲上按右鍵 › 加入播放清單，或從這裡新增")
                } actions: {
                    Button("新增播放清單…") { creating = true }
                    Button("新增智慧播放清單…") { ui.creatingSmartPlaylist = true }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("\(lists.count) 個播放清單").font(.callout).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 200), spacing: 20)], spacing: 24) {
                            ForEach(lists) { list in
                                NavigationLink(value: list) { PlaylistCard(playlist: list) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button("播放") { play(list, shuffled: false) }
                                        Button("隨機播放") { play(list, shuffled: true) }
                                    }
                            }
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
            }
        }
        .navigationTitle("播放清單")
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("新增播放清單…") {
                        newName = ""
                        creating = true
                    }
                    Button("新增智慧播放清單…") { ui.creatingSmartPlaylist = true }
                } label: {
                    Label("新增播放清單", systemImage: "plus")
                }
                .menuIndicator(.hidden)
            }
        }
        .alert("新增播放清單", isPresented: $creating) {
            TextField("名稱", text: $newName)
            Button("建立") { if !newName.isEmpty { model.createPlaylist(name: newName, songs: []) } }
            Button("取消", role: .cancel) {}
        }
        .task(id: model.servers.currentID) { await model.refreshPlaylists() }
    }

    /// 右鍵直接播放：先取得播放清單內容再播。
    private func play(_ list: Playlist, shuffled: Bool) {
        guard let client = model.client else { return }
        Task {
            guard let songs = try? await client.playlist(id: list.id).entry, !songs.isEmpty else { return }
            model.player.play(shuffled ? songs.shuffled() : songs)
        }
    }
}

struct PlaylistCard: View {
    let playlist: Playlist

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CoverArtView(coverID: playlist.coverArt, size: 170, cornerRadius: 8)
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
            Text(playlist.name).font(.callout.weight(.medium)).lineLimit(1)
            Text(
                ["\(playlist.songCount ?? 0) 首", playlist.duration.map { "\($0 / 60) 分鐘" }].compactMap { $0 }
                    .joined(separator: " · ")
            )
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 170)
    }
}
