import SwiftUI

/// 主視窗：原生玻璃側欄＋內容區；內容區底部是浮動玻璃播放列（內容會捲到它後面），
/// 「正在播放」以全畫面疊在最上層。
struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var ui = UIState()
    @State private var selection: SidebarSelection? = .library(.albums)
    @State private var path = NavigationPath()
    @State private var searchText = ""
    @State private var searchSubmission = 0

    var body: some View {
        @Bindable var model = model
        ZStack {
            NavigationSplitView {
                Sidebar(selection: $selection)
            } detail: {
                // macOS 的 NavigationStack 會把推入的頁面放在自己的 AppKit 圖層，蓋過兄弟 view；
                // 所以播放列改成「每一頁各自掛一份」（根頁面＋每個推入頁），狀態都來自同一個 player
                NavigationStack(path: $path) {
                    content
                        // 空狀態頁（只有一段提示）也要撐滿整個內容區，否則底色只畫一小塊
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .withPlayerBar()
                        .navigationDestination(for: Album.self) { AlbumDetailView(album: $0).withPlayerBar() }
                        .navigationDestination(for: Artist.self) { ArtistDetailView(artist: $0).withPlayerBar() }
                        .navigationDestination(for: Playlist.self) {
                            PlaylistDetailView(playlistID: $0.id).withPlayerBar()
                        }
                }
                .background(Sakura.background)
            }
            .searchable(text: $searchText, placement: .sidebar, prompt: "搜尋")
            .onSubmit(of: .search) { searchSubmission += 1 }
            // 正在播放是全畫面：把視窗工具列（側欄按鈕、頁面標題）藏起來，只留紅綠燈
            .toolbarVisibility(ui.showsNowPlaying ? .hidden : .automatic, for: .windowToolbar)

            if ui.showsNowPlaying {
                NowPlayingView()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .environment(ui)
        .tint(Sakura.accent)
        .onChange(of: selection) { path = NavigationPath() }
        .onChange(of: searchText) { path = NavigationPath() }
        .onChange(of: model.player.current == nil) { _, isEmpty in if isEmpty { ui.closeNowPlaying() } }
        .onChange(of: ui.deletedPlaylistID) { _, id in
            guard let id else { return }
            if selection == .playlist(id) {
                selection = .library(.playlists)
            } else if !path.isEmpty {
                path.removeLast()
            }
            ui.deletedPlaylistID = nil
        }
        .onChange(of: ui.pendingDestination) { _, destination in
            guard let destination else { return }
            searchText = ""
            // 不要讓推入頁面跟著「收起正在播放」的動畫一起跑：兩段轉場疊在一起時，上一頁可能留在畫面上
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                switch destination {
                case .album(let id, let name):
                    path.append(
                        Album(
                            id: id, name: name, artist: nil, artistId: nil, coverArt: nil, songCount: nil,
                            duration: nil, year: nil, genre: nil, starred: nil, song: nil))
                case .artist(let id, let name):
                    path.append(Artist(id: id, name: name, albumCount: nil, coverArt: nil, album: nil))
                }
            }
            ui.pendingDestination = nil
        }
        .sheet(isPresented: $ui.creatingSmartPlaylist) {
            SmartPlaylistEditor(name: "", criteria: .starter, isNew: true, cover: (nil, false)) { name, criteria, cover in
                await createSmartPlaylist(name: name, criteria: criteria, cover: cover)
            }
        }
        .sheet(isPresented: $model.showsLogin) {
            LoginView(canCancel: model.servers.current != nil)
        }
    }

    /// 建立後切到新清單。
    private func createSmartPlaylist(name: String, criteria: SmartCriteria, cover: CoverChange?) async -> String? {
        guard let native = model.native else { return "尚未連線" }
        do {
            let id = try await native.createSmartPlaylist(name: name, rules: criteria)
            // 清單已建立；封面失敗不算建立失敗，只是沒有封面
            if let cover { try? await model.applyPlaylistCover(cover, playlistID: id) }
            await model.refreshPlaylists()
            selection = .playlist(id)
            return nil
        } catch {
            return "建立失敗：\(error.localizedDescription)"
        }
    }

    @ViewBuilder private var content: some View {
        if model.client == nil {
            ContentUnavailableView("尚未連線到 Navidrome", image: PhosphorName.hardDrivesLight.asset, description: Text("請先登入伺服器"))
        } else if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            SearchResultsView(query: searchText, submission: searchSubmission).id(searchText)
        } else {
            switch selection ?? .library(.albums) {
            case .library(.recentlyAdded): RecentSongsView()
            case .library(.albums): AlphabeticalAlbumsView()
            case .library(.artists): ArtistListView()
            case .library(.songs): SongListView()
            case .library(.starred): StarredView()
            case .library(.playlists): PlaylistGridView()
            case .library(.downloads): DownloadsView()
            case .playlist(let id): PlaylistDetailView(playlistID: id)
            }
        }
    }
}

