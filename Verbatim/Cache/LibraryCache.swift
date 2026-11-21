import Foundation

/// 媒體庫資料（藝人、專輯、歌曲、播放清單列表）的本機快取：
/// `~/Library/Application Support/<bundle>/library/<server>/<key>.json`。
/// 每份資料記下抓取時伺服器的 lastScan；伺服器沒有重新掃描過，就不必再抓。
actor LibraryCache {
    struct Entry<T: Codable & Sendable>: Codable, Sendable {
        let items: T
        /// 抓取當時伺服器回報的上次掃描時間。
        let lastScan: String?
        let savedAt: Date
    }

    let root: URL

    init(root: URL? = nil) {
        self.root =
            root
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: Bundle.main.bundleIdentifier ?? "Verbatim").appending(path: "library")
    }

    func load<T: Codable & Sendable>(_ key: String, serverID: UUID, as: T.Type = T.self) -> Entry<T>? {
        guard let data = try? Data(contentsOf: url(key, serverID)) else { return nil }
        return try? JSONDecoder().decode(Entry<T>.self, from: data)
    }

    func save<T: Codable & Sendable>(_ items: T, key: String, serverID: UUID, lastScan: String?) {
        let url = url(key, serverID)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(Entry(items: items, lastScan: lastScan, savedAt: Date())) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// 原地修改快取內容（例如加星號、評分後同步到快取），保留原本的 lastScan 與 savedAt，
    /// 不影響「要不要向伺服器重抓」的判斷。沒有快取就不做事。
    func modify<T: Codable & Sendable>(_ key: String, serverID: UUID, as: T.Type, _ change: @Sendable (inout T) -> Void) {
        guard let entry = load(key, serverID: serverID, as: T.self) else { return }
        var items = entry.items
        change(&items)
        if let data = try? JSONEncoder().encode(Entry(items: items, lastScan: entry.lastScan, savedAt: entry.savedAt)) {
            try? data.write(to: url(key, serverID), options: .atomic)
        }
    }

    /// 需要重新抓：沒有快取、伺服器 lastScan 不同，或拿不到 lastScan 而快取超過一小時。
    nonisolated static func isStale(cachedScan: String?, savedAt: Date, serverScan: String?, now: Date = Date()) -> Bool {
        guard let serverScan else { return now.timeIntervalSince(savedAt) > 3600 }
        return cachedScan != serverScan
    }

    func clear(serverID: UUID? = nil) {
        try? FileManager.default.removeItem(at: serverID.map { root.appending(path: $0.uuidString) } ?? root)
    }

    private func url(_ key: String, _ serverID: UUID) -> URL {
        root.appending(path: serverID.uuidString).appending(path: "\(key).json")
    }
}
