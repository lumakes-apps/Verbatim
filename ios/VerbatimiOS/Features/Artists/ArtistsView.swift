import SwiftUI

/// 藝人分頁：依字母分段的 List（中文轉拼音）＋系統右側索引；`.searchable` 篩選；排序依名稱／依專輯數（依專輯數時不分段）。
/// 見 docs/IOS-UI.md「藝人」。
struct ArtistsView: View {
    @Environment(AppModel.self) private var app
    @State private var artists: [Artist]?
    @State private var sections: [ArtistIndexing.Section] = []
    @State private var byCount = false
    @State private var query = ""
    @State private var error: String?

    var body: some View {
        List {
            ForEach(visibleSections) { section in
                Section {
                    ForEach(section.artists) { artist in
                        NavigationLink(value: Route.artist(id: artist.id, name: artist.name)) { ArtistRow(artist: artist) }
                            // 大列 72：ArtistRow 本身 56，上下各 8；左右照系統，和段落標題、搜尋欄對齊
                            .listRowInsets(.vertical, 8)
                    }
                } header: {
                    if !byCount { Text(section.letter) }
                }
                .sectionIndexLabel(section.letter)
            }
        }
        .listStyle(.plain)
        .listSectionIndexVisibility(byCount ? .hidden : .visible)
        .overlay { stateView }
        .navigationTitle("藝人")
        .searchable(text: $query, prompt: artists.map { "搜尋 \($0.count.formatted()) 位藝人" } ?? "搜尋藝人")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { menu }
        }
        .task(id: app.libraryRevision) { await load() }
        .task(id: byCount) { await regroup() }
    }

    /// 篩選只在分好的段落裡過濾名稱，不用重新轉拼音。
    private var visibleSections: [ArtistIndexing.Section] {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return sections }
        return sections.compactMap { section in
            let matched = section.artists.filter { $0.name.localizedStandardContains(text) }
            return matched.isEmpty ? nil : ArtistIndexing.Section(letter: section.letter, artists: matched)
        }
    }

    @ViewBuilder private var stateView: some View {
        if artists == nil || error != nil {
            LoadState(loading: true, error: error, emptyTitle: "沒有藝人") { Task { await load() } }
        } else if artists?.isEmpty == true {
            ContentUnavailableView("沒有藝人", image: Ph.microphoneStage.assetName)
        } else if sections.isEmpty {
            // 清單到了、背景分段還沒好
            ProgressView()
        } else if visibleSections.isEmpty {
            ContentUnavailableView.search(text: query)
        }
    }

    private var menu: some View {
        Menu {
            Picker("排序", selection: $byCount) {
                Text("依名稱").tag(false)
                Text("依專輯數").tag(true)
            }
        } label: {
            Image.toolbar(.sortAscending)
        }
        .accessibilityLabel("排序")
    }

    // MARK: 資料

    /// 先顯示本機快取，伺服器重新掃描過（或按了重新整理媒體庫）才重抓（和 Mac 同一套）。
    private func load() async {
        error = nil
        do {
            try await app.cachedLibrary("artists") {
                guard let client = app.client else { throw SubsonicError.invalidResponse("尚未連線") }
                return try await client.allArtists()
            } update: { (all: [Artist]) in
                artists = all
                Task { await regroup() }
            }
        } catch is CancellationError {
        } catch {
            if artists == nil { self.error = error.localizedDescription }
        }
    }

    /// 轉拼音分段在藝人多的時候要一點時間，放到背景做。
    private func regroup() async {
        guard let artists else { return }
        let byCount = byCount
        let result = await Task.detached(priority: .userInitiated) {
            if byCount {
                // 不分段：只有一段，標題和索引都不顯示
                [ArtistIndexing.Section(letter: "", artists: artists.sorted { ($0.albumCount ?? 0) > ($1.albumCount ?? 0) })]
            } else {
                ArtistIndexing.sections(artists)
            }
        }.value
        if byCount == self.byCount { sections = result }
    }
}
