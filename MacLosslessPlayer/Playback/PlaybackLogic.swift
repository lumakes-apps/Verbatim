import Foundation

/// 歌詞時間軸：把 OpenSubsonic 的 structuredLyrics 轉成可以依播放時間查詢目前行數的形式。
struct LyricsTimeline: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        /// 秒；未同步的歌詞為 nil。
        let time: TimeInterval?
        let text: String
    }

    /// 同一個時間點的幾行（例如原文＋翻譯）一起顯示、一起亮。
    struct Group: Equatable, Sendable {
        let time: TimeInterval?
        let lines: [String]
    }

    let lines: [Line]
    let groups: [Group]
    let synced: Bool

    init(_ lyrics: StructuredLyrics) {
        // offset > 0 代表歌詞要提早出現
        let offset = TimeInterval(lyrics.offset ?? 0) / 1000
        let raw = (lyrics.line ?? []).map { line in
            Line(time: lyrics.synced ? line.start.map { max(0, TimeInterval($0) / 1000 - offset) } : nil, text: line.value)
        }
        synced = lyrics.synced && raw.contains { $0.time != nil }
        // 依時間排序；同一時間保持原本順序（原文在前、翻譯在後）
        lines = synced
            ? raw.enumerated().sorted { ($0.element.time ?? 0, $0.offset) < ($1.element.time ?? 0, $1.offset) }.map(\.element)
            : raw
        groups = Self.group(lines, synced: synced)
    }

    /// 多份同步歌詞（不同語言）依時間合併成一份：同一時間的行會被分在同一組。
    static func merged(_ all: [StructuredLyrics]) -> StructuredLyrics? {
        let synced = all.filter { $0.synced }
        guard synced.count > 1 else { return synced.first ?? all.first }
        let lines = synced.flatMap { lyrics in
            (lyrics.line ?? []).map { StructuredLyrics.Line(start: $0.start.map { $0 - (lyrics.offset ?? 0) }, value: $0.value) }
        }
        return StructuredLyrics(lang: nil, synced: true, offset: nil, line: lines)
    }

    private static func group(_ lines: [Line], synced: Bool) -> [Group] {
        guard synced else { return lines.map { Group(time: nil, lines: [$0.text]) } }
        var groups: [Group] = []
        for line in lines {
            if let last = groups.last, let t = line.time, let lt = last.time, abs(t - lt) < 0.001 {
                groups[groups.count - 1] = Group(time: lt, lines: last.lines + [line.text])
            } else {
                groups.append(Group(time: line.time, lines: [line.text]))
            }
        }
        return groups
    }

    /// 在 `time` 秒時應該亮起的那一組；第一組還沒開始或未同步時為 nil。
    func index(at time: TimeInterval) -> Int? {
        guard synced else { return nil }
        // 二分搜尋：最後一個 time <= 播放時間的組
        var low = 0
        var high = groups.count - 1
        var found: Int?
        while low <= high {
            let mid = (low + high) / 2
            if (groups[mid].time ?? 0) <= time {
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

/// 藝人排序與 A–Z 分組：優先用排序標籤（sortName），沒有就用名稱；中文轉拼音、日文轉羅馬拼音後再排。
enum ArtistIndexing {
    struct Section: Identifiable, Equatable {
        let letter: String
        let artists: [Artist]
        var id: String { letter }
    }

    static let letters = (65...90).map { String(UnicodeScalar($0)!) } + ["#"]

    /// 用來排序與分組的字串：拉丁字母、小寫、去掉聲調。
    static func sortKey(name: String, sortName: String?) -> String {
        let base = sortName.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } ?? name
        let latin = base.applyingTransform(.toLatin, reverse: false) ?? base  // 中文 → 拼音、假名 → 羅馬拼音
        let plain = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        return plain.lowercased().trimmingCharacters(in: .whitespaces)
    }

    /// A–Z；數字、符號或無法轉換的字元歸到 #。
    static func letter(for key: String) -> String {
        guard let first = key.unicodeScalars.first, ("a"..."z").contains(Character(first)) else { return "#" }
        return String(Character(first)).uppercased()
    }

    static func sections(_ artists: [Artist]) -> [Section] {
        grouped(artists, name: \.name, sortName: \.sortName).map { Section(letter: $0.letter, artists: $0.items) }
    }

    /// 通用版：藝人、專輯、歌曲都用同一套排序與分組。
    static func grouped<T>(_ items: [T], name: (T) -> String, sortName: (T) -> String?) -> [(letter: String, items: [T])] {
        let keyed = items.map { (item: $0, key: sortKey(name: name($0), sortName: sortName($0))) }
            .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        var groups: [String: [T]] = [:]
        for k in keyed { groups[letter(for: k.key), default: []].append(k.item) }
        return letters.compactMap { letter in groups[letter].map { (letter, $0) } }
    }
}
