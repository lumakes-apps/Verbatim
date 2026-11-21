import AppKit

/// 圖片種類：Navidrome 的 coverArt ID 帶有前綴（ar- 藝人、al- 專輯、mf- 歌曲、pl- 播放清單），
/// 清除快取時可以分類清。其他伺服器沒有前綴的歸到 `.other`。
enum ImageKind: String, CaseIterable, Sendable {
    case artist, album, song, playlist, other

    init(coverID: String) {
        switch coverID.prefix(3) {
        case "ar-": self = .artist
        case "al-": self = .album
        case "mf-": self = .song
        case "pl-": self = .playlist
        default: self = .other
        }
    }

    var title: String {
        switch self {
        case .artist: "藝人圖片"
        case .album: "專輯封面"
        case .song: "歌曲封面"
        case .playlist: "播放清單封面"
        case .other: "其他圖片"
        }
    }
}

/// 封面與藝人圖片的快取：記憶體（NSCache）＋硬碟（`~/Library/Caches/<bundle>/images/<種類>/<伺服器>/<ID>@<尺寸>`）。
///
/// - 只用幾個固定尺寸（`buckets`），視窗縮放不會換網址重抓，也讓不同畫面能共用同一張圖。
/// - `immediate` 是同步查詢：記憶體裡有就在第一個畫面直接顯示，不會先閃一個空白方塊。
///   沒有剛好的尺寸時先拿記憶體裡其他尺寸頂著（例如播放列的小圖），大圖到了再換。
/// - Navidrome 的 coverArt ID 尾端帶版本碼，圖片換了 ID 就會變，所以硬碟快取不需要過期機制。
@MainActor
final class ImageCache {
    nonisolated static let buckets = [120, 400, 600, 1200]

    /// 需要的像素 → 最接近、不小於它的固定尺寸。
    nonisolated static func bucket(for pixels: Int) -> Int {
        buckets.first { $0 >= pixels } ?? buckets[buckets.count - 1]
    }

    nonisolated let root: URL
    private let memory = NSCache<NSString, NSImage>()
    /// 每張圖在記憶體裡有哪些尺寸（NSCache 可能已經清掉，取用時仍要再確認）。
    private var sizesInMemory: [String: Set<Int>] = [:]
    private var inFlight: [String: Task<NSImage?, Never>] = [:]
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil  // 自己存硬碟，不要再讓 URLCache 存一份
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    init(root: URL? = nil) {
        self.root =
            root
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: Bundle.main.bundleIdentifier ?? "Verbatim").appending(path: "images")
        memory.totalCostLimit = 256 * 1024 * 1024
    }

    private static func baseKey(_ serverID: UUID, _ coverID: String) -> String {
        "\(serverID.uuidString)/\(coverID)"
    }

    /// 記憶體裡現成的圖：有夠大的尺寸 → `exact = true`；只有較小的 → 先拿最大的那張頂著。
    func immediate(serverID: UUID, coverID: String, pixels: Int) -> (image: NSImage, exact: Bool)? {
        let base = Self.baseKey(serverID, coverID)
        guard let sizes = sizesInMemory[base] else { return nil }
        let wanted = Self.bucket(for: pixels)
        for size in sizes.sorted() where size >= wanted {
            if let image = memory.object(forKey: "\(base)@\(size)" as NSString) { return (image, true) }
        }
        for size in sizes.sorted(by: >) {
            if let image = memory.object(forKey: "\(base)@\(size)" as NSString) { return (image, false) }
        }
        return nil
    }

    /// 取得圖片：記憶體 → 已下載的本機封面 → 硬碟快取 → 伺服器（存進硬碟）。同一張圖同時只抓一次。
    func image(serverID: UUID, coverID: String, pixels: Int, local: URL?, remote: URL?) async -> NSImage? {
        if let hit = immediate(serverID: serverID, coverID: coverID, pixels: pixels), hit.exact { return hit.image }
        let size = Self.bucket(for: pixels)
        let key = "\(Self.baseKey(serverID, coverID))@\(size)"
        if let running = inFlight[key] { return await running.value }

        let file = fileURL(serverID: serverID, coverID: coverID, size: size)
        let session = session
        let task = Task<NSImage?, Never> {
            let data: Data? = await Task.detached(priority: .userInitiated) {
                if let local, let data = try? Data(contentsOf: local) { return data }
                if let data = try? Data(contentsOf: file) { return data }
                guard let remote, let (data, response) = try? await session.data(from: remote),
                    (response as? HTTPURLResponse)?.statusCode == 200, NSImage(data: data) != nil
                else { return nil }
                try? FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
                return data
            }.value
            return data.flatMap(NSImage.init(data:))
        }
        inFlight[key] = task
        let image = await task.value
        inFlight[key] = nil
        if let image {
            memory.setObject(image, forKey: key as NSString, cost: size * size * 4)
            sizesInMemory[Self.baseKey(serverID, coverID), default: []].insert(size)
        }
        return image
    }

    private func fileURL(serverID: UUID, coverID: String, size: Int) -> URL {
        root.appending(path: ImageKind(coverID: coverID).rawValue)
            .appending(path: serverID.uuidString)
            .appending(path: "\(AudioCache.safeName(coverID))@\(size)")
    }

    /// 各種類在硬碟上佔用的大小（所有伺服器合計）。
    func usage() async -> [ImageKind: Int64] {
        let root = root
        return await Task.detached(priority: .utility) {
            var result: [ImageKind: Int64] = [:]
            for kind in ImageKind.allCases {
                result[kind] = Self.directorySize(root.appending(path: kind.rawValue))
            }
            return result
        }.value
    }

    /// 清掉指定種類（硬碟與記憶體）。畫面上已經顯示的圖會留著，之後重新向伺服器抓。
    func clear(_ kinds: Set<ImageKind>) {
        for kind in kinds {
            try? FileManager.default.removeItem(at: root.appending(path: kind.rawValue))
        }
        for (base, sizes) in sizesInMemory {
            let coverID = String(base.split(separator: "/", maxSplits: 1).last ?? "")
            guard kinds.contains(ImageKind(coverID: coverID)) else { continue }
            for size in sizes { memory.removeObject(forKey: "\(base)@\(size)" as NSString) }
            sizesInMemory[base] = nil
        }
    }

    /// 清掉某個 ID 開頭的所有圖（例如換了播放清單封面：`pl-<id>`），記憶體與硬碟都清。
    /// 伺服器的封面 ID 不一定會因為換圖而改變，所以上傳後要主動清掉舊的。
    func evict(serverID: UUID, coverIDPrefix prefix: String) {
        let base = "\(serverID.uuidString)/"
        for (key, sizes) in sizesInMemory where key.hasPrefix(base + prefix) {
            for size in sizes { memory.removeObject(forKey: "\(key)@\(size)" as NSString) }
            sizesInMemory[key] = nil
        }
        let dir = root.appending(path: ImageKind(coverID: prefix).rawValue).appending(path: serverID.uuidString)
        let safe = AudioCache.safeName(prefix)
        for file in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        where file.lastPathComponent.hasPrefix(safe) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    nonisolated static func directorySize(_ url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in e {
            guard let values = try? file.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else {
                continue
            }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }
}
