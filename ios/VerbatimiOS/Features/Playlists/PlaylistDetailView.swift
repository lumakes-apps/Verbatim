import SwiftUI

/// 播放清單、喜愛的歌曲頁首的封面邊長。
private let collectionCoverSize: CGFloat = 176

/// 播放清單內頁：置中封面 176、名稱、「N 首 · X 小時 Y 分」、播放／隨機、歌曲列。第一階段只瀏覽，不編輯。
/// 工具列有下載鈕；離線（連不上伺服器）時只顯示已下載的歌（見 docs/IOS-DOWNLOADS.md）。
struct PlaylistDetailView: View {
    @Environment(AppModel.self) private var app
    let playlist: Playlist
    /// 向伺服器載入的完整清單（含歌曲）；名稱、封面可能在別台裝置改過，以這份為準。
    @State private var loaded: Playlist?
    @State private var error: String?

    var body: some View {
        let current = loaded ?? playlist
        let offline = isOffline
        let songs = offline ? offlineSongs : loaded.map { $0.entry ?? [] }
        SongCollectionPage(
            title: current.name,
            songs: songs,
            fallbackSummary: playlist.summary,
            error: error,
            emptyTitle: "這個播放清單是空的",
            emptyDescription: "在歌曲上長按，選「加入播放清單」。",
            note: offline && songs?.isEmpty == false ? "離線：只顯示已下載的歌" : nil,
            retry: { Task { await load() } }
        ) {
            CoverImage(coverArt: current.coverArt, size: collectionCoverSize)
                .elevation(.float)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                DownloadToolbarButton(
                    songs: songs ?? [], collection: .playlist(id: playlist.id, name: current.name),
                    coverArt: current.coverArt)
            }
        }
        // 加歌、改名之後 playlistRevision 會變：只重新載入這一頁，畫面先不清空
        .task(id: "\(playlist.id)-\(app.playlistRevision)-\(app.libraryRevision)") { await load() }
    }

    /// 連不上伺服器，或這頁載入失敗。
    private var isOffline: Bool { app.connection.isOffline || (loaded == nil && error != nil) }

    /// 離線時只有已下載的歌：離線前載入過的就從裡面挑，否則用下載紀錄；這個清單沒下載過就是 nil（顯示錯誤）。
    private var offlineSongs: [Song]? {
        if let loaded { return (loaded.entry ?? []).filter(app.isDownloaded) }
        guard let serverID = app.servers.currentID,
            let info = app.downloads.store.collection(.playlist(id: playlist.id, name: playlist.name), serverID: serverID)
        else { return nil }
        return app.downloads.store.songs(in: info)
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

/// 已下載的歌曲（播放清單分頁最上面那一列進來）：和喜愛的歌曲同一個版面，封面是已下載圖塊。
/// 這台伺服器所有已下載的歌，不分是跟著哪個專輯、清單下載的，同一首只出現一次，最近下載的組在前面
/// （`DownloadManager.downloadedSongs`）。只用本機的下載紀錄，離線也打得開。
struct DownloadedSongsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SongCollectionPage(
            title: "已下載的歌曲",
            songs: app.downloads.downloadedSongs(serverID: app.servers.currentID),
            fallbackSummary: nil,
            error: nil,
            emptyTitle: "還沒有下載的歌曲",
            emptyDescription: "在專輯或播放清單頁按右上角的下載鈕，沒有網路時也能播放。",
            retry: {}
        ) {
            DownloadedCover(size: collectionCoverSize)
        }
    }
}

/// 播放清單內頁、喜愛的歌曲、已下載的歌曲共用的版面（Android 的 SongListPage）：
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
    /// 資訊行下面的提示（離線時「只顯示已下載的歌」）。
    var note: String?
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
            if let note {
                Text(note).font(.vCallout).foregroundStyle(Sakura.accent)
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
