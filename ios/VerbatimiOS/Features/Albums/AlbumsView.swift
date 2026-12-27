import SwiftUI

/// 專輯分頁：兩欄格子；排序（依名稱／依藝人／最近加入）、篩選（全部／喜愛／已下載，離線時自動切到已下載）；
/// 依名稱、依藝人時分 A–Z 段（標題固定在上緣），超過 20 張時右側有字母索引。見 docs/IOS-UI.md「專輯」。
struct AlbumsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    @State private var model = AlbumsModel()
    @State private var sort: AlbumSort = .name
    @State private var filterState = OfflineAwareFilter(AlbumFilter.all, offline: .downloaded)

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Color.clear.frame(height: 0).id(Self.top)
                grid
            }
            .overlay(alignment: .trailing) {
                if showsIndex {
                    AlphabetIndex(letters: visibleGroups.map(\.letter)) { letter in
                        proxy.scrollTo(letter, anchor: .top)
                    }
                }
            }
            .onChange(of: sort) { proxy.scrollTo(Self.top) }
            .onChange(of: filter) { proxy.scrollTo(Self.top) }
            #if DEBUG
            .task(id: model.groups.count) {
                // 截圖用：模擬器不能拖曳，直接跳到指定字母，看固定在上緣的段落標題
                if let letter = ProcessInfo.processInfo.environment["VERBATIM_DEBUG_ALBUM_LETTER"],
                    model.groups.contains(where: { $0.letter == letter })
                {
                    try? await Task.sleep(for: .milliseconds(500))
                    proxy.scrollTo(letter, anchor: .top)
                }
            }
            #endif
        }
        .overlay { stateView }
        .navigationTitle("專輯")
        .navigationSubtitle(caption)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { menu }
        }
        .task(id: app.libraryRevision) {
            model.resetNewest()
            await model.loadAll(app)
        }
        .task(id: "\(app.libraryRevision)-\(filter)") {
            if filter == .starred { await model.loadStarred(app.client) }
        }
        .task(id: "\(sort)-\(filter)-\(model.version)-\(filter == .downloaded ? downloadedAlbums.map(\.id) : [])") {
            await model.regroup(sort: sort, filter: filter, downloaded: downloadedAlbums)
        }
        #if DEBUG
        .onAppear {
            // 截圖用：VERBATIM_DEBUG_ALBUM_SORT=name｜artist｜newest、VERBATIM_DEBUG_ALBUM_FILTER=starred｜downloaded
            let env = ProcessInfo.processInfo.environment
            if let value = env["VERBATIM_DEBUG_ALBUM_SORT"], let debugSort = AlbumSort(rawValue: value) { sort = debugSort }
            if let value = env["VERBATIM_DEBUG_ALBUM_FILTER"], let debugFilter = AlbumFilter(rawValue: value) {
                filterState.choose(debugFilter)
            }
        }
        #endif
        .onChange(of: nav.albumSortRequest, initial: true) { _, request in
            // 首頁「最近加入 ›」：切到最近加入、顯示全部
            guard let request else { return }
            sort = request
            filterState.choose(.all)
            nav.albumSortRequest = nil
        }
        .onChange(of: app.connection.isOffline, initial: true) { _, offline in
            filterState.connectionChanged(offline: offline)
        }
    }

    // MARK: 格子

    private var grid: some View {
        LazyVGrid(
            columns: [GridItem(.flexible(), spacing: Space.cards), GridItem(.flexible())],
            spacing: Space.page,  // 列距 20（文件：欄 12、列 20）
            pinnedViews: [.sectionHeaders]
        ) {
            if isFlat {
                Section {
                    ForEach(flatAlbums) { card($0) }
                } footer: {
                    if filter == .all { pager }
                }
            } else {
                ForEach(visibleGroups) { group in
                    Section {
                        ForEach(group.albums) { card($0) }
                    } header: {
                        letterHeader(group.letter)
                    }
                }
            }
        }
        .padding(.horizontal, Space.page)
        .padding(.bottom, Space.section)
    }

    private func card(_ album: Album) -> some View {
        NavigationLink(value: Route.album(album)) { AlbumCard(album: album) }
            .buttonStyle(.pressable)
    }

    private func letterHeader(_ letter: String) -> some View {
        Text(letter)
            .font(.vSection)
            .foregroundStyle(Sakura.accent)
            .frame(maxWidth: .infinity, alignment: .leading)
            // 下面已經有格子的列距，只留上方
            .padding(.top, Space.tight * 3)
            // 固定在上緣時蓋住底下捲過去的卡片
            .background(Color(uiColor: .systemBackground))
            .accessibilityAddTraits(.isHeader)
    }

    /// 最近加入的下一頁：捲到底部、這一列出現時才載入。
    @ViewBuilder private var pager: some View {
        if let error = model.newestError {
            // 第一頁就失敗時由 stateView 顯示整頁的錯誤
            if !model.newest.isEmpty {
                Button("載入失敗，點一下重試") { Task { await model.loadNewestPage(app.client) } }
                    .accessibilityHint(error)
                    .padding(.vertical, Space.cards)
            }
        } else if model.newestHasMore {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, Space.cards)
                .task(id: model.newest.count) { await model.loadNewestPage(app.client) }
        }
    }

    // MARK: 目前顯示的內容

    private var filter: AlbumFilter { filterState.current }

    /// 最近加入不分段（喜愛＋最近加入時照伺服器給的順序）。
    private var isFlat: Bool { sort == .newest }

    /// 最近加入時：全部照伺服器的「最近加入」；已下載照下載時間（最近下載的在前面）。
    private var flatAlbums: [Album] {
        switch filter {
        case .all: model.newest
        case .starred: (model.starred ?? []).filter(app.isStarred)
        case .downloaded: downloadedAlbums
        }
    }

    /// 「已下載」篩選：主動下載的專輯（只因為播放清單下載的歌不算），最近下載的在前面。
    /// 整份清單裡有的用清單的資料（藝人、排序名稱），沒有的（例如離線又沒有清單快取）用下載紀錄組出來。
    private var downloadedAlbums: [Album] {
        let byID = Dictionary((model.all ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return app.downloads.collections(serverID: app.servers.currentID).filter { !$0.isPlaylist }.map {
            byID[$0.itemID] ?? app.downloads.album(for: $0)
        }
    }

    /// 喜愛篩選時，剛取消喜愛的專輯立刻拿掉（不等重新載入）。
    private var visibleGroups: [AlbumsModel.LetterGroup] {
        guard filter == .starred else { return model.groups }
        return model.groups.compactMap { group in
            let albums = group.albums.filter(app.isStarred)
            return albums.isEmpty ? nil : AlbumsModel.LetterGroup(letter: group.letter, albums: albums)
        }
    }

    private var visibleCount: Int? {
        switch filter {
        case .all: model.all?.count
        case .starred: model.starred.map { $0.filter(app.isStarred).count }
        case .downloaded: downloadedAlbums.count
        }
    }

    private var showsIndex: Bool {
        !isFlat && visibleGroups.count > 1 && visibleGroups.reduce(0) { $0 + $1.albums.count } > 20
    }

    /// 標題下的說明：「1,234 張專輯 · 依名稱排序」。
    private var caption: String {
        let how: String? =
            switch sort {
            case .name: "依名稱排序"
            case .artist: "依藝人排序"
            case .newest:
                switch filter {
                case .all: "最近加入的在前面"
                case .starred: nil
                case .downloaded: "最近下載的在前面"
                }
            }
        let count = visibleCount.map { count in
            switch filter {
            case .all: "\(count.formatted()) 張專輯"
            case .starred: "\(count.formatted()) 張喜愛的專輯"
            case .downloaded: "\(count.formatted()) 張已下載的專輯"
            }
        }
        return [count, how].compactMap { $0 }.joined(separator: " · ")
    }

    /// 載入中、失敗、空白：蓋在格子上面（格子是空的時候）。
    @ViewBuilder private var stateView: some View {
        let (loading, error, retry): (Bool, String?, () -> Void) =
            if filter == .starred {
                (model.starred == nil || model.isGrouping, model.starredError, { Task { await model.loadStarred(app.client) } })
            } else if filter == .downloaded {
                (!isFlat && model.isGrouping, nil, {})
            } else if isFlat {
                (model.newestHasMore, model.newestError, { Task { await model.loadNewestPage(app.client) } })
            } else {
                (model.all == nil || model.isGrouping, model.allError, { Task { await model.loadAll(app) } })
            }
        let isEmpty = isFlat ? flatAlbums.isEmpty : visibleGroups.isEmpty
        if isEmpty {
            if loading, error == nil, !isFlat || filter != .all {
                VStack(spacing: Space.inline) {
                    ProgressView()
                    if filter == .all, model.loadedCount > 0 {
                        Text("已載入 \(model.loadedCount.formatted()) 張").font(.vCallout).foregroundStyle(.secondary)
                    }
                }
            } else if error != nil || !loading {
                LoadState(
                    loading: false, error: error,
                    emptyTitle: filter == .starred ? "還沒有喜愛的專輯" : filter == .downloaded ? "還沒有下載的專輯" : "沒有專輯",
                    emptyIcon: filter == .starred ? .heart : filter == .downloaded ? .arrowCircleDown : .disc, retry: retry)
            }
        }
    }

    // MARK: 工具列

    private var menu: some View {
        Menu {
            Section("排序") {
                Picker("排序", selection: $sort) {
                    ForEach(AlbumSort.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("篩選") {
                Picker("篩選", selection: Binding(get: { filter }, set: { filterState.choose($0) })) {
                    ForEach(AlbumFilter.allCases) { Text($0.title).tag($0) }
                }
            }
        } label: {
            Image.toolbar(.sortAscending)
        }
        .accessibilityLabel("排序與篩選")
    }

    private static let top = "top"
}
