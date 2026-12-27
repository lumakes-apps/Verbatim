import SwiftUI

/// 任何分頁都能推進去的子頁面。用 `NavigationLink(value: Route.album(album))` 或 `navigator.open(.album(album))`。
enum Route: Hashable {
    case album(Album)
    /// 只有 id 和名稱（從歌曲、專輯跳過去時拿不到完整的 Artist）；藝人頁自己載入。
    case artist(id: String, name: String)
    case playlist(Playlist)
    /// 喜愛的歌曲
    case starred
    /// 已下載（離線下載的管理頁）
    case downloads
    /// 已下載的歌曲（所有已下載的歌，不分專輯、清單）
    case downloadedSongs
    /// 一組下載的詳情（每首的狀態、重試、暫停、停止、移除）；key 是 `DownloadCollection.key`，伺服器是目前這台。
    case downloadDetail(key: String)
}

enum AppTab: String, Hashable {
    case home, albums, artists, playlists, search
}

/// 專輯分頁的排序。首頁「最近加入」的箭頭會切到專輯分頁並改成 `.newest`（見 `Navigator.showRecentAlbums()`）。
enum AlbumSort: String, CaseIterable, Identifiable {
    case name, artist, newest
    var id: Self { self }
    var title: String {
        switch self {
        case .name: "依名稱"
        case .artist: "依藝人"
        case .newest: "最近加入"
        }
    }
}

/// 導覽狀態：目前分頁、每個分頁自己的堆疊、正在播放與設定是否打開。
/// 放在 environment，任何畫面（包括正在播放、長按選單）都能 `open(_:)` 跳到某一頁。
@MainActor @Observable
final class Navigator {
    var tab: AppTab
    var paths: [AppTab: [Route]] = [:]
    var showsNowPlaying = false
    var showsSettings = false
    /// 專輯分頁要切換的排序（首頁「最近加入」用）；專輯分頁讀到後清成 nil。
    var albumSortRequest: AlbumSort?

    init(tab: AppTab = .home) {
        self.tab = tab
    }

    /// 分頁列點選：點目前的分頁回到最上層（和 Android、iOS 一樣）。
    func select(_ tab: AppTab) {
        if tab == self.tab {
            paths[tab] = []
        } else {
            self.tab = tab
        }
    }

    /// 在目前分頁推進一頁；從正在播放或設定呼叫時先關掉它們。
    func open(_ route: Route) {
        showsNowPlaying = false
        showsSettings = false
        paths[tab, default: []].append(route)
    }

    /// 只有專輯 id 時（歌曲的「前往專輯」）：先載入專輯再推進去。載入失敗就不動。
    func openAlbum(id: String, using client: SubsonicClient?) async {
        guard let album = try? await client?.album(id: id) else { return }
        open(.album(album))
    }

    func showRecentAlbums() {
        albumSortRequest = .newest
        tab = .albums
        paths[.albums] = []
    }

    func path(_ tab: AppTab) -> Binding<[Route]> {
        Binding(get: { self.paths[tab] ?? [] }, set: { self.paths[tab] = $0 })
    }
}

extension View {
    /// 註冊所有子頁面。每個分頁的 NavigationStack 根畫面都要加。
    func routeDestinations() -> some View {
        navigationDestination(for: Route.self) { route in
            switch route {
            case .album(let album): AlbumDetailView(album: album)
            case .artist(let id, let name): ArtistDetailView(artistID: id, name: name)
            case .playlist(let playlist): PlaylistDetailView(playlist: playlist)
            case .starred: StarredSongsView()
            case .downloads: DownloadsView()
            case .downloadedSongs: DownloadedSongsView()
            case .downloadDetail(let key): DownloadDetailView(key: key)
            }
        }
    }
}
