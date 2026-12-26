import SwiftUI

struct PlaylistDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    let playlistID: String
    @State private var playlist: Playlist?
    @State private var error: String?
    @State private var editingPlaylist = false
    /// 智慧播放清單的規則（Navidrome 原生 API）；一般清單或讀不到時是 nil。
    @State private var smart: NavidromeNativeClient.PlaylistInfo?
    @State private var editingRules = false
    @State private var uploadingCover = false
    @State private var coverError: String?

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
                            songs: songs,
                            coverEditing: coverEditing(playlist)
                        ) {
                            EmptyView()
                        } actions: {
                            DownloadButton(songs: songs, collection: .playlist(id: playlist.id, name: playlist.name), coverArt: playlist.coverArt)
                            // 編輯：智慧清單開規則編輯器（含名稱、封面），一般清單開名稱＋封面
                            if let smart, smart.rules != nil, canEdit(smart) {
                                Button { editingRules = true } label: { Image(ph: .pencilSimple) }
                                    .buttonStyle(CircleIconButtonStyle())
                                    .help("編輯智慧播放清單（規則、名稱、封面）")
                            } else if playlist.readonly != true {
                                Button { editingPlaylist = true } label: { Image(ph: .pencilSimple) }
                                    .buttonStyle(CircleIconButtonStyle())
                                    .help("編輯播放清單（名稱、封面）")
                            }
                        }
                        TrackList(
                            songs: songs, showsAlbum: true, showsCover: true,
                            playlistID: playlist.readonly == true ? nil : playlist.id)
                            .padding(.horizontal, Space.page)
                            .padding(.bottom, 24)
                    }
                }
                .ignoresSafeArea(edges: .top)
            }
        }
        .navigationTitle(playlist?.name ?? "播放清單")
        // 播放清單內容改了（加入、移除、改名）只重新載入這一頁；load 不會清空畫面，捲動位置保留
        .task(id: "\(playlistID)-\(model.libraryRevision)-\(model.playlistRevision)") { await load() }
        .sheet(isPresented: $editingPlaylist) {
            if let playlist {
                PlaylistEditor(
                    name: playlist.name, cover: coverInfo(playlist),
                    save: { name, cover in await saveRegular(name: name, oldName: playlist.name, cover: cover) },
                    delete: { await deletePlaylist() })
            }
        }
        .alert("無法更換封面", isPresented: Binding(get: { coverError != nil }, set: { if !$0 { coverError = nil } })) {
            Button("好") { coverError = nil }
        } message: {
            Text(coverError ?? "")
        }
        .sheet(isPresented: $editingRules) {
            if let smart, let rules = smart.rules {
                SmartPlaylistEditor(
                    name: smart.name, criteria: rules, cover: playlist.flatMap(coverInfo),
                    save: { name, criteria, cover in await saveRules(name: name, criteria: criteria, cover: cover) },
                    delete: { await deletePlaylist() })
            }
        }
    }

    /// 能換封面：自己的清單（一般清單看 Subsonic 的 readonly；智慧清單看原生 API 的擁有者），而且是 Navidrome。
    private func coverEditing(_ playlist: Playlist) -> CoverEditing? {
        guard let info = smart else { return nil }
        let writable = playlist.readonly != true || (info.rules != nil && canEdit(info))
        guard writable else { return nil }
        return CoverEditing(
            isBusy: uploadingCover, canRemove: info.hasUploadedImage,
            pick: { url in Task { await uploadCover(url) } },
            remove: { Task { await removeCover() } })
    }

    private func uploadCover(_ url: URL) async { await changeCover(.upload(url)) }
    private func removeCover() async { await changeCover(.remove) }

    private func changeCover(_ change: CoverChange) async {
        uploadingCover = true
        defer { uploadingCover = false }
        do {
            try await model.applyPlaylistCover(change, playlistID: playlistID)
            await load()
            await model.refreshPlaylists()
        } catch {
            coverError = CoverUpload.message(for: error)
        }
    }

    /// 只有自己的清單、而且不是由資料夾裡 .nsp 檔管理的才能改（改了會在下次掃描被檔案蓋回去）。
    private func canEdit(_ info: NavidromeNativeClient.PlaylistInfo) -> Bool {
        !info.isFileManaged && (info.ownerName == nil || info.ownerName == model.native?.credentials.username)
    }

    private func deletePlaylist() async -> String? {
        guard let client = model.client else { return "尚未連線" }
        do { try await client.deletePlaylist(id: playlistID) } catch {
            return "刪除失敗：\(error.localizedDescription)"
        }
        await model.refreshPlaylists()
        ui.deletedPlaylistID = playlistID  // 主視窗離開這一頁
        return nil
    }

    /// 編輯視窗的封面欄：只有 Navidrome（拿得到原生 API 資料）才顯示。
    private func coverInfo(_ playlist: Playlist) -> (id: String?, hasUploaded: Bool)? {
        guard let smart else { return nil }
        return (playlist.coverArt, smart.hasUploadedImage)
    }

    private func saveRegular(name: String, oldName: String, cover: CoverChange?) async -> String? {
        if name != oldName {
            guard let client = model.client else { return "尚未連線" }
            do { try await client.updatePlaylist(id: playlistID, name: name) } catch {
                return "改名失敗：\(error.localizedDescription)"
            }
        }
        if let cover {
            do { try await model.applyPlaylistCover(cover, playlistID: playlistID) } catch {
                return CoverUpload.message(for: error)
            }
        }
        await load()
        await model.refreshPlaylists()
        return nil
    }

    private func saveRules(name: String, criteria: SmartCriteria, cover: CoverChange?) async -> String? {
        guard let native = model.native else { return "尚未連線" }
        do {
            try await native.updateSmartPlaylist(id: playlistID, name: name, rules: criteria)
        } catch {
            return "儲存失敗：\(error.localizedDescription)"
        }
        if let cover {
            do { try await model.applyPlaylistCover(cover, playlistID: playlistID) } catch {
                // 規則已經存好了，只有封面失敗
                await load()
                return "規則已儲存，但封面沒有更新：\(CoverUpload.message(for: error))"
            }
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
            // 原生 API 的資料：智慧播放清單的規則、是否有自訂封面。拿不到（非 Navidrome、API 變了）就只顯示歌曲
            if let native = model.native {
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
                        ContentUnavailableView("還沒有喜愛的項目", image: PhosphorName.heartLight.asset, description: Text("在歌曲旁點 ♡ 加星號"))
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
                    Label("還沒有播放清單", ph: .playlist)
                } description: {
                    Text("在歌曲上按右鍵 › 加入播放清單，或從這裡新增")
                } actions: {
                    Button("新增播放清單…") { creating = true }
                    Button("新增智慧播放清單…") { ui.creatingSmartPlaylist = true }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("\(lists.count) 個播放清單").font(TypeRole.callout.font).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 200), spacing: 20)], alignment: .leading, spacing: 24) {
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
                    .padding(.horizontal, Space.page)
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
                    // 工具列的選單交給 AppKit 畫，用名稱指定的自訂符號會不見，跟側邊欄一樣先轉成 NSImage。
                    Label { Text("新增播放清單") } icon: { Image(sidebar: .plus) }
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
            if shuffled { model.player.playShuffled(songs) } else { model.player.playInOrder(songs) }
        }
    }
}

struct PlaylistCard: View {
    let playlist: Playlist

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CoverArtView(coverID: playlist.coverArt, size: 170)
                .elevation(.fine)
            Text(playlist.name).font(TypeRole.body.font.weight(.medium)).lineLimit(1)
            Text(
                ["\(playlist.songCount ?? 0) 首", playlist.duration.map { "\($0 / 60) 分鐘" }].compactMap { $0 }
                    .joined(separator: " · ")
            )
            .font(TypeRole.caption.font).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 170)
    }
}
