import SwiftUI

@main
struct MacLosslessPlayerApp: App {
    /// 單元測試會以這個 APP 當 host 啟動：這時不建立 AppModel，避免讀取真正的 Keychain、設定與音訊裝置
    /// （重新建置後 Keychain 會跳出授權視窗，測試就卡住了）。
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    @State private var model: AppModel? = isRunningTests ? nil : AppModel()
    @AppStorage("showsMenuBarPlayer") private var showsMenuBarPlayer = !isRunningTests

    var body: some Scene {
        WindowGroup {
            if let model {
                MainView()
                    .environment(model)
                    .frame(minWidth: 980, minHeight: 600)
            } else {
                Text("測試中").frame(width: 200, height: 100)
            }
        }
        .windowToolbarStyle(.unified)
        .commands {
            if let model { PlaybackCommands(player: model.player) }
        }

        Settings {
            if let model {
                SettingsView()
                    .environment(model)
            }
        }

        MenuBarExtra(isInserted: $showsMenuBarPlayer) {
            if let model { MiniPlayerView().environment(model) }
        } label: {
            Image(systemName: model?.player.isPlaying == true ? "music.note" : "music.note.list")
        }
        .menuBarExtraStyle(.window)
    }
}

/// 選單列「控制」：⌘← / ⌘→ 上下首。播放／暫停不綁無修飾鍵的空白鍵（會吃掉文字欄位的空白），用鍵盤媒體鍵。
struct PlaybackCommands: Commands {
    let player: PlayerController

    var body: some Commands {
        CommandMenu("控制") {
            Button(player.isPlaying ? "暫停" : "播放") { player.togglePlayPause() }
            Button("下一首") { player.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button("上一首") { player.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
        }
    }
}
