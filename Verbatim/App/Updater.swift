import AppKit
import Combine
import Sparkle
import SwiftUI

/// 自動更新（Sparkle）。
///
/// 更新資訊（appcast）放在 GitHub repo 根目錄的 appcast.xml，由 scripts/release.sh 產生並用 EdDSA 簽章；
/// 網址和公鑰寫在 Info.plist（project.yml 的 SUFeedURL、SUPublicEDKey）。
/// 開發版（Debug）不啟動，免得在 Xcode 裡跑的時候一直跳出「有新版本」。
@MainActor
final class Updater: NSObject, ObservableObject {
    static let shared = Updater()

    @Published private(set) var canCheckForUpdates = false

    private var controller: SPUStandardUpdaterController!

    override private init() {
        super.init()
        #if DEBUG
        let start = false
        #else
        let start = true
        #endif
        controller = SPUStandardUpdaterController(startingUpdater: start, updaterDelegate: nil, userDriverDelegate: nil)
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheckForUpdates)
    }

    /// 每天在背景檢查一次（Sparkle 的預設間隔）
    var automaticallyChecksForUpdates: Bool {
        get { controller.updater.automaticallyChecksForUpdates }
        set { controller.updater.automaticallyChecksForUpdates = newValue }
    }

    var lastCheck: Date? { controller.updater.lastUpdateCheckDate }

    func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version)（\(build)）"
    }
}

/// App 選單裡的「檢查更新…」，放在「關於 Verbatim」下面
struct UpdateCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) { CheckForUpdatesButton() }
    }
}

private struct CheckForUpdatesButton: View {
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        Button("檢查更新…") { updater.checkForUpdates() }
            .disabled(!updater.canCheckForUpdates)
    }
}

/// 設定「一般」頁的版本與自動更新
struct UpdateSettingsSection: View {
    @ObservedObject private var updater = Updater.shared
    @State private var automatic = Updater.shared.automaticallyChecksForUpdates

    var body: some View {
        Section {
            LabeledContent("目前版本") {
                HStack {
                    Text(Updater.versionText).foregroundStyle(.secondary)
                    Button("檢查更新…") { updater.checkForUpdates() }
                        .disabled(!updater.canCheckForUpdates)
                }
            }
            Toggle("自動檢查更新", isOn: $automatic)
                .onChange(of: automatic) { _, value in updater.automaticallyChecksForUpdates = value }
        } header: {
            Text("更新")
        } footer: {
            if let last = updater.lastCheck {
                Text("上次檢查：\(last.formatted(.relative(presentation: .named)))")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
