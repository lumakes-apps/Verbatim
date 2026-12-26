import SwiftUI

/// 播放清單、喜愛的歌曲頁首的封面邊長。
private let collectionCoverSize: CGFloat = 176

/// 播放清單內頁：置中封面 176、名稱、「N 首 · X 小時 Y 分」、播放／隨機、歌曲列。第一階段只瀏覽，不編輯。
struct PlaylistDetailView: View {
    @Environment(AppModel.self) private var app
    let playlist: Playlist
    /// 向伺服器載入的完整清單（含歌曲）；名稱、封面可能在別台裝置改過，以這份為準。
    @State private var loaded: Playlist?
    @State private var error: String?

    var body: some View {
        let current = loaded ?? playlist
        SongCollectionPage(
            title: current.name,
            songs: loaded.map { $0.entry ?? [] },
            fallbackSummary: playlist.summary,
            error: error,
            emptyTitle: "這個播放清單是空的",
            emptyDescription: "在歌曲上長按，選「加入播放清單」。",
            retry: { Task { await load() } }
        ) {
            CoverImage(coverArt: current.coverArt, size: collectionCoverSize)
                .elevation(.float)
        }
        // 加歌、改名之後 playlistRevision 會變：只重新載入這一頁，畫面先不清空
        .task(id: "\(playlist.id)-\(app.playlistRevision)-\(app.libraryRevision)") { await load() }
    }

    private func load() async {
        guard let client = app.client else { return }
        do {
            loaded = try await client.playlist(id: playlist.id)
            error = nil
        } catch {
            if !Task.isCancelled, loaded == nil { self.error = error.localizedDescription }
        }
    }
}

/// 喜愛的歌曲：和播放清單內頁同一個版面，封面是愛心圖塊。
struct StarredSongsView: View {
    @Environment(AppModel.self) private var app
    @State private var songs: [Song]?
    @State private var error: String?

    var body: some View {
        // 剛取消喜愛的歌立刻從清單消失，不等重新載入（AppModel 的 starOverrides）
        let visible = songs?.filter { app.isStarred($0) }
        SongCollectionPage(
            title: "喜愛的歌曲",
            songs: visible,
            fallbackSummary: nil,
            error: error,
            emptyTitle: "還沒有喜愛的歌曲",
            emptyDescription: "在歌曲上長按，選「加入喜愛」。",
            retry: { Task { await load() } }
        ) {
            StarredCover(size: collectionCoverSize)
        }
        .task(id: app.libraryRevision) { await load() }
    }

    private func load() async {
        guard let client = app.client else { return }
        do {
            songs = try await client.starred().song ?? []
            error = nil
        } catch {
            if !Task.isCancelled, songs == nil { self.error = error.localizedDescription }
        }
    }
}

/// 播放清單內頁與喜愛的歌曲共用的版面（Android 的 SongListPage）：
/// 置中大封面、名稱（title）、「N 首 · X 小時 Y 分」、播放／隨機，下面是歌曲列（標準列 56，副標是藝人）。
/// 名稱已經在頁首，捲過頁首才在導覽列顯示，免得同一個名字出現兩次（和 Apple Music 一樣）。
private struct SongCollectionPage<Cover: View>: View {
    @Environment(AppModel.self) private var app
    let title: String
    /// nil = 還在載入
    let songs: [Song]?
    /// 歌曲還沒載入時的資訊行（播放清單列表就有首數與長度）
    let fallbackSummary: String?
    let error: String?
    let emptyTitle: String
    let emptyDescription: String
    let retry: () -> Void
    @ViewBuilder let cover: () -> Cover
    @State private var showsTitle = false

    var body: some View {
        List {
            header
                .listRowSeparator(.hidden)
            if let songs {
                PlayShuffleButtons(play: { app.playInOrder(songs) }, shuffle: { app.shufflePlay(songs) })
                    .disabled(songs.isEmpty)
                    .listRowSeparator(.hidden)
                if songs.isEmpty {
                    ContentUnavailableView(emptyTitle, image: Ph.musicNote.assetName, description: Text(emptyDescription))
                        .listRowSeparator(.hidden)
                }
                // 同一首歌可能在清單裡出現兩次，用位置當 id
                ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                    Button {
                        app.play(songs, startAt: index)
                    } label: {
                        SongRow(song: song, subtitle: .artist)
                    }
                    .songMenu(song)
                }
            } else if let error {
                LoadState(loading: false, error: error, emptyTitle: "", retry: retry)
                    .listRowSeparator(.hidden)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.top, Space.section)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .navigationTitle(showsTitle ? title : "")
        .navigationBarTitleDisplayMode(.inline)
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top > collectionCoverSize + 60
        } action: { _, passed in
            showsTitle = passed
        }
    }

    private var header: some View {
        VStack(spacing: Space.cards) {
            // 陰影由各頁的封面自己加：喜愛的愛心圖塊是半透明底，整塊加陰影會變成愛心浮起來
            cover()
                .padding(.bottom, Space.tight * 2)
            Text(title)
                .font(.vTitle)
                .multilineTextAlignment(.center)
                .lineLimit(3)
            if let summary {
                Text(summary).font(.vCallout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Space.inline)
        .padding(.bottom, Space.tight * 2)
    }

    private var summary: String? {
        guard let songs else { return fallbackSummary }
        let seconds = songs.reduce(0) { $0 + ($1.duration ?? 0) }
        return seconds > 0 ? "\(songs.count) 首 · \(Format.duration(seconds))" : "\(songs.count) 首"
    }
}
