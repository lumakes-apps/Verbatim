import SwiftUI

/// 藝人內頁：頂部滿版大圖（藝人照片，沒有就用第一張專輯封面）往下漸層到底色、名稱、「N 張專輯 · N 首」、
/// 播放／隨機（全部專輯＋參與的歌，跟 Mac 一樣）、熱門歌曲（前 5 首）、專輯（橫向卡片，新到舊）。見 docs/IOS-UI.md「藝人內頁」。
/// 用 ScrollView：大圖要延伸到狀態列底下，List 做不到；熱門歌曲因此只有長按選單、沒有滑動動作。
struct ArtistDetailView: View {
    @Environment(AppModel.self) private var app
    let artistID: String
    let name: String
    @State private var artist: Artist?
    @State private var topSongs: [Song] = []
    @State private var error: String?
    /// 按「播放」「隨機」時才去抓每張專輯的曲目，抓過就留著。
    @State private var allSongs: [Song]?
    /// 他參與、但不在他自己專輯裡的歌（播放、隨機時接在專輯後面）。
    @State private var appearances: [Song] = []
    @State private var preparing = false
    /// 名稱捲到導覽列底下後，導覽列中間才顯示名稱。
    @State private var showsTitle = false

    /// 依年份新到舊（沒有年份的放最後）。
    private var albums: [Album] { (artist?.album ?? []).sorted { ($0.year ?? 0) > ($1.year ?? 0) } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                if artist != nil {
                    sections
                } else {
                    LoadState(loading: error == nil, error: error, emptyTitle: "找不到這位藝人") {
                        Task { await load() }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, Space.section)
                }
            }
        }
        .ignoresSafeArea(edges: .top)
        // 大圖在最上面時不要系統的捲動邊緣模糊；往下捲、標題出現後才恢復
        .scrollEdgeEffectHidden(!showsTitle, for: .top)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(name).font(.headline).lineLimit(1).opacity(showsTitle ? 1 : 0)
            }
        }
        .onScrollGeometryChange(for: Bool.self) { geo in
            // 大圖是正方形（高＝寬），名稱在大圖底部
            geo.contentOffset.y + geo.contentInsets.top > geo.containerSize.width - Self.titleOffset
        } action: { _, passed in
            withAnimation(.easeInOut(duration: 0.2)) { showsTitle = passed }
        }
        .task(id: artistID) { await load() }
    }

    // MARK: 大圖

    private var hero: some View {
        CoverImage(coverArt: artist.map { $0.coverArt ?? $0.album?.first?.coverArt } ?? nil)
            .opacity(artist == nil ? 0 : 1)
            .mask {
                LinearGradient(
                    stops: [.init(color: .black, location: 0.45), .init(color: .clear, location: 1)],
                    startPoint: .top, endPoint: .bottom)
            }
            // 上緣淡淡一層底色：照片很暗或很亮時狀態列還看得清楚（Android 的做法）
            .overlay {
                LinearGradient(
                    stops: [.init(color: Color(uiColor: .systemBackground).opacity(0.35), location: 0), .init(color: .clear, location: 0.25)],
                    startPoint: .top, endPoint: .bottom)
            }
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: Space.tight) {
                    Text(artist?.name ?? name)
                        .font(.largeTitle.bold())
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    if let summary { Text(summary).font(.vCallout).foregroundStyle(.secondary) }
                }
                .padding(.horizontal, Space.page)
                .padding(.bottom, Space.tight * 2)
            }
            .accessibilityElement(children: .combine)
    }

    /// 「8 張專輯 · 96 首」
    private var summary: String? {
        guard artist != nil else { return nil }
        let songs = albums.reduce(0) { $0 + ($1.songCount ?? 0) }
        return ["\(albums.count) 張專輯", songs > 0 ? "\(songs) 首" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: 內容

    private var sections: some View {
        VStack(alignment: .leading, spacing: Space.section + Space.cards) {
            PlayShuffleButtons(
                play: { Task { await playAll(shuffled: false) } },
                shuffle: { Task { await playAll(shuffled: true) } }
            )
            .disabled((albums.isEmpty && appearances.isEmpty) || preparing)
            .padding(.horizontal, Space.page)
            if !topSongs.isEmpty { topSection }
            if !albums.isEmpty { albumSection }
        }
        .padding(.top, Space.cards)
        .padding(.bottom, Space.section)
    }

    private var topSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHeader(title: "熱門歌曲")
                .padding(.bottom, Space.tight * 3)
            ForEach(Array(topSongs.prefix(5).enumerated()), id: \.element.id) { index, song in
                Button { app.play(topSongs, startAt: index) } label: {
                    SongRow(song: song, subtitle: .album).padding(.vertical, 6)
                }
                .buttonStyle(.pressable)
                .songMenu(song)
            }
        }
        .padding(.horizontal, Space.page)
    }

    private var albumSection: some View {
        VStack(alignment: .leading, spacing: Space.cards) {
            SectionHeader(title: "專輯", meta: "\(albums.count) 張")
                .padding(.horizontal, Space.page)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Space.cards) {
                    ForEach(albums) { album in
                        NavigationLink(value: Route.album(album)) { AlbumCard(album: album, size: Self.albumCard) }
                            .buttonStyle(.pressable)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, Space.page, for: .scrollContent)
        }
    }

    // MARK: 資料

    private func load() async {
        guard let client = app.client else { return }
        error = nil
        async let top = try? client.topSongs(artist: name)
        do {
            artist = try await client.artist(id: artistID)
            allSongs = nil
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
        topSongs = await top ?? []
        if let artist {
            appearances = await client.appearances(
                ofArtist: artistID, name: artist.name, excluding: Set((artist.album ?? []).map(\.id)))
        }
    }

    /// 平行抓各專輯的曲目，照伺服器給的專輯順序接起來，最後接參與的歌；某張抓不到就跳過，不讓整個播放失敗。
    private func playAll(shuffled: Bool) async {
        guard let client = app.client, artist != nil else { return }
        let list = artist?.album ?? []
        if allSongs == nil {
            preparing = true
            defer { preparing = false }
            let parts = await withTaskGroup(of: (Int, [Song]).self) { group in
                for (i, album) in list.enumerated() {
                    group.addTask { (i, (try? await client.album(id: album.id).song) ?? []) }
                }
                var parts: [(Int, [Song])] = []
                for await part in group { parts.append(part) }
                return parts
            }
            allSongs = parts.sorted { $0.0 < $1.0 }.flatMap(\.1)
        }
        let songs = (allSongs ?? []) + appearances  // 先播自己的專輯，再播參與的歌
        guard !songs.isEmpty else { return }
        if shuffled { app.shufflePlay(songs) } else { app.playInOrder(songs) }
    }

    private static let albumCard: CGFloat = 140
    /// 名稱區塊大約的高度：捲過這段才顯示導覽列標題。
    private static let titleOffset: CGFloat = 100
}
