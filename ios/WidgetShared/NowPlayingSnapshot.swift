import Foundation

// App 和小工具共用（兩個 target 都編這個資料夾）。規劃見 docs/IOS-WIDGET.md。

enum WidgetShared {
    /// 免費帳號第一次編譯時註冊的，不能改名。
    static let appGroup = "group.com.lumakes.verbatim"
    static let nowPlayingKind = "NowPlaying"
    static let playPauseControlKind = "com.lumakes.verbatim.control.play-pause"
    static let nextControlKind = "com.lumakes.verbatim.control.next"
    /// 點小工具（按鈕以外的地方）打開「正在播放」。
    static let nowPlayingURL = URL(string: "verbatim://now-playing")!

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }
    static var stateURL: URL? { container?.appending(path: "nowplaying.json") }
    /// App 先縮成約 300 px 再存：小工具的記憶體只有幾十 MB。
    static var coverURL: URL? { container?.appending(path: "cover.jpg") }
}

/// App 寫進 App Group 的 nowplaying.json：小工具、控制中心讀它來顯示。
struct NowPlayingSnapshot: Codable, Equatable, Sendable {
    var songID: String
    var title: String
    var artist: String?
    var album: String?
    /// 播放中或載入中（按了播放、正在下載）。
    var isPlaying: Bool
    /// 記錄當下的位置與長度（秒）；播放中的進度＝position＋(現在 − updatedAt)，交給系統的計時顯示。
    var position: TimeInterval
    var duration: TimeInterval
    var updatedAt: Date
    /// 訊號路徑的整體等級（bitPerfect、lossless…），還沒判斷出來是 nil。
    var quality: String?
    /// 品質燈的顏色，例如 #34D399。
    var qualityColor: String?
    /// 格式標籤，例如 FLAC 24/96。
    var format: String?
    var shuffle: Bool
    /// off、all、one
    var repeatMode: String
    /// cover.jpg 目前是哪一張封面（coverArt ID）；nil＝還沒有（顯示預設圖）。
    var coverArt: String?

    /// 播放中時這首歌開始的時間（進度條用）。
    var startDate: Date { updatedAt.addingTimeInterval(-position) }
    var endDate: Date { startDate.addingTimeInterval(duration) }

    static func load() -> NowPlayingSnapshot? {
        guard let url = WidgetShared.stateURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    func save() {
        guard let url = WidgetShared.stateURL, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
