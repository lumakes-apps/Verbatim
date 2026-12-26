import AudioCore
import SwiftUI

@main
struct VerbatimiOSApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
        }
        .onChange(of: scenePhase) { _, phase in
            // 背景中停用音訊工作階段後可能無法再啟用，換取樣率時就不走「停用再啟用」那條路
            OutputConfigurator.isInBackground = phase == .background
            // 下載：進背景時一次補一批任務，回前景照「同時下載」補（見 DownloadManager.fill）
            app.downloads.scenePhaseChanged(background: phase == .background)
        }
        // 離線下載在背景完成、App 被暫停或被系統關掉時，系統會在背景叫醒 App 交付下載事件（見 DownloadManager）
        .backgroundTask(.urlSession(DownloadManager.sessionID)) { [app] in
            await app.downloads.handleBackgroundEvents()
        }
    }
}
