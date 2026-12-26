import Foundation

/// 隨機模式用的打亂順序（規格：docs/SHUFFLE.md「演算法」；Android 的 SmartShuffle.kt 照同一份規格、用同一組測試）。
/// 1. 散開（Spotify 2014）：同一位藝人、同一張專輯的歌平均攤在整份清單上，間距隨機抖動。
/// 2. 相鄰保證：排得開就不讓同一位藝人、同一張專輯連續出現（第一首也要避開 `previous`）。
/// 3. 少重複（Spotify 2025）：最近 14 天播過的歌盡量往後放。
enum SmartShuffle {
    /// 相鄰保證往前、往後找的範圍：整份都是同一位藝人時也只要 O(n·W)。
    static let window = 64
    /// 播過幾天內的歌要往後推。
    static let freshDays = 14.0
    /// 有最近播過的歌時，產生幾個候選順序挑最好的。
    static let candidates = 5

    /// `previous`：會排在第一首前面的那首（開隨機時是目前這首；新一輪是上一輪最後一首；點歌時是點的那首）。
    static func shuffle(_ songs: [Song], previous: Song?) -> [Song] {
        var rng = SystemRandomNumberGenerator()
        return shuffle(songs, previous: previous, now: .now, using: &rng)
    }

    static func shuffle<R: RandomNumberGenerator>(
        _ songs: [Song], previous: Song?, now: Date, using rng: inout R
    ) -> [Song] {
        guard songs.count > 1 else { return songs }
        var table = KeyTable()
        let keys = songs.map { table.keys(for: $0) }
        let previousKeys = previous.map { table.keys(for: $0) }
        let penalty = songs.map { Self.penalty(played: $0.played, now: now) }

        // 衝突等級：0 = 沒關係，1 = 同藝人，2 = 同專輯。-1 代表 previous（可能沒有）
        func level(_ a: Int, _ b: Int) -> Int {
            guard let ka = a < 0 ? previousKeys : keys[a] else { return 0 }
            let kb = keys[b]
            if let x = ka.album, let y = kb.album, x == y { return 2 }
            for artist in ka.artists where kb.artists.contains(artist) { return 1 }
            return 0
        }

        let all = Array(songs.indices)
        let count = penalty.contains { $0 > 0 } ? candidates : 1
        var best: (score: Double, order: [Int])?
        for _ in 0..<count {
            var order = spread(all, key: { keys[$0].artistGroup }, rng: &rng) { group, r in
                spread(group, key: { keys[$0].albumGroup }, rng: &r) { g, r in g.shuffled(using: &r) }
            }
            arrange(&order, level: level)
            let score = order.enumerated().reduce(0.0) { $0 + penalty[$1.element] / Double($1.offset + 1) }
            if best == nil || score < best!.score { best = (score, order) }  // 同分取先產生的
        }
        return best!.order.map { songs[$0] }
    }

    // MARK: 第 1 步：散開

    /// 依 key 分組；每組先用 `inner` 排好組內順序，再平均攤在 0–1 之間（隨機起點，間距 1/n ± 0.1/n），最後全部照位置排序。
    private static func spread<R: RandomNumberGenerator>(
        _ items: [Int], key: (Int) -> Int, rng: inout R, inner: ([Int], inout R) -> [Int]
    ) -> [Int] {
        // 組照第一次出現的順序處理（不用 Dictionary 的走訪順序），固定亂數種子時結果才會一樣
        var order: [Int] = []
        var groups: [Int: [Int]] = [:]
        for item in items {
            let k = key(item)
            if groups[k] == nil { order.append(k) }
            groups[k, default: []].append(item)
        }
        var placed: [(position: Double, item: Int)] = []
        placed.reserveCapacity(items.count)
        for k in order {
            let group = inner(groups[k]!, &rng)
            let n = Double(group.count)
            let offset = Double.random(in: 0..<1, using: &rng) / n
            for (j, item) in group.enumerated() {
                let jitter = (Double.random(in: 0..<1, using: &rng) * 0.2 - 0.1) / n
                placed.append((offset + Double(j) / n + jitter, item))
            }
        }
        return placed.sorted { $0.position < $1.position }.map(\.item)
    }

    // MARK: 第 2 步：相鄰保證

    /// 從頭檢查每一首和它前一首（第一首和 previous）：衝突時先試完全不衝突，不行再接受較輕的衝突。
    /// (a) 往後找一首可以接在前一首後面的移過來；(b) 找不到就把這首往前塞到不衝突的空隙。
    private static func arrange(_ list: inout [Int], level: (Int, Int) -> Int) {
        let n = list.count
        var i = 0
        while i < n {
            let left = i == 0 ? -1 : list[i - 1]
            let lv = level(left, list[i])
            search: for t in 0..<lv {
                for j in (i + 1)..<min(n, i + 1 + window) where level(left, list[j]) <= t {
                    move(&list, from: j, to: i)
                    break search
                }
                for p in stride(from: i - 1, through: max(0, i - window), by: -1) {
                    let before = p == 0 ? -1 : list[p - 1]
                    if level(before, list[i]) <= t, level(list[i], list[p]) <= t {
                        move(&list, from: i, to: p)
                        break search
                    }
                }
            }
            i += 1
        }
    }

    /// 把 `from` 拿出來插到前面的 `to`（其他歌的相對順序不變，不是交換）。
    private static func move(_ list: inout [Int], from: Int, to: Int) {
        let item = list[from]
        for k in stride(from: from, to: to, by: -1) { list[k] = list[k - 1] }
        list[to] = item
    }

    // MARK: 第 3 步：少重複

    /// 沒播過 0；剛播過 1；14 天後降到 0。
    static func penalty(played: String?, now: Date) -> Double {
        guard let played, let date = parseDate(played) else { return 0 }
        return max(0, 1 - now.timeIntervalSince(date) / 86400 / freshDays)
    }

    /// OpenSubsonic 的 `played`：ISO 8601，可能帶毫秒（`2026-12-23T17:32:00.552Z`）。
    static func parseDate(_ text: String) -> Date? {
        (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))
    }

    // MARK: 每首歌用到的欄位

    /// 藝人鍵：OpenSubsonic `artists` 的所有 ID；沒有就用 `artistId`；再沒有就用名稱（去頭尾空白、轉小寫）。
    static func artistKeys(_ song: Song) -> [String] {
        if let artists = song.artists, !artists.isEmpty { return artists.map(\.id) }
        if let id = song.artistId, !id.isEmpty { return [id] }
        if let name = song.artist?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty {
            return [name]
        }
        return []
    }

    /// 字串鍵換成整數，比較時快一點（5000 首也要在 0.5 秒內）。
    private struct KeyTable {
        struct Keys {
            var artists: [Int]
            var album: Int?
            /// 散開用的分組：第一個藝人鍵／專輯鍵，沒有就用 "song:"+id（自成一組）。
            var artistGroup: Int
            var albumGroup: Int
        }

        private var ids: [String: Int] = [:]

        private mutating func id(_ key: String) -> Int {
            if let id = ids[key] { return id }
            let id = ids.count
            ids[key] = id
            return id
        }

        mutating func keys(for song: Song) -> Keys {
            let artists = SmartShuffle.artistKeys(song).map { id("artist:" + $0) }
            let album = song.albumId.flatMap { $0.isEmpty ? nil : id("album:" + $0) }
            let alone = id("song:" + song.id)
            return Keys(artists: artists, album: album, artistGroup: artists.first ?? alone, albumGroup: album ?? alone)
        }
    }
}
