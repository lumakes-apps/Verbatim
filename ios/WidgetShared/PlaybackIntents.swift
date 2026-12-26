import AppIntents

// 小工具、控制中心的按鈕。遵守 AudioPlaybackIntent，系統會在 App 的程序裡執行（App 沒在跑時在背景叫起來），
// 所以同一份檔案要同時編進 App 和小工具：小工具需要型別來畫按鈕，App 負責真正執行。
// 實際動作由 App 在 AppModel.init 交給 PlaybackCommands.handler；小工具的程序裡它一直是 nil。

enum PlaybackCommand: Sendable {
    case togglePlayPause
    case setPlaying(Bool)
    case next
    case previous
    case toggleShuffle
    case cycleRepeat
}

@MainActor
enum PlaybackCommands {
    static var handler: ((PlaybackCommand) async -> Void)?

    static func run(_ command: PlaybackCommand) async {
        // 保險：App 剛被叫起來、AppModel 還沒建立時等一下（最多 3 秒）
        for _ in 0..<30 where handler == nil { try? await Task.sleep(for: .milliseconds(100)) }
        await handler?(command)
    }
}

struct TogglePlayPauseIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "播放／暫停"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await PlaybackCommands.run(.togglePlayPause)
        return .result()
    }
}

struct NextTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "下一首"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await PlaybackCommands.run(.next)
        return .result()
    }
}

struct PreviousTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "上一首"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await PlaybackCommands.run(.previous)
        return .result()
    }
}

struct ToggleShuffleIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "隨機播放"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await PlaybackCommands.run(.toggleShuffle)
        return .result()
    }
}

struct CycleRepeatIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "重複播放"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await PlaybackCommands.run(.cycleRepeat)
        return .result()
    }
}

/// 控制中心的播放／暫停開關（ControlWidgetToggle 要 SetValueIntent）。
struct SetPlayingIntent: SetValueIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "播放／暫停"
    static let isDiscoverable = false

    @Parameter(title: "播放")
    var value: Bool

    @MainActor
    func perform() async throws -> some IntentResult {
        await PlaybackCommands.run(.setPlaying(value))
        return .result()
    }
}
