import Foundation

/// 原始音檔快取：`~/Library/Caches/<bundle>/audio/<server>/<songID>.<suffix>`。
/// 存的是伺服器送來的原始位元組，不影響 bit-perfect。超過上限時刪掉最久沒用到的檔案。
actor AudioCache {
    struct Entry: Sendable {
        let url: URL
        /// 下載大小與伺服器回報的 `size` 不同 → 很可能被轉碼。
        let sizeMismatch: Bool
    }

    let root: URL
    private(set) var limitBytes: Int64

    init(root: URL? = nil, limitBytes: Int64 = 20 * 1024 * 1024 * 1024) {
        self.root =
            root
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: Bundle.main.bundleIdentifier ?? "Verbatim").appending(path: "audio")
        self.limitBytes = limitBytes
    }

    nonisolated func fileURL(for song: Song, serverID: UUID) -> URL {
        let ext = song.suffix.flatMap { $0.isEmpty ? nil : $0 } ?? "audio"
        return root.appending(path: serverID.uuidString).appending(path: "\(Self.safeName(song.id)).\(ext)")
    }

    /// 邊下載邊播的暫存檔；下載完成後由 `commitPartial` 改名成正式快取檔。
    nonisolated func partialURL(for song: Song, serverID: UUID) -> URL {
        fileURL(for: song, serverID: serverID).appendingPathExtension("part")
    }

    /// 串流下載完成：`.part` 改名為快取檔（讀取端開著的檔案描述子不受影響）。
    func commitPartial(_ song: Song, serverID: UUID, size: Int64) -> Entry? {
        let part = partialURL(for: song, serverID: serverID)
        let destination = fileURL(for: song, serverID: serverID)
        try? FileManager.default.removeItem(at: destination)
        guard (try? FileManager.default.moveItem(at: part, to: destination)) != nil else { return nil }
        evictIfNeeded(keeping: [destination])
        return Entry(url: destination, sizeMismatch: Self.isSizeMismatch(fileSize: size, expected: song.size))
    }

    /// 已快取而且大小正確的檔案；順便更新存取時間（給 LRU 用）。
    func cached(_ song: Song, serverID: UUID) -> Entry? {
        let url = fileURL(for: song, serverID: serverID)
        guard let size = Self.fileSize(url) else { return nil }
        touch(url)
        return Entry(url: url, sizeMismatch: Self.isSizeMismatch(fileSize: size, expected: song.size))
    }

    /// 下載完整檔案（先寫暫存，完成後才搬進快取，中斷不會留下半個檔案）。
    func download(
        _ song: Song, serverID: UUID, from url: URL, keeping: Set<URL> = [],
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> Entry {
        let destination = fileURL(for: song, serverID: serverID)
        let size = try await FileDownloader.download(from: url, to: destination, progress: progress)
        evictIfNeeded(keeping: keeping.union([destination]))
        return Entry(url: destination, sizeMismatch: Self.isSizeMismatch(fileSize: size, expected: song.size))
    }

    func totalSize() -> Int64 {
        allFiles().reduce(0) { $0 + ($1.size) }
    }

    func clear() {
        try? FileManager.default.removeItem(at: root)
    }

    func setLimit(_ bytes: Int64) {
        limitBytes = bytes
        evictIfNeeded(keeping: [])
    }

    // MARK: 內部

    private func evictIfNeeded(keeping: Set<URL>) {
        var files = allFiles()
        var total = files.reduce(0) { $0 + $1.size }
        guard total > limitBytes else { return }
        files.sort { $0.date < $1.date }
        for file in files where total > limitBytes && !keeping.contains(file.url) {
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
        }
    }

    private func allFiles() -> [(url: URL, size: Int64, date: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return [] }
        return e.compactMap { item in
            guard let url = item as? URL, let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true
            else { return nil }
            return (url, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast)
        }
    }

    private func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    static func fileSize(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    static func isSizeMismatch(fileSize: Int64, expected: Int64?) -> Bool {
        guard let expected, expected > 0 else { return false }
        return fileSize != expected
    }

    /// 歌曲 ID 當檔名前先去掉路徑字元。
    static func safeName(_ id: String) -> String {
        String(id.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" })
    }
}

/// 下載音檔（或封面）到指定位置：先寫暫存檔，成功才搬過去，中斷不會留下半個檔案。
enum FileDownloader {
    /// 回傳檔案大小。Subsonic 失敗時會用 HTTP 200 回 JSON 錯誤，這裡會轉成 SubsonicError。
    @discardableResult
    static func download(from url: URL, to destination: URL, progress: @escaping @Sendable (Double) -> Void)
        async throws -> Int64
    {
        let delegate = DownloadProgressDelegate(onProgress: progress)
        let (temp, response) = try await URLSession.shared.download(from: url, delegate: delegate)
        defer { try? FileManager.default.removeItem(at: temp) }
        try validate(response, file: temp)

        let fm = FileManager.default
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: destination)
        try fm.moveItem(at: temp, to: destination)
        return AudioCache.fileSize(destination) ?? 0
    }

    /// 檢查下載下來的是音檔：HTTP 狀態不是 2xx，或收到 JSON／XML（Subsonic 的錯誤）就丟錯。iOS 的背景下載也用這個。
    static func validate(_ response: URLResponse?, file: URL) throws {
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw SubsonicError.http(http.statusCode)
        }
        if let type = response?.mimeType, type.contains("json") || type.contains("xml") {
            let data = (try? Data(contentsOf: file)) ?? Data()
            if let decoded = try? SubsonicResponse<EmptyBody>.decode(data, bodyKey: nil), let error = decoded.error {
                throw SubsonicError.api(error)
            }
            throw SubsonicError.invalidResponse("預期音訊，收到 \(type)")
        }
    }
}

/// 透過 `didCreateTask` 拿到 download task，觀察它的 progress。
private final class DownloadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(onProgress: @escaping @Sendable (Double) -> Void) {
        self.onProgress = onProgress
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        let callback = onProgress
        observation = task.progress.observe(\.fractionCompleted) { progress, _ in
            callback(progress.fractionCompleted)
        }
    }
}
