import SwiftUI

/// 搜尋分頁：系統搜尋欄＋範圍（全部／歌曲／專輯／藝人／播放清單）。見 docs/IOS-UI.md「搜尋」。
/// 停止輸入 350 ms 才向伺服器查詢（Android 的做法）；search3 不會回傳播放清單，所以用本機的清單比對名稱。
struct SearchView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    @State private var query = DebugLaunch.search ?? ""
    @State private var scope = SearchScope.initial
    @State private var results: SearchResults?
    @State private var failure: (query: String, message: String)?
    @State private var retry = 0

    private struct Request: Equatable {
        let query: String
        let retry: Int
    }
    @State private var recents = RecentSearches.load()
    /// 搜尋欄是否在使用中。範圍列只在使用中出現（系統的標準做法）：
    /// 用 automatic 時範圍列在沒使用搜尋欄時也會浮在清單上，蓋住第一列（iOS 27.2 模擬器實測）。
    @State private var searching = SearchScope.debugActive

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        // 同一個 List 一直留著，各種狀態只換列；沒有列時把說明（ContentUnavailableView）疊在上面
        List {
            if trimmed.isEmpty {
                recentRows
            } else if let results, results.query == trimmed {
                resultRows(results)
            }
        }
        .listStyle(.plain)
        // 捲動結果時收起鍵盤（搜尋欄仍在使用中，範圍列還在）
        .scrollDismissesKeyboard(.immediately)
        .overlay { emptyState }
        .navigationTitle("搜尋")
        // 搜尋分頁打開就要看得到搜尋欄：預設的 drawer 在大標題下會先藏起來，要往下拉才出現
        .searchable(
            text: $query, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always),
            prompt: "歌曲、專輯、藝人")
        .searchScopes($scope, activation: .onSearchPresentation) {
            ForEach(SearchScope.allCases) { Text($0.title).tag($0) }
        }
        .onSubmit(of: .search) {
            remember(trimmed)
            if failure?.query == trimmed { retry += 1 }
        }
        .task(id: Request(query: trimmed, retry: retry)) { await search(trimmed) }
        // 很少人會按鍵盤的「搜尋」：從結果點進某一頁時也記下這次的關鍵字
        .onChange(of: nav.paths[.search]?.isEmpty ?? true) { _, isEmpty in
            if !isEmpty { remember(results?.query ?? "") }
        }
        .onChange(of: recents) { _, list in RecentSearches.save(list) }
    }

    /// 沒有列可以顯示時疊在 List 上的說明：還沒輸入、載入中、失敗、找不到。
    @ViewBuilder private var emptyState: some View {
        if trimmed.isEmpty {
            if recents.isEmpty {
                ContentUnavailableView {
                    Label("搜尋媒體庫", ph: .magnifyingGlass)
                } description: {
                    Text("輸入歌曲、專輯或藝人的名稱。")
                }
            }
        } else if let failure, failure.query == trimmed {
            ContentUnavailableView {
                Label("搜尋失敗", ph: .warning)
            } description: {
                Text("\(failure.message)\n請再按一次搜尋。")
            }
        } else if let results, results.query == trimmed {
            if results.isEmpty(scope, playlists: matchedPlaylists(results.query)) {
                ContentUnavailableView {
                    Label("找不到「\(results.query)」", ph: .magnifyingGlass)
                } description: {
                    Text(scope == .all ? "換個關鍵字，或檢查拼字。" : "沒有符合的\(scope.title)。")
                }
            }
        } else {
            ProgressView("正在搜尋「\(trimmed)」…")
        }
    }

    private func search(_ text: String) async {
        let retrying = failure?.query == text
        failure = nil
        if results?.query != text { results = nil }
        guard !text.isEmpty else { return }
        if !retrying { try? await Task.sleep(for: .milliseconds(350)) }
        guard !Task.isCancelled, text == trimmed else { return }
        guard let client = app.client else {
            failure = (text, "尚未連線到伺服器。")
            return
        }
        do {
            let found = try await client.search(text)
            guard !Task.isCancelled, text == trimmed else { return }
            results = SearchResults(query: text, found)
        } catch {
            guard !Task.isCancelled, text == trimmed else { return }
            results = nil
            failure = (text, error.localizedDescription)
        }
    }

    private func remember(_ text: String) {
        recents = RecentSearches.adding(text, to: recents)
    }

    // MARK: 最近搜尋

    @ViewBuilder private var recentRows: some View {
        if !recents.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text("最近搜尋").font(.vSection)
                Spacer()
                // borderless：只有按到「清除」兩個字才清除，不是整列
                Button("清除") { recents = [] }.font(.subheadline).buttonStyle(.borderless)
            }
            .listRowInsets(EdgeInsets(top: Space.inline, leading: Space.page, bottom: Space.tight * 2, trailing: Space.page))
            .listRowSeparator(.hidden)
            ForEach(recents, id: \.self) { item in
                Button {
                    query = item
                    searching = true
                } label: {
                    HStack(spacing: Space.inline + 2) {
                        Image(ph: .clockCounterClockwise).foregroundStyle(.secondary)
                        Text(item).foregroundStyle(.primary)
                    }
                }
            }
            .onDelete { recents.remove(atOffsets: $0) }
        }
    }

    // MARK: 結果

    @ViewBuilder private func resultRows(_ r: SearchResults) -> some View {
        switch scope {
        case .all: allSections(r, playlists: matchedPlaylists(r.query))
        case .songs: songRows(Array(r.songs.indices), in: r)
        case .albums: albumRows(r.albums)
        case .artists: artistRows(r.artists)
        case .playlists: playlistRows(matchedPlaylists(r.query))
        }
    }

    /// 全部：最佳結果 → 歌曲 5 首 → 專輯（橫向）→ 藝人 3 位 → 播放清單。最佳結果不在下面重複出現。
    /// 區塊標題當一般的列（plain List 的 section header 會黏在頂端、字被系統改成灰色）。
    @ViewBuilder private func allSections(_ r: SearchResults, playlists: [Playlist]) -> some View {
        let best = r.best
        if let best {
            bestCard(best, in: r)
                .listRowInsets(EdgeInsets(top: Space.tight * 2, leading: Space.page, bottom: Space.tight * 2, trailing: Space.page))
                .listRowSeparator(.hidden)
        }
        let songs = r.songs.indices.filter { best?.songID != r.songs[$0].id }
        if !songs.isEmpty {
            header("歌曲", more: songs.count > 5 ? .songs : nil)
            songRows(Array(songs.prefix(5)), in: r)
        }
        let albums = r.albums.filter { best?.albumID != $0.id }
        if !albums.isEmpty {
            header("專輯", more: albums.count > 1 ? .albums : nil)
            albumStrip(albums)
        }
        let artists = r.artists.filter { best?.artistID != $0.id }
        if !artists.isEmpty {
            header("藝人", more: artists.count > 3 ? .artists : nil)
            artistRows(Array(artists.prefix(3)))
        }
        if !playlists.isEmpty {
            header("播放清單", more: playlists.count > 3 ? .playlists : nil)
            playlistRows(Array(playlists.prefix(3)))
        }
    }

    /// 區塊標題；還有更多時帶 ›，點了切到那個範圍（和 Apple Music 的「查看全部」同義）。
    private func header(_ title: String, more: SearchScope?) -> some View {
        SectionHeader(title: title, action: more.map { target in { scope = target } })
            .listRowInsets(EdgeInsets(top: Space.section, leading: Space.page, bottom: Space.tight * 2, trailing: Space.page))
            .listRowSeparator(.hidden)
    }

    private func bestCard(_ best: SearchResults.Best, in r: SearchResults) -> some View {
        Button {
            switch best {
            case .song(_, let index):
                remember(r.query)
                app.play(r.songs, startAt: index)
            case .album(let album): nav.open(.album(album))
            case .artist(let artist): nav.open(.artist(id: artist.id, name: artist.name))
            }
        } label: {
            BestResultCard(best: best)
        }
        .buttonStyle(.pressable)
        .modifier(BestSongMenu(best: best))
    }

    /// 點一下從這份結果的這首開始播（整份搜尋結果當佇列）。
    private func songRows(_ indices: [Int], in r: SearchResults) -> some View {
        ForEach(indices, id: \.self) { index in
            let song = r.songs[index]
            Button {
                remember(r.query)
                app.play(r.songs, startAt: index)
            } label: {
                SongRow(song: song)
            }
            .songMenu(song)
        }
    }

    private func albumStrip(_ albums: [Album]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: Space.cards) {
                ForEach(albums) { album in
                    NavigationLink(value: Route.album(album)) {
                        AlbumCard(album: album, size: Self.albumCard)
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
        .contentMargins(.horizontal, Space.page, for: .scrollContent)
        .listRowInsets(EdgeInsets(top: Space.tight * 2, leading: 0, bottom: Space.cards, trailing: 0))
        .listRowSeparator(.hidden)
    }

    private func albumRows(_ albums: [Album]) -> some View {
        ForEach(albums) { album in
            NavigationLink(value: Route.album(album)) { AlbumListRow(album: album) }
        }
    }

    private func artistRows(_ artists: [Artist]) -> some View {
        ForEach(artists) { artist in
            NavigationLink(value: Route.artist(id: artist.id, name: artist.name)) { ArtistRow(artist: artist) }
        }
    }

    private func playlistRows(_ playlists: [Playlist]) -> some View {
        ForEach(playlists) { list in
            NavigationLink(value: Route.playlist(list)) { PlaylistRow(playlist: list) }
        }
    }

    private func matchedPlaylists(_ text: String) -> [Playlist] {
        app.playlists.filter { $0.name.localizedStandardContains(text) }
    }

    /// 全部範圍裡橫向專輯卡片的邊長（和藝人內頁的專輯卡片同大小）。
    private static let albumCard: CGFloat = 140
}

// MARK: - 範圍

private enum SearchScope: String, CaseIterable, Identifiable {
    case all, songs, albums, artists, playlists
    var id: Self { self }
    var title: String {
        switch self {
        case .all: "全部"
        case .songs: "歌曲"
        case .albums: "專輯"
        case .artists: "藝人"
        case .playlists: "播放清單"
        }
    }

    /// Debug 版可以用 VERBATIM_DEBUG_SEARCH_SCOPE=songs｜albums｜artists｜playlists 指定一開始的範圍（模擬器不能點）。
    static var initial: SearchScope {
        #if DEBUG
        ProcessInfo.processInfo.environment["VERBATIM_DEBUG_SEARCH_SCOPE"].flatMap(SearchScope.init(rawValue:)) ?? .all
        #else
        .all
        #endif
    }

    /// Debug 版 VERBATIM_DEBUG_SEARCH_ACTIVE=1：一開始就讓搜尋欄進入使用中（看得到範圍列，鍵盤也會出現）。
    static var debugActive: Bool {
        #if DEBUG
        ProcessInfo.processInfo.environment["VERBATIM_DEBUG_SEARCH_ACTIVE"] != nil
        #else
        false
        #endif
    }
}

// MARK: - 結果

/// 一次 search3 的結果（歌曲 50、專輯 20、藝人 20，全部範圍與各範圍共用同一份）。
private struct SearchResults {
    let query: String
    let songs: [Song]
    let albums: [Album]
    let artists: [Artist]

    init(query: String, _ result: SearchResult) {
        self.query = query
        songs = result.song ?? []
        albums = result.album ?? []
        artists = result.artist ?? []
    }

    func isEmpty(_ scope: SearchScope, playlists: [Playlist]) -> Bool {
        switch scope {
        case .all: songs.isEmpty && albums.isEmpty && artists.isEmpty && playlists.isEmpty
        case .songs: songs.isEmpty
        case .albums: albums.isEmpty
        case .artists: artists.isEmpty
        case .playlists: playlists.isEmpty
        }
    }

    enum Best {
        /// index：在 `songs` 裡的位置（從這首開始播整份結果）
        case song(Song, index: Int)
        case album(Album)
        case artist(Artist)

        var songID: String? { if case .song(let song, _) = self { song.id } else { nil } }
        var albumID: String? { if case .album(let album) = self { album.id } else { nil } }
        var artistID: String? { if case .artist(let artist) = self { artist.id } else { nil } }
    }

    /// 最佳結果：名稱和關鍵字完全相同的藝人 → 專輯 → 歌曲優先；都沒有就取第一首歌、第一張專輯、第一位藝人。
    /// 搜「周杰倫」時最佳結果是藝人本人，而不是剛好排第一的某首歌。
    var best: Best? {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        func same(_ name: String) -> Bool {
            name.trimmingCharacters(in: .whitespaces).compare(query, options: options) == .orderedSame
        }
        if let artist = artists.first(where: { same($0.name) }) { return .artist(artist) }
        if let album = albums.first(where: { same($0.name) }) { return .album(album) }
        if let index = songs.firstIndex(where: { same($0.title) }) { return .song(songs[index], index: index) }
        if let song = songs.first { return .song(song, index: 0) }
        if let album = albums.first { return .album(album) }
        return artists.first.map(Best.artist)
    }
}

/// 最佳結果卡片：封面 72（藝人圓形）、「最佳結果 · 歌曲」、名稱、副標；歌曲右邊有圓形播放鈕。
private struct BestResultCard: View {
    let best: SearchResults.Best

    var body: some View {
        HStack(spacing: Space.row) {
            CoverImage(coverArt: coverArt, size: 72, circle: isArtist)
            VStack(alignment: .leading, spacing: Space.tight) {
                Text("最佳結果 · \(kind)").font(.vCaption).foregroundStyle(.secondary)
                Text(title).font(.vSection).foregroundStyle(.primary).lineLimit(2)
                if let subtitle {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if case .song = best {
                // 整張卡片就是播放鍵；這顆只是讓人一眼看出「點了會播」
                Image(ph: .playFill)
                    .font(.system(size: IconSize.row))
                    .foregroundStyle(Sakura.onPrimary)
                    .frame(width: 44, height: 44)
                    .background(Sakura.primaryFill, in: Circle())
                    .accessibilityHidden(true)
            } else {
                Image(ph: .caretRight).font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .padding(Space.row)
        .background(Sakura.field, in: RoundedRectangle(cornerRadius: Radius.card))
        .accessibilityElement(children: .combine)
        .accessibilityHint(isSong ? "播放" : "")
    }

    private var isArtist: Bool { if case .artist = best { true } else { false } }
    private var isSong: Bool { if case .song = best { true } else { false } }

    private var kind: String {
        switch best {
        case .song: "歌曲"
        case .album: "專輯"
        case .artist: "藝人"
        }
    }

    private var coverArt: String? {
        switch best {
        case .song(let song, _): song.coverArt
        case .album(let album): album.coverArt
        case .artist(let artist): artist.coverArt
        }
    }

    private var title: String {
        switch best {
        case .song(let song, _): song.title
        case .album(let album): album.name
        case .artist(let artist): artist.name
        }
    }

    private var subtitle: String? {
        switch best {
        case .song(let song, _):
            let text = [song.artist, song.album].compactMap { $0 }.joined(separator: " · ")
            return text.isEmpty ? nil : text
        case .album(let album): return album.artist
        case .artist(let artist): return artist.albumCount.map { "\($0) 張專輯" }
        }
    }
}

/// 最佳結果是歌曲時，長按選單、滑動動作和一般歌曲列相同。
private struct BestSongMenu: ViewModifier {
    let best: SearchResults.Best

    func body(content: Content) -> some View {
        if case .song(let song, _) = best {
            content.songMenu(song)
        } else {
            content
        }
    }
}

/// 專輯範圍的列（大列 72）：封面 56、名稱、藝人。
private struct AlbumListRow: View {
    let album: Album

    var body: some View {
        HStack(spacing: Space.row - 2) {
            CoverImage(coverArt: album.coverArt, size: RowSize.coverLarge)
            VStack(alignment: .leading, spacing: Space.tight) {
                Text(album.name).lineLimit(1)
                if let artist = album.artist {
                    Text(artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .frame(minHeight: RowSize.large - 2 * 8)
    }
}

// MARK: - 最近搜尋

/// 最近搜尋：最多 10 筆，新的在前，存在 UserDefaults（只在這支手機）。
private enum RecentSearches {
    private static let key = "search.recent"
    static let limit = 10

    static func load() -> [String] {
        #if DEBUG
        // VERBATIM_DEBUG_RECENTS=a|b|c：截圖用，預先放幾筆最近搜尋
        if let seeded = ProcessInfo.processInfo.environment["VERBATIM_DEBUG_RECENTS"], !seeded.isEmpty {
            return seeded.split(separator: "|").map(String.init)
        }
        #endif
        return UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func save(_ list: [String]) {
        UserDefaults.standard.set(list, forKey: key)
    }

    /// 同一個關鍵字（不分大小寫）只留一筆並移到最前面。
    static func adding(_ text: String, to list: [String]) -> [String] {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return list }
        let rest = list.filter { $0.caseInsensitiveCompare(text) != .orderedSame }
        return Array(([text] + rest).prefix(limit))
    }
}
