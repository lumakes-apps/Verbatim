import SwiftUI

/// Apple Music 式三欄：側欄 / 內容區 / 右側檢視器（佇列、歌詞、訊號路徑）。
/// 目前只有骨架，各區內容在 Phase 1–2 補上。
struct MainView: View {
    @State private var selection: SidebarItem? = .albums
    @State private var showsInspector = true
    @State private var inspectorTab: InspectorTab = .queue

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Section("資料庫") {
                    ForEach(SidebarItem.library) { item in
                        Label(item.title, systemImage: item.symbol).tag(item)
                    }
                }
                Section("播放清單") {}
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        } detail: {
            ContentUnavailableView(
                selection?.title ?? "", systemImage: selection?.symbol ?? "music.note",
                description: Text("尚未連線到 Navidrome"))
        }
        .inspector(isPresented: $showsInspector) {
            VStack(spacing: 0) {
                Picker("", selection: $inspectorTab) {
                    ForEach(InspectorTab.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(12)
                ContentUnavailableView(inspectorTab.title, systemImage: inspectorTab.symbol)
            }
            .inspectorColumnWidth(min: 260, ideal: 300)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showsInspector.toggle()
                } label: {
                    Label("檢視器", systemImage: "sidebar.right")
                }
            }
        }
    }
}

enum SidebarItem: String, Identifiable, Hashable {
    case recentlyAdded, artists, albums, songs, downloads

    static let library: [SidebarItem] = [.recentlyAdded, .artists, .albums, .songs, .downloads]
    var id: String { rawValue }

    var title: String {
        switch self {
        case .recentlyAdded: "最近加入"
        case .artists: "藝人"
        case .albums: "專輯"
        case .songs: "歌曲"
        case .downloads: "已下載"
        }
    }

    var symbol: String {
        switch self {
        case .recentlyAdded: "clock"
        case .artists: "music.mic"
        case .albums: "square.stack"
        case .songs: "music.note"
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

    var symbol: String {
        switch self {
        case .queue: "list.bullet"
        case .lyrics: "quote.bubble"
        case .signalPath: "waveform.path"
        }
    }
}

#Preview {
    MainView()
}
