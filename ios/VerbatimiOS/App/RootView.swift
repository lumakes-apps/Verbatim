import SwiftUI

/// App 外殼：四個分頁＋搜尋分頁、分頁列上方的迷你播放器、全螢幕的正在播放、設定 sheet。
/// 還沒有伺服器時整個畫面是登入。
struct RootView: View {
    @Environment(AppModel.self) private var app
    @State private var nav = Navigator(tab: DebugLaunch.tab.flatMap(AppTab.init(rawValue:)) ?? .home)
    @Namespace private var playerTransition

    var body: some View {
        Group {
            if let mode = DebugLaunch.widgets {
                WidgetGallery(mode: mode)
            } else if app.servers.current == nil {
                NavigationStack { LoginView() }
            } else {
                tabs
            }
        }
        .environment(nav)
        .task { debugLaunch() }
        .onOpenURL { openURL($0) }
    }

    private var tabs: some View {
        @Bindable var nav = nav
        return TabView(selection: Binding(get: { nav.tab }, set: { nav.select($0) })) {
            Tab("首頁", image: tabIcon(.home, .house, .houseFill), value: AppTab.home) {
                stack(.home) { HomeView() }
            }
            Tab("專輯", image: tabIcon(.albums, .disc, .discFill), value: AppTab.albums) {
                stack(.albums) { AlbumsView() }
            }
            Tab("藝人", image: tabIcon(.artists, .microphoneStage, .microphoneStageFill), value: AppTab.artists) {
                stack(.artists) { ArtistsView() }
            }
            Tab("播放清單", image: tabIcon(.playlists, .playlist, .playlistFill), value: AppTab.playlists) {
                stack(.playlists) { PlaylistsView() }
            }
            Tab("搜尋", image: Ph.magnifyingGlass.assetName, value: AppTab.search, role: .search) {
                stack(.search) { SearchView() }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory(isEnabled: app.player.current != nil) {
            MiniPlayer()
                .matchedTransitionSource(id: "player", in: playerTransition)
        }
        .fullScreenCover(isPresented: $nav.showsNowPlaying) {
            NowPlayingView()
                .navigationTransition(.zoom(sourceID: "player", in: playerTransition))
        }
        .sheet(isPresented: $nav.showsSettings) {
            SettingsView()
        }
    }

    /// verbatim://now-playing（點小工具）：展開正在播放。App 剛被打開時佇列還沒從伺服器還原，等一下（最多 10 秒）。
    private func openURL(_ url: URL) {
        guard url.scheme == "verbatim", url.host() == "now-playing" else { return }
        Task {
            for _ in 0..<50 {
                if app.player.current != nil {
                    nav.showsSettings = false
                    nav.showsNowPlaying = true
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    /// 選中的分頁用 Fill（Android 的規則）。
    private func tabIcon(_ tab: AppTab, _ normal: Ph, _ selected: Ph) -> String {
        (nav.tab == tab ? selected : normal).assetName
    }

    private func stack<Content: View>(_ tab: AppTab, @ViewBuilder root: () -> Content) -> some View {
        NavigationStack(path: nav.path(tab)) {
            root().routeDestinations()
        }
    }

    /// Debug 啟動參數：打開設定、正在播放、推進第一個項目（見 DebugLaunch）。
    private func debugLaunch() {
        #if DEBUG
        if DebugLaunch.tab == "diagnostics" || DebugLaunch.settings != nil { nav.showsSettings = true }
        if DebugLaunch.nowPlaying != nil {
            Task {
                while app.player.current == nil { try? await Task.sleep(for: .milliseconds(300)) }
                nav.showsNowPlaying = true
            }
        }
        if let push = DebugLaunch.push {
            Task {
                while app.client == nil { try? await Task.sleep(for: .milliseconds(300)) }
                guard let client = app.client else { return }
                switch push {
                case "starred": nav.open(.starred)
                case "downloads": nav.open(.downloads)
                case "downloaded-songs": nav.open(.downloadedSongs)
                case "album", "small-album":
                    // small-album：最近加入裡最短、至少兩首的一張（下載的 UI 測試用，demo 伺服器上約 20 MB）
                    let albums = (try? await client.albumList(.newest, size: push == "album" ? 1 : 30)) ?? []
                    let album =
                        push == "album"
                        ? albums.first
                        : albums.filter { ($0.songCount ?? 0) >= 2 }.min { ($0.duration ?? .max) < ($1.duration ?? .max) }
                    guard let album else { break }
                    nav.open(.album(album))
                    // VERBATIM_DEBUG_DOWNLOAD：馬上下載這張（截下載中、已下載的畫面）
                    if DebugLaunch.download, let songs = try? await client.album(id: album.id).song {
                        app.download(songs, as: .album(id: album.id, name: album.name), coverArt: album.coverArt)
                    }
                case "artist":
                    if let artist = try? await client.allArtists().first(where: { ($0.albumCount ?? 0) > 1 }) {
                        nav.open(.artist(id: artist.id, name: artist.name))
                    }
                case "playlist":
                    if let list = try? await client.playlists().first { nav.open(.playlist(list)) }
                default: break
                }
            }
        }
        if let mode = DebugLaunch.downloadStates {
            Task {
                while app.client == nil { try? await Task.sleep(for: .milliseconds(300)) }
                guard let client = app.client, let serverID = app.servers.currentID else { return }
                // 假資料用 demo 上真的專輯（有封面）：一張至少 12 首的放各種狀態，一張至少 4 首的整組熔斷暫停；
                // 再加一個 3–15 首的播放清單整組已下載（demo 的清單是大家建的，找不到就沒有這組）。demo 偶爾逾時，每個請求最多試三次
                let albums = await Self.retrying { try await client.albumList(.newest, size: 60) } ?? []
                guard let big = albums.first(where: { ($0.songCount ?? 0) >= 12 }),
                    let small = albums.first(where: { $0.id != big.id && (4...10).contains($0.songCount ?? 0) }),
                    let bigSongs = await Self.retrying({ try await client.album(id: big.id).song }) ?? nil,
                    let smallSongs = await Self.retrying({ try await client.album(id: small.id).song }) ?? nil
                else { return }
                var groups: [(songs: [Song], collection: DownloadCollection, coverArt: String?)] = [
                    (bigSongs, .album(id: big.id, name: big.name), big.coverArt),
                    (smallSongs, .album(id: small.id, name: small.name), small.coverArt),
                ]
                if let list = await Self.retrying({ try await client.playlists() })?
                    .first(where: { (3...15).contains($0.songCount ?? 0) }),
                    let songs = await Self.retrying({ try await client.playlist(id: list.id).entry }) ?? nil, !songs.isEmpty
                {
                    groups.append((songs, .playlist(id: list.id, name: list.name), list.coverArt))
                }
                app.downloads.installDebugStates(groups, client: client, serverID: serverID)
                switch mode {
                case "detail":
                    nav.open(.downloads)
                    nav.open(.downloadDetail(key: DownloadCollection.album(id: big.id, name: big.name).key))
                case "album": nav.open(.album(big))
                case "none": break
                default: nav.open(.downloads)
                }
            }
        }
        #endif
    }

    #if DEBUG
    /// Debug 假資料向 demo 伺服器要資料：偶爾逾時，最多試三次。
    private static func retrying<T>(_ op: () async throws -> T) async -> T? {
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(1)) }
            if let value = try? await op() { return value }
        }
        return nil
    }
    #endif
}
