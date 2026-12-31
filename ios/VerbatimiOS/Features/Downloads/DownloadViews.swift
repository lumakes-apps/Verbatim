import SwiftUI

// 離線下載的畫面：專輯／播放清單頁的下載鈕、歌曲列的已下載記號、「已下載」頁（第一層）、首頁工具列的下載進度。
// 第二層（下載詳情）在 DownloadDetailView.swift。資料在 DownloadManager（App/DownloadManager.swift）。
// 見 docs/DOWNLOADS-V2.md「二、兩層下載頁」。

/// 專輯、播放清單頁工具列的下載鈕：
/// 下載（Light）→ 下載中（進度圈，按了打開這一組的下載詳情頁）→ 已下載（Fill＋強調色，按了問要不要移除）。
/// 下載過但缺歌（停止下載了、清單後來加了歌）：Light 加強調色小點，按了問要不要下載剩下的。
struct DownloadToolbarButton: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    let songs: [Song]
    let collection: DownloadCollection
    var coverArt: String?
    @State private var confirming = false

    var body: some View {
        let state = app.downloadState(of: collection, songs: songs)
        let label: String =
            switch state {
            case .notDownloaded: "下載"
            case .partial(let missing): "缺少 \(missing) 首"
            case .downloading: "下載中"
            case .downloaded: "已下載"
            }
        Button {
            switch state {
            case .notDownloaded: app.download(songs, as: collection, coverArt: coverArt)
            case .downloading: nav.open(.downloadDetail(key: collection.key))
            case .partial, .downloaded: confirming = true
            }
        } label: {
            switch state {
            case .notDownloaded: Image.toolbar(.arrowCircleDown)
            case .partial:
                Image.toolbar(.arrowCircleDown)
                    .overlay(alignment: .topTrailing) {
                        Circle().fill(Sakura.accent).frame(width: 7, height: 7).offset(x: 1, y: -1)
                    }
            case .downloading(let p): DownloadRing(fraction: p.fraction, failed: p.failed > 0)
            case .downloaded: Image.toolbar(.arrowCircleDownFill).foregroundStyle(Sakura.accent)
            }
        }
        .disabled(state == .notDownloaded && (songs.isEmpty || app.connection.isOffline))
        .accessibilityIdentifier("download.toolbar")
        .accessibilityLabel(label)
        .accessibilityValue(state.progress.map { "\($0.done)/\($0.total) 首" } ?? "")
        .confirmationDialog(dialogTitle(state), isPresented: $confirming, titleVisibility: .visible) {
            if case .partial(let missing) = state, !app.connection.isOffline {
                Button("下載剩下的 \(missing) 首") { app.download(songs, as: collection, coverArt: coverArt) }
            }
            Button("移除下載", role: .destructive) { remove() }
        } message: {
            Text("會刪除「\(collection.name)」已下載的歌，之後播放會改用串流。")
        }
    }

    private func dialogTitle(_ state: DownloadManager.CollectionState) -> String {
        if case .partial(let missing) = state { return "還有 \(missing) 首沒下載" }
        return "移除下載？"
    }

    private func remove() {
        guard let serverID = app.servers.currentID, let info = app.downloads.store.collection(collection, serverID: serverID)
        else { return }
        app.downloads.remove(info)
    }
}

/// 下載中的進度圈（按了打開下載詳情）。有失敗時改成警告色：整組照樣在下載，不標成失敗。
struct DownloadRing: View {
    let fraction: Double
    var failed = false
    var size: CGFloat = 20

