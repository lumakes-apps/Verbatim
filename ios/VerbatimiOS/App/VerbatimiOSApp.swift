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
        }
    }
}