enum SidebarSelection: Hashable {
    case library(SidebarItem)
    case playlist(String)
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @Binding var selection: SidebarSelection?
    @State private var creatingPlaylist = false
    /// 播放清單很多時可以把側欄這區收起來（記住狀態）。
    @AppStorage("sidebar.playlistsExpanded") private var playlistsExpanded = true
    @State private var newName = ""

    var body: some View {
        List(selection: $selection) {
            Section("資料庫") {
                ForEach(SidebarItem.library) { item in
                    Label { Text(item.title) } icon: { Image(sidebar: selection == .library(item) ? item.symbol.filled : item.symbol) }
                        .tag(SidebarSelection.library(item))
                }
            }
            // 收合箭頭自己畫、一直顯示：系統的箭頭滑過才出現，會把「＋」擠得左右跳
            Section {
                if playlistsExpanded {
                    ForEach(model.playlists) { list in
                        Label {
                            Text(list.name)
                        } icon: {
                            PlaylistThumbnail(coverID: list.coverArt)
                        }
                        .tag(SidebarSelection.playlist(list.id))
                    }
                }
            } header: {
                HStack(spacing: 4) {
                    Button {
                        withAnimation(.snappy(duration: 0.2)) { playlistsExpanded.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text("播放清單")
                            Image(ph: .caretRight)
                                .font(.system(size: IconSize.inline))
                                .foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(playlistsExpanded ? 90 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(playlistsExpanded ? "收起播放清單" : "展開播放清單")
                    Spacer()
                    Menu {
                        Button("新增播放清單…") {
                            newName = ""
                            creatingPlaylist = true
                        }
                        Button("新增智慧播放清單…") { ui.creatingSmartPlaylist = true }
                    } label: {
                        Image(ph: .plusBold)
                            .font(.system(size: IconSize.inline))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .padding(.trailing, 4) // scale-ok：跟下方列表的右緣對齊
                    .help("新增播放清單")
                }
            }
        }
        .alert("新增播放清單", isPresented: $creatingPlaylist) {
            TextField("名稱", text: $newName)
            Button("建立") { if !newName.isEmpty { model.createPlaylist(name: newName, songs: []) } }
            Button("取消", role: .cancel) {}
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 220)
        // 卡片有自己的玻璃底，清單捲到下面會被模糊，不會直接透出文字
        .safeAreaInset(edge: .bottom, spacing: 6) { ServerMenu().padding(.horizontal, 10).padding(.bottom, 10) }
    }
}

/// 側欄播放清單的小封面（同 Apple Music）：每個清單一眼就分得出來；沒有封面時才用預設圖示。
struct PlaylistThumbnail: View {
    let coverID: String?

    var body: some View {
        CachedImage(coverID: coverID, pixels: 120) { image in
            image.resizable().aspectRatio(contentMode: .fill)
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.primary.opacity(0.08)))
        } placeholder: {
            Image(sidebar: .playlist)
        }
    }
}

/// 側欄底部：目前伺服器、連線狀態、切換／新增伺服器。
struct ServerMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            ForEach(model.servers.profiles) { profile in
                Button {
                    model.switchServer(profile.id)
                } label: {
                    if profile.id == model.servers.currentID {
                        Label(profile.name, ph: .check)
                    } else {
                        Text(profile.name)
                    }
                }
            }
            Divider()
            Button("立即同步") { model.syncNow() }
                .disabled(model.client == nil || model.isSyncing)
            clearCacheMenu
            Divider()
            Button("新增伺服器…") { model.showsLogin = true }
            if let current = model.servers.current {
                Button("移除「\(current.name)」", role: .destructive) { model.removeServer(current.id) }
            }
        } label: {
            // 設計稿：伺服器名稱＋右側狀態燈，下一行是連線狀態；整塊是一張圓角卡片
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(model.servers.current?.name ?? "未登入").font(TypeRole.body.font.weight(.semibold))
                    Circle().fill(statusColor).frame(width: 7, height: 7)
                    Spacer(minLength: 0)
                    if model.isSyncing {
                        ProgressView().controlSize(.mini)
                    }
                    Image(ph: .caretUpDownBold).font(.system(size: IconSize.inline))
                        .foregroundStyle(.tertiary)
                }
                Text(model.isSyncing ? "同步中…" : statusText).font(TypeRole.caption.font).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular.tint(Sakura.glassTint), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help("切換或新增伺服器")
        // 選單打開前（滑鼠移上卡片時）先算好各項快取大小
        .onHover { if $0 { model.refreshCacheUsage() } }
    }

    /// 清除快取：圖片可分類清；媒體庫資料清掉後會立刻重新同步。已下載的歌曲不在這裡（到「已下載」頁管理）。
    private var clearCacheMenu: some View {
        Menu("清除快取") {
            ForEach([ImageKind.artist, .album, .song, .playlist], id: \.self) { kind in
                cacheButton(kind.title, .images(kind))
            }
            Divider()
            cacheButton("所有圖片", .allImages)
            Divider()
            cacheButton("媒體庫資料（並重新同步）", .library)
            cacheButton("串流暫存音檔", .streamedAudio)
        }
    }

    private func cacheButton(_ title: String, _ item: AppModel.CacheItem) -> some View {
        let bytes = model.cacheUsage[item]
        return Button {
            model.clearCache(item)
        } label: {
            if let bytes {
                Text("\(title)　\(bytes.formatted(.byteCount(style: .file)))")
            } else {
                Text(title)
            }
        }
        .disabled(bytes == 0)
    }

    private var statusColor: Color {
        switch model.connection {
        case .connected: Sakura.success
        case .connecting: Sakura.warning
        case .failed: Sakura.danger
        case .noServer: .gray
        }
    }

    private var statusText: String {
        switch model.connection {
        case .connected(let info): "Navidrome \(info.serverVersion?.split(separator: " ").first ?? "")"
        case .connecting: "連線中…"
        case .failed(let message): message
        case .noServer: "點這裡新增伺服器"
        }
    }
}

