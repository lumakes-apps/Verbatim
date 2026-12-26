import AppIntents
import SwiftUI
import WidgetKit

// 小工具 extension：正在播放（主畫面小、中）＋控制中心的播放／暫停、下一首。
// 資料由 App 寫進 App Group（WidgetShared/NowPlayingSnapshot.swift），按鈕的 intent 在 App 的程序裡執行。

@main
struct VerbatimWidgets: WidgetBundle {
    var body: some Widget {
        NowPlayingWidget()
        PlayPauseControl()
        NextTrackControl()
    }
}

// MARK: - 正在播放

struct NowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: WidgetShared.nowPlayingKind, intent: NowPlayingConfiguration.self, provider: NowPlayingProvider()
        ) { entry in
            NowPlayingEntryView(entry: entry)
        }
        .configurationDisplayName("正在播放")
        .description("目前播放的歌和播放控制。長按 >「編輯小工具」可以換成封面樣式。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

/// 「編輯小工具」裡的選項。
struct NowPlayingConfiguration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "正在播放"
    static let description = IntentDescription("選擇小工具的樣式。")

    @Parameter(title: "樣式", default: .card)
    var style: StyleOption

    enum StyleOption: String, AppEnum {
        case card, cover

        static let typeDisplayRepresentation: TypeDisplayRepresentation = "樣式"
        static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
            .card: "卡片",
            .cover: "封面",
        ]
    }
}

struct NowPlayingEntry: TimelineEntry {
    let date: Date
    let state: NowPlayingSnapshot?
    let cover: UIImage?
    let style: NowPlayingStyle
}

struct NowPlayingProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> NowPlayingEntry {
        NowPlayingEntry(date: .now, state: nil, cover: nil, style: .card)
    }

    func snapshot(for configuration: NowPlayingConfiguration, in context: Context) async -> NowPlayingEntry {
        entry(configuration, state: NowPlayingSnapshot.load())
    }

    func timeline(for configuration: NowPlayingConfiguration, in context: Context) async -> Timeline<NowPlayingEntry> {
        let state = NowPlayingSnapshot.load()
        var entries = [entry(configuration, state: state)]
        // App 每次換曲、播放／暫停都會請系統重新載入。這首該播完了還沒有新資料，多半是 App 被關掉了：改顯示暫停，
        // 不然小工具會一直停在「播放中」。
        if var stale = state, stale.isPlaying, stale.duration > 0 {
            let end = stale.endDate.addingTimeInterval(15)
            stale.isPlaying = false
            stale.position = stale.duration
            entries.append(entry(configuration, state: stale, date: end))
        }
        return Timeline(entries: entries, policy: .never)
    }

    private func entry(_ configuration: NowPlayingConfiguration, state: NowPlayingSnapshot?, date: Date = .now)
        -> NowPlayingEntry
    {
        let cover = state?.coverArt != nil ? WidgetShared.coverURL.flatMap { UIImage(contentsOfFile: $0.path) } : nil
        return NowPlayingEntry(
            date: date, state: state, cover: cover, style: configuration.style == .cover ? .cover : .card)
    }
}

struct NowPlayingEntryView: View {
    let entry: NowPlayingEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        let model = NowPlayingWidgetModel(
            state: entry.state, cover: entry.cover, style: entry.style,
            size: family == .systemMedium ? .medium : .small, tinted: renderingMode == .accented)
        NowPlayingWidgetView(model: model)
            .containerBackground(for: .widget) { NowPlayingWidgetBackground(model: model) }
            .widgetURL(WidgetShared.nowPlayingURL)
    }
}

// MARK: - 控制中心

/// 播放／暫停：開關顯示目前狀態（播放中＝開）。也能放到鎖定畫面下方、動作按鈕。
struct PlayPauseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetShared.playPauseControlKind, provider: PlayingValueProvider()) {
            isPlaying in
            ControlWidgetToggle("Verbatim", isOn: isPlaying, action: SetPlayingIntent()) { on in
                // 圖示是按下去會做的事（和 App 的播放鈕一樣）
                Label(on ? "播放中" : "已暫停", image: on ? Ph.pauseFill.assetName : Ph.playFill.assetName)
            }
        }
        .displayName("播放／暫停")
        .description("播放或暫停 Verbatim。")
    }
}

struct PlayingValueProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        NowPlayingSnapshot.load()?.isPlaying ?? false
    }
}

struct NextTrackControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: WidgetShared.nextControlKind) {
            ControlWidgetButton(action: NextTrackIntent()) {
                Label("下一首", image: Ph.skipForwardFill.assetName)
            }
        }
        .displayName("下一首")
        .description("跳到 Verbatim 的下一首。")
    }
}
