import SwiftUI

/// 所有歌曲（依字母）：search3 空字串可列出全部歌曲（伺服器依加入時間排），所以一次載完（每批 500），
/// 再依 TITLESORT 標籤或標題（中文轉拼音）分 A–Z。雙擊從整份清單接著播。
struct SongListView: View {
    @Environment(AppModel.self) private var model
    @State private var sections: [(letter: String, items: [Song])] = []
    @State private var ordered: [Song] = []
    @State private var loaded = 0
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        LoadingContainer(isLoading: false, error: error, retry: { Task { await load() } }) {
            if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(loaded > 0 ? "已載入 \(loaded) 首歌…" : "載入中…").font(TypeRole.callout.font).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                IndexedScroll(letters: sections.map(\.letter)) {
                    ForEach(Array(sections.enumerated()), id: \.element.letter) { i, section in
                        VStack(alignment: .leading, spacing: 8) {
                            SectionLetter(section.letter).padding(.leading, 12)
                            TrackList(
                                songs: section.items, showsAlbum: true, showsCover: true, queue: ordered,
                                queueOffset: sections[..<i].reduce(0) { $0 + $1.items.count })
                        }
                        .id(section.letter)
                    }
                }
            }
        }
        .navigationTitle("歌曲")
        .task(id: "\(model.servers.currentID?.uuidString ?? "")-\(model.libraryRevision)") { await load() }
    }

    /// 先顯示本機快取，伺服器重新掃描過（或按了立即同步）才重抓全部歌曲。
    private func load() async {
        error = nil
        loaded = 0
        do {
            try await model.cachedLibrary("songs") {
                guard let client = model.client else { throw SubsonicError.invalidResponse("尚未連線") }
                return try await client.allSongs { count in await MainActor.run { loaded = count } }
            } update: { (all: [Song]) in
                let groups = ArtistIndexing.grouped(all, name: \.title, sortName: \.sortName)
                sections = groups
                ordered = groups.flatMap(\.items)
                isLoading = false
            }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}

struct SearchResultsView: View {
    @Environment(AppModel.self) private var model
    let query: String
    let submission: Int
    @State private var retry = 0
    @State private var result: SearchResult?
    @State private var error: String?

    var body: some View {
        Group {
            if let error {
                ContentUnavailableView("搜尋失敗", image: PhosphorName.warningLight.asset, description: Text("\(error)\n請按 Return 重試。"))
            } else if let result {
                if (result.artist ?? []).isEmpty, (result.album ?? []).isEmpty, (result.song ?? []).isEmpty {
                    ContentUnavailableView.search(text: query)
                } else {
                    results(result)
                }
            } else {
                ProgressView("正在搜尋「\(query)」…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("搜尋「\(query)」")
        .onChange(of: submission) { if error != nil { retry += 1 } }
        .task(id: retry) {
            error = nil
            if retry == 0 { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled, let client = model.client else { return }
            do {
                let found = try await client.search(query)
                guard !Task.isCancelled else { return }
                result = found
            } catch {
                guard !Task.isCancelled else { return }
                result = nil
                self.error = error.localizedDescription
            }
        }
    }

    private func results(_ r: SearchResult) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let artists = r.artist, !artists.isEmpty {
                        Text("藝人").font(TypeRole.section.font)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 16) {
                                ForEach(artists) { artist in
                                    NavigationLink(value: artist) {
                                        VStack {
                                            CoverArtView(coverID: artist.coverArt, size: 90, cornerRadius: 45) // scale-ok：圓形頭像
                                            Text(artist.name).font(TypeRole.caption.font).lineLimit(1)
                                        }
                                        .frame(width: 100)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    if let albums = r.album, !albums.isEmpty {
                        Text("專輯").font(TypeRole.section.font)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 20) {
                                ForEach(albums) { album in
                                    NavigationLink(value: album) { AlbumCard(album: album) }.buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    // 藝人、專輯、歌曲放在同一個捲動區：以前上半部是固定高度的另一個捲動區，專輯卡片會被切掉
                    if let songs = r.song, !songs.isEmpty {
                        Text("歌曲").font(TypeRole.section.font).padding(.top, 4)
                        TrackList(songs: songs, showsAlbum: true, showsCover: true)
                    }
                }
                .padding(.horizontal, Space.page)
                .padding(.vertical, 20)
            }
        }
    }
}

/// 最近加入（以歌曲呈現）：Subsonic 只有「最新專輯」，所以取最新的專輯、展開成歌曲，
/// 再依每首歌實際的加入時間排序（新的在前）。捲到底再載入下一批專輯。
struct RecentSongsView: View {
    @Environment(AppModel.self) private var model
    @State private var songs: [Song] = []
    @State private var nextOffset = 0
    @State private var hasMore = true
    /// 正在載入某一批（同一時間只會有一批）。
    @State private var isLoadingPage = false
    @State private var didLoadOnce = false
    /// 底部的「載入更多」列目前是否在畫面上：每批載完時如果它還看得到，就接著載下一批。
    @State private var sentinelVisible = false
    /// 每次重新整理 +1；舊的請求回來時發現版本不同就丟掉，不會蓋掉新資料。
    @State private var generation = 0
    @State private var error: String?
    private let albumsPerPage = 8

    var body: some View {
        LoadingContainer(isLoading: !didLoadOnce, error: error, retry: { Task { await reload() } }) {
            ScrollView {
                // LazyVStack：底部的「載入更多」只有捲到附近才會出現在畫面上
                LazyVStack(alignment: .leading, spacing: 0) {
                    Text("最近加入").font(TypeRole.largeTitle.font)
                        .padding(.horizontal, Space.page).padding(.top, 24).padding(.bottom, 12)
                    TrackList(songs: songs, showsAlbum: true, showsCover: true)
                        .padding(.horizontal, Space.page)
                    if hasMore {
                        ProgressView().controlSize(.small)
                            .frame(maxWidth: .infinity).padding(20)
                            .onAppear {
                                sentinelVisible = true
                                Task { await loadNextPage() }
                            }
                            .onDisappear { sentinelVisible = false }
                    }
                }
                .padding(.bottom, 24)
            }
        }
        .navigationTitle("最近加入")
        .task(id: "\(model.servers.currentID?.uuidString ?? "")-\(model.libraryRevision)") { await reload() }
    }

    private func reload() async {
        generation += 1
        songs = []
        nextOffset = 0
        hasMore = true
        isLoadingPage = false
        error = nil
        didLoadOnce = false
        await loadNextPage()
        didLoadOnce = true
    }

    private func loadNextPage() async {
        guard let client = model.client, hasMore, !isLoadingPage else { return }
        let gen = generation
        isLoadingPage = true
        do {
            let albums = try await client.albumList(.newest, size: albumsPerPage, offset: nextOffset)
            // 平行取各專輯的歌，保持專輯原本的順序
            let fetched: [Song] = try await withThrowingTaskGroup(of: (Int, [Song]).self) { group -> [Song] in
                for (i, album) in albums.enumerated() {
                    group.addTask { (i, try await client.album(id: album.id).song ?? []) }
                }
                var result: [(Int, [Song])] = []
                for try await item in group { result.append(item) }
                return result.sorted { $0.0 < $1.0 }.flatMap { $0.1 }
            }
            guard gen == generation else { return }  // 載入途中被重新整理：丟掉
            songs = Self.sortedByAdded(songs + fetched)
            nextOffset += albums.count
            hasMore = albums.count == albumsPerPage
            isLoadingPage = false
        } catch {
            guard gen == generation else { return }
            isLoadingPage = false
            if !(error is CancellationError), songs.isEmpty { self.error = error.localizedDescription }
            return
        }
        // 底部列還在畫面上（這批歌太少、填不滿畫面）：接著載下一批
        if sentinelVisible, hasMore { await loadNextPage() }
    }

    /// 依加入時間排序（新的在前）；同一時間（同一張專輯）維持光碟、曲目順序。
    static func sortedByAdded(_ songs: [Song]) -> [Song] {
        songs.enumerated().sorted { a, b in
            let ka = String((a.element.created ?? "").prefix(19))
            let kb = String((b.element.created ?? "").prefix(19))
            if ka != kb { return ka > kb }
            let da = a.element.discNumber ?? 0, db = b.element.discNumber ?? 0
            if da != db { return da < db }
            let ta = a.element.track ?? 0, tb = b.element.track ?? 0
            if ta != tb { return ta < tb }
            return a.offset < b.offset
        }.map(\.element)
    }
}
