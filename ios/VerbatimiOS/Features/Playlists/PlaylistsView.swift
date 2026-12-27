import SwiftUI

/// 播放清單分頁的篩選。
enum PlaylistFilter: String, CaseIterable, Identifiable {
    case all, downloaded
    var id: Self { self }
    var title: String {
        switch self {
        case .all: "全部"
        case .downloaded: "已下載"
        }
    }
}

/// 播放清單分頁：喜愛的歌曲、已下載的歌曲（有下載時）固定在最上面＋播放清單（依名稱）；
/// 工具列：篩選（全部／已下載，離線時自動切到已下載）、＋新增。見 docs/IOS-UI.md「播放清單」。
struct PlaylistsView: View {
    @Environment(AppModel.self) private var app
    /// 第一次向伺服器更新完成前，清單是空的不代表「沒有播放清單」。
    @State private var refreshed = false
    @State private var starredCount: Int?
    @State private var creating = false
    @State private var newName = ""
    @State private var filterState = OfflineAwareFilter(PlaylistFilter.all, offline: .downloaded)

    private var filter: PlaylistFilter { filterState.current }

    private var sorted: [Playlist] {
        app.playlists.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 「已下載」篩選：主動下載過的播放清單，依名稱。伺服器的清單裡有的用伺服器的資料（名稱、首數可能改過），
    /// 沒有的（例如離線又還沒抓到清單）用下載紀錄組出來。
    private var downloaded: [Playlist] {
        let byID = Dictionary(app.playlists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return app.downloads.collections(serverID: app.servers.currentID).filter(\.isPlaylist)
            .map { byID[$0.itemID] ?? app.downloads.playlist(for: $0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let serverID = app.servers.currentID
        let downloadedSongCount = app.downloads.songCount(serverID: serverID)
        List {
            NavigationLink(value: Route.starred) {
                HStack(spacing: Space.row - 2) {
                    StarredCover(size: RowSize.coverLarge)
                    VStack(alignment: .leading, spacing: Space.tight) {
                        Text("喜愛的歌曲")
                        if let starredCount {
                            Text("\(starredCount) 首").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(minHeight: RowSize.large - 2 * 8)
            }
            .listRowSeparator(.hidden)

            if downloadedSongCount > 0 {
                NavigationLink(value: Route.downloadedSongs) {
                    HStack(spacing: Space.row - 2) {
                        DownloadedCover(size: RowSize.coverLarge)
                        VStack(alignment: .leading, spacing: Space.tight) {
                            Text("已下載的歌曲")
                            Text("\(downloadedSongCount.formatted()) 首 · \(SettingsView.bytes(app.downloads.totalSize(serverID: serverID)))")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: RowSize.large - 2 * 8)
                }
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("playlists.downloadedSongs")
            }

            switch filter {
            case .all: allPlaylists
            case .downloaded: downloadedPlaylists
            }
        }
        .listStyle(.plain)
        .navigationTitle("播放清單")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Section("篩選") {
                        Picker("篩選", selection: Binding(get: { filter }, set: { filterState.choose($0) })) {
                            ForEach(PlaylistFilter.allCases) { Text($0.title).tag($0) }
                        }
                    }
                } label: {
                    // 有套用篩選（開啟狀態）用 Fill
                    Image.toolbar(filter == .all ? .funnel : .funnelFill)
                }
                .accessibilityLabel("篩選")
                .accessibilityValue(filter.title)
                .accessibilityIdentifier("playlists.filter")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newName = ""
                    creating = true
                } label: {
                    Image.toolbar(.plus)
                }
                .accessibilityLabel("新增播放清單")
            }
        }
        .alert("新增播放清單", isPresented: $creating) {
            TextField("名稱", text: $newName)
            Button("新增") { app.createPlaylist(name: trimmedName) }
                .disabled(trimmedName.isEmpty)
            Button("取消", role: .cancel) {}
        }
        .refreshable { await load() }
        .task(id: app.libraryRevision) { await load() }
        .onChange(of: app.connection.isOffline, initial: true) { _, offline in
            filterState.connectionChanged(offline: offline)
        }
    }

    @ViewBuilder private var allPlaylists: some View {
        sectionHeader("所有播放清單", count: app.playlists.count)
        if !app.playlists.isEmpty {
            ForEach(sorted) { list in
                NavigationLink(value: Route.playlist(list)) { PlaylistRow(playlist: list) }
                    .accessibilityIdentifier("playlists.row")
            }
        } else if refreshed {
            emptyNote("伺服器上還沒有播放清單", "按右上角的＋新增一個。")
        } else {
            ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
        }
    }

    @ViewBuilder private var downloadedPlaylists: some View {
        let lists = downloaded
        sectionHeader("已下載的播放清單", count: lists.count)
        if lists.isEmpty {
            emptyNote("還沒有下載的播放清單", "在播放清單頁按右上角的下載鈕，沒有網路時也能播放。")
        } else {
            ForEach(lists) { list in
                NavigationLink(value: Route.playlist(list)) { PlaylistRow(playlist: list) }
                    .accessibilityIdentifier("playlists.row")
            }
        }
    }

    /// 區塊標題當一般的列：plain List 的 section header 會黏在頂端、字被系統改成灰色
    private func sectionHeader(_ title: String, count: Int) -> some View {
        SectionHeader(title: title, meta: count == 0 ? nil : "\(count) 個")
            .listRowInsets(EdgeInsets(top: Space.section, leading: Space.page, bottom: Space.tight * 2, trailing: Space.page))
            .listRowSeparator(.hidden)
    }

    private func emptyNote(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            Text(title)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(.vertical, Space.inline)
        .listRowSeparator(.hidden)
    }

    private var trimmedName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func load() async {
        await app.refreshPlaylists()
        refreshed = true
        // 喜愛的首數要另外問伺服器；拿不到（離線）就不顯示，不擋住清單
        if let client = app.client, let starred = try? await client.starred() {
            starredCount = starred.song?.count ?? 0
        }
    }
}
