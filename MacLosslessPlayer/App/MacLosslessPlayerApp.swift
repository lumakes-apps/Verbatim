import SwiftUI

@main
struct MacLosslessPlayerApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            MainView()
                .environment(model)
                .frame(minWidth: 980, minHeight: 600)
        }
        .windowToolbarStyle(.unified)
        .commands { PlaybackCommands(player: model.player) }

        Settings {
            SettingsView()
                .environment(model)
        }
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
