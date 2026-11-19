import Foundation

/// 歌詞時間軸：把 OpenSubsonic 的 structuredLyrics 轉成可以依播放時間查詢目前行數的形式。
struct LyricsTimeline: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        /// 秒；未同步的歌詞為 nil。
        let time: TimeInterval?
        let text: String
    }

    let lines: [Line]
    let synced: Bool

    init(_ lyrics: StructuredLyrics) {
        // offset > 0 代表歌詞要提早出現
        let offset = TimeInterval(lyrics.offset ?? 0) / 1000
        let raw = (lyrics.line ?? []).map { line in
            Line(time: lyrics.synced ? line.start.map { max(0, TimeInterval($0) / 1000 - offset) } : nil, text: line.value)
        }
        synced = lyrics.synced && raw.contains { $0.time != nil }
        lines = synced ? raw.sorted { ($0.time ?? 0) < ($1.time ?? 0) } : raw
    }

    /// 在 `time` 秒時應該亮起的那一行；第一行還沒開始或未同步時為 nil。
    func index(at time: TimeInterval) -> Int? {
        guard synced else { return nil }
        // 二分搜尋：最後一個 time <= 播放時間的行
        var low = 0
        var high = lines.count - 1
        var found: Int?
        while low <= high {
            let mid = (low + high) / 2
            if (lines[mid].time ?? 0) <= time {
                found = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return found
    }
}

/// 判斷什麼時候要向伺服器回報「播完一首」（Last.fm 規則：聽了一半或 4 分鐘，且歌曲長於 30 秒）。
/// 只累計實際播放的時間，拖動進度條不算。
struct ScrobbleTracker: Equatable, Sendable {
    let songID: String
    let duration: TimeInterval
    private(set) var listened: TimeInterval = 0
    private(set) var submitted = false
    private var lastPosition: TimeInterval?

    init(songID: String, duration: TimeInterval) {
        self.songID = songID
        self.duration = duration
    }

    var threshold: TimeInterval { min(duration / 2, 240) }

    /// 播放中定期呼叫。回傳 true 表示這次剛好達到門檻、應該送出 scrobble。
    mutating func update(position: TimeInterval, isPlaying: Bool) -> Bool {
        defer { lastPosition = position }
        guard isPlaying, let last = lastPosition else { return false }
        let delta = position - last
        // 正常播放每次只前進一點點；跳很遠或倒退代表 seek，不計入
        if delta > 0, delta < 2 { listened += delta }
        guard !submitted, duration > 30, listened >= threshold else { return false }
        submitted = true
        return true
    }

    /// seek 之後呼叫，避免把跳轉的距離算進去。
    mutating func resetPosition(_ position: TimeInterval) {
        lastPosition = position
    }
}