    var body: some View {
        ZStack {
            Circle().stroke(Sakura.line, lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(0.03, min(1, fraction)))
                .stroke(failed ? Sakura.warning : Sakura.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .animation(.linear(duration: 0.2), value: fraction)
    }
}

/// 歌曲列的「已下載」小記號（Fill、第三層文字色，和 Android 一樣不搶眼）。
struct DownloadedMark: View {
    var body: some View {
        Image(ph: .arrowCircleDownFill)
            .font(.caption)
            .foregroundStyle(Sakura.text3)
            .accessibilityLabel("已下載")
    }
}

/// 「已下載」頁（第一層，首頁工具列的下載進度、設定 > 下載 > 已下載的項目進來）：
/// 下載中（每組一列：封面、名稱、整組進度、狀態和「812／1,099 首 · 12 首失敗」）→ 已下載的播放清單 → 專輯。
/// 點任何一組都進下載詳情（第二層）；已完成的可以左滑移除。標題下面是總大小。
struct DownloadsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let downloads = app.downloads
        let all = downloads.collections(serverID: app.servers.currentID)
        let active = all.filter { downloads.progress($0.key, serverID: $0.serverID) != nil }
        let done = all.filter { downloads.progress($0.key, serverID: $0.serverID) == nil }
        Group {
            if all.isEmpty {
                ContentUnavailableView(
                    "還沒有下載", image: Ph.arrowCircleDown.assetName,
                    description: Text("在專輯或播放清單頁按右上角的下載鈕，沒有網路時也能播放。"))
            } else {
                List {
                    if !active.isEmpty {
                        Section {
                            ForEach(active) { ActiveDownloadRow(info: $0) }
                        } header: {
                            Text("下載中")
                        } footer: {
                            if downloads.wifiOnly { Text("只在 Wi‑Fi 下載：沒有 Wi‑Fi 時會等連上再繼續。") }
                        }
                    }
                    section("播放清單", done.filter(\.isPlaylist))
                    section("專輯", done.filter { !$0.isPlaylist })
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("已下載")
        .navigationSubtitle(
            all.isEmpty ? "" : "\(all.count) 組 · 共 \(SettingsView.bytes(downloads.totalSize(serverID: app.servers.currentID)))"
        )
    }

    @ViewBuilder
    private func section(_ title: String, _ items: [DownloadStore.CollectionInfo]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { DownloadedRow(info: $0) }
            }
        }
    }
}

/// 已下載的一組：封面、名稱、首數與大小。點進去是下載詳情；左滑「移除」（不能整個滑到底，免得誤刪）。
private struct DownloadedRow: View {
    @Environment(AppModel.self) private var app
    let info: DownloadStore.CollectionInfo

    var body: some View {
        let downloads = app.downloads
        let count = downloads.store.songs(in: info).count
        NavigationLink(value: Route.downloadDetail(key: info.key)) {
            HStack(spacing: Space.row - 2) {
                CoverImage(coverArt: info.coverArt, size: RowSize.coverLarge)
                VStack(alignment: .leading, spacing: Space.tight) {
                    Text(info.name).lineLimit(1)
                    Text(
                        (count == info.songIDs.count ? "\(count) 首" : "\(count)／\(info.songIDs.count) 首")
                            + " · \(SettingsView.bytes(downloads.store.size(of: info)))"
                    )
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: RowSize.large - 2 * 8)
        }
        .accessibilityIdentifier("downloads.item")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { downloads.remove(info) } label: { Label("移除", ph: .trash) }
        }
    }
}

/// 下載中的一組：封面、名稱、整組進度條、「下載中 · 812／1,099 首 · 12 首失敗」。有失敗時用警告色，整組照樣繼續下載。
/// 點進去是下載詳情（重試、暫停、停止、移除都在那裡）。
private struct ActiveDownloadRow: View {
    @Environment(AppModel.self) private var app
    let info: DownloadStore.CollectionInfo

    var body: some View {
        let downloads = app.downloads
        let p = downloads.progress(info.key, serverID: info.serverID) ?? .init(total: 0, done: 0, failed: 0, current: 0)
        let status = downloads.status(info.key, serverID: info.serverID)
        let warn = p.failed > 0 || status?.needsAttention == true
        NavigationLink(value: Route.downloadDetail(key: info.key)) {
            HStack(spacing: Space.row - 2) {
                CoverImage(coverArt: info.coverArt, size: RowSize.coverLarge)
                VStack(alignment: .leading, spacing: Space.tight * 2) {
                    Text(info.name).lineLimit(1)
                    ProgressView(value: min(1, p.fraction))
                        .tint(warn ? Sakura.warning : Sakura.accent)
                    Text([status?.title, p.summary].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(warn ? AnyShapeStyle(Sakura.warning) : AnyShapeStyle(.secondary))
                        .lineLimit(2)
                }
            }
            .frame(minHeight: RowSize.large - 2 * 8)
        }
        .accessibilityIdentifier("downloads.active")
    }
}

/// 首頁工具列的下載進度（齒輪旁邊）：有歌正在下載、或有失敗要處理時才出現（首頁看 `DownloadManager.showsHomeStatus`），
/// 下載圖示外圍一圈這些組合起來的進度（`overallProgress`），有失敗時用警告色。點下去打開「已下載」頁（下載中的組在最上面）。
/// 進度在這個 view 裡讀：進度一直變，只重畫這顆按鈕。
struct DownloadsToolbarButton: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav

