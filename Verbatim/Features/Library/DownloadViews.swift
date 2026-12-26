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
            let fraction = (Double(progress.done) + progress.current) / Double(max(progress.total, 1))
            Button {
                if let serverID = model.servers.currentID, let info = store.collection(collection, serverID: serverID) {
                    store.remove(info)
                }
            } label: {
                ZStack {
                    Circle().stroke(Sakura.line, lineWidth: 3)
                    Circle().trim(from: 0, to: fraction)
                        .stroke(Sakura.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(ph: .stopFill).font(.system(size: 9)).foregroundStyle(Sakura.accent)
                }
                .frame(width: 26, height: 26)
                .frame(width: 40, height: 40)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("下載中 \(progress.done)/\(progress.total)\(progress.failed > 0 ? "（\(progress.failed) 首失敗）" : "")，點一下取消")
        } else if let serverID = model.servers.currentID, let info = store.collection(collection, serverID: serverID),
            info.songIDs.count >= songs.count
        {
            Menu {
                Button("移除下載", role: .destructive) { store.remove(info) }
            } label: {
                Image(ph: .check).foregroundStyle(Sakura.accent)
            }
            .menuStyle(.button)
            .buttonStyle(CircleIconButtonStyle())
            .menuIndicator(.hidden)
            .fixedSize()
            .help("已下載（點擊可移除）")
        } else {
            Button {
                model.download(songs, as: collection, coverArt: coverArt)
            } label: {
                Image(ph: .downloadSimple)
            }
            .buttonStyle(CircleIconButtonStyle())
            .disabled(songs.isEmpty)
            .help("下載以離線播放")
        }
    }
}

/// 已下載：依專輯／播放清單分組，斷線時也能播放。
/// 已下載：依專輯／播放清單分組，斷線時也能播放。扁平樣式，跟其他頁面一致。
struct DownloadsView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded = Set<String>()

    var body: some View {
        let store = model.downloads
        let items = store.collections.filter { $0.serverID == model.servers.currentID }.sorted { $0.date > $1.date }
        Group {
            if items.isEmpty {
                ContentUnavailableView(
                    "還沒有下載", image: PhosphorName.downloadSimpleLight.asset, description: Text("在專輯或播放清單頁按「下載」，離線時也能播放"))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        // 總容量只是資訊，放在內容裡用一般文字（放工具列會被系統畫成玻璃按鈕，看起來像可以點）
                        Text("\(items.count) 組下載 · 共 \(ByteCountFormatter.string(fromByteCount: store.totalSize, countStyle: .file))")
                            .font(TypeRole.callout.font).foregroundStyle(.secondary)
                            .padding(.horizontal, 12).padding(.bottom, 8)
                        ForEach(items) { info in
                            DownloadCollectionRow(info: info, isExpanded: expanded.contains(info.id)) {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    if expanded.contains(info.id) { expanded.remove(info.id) } else { expanded.insert(info.id) }
                                }
                            }
                            if expanded.contains(info.id) {
                                // 縮排到與標題文字對齊：箭頭 20 ＋ 間距 14 ＋ 封面 48 ＋ 間距 14
                                TrackList(songs: store.songs(in: info), showsAlbum: info.isPlaylist, showsCover: true)
                                    .padding(.leading, 96) // scale-ok：對齊封面後的文字
                                    .padding(.bottom, 12)
                            }
                        }
                    }
                    .padding(.horizontal, Space.page)
                    .padding(.vertical, 16)
                }
            }
        }
        .navigationTitle("已下載")
    }
}

/// 一組下載：展開箭頭（獨立一欄）、封面、名稱與數量、下載進度、播放、移除。點整列可展開。
private struct DownloadCollectionRow: View {
    @Environment(AppModel.self) private var model
    let info: DownloadStore.CollectionInfo
    let isExpanded: Bool
    let toggle: () -> Void
    @State private var hovered = false

    var body: some View {
        let store = model.downloads
        let songs = store.songs(in: info)
        HStack(spacing: 14) {
            Image(ph: .caretRight)
                .font(.system(size: IconSize.inline))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 20)
            CoverArtView(coverID: info.coverArt, size: RowSize.coverLarge)
            VStack(alignment: .leading, spacing: 2) {
                Text(info.name).font(TypeRole.headline.font).lineLimit(1)
                Text(
                    "\(info.isPlaylist ? "播放清單" : "專輯") · \(songs.count)/\(info.songIDs.count) 首 · "
                        + ByteCountFormatter.string(fromByteCount: store.size(of: info), countStyle: .file)
                )
                .font(TypeRole.caption.font).foregroundStyle(.secondary)
            }
            Spacer()
            if let p = store.progress[info.key] {
                ProgressView(value: Double(p.done) + p.current, total: Double(max(p.total, 1))).frame(width: 80)
            }
            HStack(spacing: 16) {
                Button {
                    model.player.playInOrder(songs)
                } label: {
                    Image(ph: .playFill)
                }
                .disabled(songs.isEmpty)
                .help("播放")
                Button(role: .destructive) {
                    store.remove(info)
                } label: {
                    Image(ph: .trash)
                }
                .help("移除下載")
            }
            .buttonStyle(.borderless)
            .font(.system(size: IconSize.row))
        }
        .padding(.horizontal, 12)
        .frame(height: RowSize.large)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hovered ? Sakura.rowHover : .clear))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: toggle)
    }
}
