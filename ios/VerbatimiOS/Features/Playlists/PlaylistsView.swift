import SwiftUI

/// 播放清單分頁：喜愛的歌曲固定在最上面＋所有播放清單（依名稱）、工具列＋新增。見 docs/IOS-UI.md「播放清單」。
struct PlaylistsView: View {
    @Environment(AppModel.self) private var app
    /// 第一次向伺服器更新完成前，清單是空的不代表「沒有播放清單」。
    @State private var refreshed = false
    @State private var starredCount: Int?
    @State private var creating = false
    @State private var newName = ""

    private var sorted: [Playlist] {
        app.playlists.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            NavigationLink(value: Route.starred) {
                HStack(spacing: Space.row - 2) {
                    StarredCover(size: RowSize.coverLarge)
                    VStack(alignment: .leading, spacing: Space.tight) {
                        Text("喜愛的歌曲")
                        if let starredCount {
                            Text("\(starredCount) 首").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(minHeight: RowSize.large - 2 * 8)
            }
            .listRowSeparator(.hidden)

            // 區塊標題當一般的列：plain List 的 section header 會黏在頂端、字被系統改成灰色
            SectionHeader(title: "所有播放清單", meta: app.playlists.isEmpty ? nil : "\(app.playlists.count) 個")
                .listRowInsets(EdgeInsets(top: Space.section, leading: Space.page, bottom: Space.tight * 2, trailing: Space.page))
                .listRowSeparator(.hidden)

            if !app.playlists.isEmpty {
                ForEach(sorted) { list in
                    NavigationLink(value: Route.playlist(list)) { PlaylistRow(playlist: list) }
                }
            } else if refreshed {
                VStack(alignment: .leading, spacing: Space.tight) {
                    Text("伺服器上還沒有播放清單")
                    Text("按右上角的＋新增一個。").font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, Space.inline)
                .listRowSeparator(.hidden)
            } else {
                ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .navigationTitle("播放清單")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newName = ""
                    creating = true
                } label: {
                    Image.toolbar(.plus)
                }
                .accessibilityLabel("新增播放清單")
            }
        }
        .alert("新增播放清單", isPresented: $creating) {
            TextField("名稱", text: $newName)
            Button("新增") { app.createPlaylist(name: trimmedName) }
                .disabled(trimmedName.isEmpty)
            Button("取消", role: .cancel) {}
        }
        .refreshable { await load() }
        .task(id: app.libraryRevision) { await load() }
    }

    private var trimmedName: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func load() async {
        await app.refreshPlaylists()
        refreshed = true
        // 喜愛的首數要另外問伺服器；拿不到（離線）就不顯示，不擋住清單
        if let client = app.client, let starred = try? await client.starred() {
            starredCount = starred.song?.count ?? 0
        }
    }
}
