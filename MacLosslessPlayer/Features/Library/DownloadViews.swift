import SwiftUI

/// 專輯／播放清單頁上的下載按鈕：未下載 → 下載中（進度）→ 已下載（可移除）。
struct DownloadButton: View {
    @Environment(AppModel.self) private var model
    let songs: [Song]
    let collection: DownloadCollection
    var coverArt: String?

    var body: some View {
        let store = model.downloads
        if let progress = store.progress[collection.key] {
            HStack(spacing: 6) {
                ProgressView(value: Double(progress.done) + progress.current, total: Double(max(progress.total, 1)))
                    .frame(width: 80)
                Text(progress.failed > 0 ? "\(progress.done)/\(progress.total)（\(progress.failed) 首失敗）" : "\(progress.done)/\(progress.total)")
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
        } else if let serverID = model.servers.currentID, let info = store.collection(collection, serverID: serverID),
            info.songIDs.count >= songs.count
        {
            Menu {
                Button("移除下載", role: .destructive) { store.remove(info) }
            } label: {
                Label("已下載", systemImage: "checkmark.circle.fill")
            }
            .fixedSize()
        } else {
            Button {
                model.download(songs, as: collection, coverArt: coverArt)
            } label: {
                Label("下載", systemImage: "arrow.down.circle")
            }
            .disabled(songs.isEmpty)
        }
    }
}

/// 已下載：依專輯／播放清單分組，斷線時也能播放。
struct DownloadsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let store = model.downloads
        let items = store.collections.filter { $0.serverID == model.servers.currentID }.sorted { $0.date > $1.date }
        Group {
            if items.isEmpty {
                ContentUnavailableView(
                    "還沒有下載", systemImage: "arrow.down.circle", description: Text("在專輯或播放清單頁按「下載」，離線時也能播放"))
            } else {
                List {
                    ForEach(items) { info in
                        DisclosureGroup {
                            let songs = store.songs(in: info)
                            ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                                HStack {
                                    Text(song.title)
                                    Spacer()
                                    Text(song.formatLabel).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { model.player.play(songs, startAt: index) }
                            }
                        } label: {
                            row(info)
                        }
                    }
                }
            }
        }
        .navigationTitle("已下載")
        .toolbar {
            ToolbarItem {
                Text("共 \(ByteCountFormatter.string(fromByteCount: store.totalSize, countStyle: .file))")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ info: DownloadStore.CollectionInfo) -> some View {
        let store = model.downloads
        let songs = store.songs(in: info)
        return HStack(spacing: 12) {
            CoverArtView(coverID: info.coverArt, size: 44, cornerRadius: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.name).font(.body.weight(.medium))
                Text(
                    "\(info.isPlaylist ? "播放清單" : "專輯") · \(songs.count)/\(info.songIDs.count) 首 · "
                        + ByteCountFormatter.string(fromByteCount: store.size(of: info), countStyle: .file)
                )
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let p = store.progress[info.key] {
                ProgressView(value: Double(p.done) + p.current, total: Double(max(p.total, 1))).frame(width: 80)
            }
            Button {
                model.player.play(songs)
            } label: {
                Image(systemName: "play.fill")
            }
            .buttonStyle(.borderless)
            .disabled(songs.isEmpty)
            Button(role: .destructive) {
                store.remove(info)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("移除下載")
        }
    }
}
