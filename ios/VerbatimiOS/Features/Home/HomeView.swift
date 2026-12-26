import SwiftUI

/// 首頁：最近加入、播放清單、最常播放、喜愛的歌曲（順序照 Android）。見 docs/IOS-UI.md「首頁」。
/// 有下載時多一張「已下載」卡片：平常放在播放清單後面，離線時移到最上面（只能播已下載的歌）。
/// 用 ScrollView 而不是 List：有橫向捲動的卡片列；歌曲列因此只有長按選單、沒有滑動動作。
struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    @State private var recent: [Album]?
    @State private var frequent: [Album]?
    @State private var favorites: [Song]?
    @State private var error: String?
    /// 下拉重新整理時自己載入，`.task(id:)` 看到同一個版本就不重抓。
    @State private var loadedRevision: Int?

    var body: some View {
        content
            .navigationTitle("首頁")
            .toolbar {
                if isOffline {
                    ToolbarItem(placement: .topBarTrailing) {
                        // 按鈕的 .tint 只會染玻璃底，紅色要加在圖示上（圖示要是 template 才吃得到前景色）
                        Button { Task { await app.ping() } } label: {
                            Image.toolbar(.cloudSlash).foregroundStyle(Sakura.danger)
                        }
                        .accessibilityLabel("連不上伺服器，點一下重試")
                    }
                    ToolbarSpacer(.fixed, placement: .topBarTrailing)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { nav.showsSettings = true } label: { Image.toolbar(.gear) }
                        .accessibilityLabel("設定")
                }
            }
            .task(id: app.libraryRevision) {
                if loadedRevision != app.libraryRevision { await load() }
            }
    }

    @ViewBuilder private var content: some View {
        let playlists = app.playlists
        let hasDownloads = !app.downloads.collections(serverID: app.servers.currentID).isEmpty
        let isEmpty = recent?.isEmpty != false && frequent?.isEmpty != false && favorites?.isEmpty != false
            && playlists.isEmpty && !hasDownloads
        if isEmpty, recent == nil || error != nil {
            LoadState(loading: error == nil, error: error, emptyTitle: "媒體庫是空的") {
                Task { await load() }
            }
        } else if isEmpty {
            ContentUnavailableView("媒體庫是空的", image: Ph.musicNote.assetName)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.section + Space.cards) {
                    if hasDownloads, isOffline { DownloadsCard().padding(.horizontal, Space.page) }
                    if let recent, !recent.isEmpty { recentSection(recent) }
                    if !playlists.isEmpty { playlistSection(playlists) }
                    if hasDownloads, !isOffline { DownloadsCard().padding(.horizontal, Space.page) }
                    if let frequent, !frequent.isEmpty { frequentSection(frequent) }
                    if let favorites, !favorites.isEmpty { favoritesSection(favorites) }
                }
                .padding(.top, Space.tight * 3)
                .padding(.bottom, Space.section)
            }
            .defaultScrollAnchor(debugScrollAnchor)
            .refreshable { await refresh() }
        }
    }

    // MARK: 區塊

    private func recentSection(_ albums: [Album]) -> some View {
        VStack(alignment: .leading, spacing: Space.cards) {
            SectionHeader(title: "最近加入", meta: "\(albums.count) 張") { nav.showRecentAlbums() }
                .padding(.horizontal, Space.page)
            carousel(albums) { album in
                NavigationLink(value: Route.album(album)) { AlbumCard(album: album, size: Self.card) }
            }
        }
    }

    private func playlistSection(_ playlists: [Playlist]) -> some View {
        VStack(alignment: .leading, spacing: Space.cards) {
            SectionHeader(title: "播放清單", meta: "\(playlists.count) 個") { nav.select(.playlists) }
                .padding(.horizontal, Space.page)
            carousel(playlists) { playlist in
                NavigationLink(value: Route.playlist(playlist)) { PlaylistCard(playlist: playlist, size: Self.card) }
            }
        }
    }

    private func frequentSection(_ albums: [Album]) -> some View {
        VStack(alignment: .leading, spacing: Space.cards) {
            SectionHeader(title: "最常播放")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.inline), count: 2), spacing: Space.inline) {
                ForEach(albums) { album in
                    NavigationLink(value: Route.album(album)) { CompactAlbumCard(album: album) }
                        .buttonStyle(.pressable)
                }
            }
        }
        .padding(.horizontal, Space.page)
    }

    private func favoritesSection(_ songs: [Song]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "喜愛的歌曲", meta: "\(songs.count) 首") { nav.open(.starred) }
                .padding(.bottom, Space.tight * 3)
            ForEach(Array(songs.prefix(5).enumerated()), id: \.element.id) { index, song in
                // 從完整的喜愛清單的這首開始播（和 Android 一樣），不是只播首頁這 5 首
                Button { app.play(songs, startAt: index) } label: { SongRow(song: song).padding(.vertical, 6) }
                    .buttonStyle(.pressable)
                    .songMenu(song)
            }
        }
        .padding(.horizontal, Space.page)
    }

    /// 橫向捲動的卡片列：左右留頁邊，捲動時卡片對齊頁邊停下。
    private func carousel<Item: Identifiable, Card: View>(
        _ items: [Item], @ViewBuilder card: @escaping (Item) -> Card
    ) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Space.cards) {
                ForEach(items) { card($0).buttonStyle(.pressable) }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, Space.page, for: .scrollContent)
    }

    // MARK: 資料

    private static let card: CGFloat = 150

    private var isOffline: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["VERBATIM_DEBUG_HOME_OFFLINE"] != nil { return true }
        #endif
        return app.connection.isOffline
    }

    /// 截圖用（模擬器不能捲動）：VERBATIM_DEBUG_SCROLL=bottom 開在最下面。
    private var debugScrollAnchor: UnitPoint? {
        #if DEBUG
        if ProcessInfo.processInfo.environment["VERBATIM_DEBUG_SCROLL"] == "bottom" { return .bottom }
        #endif
        return nil
    }

    private func refresh() async {
        app.refreshLibrary()
        await load()
    }

    /// 四個區塊各自抓，任何一個失敗只是那一塊不顯示；全部失敗才當作載入失敗。
    private func load() async {
        loadedRevision = app.libraryRevision
        guard let client = app.client else { return }
        error = nil
        async let newest = Self.attempt { try await client.albumList(.newest, size: 15) }
        async let often = Self.attempt { try await client.albumList(.frequent, size: 4) }
        async let starred = Self.attempt { try await client.starred().song ?? [] }
        let (r, f, s) = await (newest, often, starred)
        if Task.isCancelled { return }
        recent = try? r.get()
        frequent = try? f.get()
        favorites = try? s.get()
        if case .failure(let failure) = r, frequent == nil, favorites == nil, app.playlists.isEmpty {
            error = failure.localizedDescription
        }
    }

    private nonisolated static func attempt<T: Sendable>(_ op: @Sendable () async throws -> T) async -> Result<T, any Error> {
        do { return .success(try await op()) } catch { return .failure(error) }
    }
}

/// 首頁「播放清單」的卡片：大小、字級和專輯卡片一樣，副標是首數。
private struct PlaylistCard: View {
    let playlist: Playlist
    let size: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            CoverImage(coverArt: playlist.coverArt, size: size)
                .padding(.bottom, Space.tight * 3)
            Text(playlist.name).font(.vHeadline).foregroundStyle(.primary).lineLimit(1)
            Text(playlist.songCount.map { "\($0) 首" } ?? " ").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(width: size, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// 「最常播放」的小卡片：field 底的圓角卡片、封面 52。Subsonic 的專輯沒有播放次數，副標改放藝人。
private struct CompactAlbumCard: View {
    let album: Album
    private let cover: CGFloat = 52
    private let inset: CGFloat = 6

    var body: some View {
        HStack(spacing: Space.inline) {
            CoverImage(coverArt: album.coverArt, size: cover)
            VStack(alignment: .leading, spacing: Space.tight) {
                Text(album.name).font(.vCallout.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                Text(album.artist ?? " ").font(.vCaption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(inset)
        // 外框圓角＝封面圓角＋內距，兩層同心
        .background(Sakura.field, in: RoundedRectangle(cornerRadius: Radius.cover(cover) + inset))
    }
}
