import SwiftUI

/// 設定的子頁面（設定 sheet 自己的導覽堆疊，和分頁的 Route 分開）。
enum SettingsPage: Hashable {
    case servers, addServer, playback, downloads, cache, diagnostics
}

/// 設定（從首頁齒輪打開的 sheet，有自己的導覽堆疊）：伺服器、播放、下載、快取、進階 > 診斷工具、關於。
/// 見 docs/IOS-UI.md「設定」。
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var path: [SettingsPage] = []
    /// 串流暫存＋封面（主頁的「快取」列）；回到主頁時重新計算。
    @State private var cacheBytes: Int64?

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                Section {
                    NavigationLink(value: SettingsPage.servers) { ServerSummary() }
                }

                Section {
                    NavigationLink(value: SettingsPage.playback) {
                        LabeledContent {
                            Text(app.settings.mode.title)
                        } label: {
                            SettingsLabel("播放", icon: .speakerHifi)
                        }
                    }
                    NavigationLink(value: SettingsPage.downloads) {
                        LabeledContent {
                            let bytes = app.downloads.store.totalSize
                            Text(bytes > 0 ? Self.bytes(bytes) : "")
                        } label: {
                            SettingsLabel("下載", icon: .arrowCircleDown)
                        }
                    }
                    NavigationLink(value: SettingsPage.cache) {
                        LabeledContent {
                            Text(cacheBytes.map(Self.bytes) ?? "")
                        } label: {
                            SettingsLabel("快取", icon: .database)
                        }
                    }
                }

                Section("進階") {
                    NavigationLink(value: SettingsPage.diagnostics) {
                        SettingsLabel("診斷工具", icon: .stethoscope)
                    }
                }

                Section {
                    LabeledContent {
                        Text(Self.version)
                    } label: {
                        SettingsLabel("版本", icon: .info)
                    }
                    Link(destination: Self.sourceURL) {
                        LabeledContent {
                            Text("GitHub").foregroundStyle(.secondary)
                        } label: {
                            SettingsLabel("原始碼", icon: .code)
                        }
                    }
                    // 連結預設是強調色；設定列的標題維持一般文字色，和其他列一樣
                    .tint(.primary)
                } header: {
                    Text("關於")
                } footer: {
                    // Markdown 連結要寫在字面字串裡（插值進去的字不會解析成連結）
                    Text("Verbatim 是開放原始碼軟體，以 [GPL-3.0](https://github.com/tony13382/APP-MacLosslessPlayer/blob/main/LICENSE) 授權釋出。")
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .navigationDestination(for: SettingsPage.self) { page in
                switch page {
                case .servers: ServerSettingsPage()
                case .addServer: LoginView(dismissOnSuccess: true)
                case .playback: PlaybackSettingsPage()
                case .downloads: DownloadSettingsPage()
                case .cache: CacheSettingsPage()
                case .diagnostics: DiagnosticsView()
                }
            }
            .task {
                await app.ping()
            }
            .task {
                let audio = await app.player.cache.totalSize()
                cacheBytes = audio + Int64(ImageStore.shared.diskUsage)
            }
        }
        .onAppear(perform: debugLaunch)
    }

    static let sourceURL = URL(string: "https://github.com/tony13382/APP-MacLosslessPlayer")!

    /// 「0.1.0（1）」
    static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(short)（\($0)）" } ?? short
    }

    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file, spellsOutZero: false))
    }

    // MARK: Debug

    #if DEBUG
    /// 只在第一次打開設定時推進子頁（之後手動打開設定不再自動跳）。
    private static var debugApplied = false
    #endif

    /// VERBATIM_DEBUG_SETTINGS=servers｜playback｜downloads｜cache、VERBATIM_DEBUG_TAB=diagnostics：打開設定後推進那一頁。
    private func debugLaunch() {
        #if DEBUG
        guard !Self.debugApplied else { return }
        Self.debugApplied = true
        let page: SettingsPage? =
            if DebugLaunch.tab == "diagnostics" { .diagnostics } else {
                switch DebugLaunch.settings {
                case "servers": .servers
                case "playback": .playback
                case "downloads": .downloads
                case "cache": .cache
                case "add": .addServer
                default: nil
                }
            }
        if let page { path = [page] }
        #endif
    }
}

/// 設定列的圖示＋標題：圓角方塊裡放 Phosphor Light（iOS「設定」App 的樣子），底色用主要按鈕的粉（和 Android 的釘選卡片同一組顏色）。
struct SettingsLabel: View {
    let title: String
    let icon: Ph

    init(_ title: String, icon: Ph) {
        self.title = title
        self.icon = icon
    }

    var body: some View {
        // 不用 Label：Form／List 裡 Label 的圖示位置畫不出自訂符號（iOS 27.2 模擬器實測，方塊有、圖案不見）
        HStack(spacing: Space.row) {
            SettingsIcon(icon)
            Text(title)
        }
    }
}

/// `tint` 給 nil 用主要按鈕的粉底；破壞性的列（登出）用危險色底＋白色圖案。
struct SettingsIcon: View {
    let icon: Ph
    var size: CGFloat = 28
    var tint: Color?

    init(_ icon: Ph, size: CGFloat = 28, tint: Color? = nil) {
        self.icon = icon
        self.size = size
        self.tint = tint
    }

    var body: some View {
        Image(ph: icon)
            .font(.system(size: size * 0.62))
            .foregroundStyle(tint == nil ? Sakura.onPrimary : .white)
            .frame(width: size, height: size)
            // 和封面同一套比例（邊長 / 6），28 的方塊約等於系統設定的圓角
            .background(tint ?? Sakura.primaryFill, in: RoundedRectangle(cornerRadius: Radius.cover(size)))
    }
}

/// 設定主頁最上面的目前伺服器：名稱、帳號＠主機、連線狀態與延遲。
private struct ServerSummary: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: Space.row) {
            SettingsIcon(.hardDrives, size: 48)
            VStack(alignment: .leading, spacing: Space.tight) {
                if let profile = app.servers.current {
                    Text(profile.name).font(.headline).lineLimit(1)
                    Text("\(profile.username) · \(profile.baseURL.host() ?? profile.baseURL.absoluteString)")
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                ConnectionStatus(connection: app.connection)
            }
        }
        .padding(.vertical, Space.tight * 2)
    }
}

/// 「● 已連線 · 23 ms」「連線中…」或紅字的錯誤。
private struct ConnectionStatus: View {
    let connection: ConnectionState

    var body: some View {
        HStack(spacing: Space.tight * 3) {
            switch connection {
            case .connected(_, let latency):
                Circle().fill(Sakura.success).frame(width: Dot.small, height: Dot.small)
                Text("已連線 · \(latency) ms").foregroundStyle(.secondary)
            case .connecting:
                Text("連線中…").foregroundStyle(.secondary)
            case .failed(let message):
                Circle().fill(Sakura.danger).frame(width: Dot.small, height: Dot.small)
                Text(message).foregroundStyle(Sakura.danger).lineLimit(2)
            case .noServer:
                Text("沒有伺服器").foregroundStyle(.secondary)
            }
        }
        .font(.footnote)
    }
}
