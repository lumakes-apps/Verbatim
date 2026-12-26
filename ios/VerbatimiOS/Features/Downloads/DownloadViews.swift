import SwiftUI

// 離線下載的畫面：專輯／播放清單頁的下載鈕、歌曲列的已下載記號、「已下載」頁、首頁的入口卡片。
// 資料在 DownloadManager（App/DownloadManager.swift）。見 docs/IOS-DOWNLOADS.md「介面」。

/// 專輯、播放清單頁工具列的下載鈕（照 Android 的三種狀態）：
/// 下載（Light）→ 下載中（進度圈，按了問要不要取消；有失敗的可以重試）→ 已下載（Fill＋強調色，按了問要不要移除）。
struct DownloadToolbarButton: View {
    @Environment(AppModel.self) private var app
    let songs: [Song]
    let collection: DownloadCollection
    var coverArt: String?
    @State private var confirming = false

    var body: some View {
        let state = app.downloadState(of: collection, songs: songs)
        let label: String =
            switch state {
            case .notDownloaded: "下載"
            case .downloading: "下載中"
            case .downloaded: "已下載"
            }
        Button {
            if state == .notDownloaded {
                app.download(songs, as: collection, coverArt: coverArt)
            } else {
                confirming = true
            }
        } label: {
            switch state {
            case .notDownloaded: Image.toolbar(.arrowCircleDown)
            case .downloading(let p): DownloadRing(fraction: p.fraction, failed: p.failed > 0)
            case .downloaded: Image.toolbar(.arrowCircleDownFill).foregroundStyle(Sakura.accent)
            }
        }
        .disabled(state == .notDownloaded && (songs.isEmpty || app.connection.isOffline))
        .accessibilityIdentifier("download.toolbar")
        .accessibilityLabel(label)
        .accessibilityValue(state.progress.map { "\($0.done)/\($0.total) 首" } ?? "")
        .confirmationDialog(
            state == .downloaded ? "移除下載？" : "取消下載？", isPresented: $confirming, titleVisibility: .visible
        ) {
            if let p = state.progress, p.failed > 0, p.done + p.failed == p.total, !app.connection.isOffline {
                Button("重試失敗的 \(p.failed) 首") { retry() }
            }
            Button(state == .downloaded ? "移除下載" : "取消下載", role: .destructive) { remove() }
        } message: {
            if state == .downloaded {
                Text("會刪除「\(collection.name)」已下載的歌，之後播放會改用串流。")
            } else {
                Text("「\(collection.name)」已經下載的歌也會一起移除。")
            }
        }
    }

    private func remove() {
        guard let serverID = app.servers.currentID, let info = app.downloads.store.collection(collection, serverID: serverID)
        else { return }
        app.downloads.remove(info)
    }

    private func retry() {
        guard let serverID = app.servers.currentID else { return }
        app.downloads.retry(collection.key, serverID: serverID)
    }
}

/// 下載中的進度圈，中間的方塊表示按了可以停止。有失敗時改成危險色。
struct DownloadRing: View {
    let fraction: Double
    var failed = false
    var size: CGFloat = 20