    var body: some View {
        let progress =
            app.downloads.overallProgress(serverID: app.servers.currentID) ?? .init(total: 0, done: 0, failed: 0, current: 0)
        let downloading = app.downloads.isDownloading(serverID: app.servers.currentID)
        let paused = app.downloads.hasForcedPause(serverID: app.servers.currentID)
        let failed = progress.failed > 0
        let symbol: Ph = downloading ? .arrowDown : failed ? .warningFill : .pauseFill
        let label = downloading ? "下載中" : failed ? "下載有失敗" : "下載已暫停，需要處理"
        Button { nav.open(.downloads) } label: {
            ZStack {
                DownloadRing(fraction: progress.fraction, failed: failed || paused, size: 22)
                Image.toolbar(symbol).resizable().scaledToFit().frame(width: 12, height: 12)
            }
            .overlay(alignment: .topTrailing) {
                if downloading && (failed || paused) {
                    Image.toolbar(.warningFill).resizable().scaledToFit().frame(width: 11, height: 11)
                        .foregroundStyle(Sakura.warning)
                        .background(.background, in: Circle())
                        .offset(x: 3, y: -2)
                }
            }
        }
        .accessibilityIdentifier("home.downloads")
        .accessibilityLabel(label)
        .accessibilityValue(progress.summary + (paused && (downloading || failed) ? " · 部分下載已暫停" : ""))
    }
}

extension DownloadManager.CollectionState {
    var progress: DownloadStore.Progress? {
        if case .downloading(let p) = self { p } else { nil }
    }
}

extension DownloadStore.Progress {
    /// 整組完成的比例（失敗的歌也算在總數裡）。
    var fraction: Double { (Double(done) + current) / Double(max(total, 1)) }
    /// 「812／1,099 首 · 12 首失敗」
    var summary: String {
        "\(done.formatted())／\(total.formatted()) 首" + (failed > 0 ? " · \(failed.formatted()) 首失敗" : "")
    }
}

extension DownloadManager.GroupStatus {
    /// 第一層、詳情頁的狀態標示。
    var title: String {
        switch self {
        case .downloading: "下載中"
        case .waitingNetwork: "等待網路"
        case .waitingWifi: "等待 Wi‑Fi"
        case .paused(let reason): reason.map { "已暫停：\($0)" } ?? "已暫停"
        case .partlyFailed: "部分失敗"
        }
    }

    /// 熔斷、登入失效、空間不足而暫停：要使用者處理，用警告色。
    var needsAttention: Bool {
        if case .paused(let reason) = self { reason != nil } else { false }
    }
}

extension DownloadStore.CollectionInfo {
    /// 專輯／清單在伺服器上的 ID（key 是 `album:<id>`、`playlist:<id>`）。
    var itemID: String { String(key.drop { $0 != ":" }.dropFirst()) }
}

extension DownloadManager {
    /// 從下載紀錄組出專輯（點「已下載」的專輯、離線時用）；藝人取第一首歌的。專輯頁會再向伺服器要完整資料。
    func album(for info: DownloadStore.CollectionInfo) -> Album {
        let first = store.songs(in: info).first
        return Album(
            id: info.itemID, name: info.name, artist: first?.artist, artistId: first?.artistId, coverArt: info.coverArt,
            songCount: info.songIDs.count, duration: nil, year: nil, genre: nil, starred: nil, song: nil)
    }

    /// 從下載紀錄組出播放清單（播放清單分頁的「已下載」篩選、離線時用）。清單頁會再向伺服器要完整資料。
    func playlist(for info: DownloadStore.CollectionInfo) -> Playlist {
        Playlist(
            id: info.itemID, name: info.name, songCount: info.songIDs.count, duration: nil, owner: nil,
            coverArt: info.coverArt, readonly: nil, entry: nil)
    }

    func route(for info: DownloadStore.CollectionInfo) -> Route {
        info.isPlaylist ? .playlist(playlist(for: info)) : .album(album(for: info))
    }
}