enum SidebarItem: String, Identifiable, Hashable {
    case recentlyAdded, artists, albums, songs, playlists, starred, downloads

    static let library: [SidebarItem] = [.recentlyAdded, .artists, .albums, .songs, .playlists, .starred, .downloads]
    var id: String { rawValue }

    var title: String {
        switch self {
        case .recentlyAdded: "最近加入"
        case .artists: "藝人"
        case .albums: "專輯"
        case .songs: "歌曲"
        case .playlists: "播放清單"
        case .starred: "喜愛"
        case .downloads: "已下載"
        }
    }

    var symbol: PhosphorName {
        switch self {
        case .recentlyAdded: .clock
        case .artists: .microphoneStage
        case .albums: .disc
        case .songs: .musicNote
        case .playlists: .playlist
        case .starred: .heart
        case .downloads: .checkCircle
        }
    }
}

extension View {
    /// 頁面底部的浮動播放列：內容可以捲到它後面，捲到底時最後一列會停在播放列上方。
    /// 每一頁都自帶不透明底色：推入的頁面若是透明，底下的上一頁會透出來（從正在播放跳到專輯／藝人時特別明顯）。
    func withPlayerBar() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            FloatingPlayerBar().padding(.top, 10).padding(.bottom, 14)
        }
        .background(Sakura.background.ignoresSafeArea())
    }
}