    var body: some View {
        let color = failed ? Sakura.danger : Sakura.accent
        ZStack {
            Circle().stroke(Sakura.line, lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: max(0.03, min(1, fraction)))
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: size * 0.3, height: size * 0.3)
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

/// 「已下載」頁（首頁卡片、設定 > 下載進來）：
/// 下載中（進度、取消、失敗的重試）→ 已下載的播放清單 → 專輯（封面、名稱、大小，左滑移除，點進去是專輯／清單頁）。
/// 標題下面是總大小。
struct DownloadsView: View {
    @Environment(AppModel.self) private var app
    @State private var cancelling: DownloadStore.CollectionInfo?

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
                            ForEach(active) { ActiveDownloadRow(info: $0) { cancelling = $0 } }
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
        .confirmationDialog(
            "取消下載？", isPresented: Binding(get: { cancelling != nil }, set: { if !$0 { cancelling = nil } }),
            titleVisibility: .visible, presenting: cancelling
        ) { info in
            Button("取消下載", role: .destructive) { app.downloads.remove(info) }
        } message: { info in
            Text("「\(info.name)」已經下載的歌也會一起移除。")
        }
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

/// 已下載的一組：封面、名稱、首數與大小。點進去是專輯／清單頁；左滑「移除」（不能整個滑到底，免得誤刪）。
private struct DownloadedRow: View {
    @Environment(AppModel.self) private var app
    let info: DownloadStore.CollectionInfo

    var body: some View {
        let downloads = app.downloads
        let count = downloads.store.songs(in: info).count
        NavigationLink(value: downloads.route(for: info)) {
            HStack(spacing: Space.row - 2) {
                CoverImage(coverArt: info.coverArt, size: RowSize.coverLarge)
                VStack(alignment: .leading, spacing: Space.tight) {
                    Text(info.name).lineLimit(1)
                    Text(
                        (count == info.songIDs.count ? "\(count) 首" : "\(count)/\(info.songIDs.count) 首")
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

/// 下載中的一組：封面、名稱、進度條、「3/12 首 · 1 首失敗」；右邊重試（全部跑完還有失敗時）、取消。
private struct ActiveDownloadRow: View {
    @Environment(AppModel.self) private var app
    let info: DownloadStore.CollectionInfo
    let cancel: (DownloadStore.CollectionInfo) -> Void

    var body: some View {
        let downloads = app.downloads
        if let p = downloads.progress(info.key, serverID: info.serverID) {
            let stalled = p.failed > 0 && p.done + p.failed == p.total
            HStack(spacing: Space.row - 2) {
                CoverImage(coverArt: info.coverArt, size: RowSize.coverLarge)
                VStack(alignment: .leading, spacing: Space.tight * 2) {
                    Text(info.name).lineLimit(1)
                    ProgressView(value: min(1, p.fraction))
                        .tint(p.failed > 0 ? Sakura.danger : Sakura.accent)
                    Text(status(p, error: downloads.failure(info.key, serverID: info.serverID)))
                        .font(.subheadline)
                        .foregroundStyle(p.failed > 0 ? AnyShapeStyle(Sakura.danger) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                }
                Group {
                    if stalled {
                        Button { downloads.retry(info.key, serverID: info.serverID) } label: {
                            Image.toolbar(.arrowClockwise)
                        }
                        .accessibilityLabel("重試")
                        .disabled(app.connection.isOffline)
                    }
                    Button { cancel(info) } label: { Image.toolbar(.x) }
                        .accessibilityLabel("取消下載")
                }
                .font(.title3)
            }
            // 列裡有好幾個按鈕：只讓按鈕本身可以點
            .buttonStyle(.borderless)
            .frame(minHeight: RowSize.large - 2 * 8)
            .accessibilityIdentifier("downloads.active")
        }
    }

    private func status(_ p: DownloadStore.Progress, error: String?) -> String {
        var text = "\(p.done)/\(p.total) 首"
        if p.failed > 0 { text += " · \(p.failed) 首失敗" + (error.map { "（\($0)）" } ?? "") }
        return text
    }
}

/// 首頁的「已下載」入口（照 Android 的釘選卡片）：圖示方塊、「已下載」、首數（下載中時加上「下載中」）。
struct DownloadsCard: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav

    var body: some View {
        let serverID = app.servers.currentID
        let downloading = app.downloads.collections(serverID: serverID)
            .contains { app.downloads.progress($0.key, serverID: $0.serverID) != nil }
        Button { nav.open(.downloads) } label: {
            HStack(spacing: Space.row) {
                SettingsIcon(.arrowCircleDownFill, size: 40)
                VStack(alignment: .leading, spacing: Space.tight) {
                    Text("已下載").font(.headline).foregroundStyle(.primary)
                    Text("\(app.downloads.songCount(serverID: serverID)) 首" + (downloading ? " · 下載中" : ""))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(ph: .caretRight).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
            .padding(Space.row)
            .background(Sakura.field, in: RoundedRectangle(cornerRadius: Radius.card))
        }
        .buttonStyle(.pressable)
        .accessibilityIdentifier("home.downloads")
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

    func route(for info: DownloadStore.CollectionInfo) -> Route {
        if info.isPlaylist {
            .playlist(
                Playlist(
                    id: info.itemID, name: info.name, songCount: info.songIDs.count, duration: nil, owner: nil,
                    coverArt: info.coverArt, readonly: nil, entry: nil))
        } else {
            .album(album(for: info))
        }
    }
}
