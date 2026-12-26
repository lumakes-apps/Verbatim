import SwiftUI

/// 下載詳情（第二層）：「已下載」頁點任何一組、專輯／清單頁的下載進度圈進來。見 docs/DOWNLOADS-V2.md「第二層：下載詳情」。
/// - 上方：封面、名稱、「打開專輯／播放清單」、整組進度、「完成 N／失敗 N／剩 N／大小」；
///   播放、隨機（只播已下載的），全部重試（有失敗才有）、暫停／繼續（還沒下載完才有）、下載剩下的（停止過、缺歌時）。
/// - 歌曲按狀態分段：失敗 → 下載中 → 排隊／等待 → 已完成（預設收合），段內照曲序，段標題固定在頂端。
/// - 下方：停止下載（保留已下載的）、移除這組（要確認）。
/// 只用本機的下載紀錄，連不上伺服器也打得開。
struct DownloadDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    @Environment(\.dismiss) private var dismiss
    let key: String
    @State private var showsDone = false
    @State private var confirmingRemove = false
    /// 點了失敗的歌：顯示完整錯誤。
    @State private var inspecting: DownloadJob?
    @State private var fetchingRest = false
    @State private var restError: String?

    private var info: DownloadStore.CollectionInfo? {
        guard let serverID = app.servers.currentID else { return nil }
        return app.downloads.store.collections.first { $0.serverID == serverID && $0.key == key }
    }

    var body: some View {
        Group {
            if let info {
                content(info)
            } else {
                ContentUnavailableView("這組下載已經移除", image: Ph.arrowCircleDown.assetName)
            }
        }
        .navigationTitle(info?.name ?? "下載")
        .navigationBarTitleDisplayMode(.inline)
        // 名稱已經在頁首，導覽列中間不再重複（返回選單仍用 navigationTitle）
        .toolbar { ToolbarItem(placement: .principal) { Text("") } }
    }

    private func content(_ info: DownloadStore.CollectionInfo) -> some View {
        let downloads = app.downloads
        let order = Dictionary(info.songIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let pending = downloads.jobs(key, serverID: info.serverID)
            .sorted { (order[$0.song.id] ?? .max) < (order[$1.song.id] ?? .max) }
        let failed = pending.filter { $0.state == .failed }
        let active = pending.filter { $0.state == .downloading }
        let waiting = pending.filter { $0.state != .failed && $0.state != .downloading }
        let done = downloads.store.songs(in: info)
        return List {
            header(info, pending: pending, failed: failed.count, done: done)
                .listRowInsets(EdgeInsets(top: Space.cards, leading: Space.page, bottom: Space.tight, trailing: Space.page))
                .listRowSeparator(.hidden)
            if !failed.isEmpty {
                Section {
                    ForEach(failed, id: \.song.id) { job in
                        JobRow(job: job) { inspecting = job } retry: {
                            downloads.retry(job.song.id, key: key, serverID: job.serverID)
                        }
                    }
                } header: {
                    sectionHeader("失敗", failed.count)
                }
            }
            if !active.isEmpty {
                Section {
                    ForEach(active, id: \.song.id) { JobRow(job: $0) }
                } header: {
                    sectionHeader("下載中", active.count)
                }
            }
            if !waiting.isEmpty {
                Section {
                    ForEach(waiting, id: \.song.id) { JobRow(job: $0) }
                } header: {
                    sectionHeader("排隊／等待", waiting.count)
                }
            }
            if !done.isEmpty {
                Section {
                    if showsDone {
                        ForEach(Array(done.enumerated()), id: \.element.id) { i, song in
                            // 點一下從這首開始播這一組（已下載的）
                            Button { app.play(done, startAt: i) } label: { DoneRow(song: song, info: info) }
                                .buttonStyle(.plain)
                        }
                    }
                } header: {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showsDone.toggle() }
                    } label: {
                        sectionHeader("已完成", done.count, caret: showsDone ? .down : .right)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("downloadDetail.doneHeader")
                }
            }
            Section {
                if !pending.isEmpty {
                    Button("停止下載") { downloads.stop(key, serverID: info.serverID) }
                        .accessibilityIdentifier("downloadDetail.stop")
                }
                Button("移除這組", role: .destructive) { confirmingRemove = true }
                    .accessibilityIdentifier("downloadDetail.remove")
            } footer: {
                if !pending.isEmpty { Text("停止下載會保留已經下載的歌，之後可以再下載剩下的。") }
            }
        }
        .listStyle(.plain)
        .confirmationDialog("移除「\(info.name)」？", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                downloads.remove(info)
                dismiss()
            }
        } message: {
            Text("會刪除這一組已下載的歌（同時屬於其他專輯、播放清單的歌會留著），還沒下載完的也會取消。")
        }
        .alert(
            inspecting?.song.title ?? "", isPresented: Binding(get: { inspecting != nil }, set: { if !$0 { inspecting = nil } }),
            presenting: inspecting
        ) { job in
            Button("重試") { downloads.retry(job.song.id, key: key, serverID: job.serverID) }
            Button("關閉", role: .cancel) {}
        } message: { job in
            Text([job.error, job.detail].compactMap { $0 }.joined(separator: "\n"))
        }
    }

    // MARK: 上方

    private func header(_ info: DownloadStore.CollectionInfo, pending: [DownloadJob], failed: Int, done: [Song])
        -> some View
    {
        let downloads = app.downloads
        let status = downloads.status(key, serverID: info.serverID)
        let total = info.songIDs.count
        let remaining = max(0, total - done.count - failed)
        // 不在佇列裡、也還沒下載的（停止下載過、清單後來加了歌）
        let missing = max(0, total - done.count - pending.count)
        let paused = if case .paused = status { true } else { false }
        let warn = failed > 0 || status?.needsAttention == true
        let progress = downloads.progress(key, serverID: info.serverID)
        return VStack(alignment: .leading, spacing: Space.cards) {
            HStack(spacing: Space.row) {
                CoverImage(coverArt: info.coverArt, size: 88)
                VStack(alignment: .leading, spacing: Space.tight * 3) {
                    Text(info.name).font(.vSection).lineLimit(2)
                    Text(status?.title ?? (missing > 0 ? "部分下載" : "已下載"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(warn ? Sakura.warning : Sakura.text2)
                        .accessibilityIdentifier("downloadDetail.status")
                    Button {
                        nav.open(downloads.route(for: info))
                    } label: {
                        HStack(spacing: Space.tight) {
                            Text(info.isPlaylist ? "打開播放清單" : "打開專輯")
                            Image(ph: .caretRight)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Sakura.accent)
                    .accessibilityIdentifier("downloadDetail.open")
                }
            }
            VStack(alignment: .leading, spacing: Space.tight * 3) {
                if let progress {
                    ProgressView(value: min(1, progress.fraction)).tint(warn ? Sakura.warning : Sakura.accent)
                }
                Text(
                    "完成 \(done.count.formatted())／失敗 \(failed.formatted())／剩 \(remaining.formatted())／\(SettingsView.bytes(downloads.store.size(of: info)))"
                )
                .font(.vCallout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("downloadDetail.counts")
            }
            PlayShuffleButtons(play: { app.playInOrder(done) }, shuffle: { app.shufflePlay(done) })
                .disabled(done.isEmpty)
            let offline = app.connection.isOffline
            HStack(spacing: Space.cards) {
                if failed > 0 {
                    Button {
                        downloads.retryFailed(key, serverID: info.serverID)
                    } label: {
                        Label("全部重試（\(failed.formatted())）", ph: .arrowClockwise).frame(maxWidth: .infinity)
                    }
                    .disabled(offline)
                    .accessibilityIdentifier("downloadDetail.retryAll")
                }
                if paused {
                    Button {
                        downloads.resume(key, serverID: info.serverID)
                    } label: {
                        Label("繼續", ph: .playFill).frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("downloadDetail.resume")
                } else if pending.contains(where: \.state.isActive) {
                    Button {
                        downloads.pause(key, serverID: info.serverID)
                    } label: {
                        Label("暫停", ph: .pauseFill).frame(maxWidth: .infinity)
                    }
                    .accessibilityIdentifier("downloadDetail.pause")
                }
                if pending.isEmpty, missing > 0 {
                    Button {
                        Task { await downloadRest(info) }
                    } label: {
                        Label("下載剩下的 \(missing.formatted()) 首", ph: .arrowCircleDown).frame(maxWidth: .infinity)
                    }
                    .disabled(offline || fetchingRest)
                    .accessibilityIdentifier("downloadDetail.downloadRest")
                }
            }
            .buttonStyle(.glass)
            .controlSize(.large)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Sakura.text)
            .labelStyle(.titleAndIcon)
            if let restError {
                Text(restError).font(.vCallout).foregroundStyle(Sakura.danger)
            }
        }
    }

    private enum Caret { case down, right }

    private func sectionHeader(_ title: String, _ count: Int, caret: Caret? = nil) -> some View {
        HStack(spacing: Space.inline / 2) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            Text(count.formatted()).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            if let caret {
                Image(ph: .caretDown)
                    .rotationEffect(.degrees(caret == .down ? 0 : -90))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }

    /// 「下載剩下的」：向伺服器要這一組現在的歌，交給下載（已下載的直接略過）。
    private func downloadRest(_ info: DownloadStore.CollectionInfo) async {
        guard let client = app.client else { return }
        fetchingRest = true
        defer { fetchingRest = false }
        do {
            let songs =
                info.isPlaylist
                ? try await client.playlist(id: info.itemID).entry ?? [] : try await client.album(id: info.itemID).song ?? []
            let collection: DownloadCollection =
                info.isPlaylist ? .playlist(id: info.itemID, name: info.name) : .album(id: info.itemID, name: info.name)
            restError = nil
            app.download(songs, as: collection, coverArt: info.coverArt)
        } catch {
            restError = error.localizedDescription
        }
    }
}

/// 還沒完成的一首：歌名＋狀態（下載中：進度條和 MB；排隊：灰字，不畫空的進度條；等待網路、重試中、已暫停：灰字寫原因；
/// 失敗：紅色短原因，右邊重試鈕，點一下看完整錯誤）。
private struct JobRow: View {
    @Environment(AppModel.self) private var app
    let job: DownloadJob
    var inspect: (() -> Void)?
    var retry: (() -> Void)?

    var body: some View {
        let text = VStack(alignment: .leading, spacing: Space.tight * 2) {
            Text(job.song.title).lineLimit(1)
            detail
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        HStack(spacing: Space.row - 2) {
            // 只有失敗的可以點（看完整錯誤）；其他的不包按鈕，免得 disabled 把整列變灰
            if let inspect {
                Button(action: inspect) { text }.buttonStyle(.plain)
            } else {
                text
            }
            if let retry {
                Button(action: retry) { Image(ph: .arrowClockwise).font(.title3) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Sakura.accent)
                    .disabled(app.connection.isOffline)
                    .accessibilityLabel("重試")
                    .accessibilityIdentifier("downloadDetail.retry")
            }
        }
        .frame(minHeight: RowSize.compact - 2 * 6)
    }

    @ViewBuilder private var detail: some View {
        let downloads = app.downloads
        switch job.state {
        case .downloading:
            if downloads.network == .offline {
                note("等待網路")
            } else if downloads.network == .noWifi, downloads.wifiOnly {
                note("等待 Wi‑Fi")
            } else if let r = downloads.received[job.tag], r.written > 0 {
                HStack(spacing: Space.inline) {
                    ProgressView(value: r.fraction).tint(Sakura.accent)
                    Text("\(Self.mb(r.written))／\(Self.mb(r.expected)) MB")
                        .font(.vMono)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            } else {
                note("連線中")
            }
        case .queued: note("排隊中")
        case .waitingNetwork: note(job.error ?? "等待網路")
        case .retrying: note("重試中（第 \(job.attempts) 次）" + (job.error.map { " · \($0)" } ?? ""))
        case .paused: note(job.error.map { "已暫停：\($0)" } ?? "已暫停")
        case .failed:
            Text(job.error ?? "下載失敗").font(.subheadline).foregroundStyle(Sakura.danger).lineLimit(1)
        case .done: EmptyView()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
    }

    static func mb(_ bytes: Int64) -> String { String(format: "%.1f", Double(bytes) / 1_000_000) }
}

/// 已完成的一首：歌名、藝人，右邊打勾（Fill）和大小。
private struct DoneRow: View {
    @Environment(AppModel.self) private var app
    let song: Song
    let info: DownloadStore.CollectionInfo

    var body: some View {
        let size = app.downloads.store.records["\(info.serverID.uuidString)/\(song.id)"]?.size ?? 0
        HStack(spacing: Space.row - 2) {
            VStack(alignment: .leading, spacing: Space.tight) {
                Text(song.title)
                    .foregroundStyle(app.player.current?.id == song.id ? Sakura.accent : .primary)
                    .lineLimit(1)
                if let artist = song.artist {
                    Text(artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: Space.inline)
            Text(SettingsView.bytes(size)).font(.vMono).foregroundStyle(.secondary)
            Image(ph: .checkCircleFill).foregroundStyle(Sakura.accent).accessibilityLabel("已完成")
        }
        .frame(minHeight: RowSize.compact - 2 * 6)
        .contentShape(Rectangle())
        .accessibilityIdentifier("downloadDetail.done")
    }
}
