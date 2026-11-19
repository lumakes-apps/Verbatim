import SwiftUI

/// Apple Music 式三欄：側欄 / 內容區 / 右側檢視器（佇列、歌詞、訊號路徑）。
struct MainView: View {
    @Environment(AppModel.self) private var model
    @State private var selection: SidebarSelection? = .library(.albums)
    @State private var path = NavigationPath()
    @State private var searchText = ""
    @State private var showsInspector = true
    @State private var inspectorTab: InspectorTab = .queue

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            Sidebar(selection: $selection)
        } detail: {
            NavigationStack(path: $path) {
                content
                    .navigationDestination(for: Album.self) { AlbumDetailView(album: $0) }
                    .navigationDestination(for: Artist.self) { ArtistDetailView(artist: $0) }
            }
        }
        .searchable(text: $searchText, placement: .sidebar, prompt: "搜尋")
        .inspector(isPresented: $showsInspector) {
            InspectorPanel(tab: $inspectorTab)
                .inspectorColumnWidth(min: 260, ideal: 320)
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                PlayerBar {
                    inspectorTab = .signalPath
                    showsInspector = true
                }
            }
            ToolbarItem(placement: .primaryAction) {
                VolumeControl()
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showsInspector.toggle()
                } label: {
                    Label("檢視器", systemImage: "sidebar.right")
                }
            }
        }
        .onChange(of: selection) { path = NavigationPath() }
        .onChange(of: searchText) { path = NavigationPath() }
        .sheet(isPresented: $model.showsLogin) {
            LoginView(canCancel: model.servers.current != nil)
        }
    }

    @ViewBuilder private var content: some View {
        if model.client == nil {
            ContentUnavailableView("尚未連線到 Navidrome", systemImage: "server.rack", description: Text("請先登入伺服器"))
        } else if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
            SearchResultsView(query: searchText)
        } else {
            switch selection ?? .library(.albums) {
            case .library(.recentlyAdded): AlbumGridView(title: "最近加入", type: .newest)
            case .library(.albums): AlbumGridView(title: "專輯", type: .alphabeticalByName)
            case .library(.artists): ArtistListView()
            case .library(.songs): SongListView()
            case .library(.starred): StarredView()
            case .library(.downloads): DownloadsView()
            case .playlist(let id): PlaylistDetailView(playlistID: id)
            }
        }
    }
}

enum SidebarSelection: Hashable {
    case library(SidebarItem)
    case playlist(String)
}

struct Sidebar: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: SidebarSelection?
    @State private var creatingPlaylist = false
    @State private var newName = ""

    var body: some View {
        List(selection: $selection) {
            Section("資料庫") {
                ForEach(SidebarItem.library) { item in
                    Label(item.title, systemImage: item.symbol).tag(SidebarSelection.library(item))
                }
            }
            Section {
                ForEach(model.playlists) { list in
                    Label(list.name, systemImage: "music.note.list").tag(SidebarSelection.playlist(list.id))
                }
            } header: {
                HStack {
                    Text("播放清單")
                    Spacer()
                    Button {
                        newName = ""
                        creatingPlaylist = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("新增播放清單")
                }
            }
        }
        .alert("新增播放清單", isPresented: $creatingPlaylist) {
            TextField("名稱", text: $newName)
            Button("建立") { if !newName.isEmpty { model.createPlaylist(name: newName, songs: []) } }
            Button("取消", role: .cancel) {}
        }
        .navigationSplitViewColumnWidth(min: 190, ideal: 220)
        .safeAreaInset(edge: .bottom) { ServerMenu().padding(10) }
    }
}

/// 側欄底部：目前伺服器、連線狀態、切換／新增伺服器。
struct ServerMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            ForEach(model.servers.profiles) { profile in
                Button {
                    model.switchServer(profile.id)
                } label: {
                    if profile.id == model.servers.currentID {
                        Label(profile.name, systemImage: "checkmark")
                    } else {
                        Text(profile.name)
                    }
                }
            }
            Divider()
            Button("新增伺服器…") { model.showsLogin = true }
            if let current = model.servers.current {
                Button("移除「\(current.name)」", role: .destructive) { model.removeServer(current.id) }
            }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(statusColor).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.servers.current?.name ?? "未登入").font(.callout.weight(.medium))
                    Text(statusText).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }

    private var statusColor: Color {
        switch model.connection {
        case .connected: .green
        case .connecting: .yellow
        case .failed: .red
        case .noServer: .gray
        }
    }

    private var statusText: String {
        switch model.connection {
        case .connected(let info): "Navidrome \(info.serverVersion?.split(separator: " ").first ?? "")"
        case .connecting: "連線中…"
        case .failed(let message): message
        case .noServer: "點這裡新增伺服器"
        }
    }
}

struct InspectorPanel: View {
    @Binding var tab: InspectorTab

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $tab) {
                ForEach(InspectorTab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(12)
            Group {
                switch tab {
                case .queue: QueueView()
                case .lyrics: LyricsView()
                case .signalPath: SignalPathView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

enum SidebarItem: String, Identifiable, Hashable {
    case recentlyAdded, artists, albums, songs, starred, downloads

    static let library: [SidebarItem] = [.recentlyAdded, .artists, .albums, .songs, .starred, .downloads]
    var id: String { rawValue }

    var title: String {
        switch self {
        case .recentlyAdded: "最近加入"
        case .artists: "藝人"
        case .albums: "專輯"
        case .songs: "歌曲"
        case .starred: "喜愛"
        case .downloads: "已下載"
        }
    }

    var symbol: String {
        switch self {
        case .recentlyAdded: "clock"
        case .artists: "music.mic"
        case .albums: "square.stack"
        case .songs: "music.note"
        case .starred: "heart"
        case .downloads: "arrow.down.circle"
        }
    }
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case queue, lyrics, signalPath

    var id: String { rawValue }

    var title: String {
        switch self {
        case .queue: "佇列"
        case .lyrics: "歌詞"
        case .signalPath: "訊號路徑"
        }
    }
}
