import Foundation
import Observation

/// 要下載的一組歌：一張專輯或一個播放清單。
enum DownloadCollection: Hashable, Sendable {
    case album(id: String, name: String)
    case playlist(id: String, name: String)

    var key: String {
        switch self {
        case .album(let id, _): "album:\(id)"
        case .playlist(let id, _): "playlist:\(id)"
        }
    }

    var name: String {
        switch self {
        case .album(_, let name), .playlist(_, let name): name
        }
    }

    var isPlaylist: Bool {
        if case .playlist = self { return true }
        return false
    }
}

/// 離線下載：永久保存在 `~/Library/Application Support/<bundle>/downloads/<server>/`，不會被系統清掉。
/// 一首歌可以同時屬於多個專輯／播放清單；移除一組時只刪不再被任何一組引用的檔案。
@MainActor @Observable
final class DownloadStore {
    struct Record: Codable, Identifiable, Sendable {
        var id: String { "\(serverID.uuidString)/\(song.id)" }
        let serverID: UUID
        let song: Song
        let fileName: String
        let size: Int64
        let sizeMismatch: Bool
        var collections: Set<String>
    }

    struct CollectionInfo: Codable, Identifiable, Sendable {
        var id: String { "\(serverID.uuidString)/\(key)" }
        let serverID: UUID
        let key: String
        var name: String
        var isPlaylist: Bool
        var coverArt: String?
        /// 歌曲順序。
        var songIDs: [String]
        var date: Date
    }

    struct Progress: Equatable, Sendable {
        var total: Int
        var done: Int
        var failed: Int
        /// 進行中的歌已經下載的部分（以首計）：Mac 一次一首，就是目前這首的進度 0…1；iOS 同時下載好幾首，是它們的加總。
        var current: Double
    }

    private(set) var records: [String: Record] = [:]
    private(set) var collections: [CollectionInfo] = []
    /// 進行中的下載（以 collection key 區分）。
    private(set) var progress: [String: Progress] = [:]
    /// 同時下載幾首（每首一條連線），和 Android、iOS 一樣預設 2。
    /// 改了立刻生效：多出來的名額馬上開始下一首，減少的等手上的下載完。
    var parallel: Int {
        didSet {
            UserDefaults.standard.set(parallel, forKey: Self.parallelKey)
            startWorker()
        }
    }
    static let parallelChoices = [1, 2, 3, 4, 6]
    private static let parallelKey = "downloads.parallel"

    @ObservationIgnored let root: URL
    @ObservationIgnored private var queue: [(serverID: UUID, song: Song, key: String, client: SubsonicClient)] = []
    /// 下載中的歌：每首一個任務，取消整組時可以立刻中斷。
    @ObservationIgnored private var running: [UUID: (serverID: UUID, key: String, task: Task<Void, Never>)] = [:]
    /// 下載中每首歌的進度（0…1），同一組的加總就是 `Progress.current`。
    @ObservationIgnored private var fractions: [UUID: Double] = [:]

    init(root: URL? = nil) {
        self.root =
            root
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: Bundle.main.bundleIdentifier ?? "Verbatim").appending(path: "downloads")
        let saved = UserDefaults.standard.integer(forKey: Self.parallelKey)
        parallel = Self.parallelChoices.contains(saved) ? saved : 2
        load()
    }

    // MARK: 查詢

    func fileURL(serverID: UUID, fileName: String) -> URL {
        root.appending(path: serverID.uuidString).appending(path: fileName)
    }

    /// 已下載的檔案；檔案被手動刪掉時視為沒下載。
    func localEntry(for song: Song, serverID: UUID) -> AudioCache.Entry? {
        guard let r = records["\(serverID.uuidString)/\(song.id)"] else { return nil }
        let url = fileURL(serverID: serverID, fileName: r.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return AudioCache.Entry(url: url, sizeMismatch: r.sizeMismatch)
    }

    func localCover(id: String, serverID: UUID) -> URL? {
        let url = coverURL(id: id, serverID: serverID)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// 下載的歌的歌詞（JSON）放這裡：和封面一樣不會被系統清掉，離線也看得到。iOS 下載時一起存（LyricsStore）。
    func lyricsURL(songID: String, serverID: UUID) -> URL {
        root.appending(path: serverID.uuidString).appending(path: "lyrics")
            .appending(path: AudioCache.safeName(songID) + ".json")
    }

    /// 重新下載已下載的封面（iOS 正在播放的「重新整理封面與歌詞」）；沒下載過的不動，失敗時保留舊檔。
    func refreshCover(_ id: String, client: SubsonicClient, serverID: UUID) async {
        guard let destination = localCover(id: id, serverID: serverID) else { return }
        _ = try? await FileDownloader.download(from: client.coverArtURL(id: id, size: 600), to: destination) { _ in }
    }

    func collection(_ c: DownloadCollection, serverID: UUID) -> CollectionInfo? {
        collections.first { $0.serverID == serverID && $0.key == c.key }
    }

    func songs(in info: CollectionInfo) -> [Song] {
        info.songIDs.compactMap { records["\(info.serverID.uuidString)/\($0)"]?.song }
    }

    func size(of info: CollectionInfo) -> Int64 {
        info.songIDs.reduce(0) { $0 + (records["\(info.serverID.uuidString)/\($1)"]?.size ?? 0) }
    }

    var totalSize: Int64 { records.values.reduce(0) { $0 + $1.size } }

    // MARK: 下載與移除

    func download(_ songs: [Song], as collection: DownloadCollection, coverArt: String?, client: SubsonicClient, serverID: UUID) {
        guard !songs.isEmpty else { return }
        let key = collection.key
        // 已下載的歌由 register 掛上這個 collection；沒下載的排進佇列
        var pending = 0
        for song in register(songs, as: collection, coverArt: coverArt, client: client, serverID: serverID)
        where !queue.contains(where: { $0.serverID == serverID && $0.song.id == song.id && $0.key == key }) {
            queue.append((serverID, song, key, client))
            pending += 1
        }
        if pending > 0 { progress[key] = Progress(total: pending, done: 0, failed: 0, current: 0) }
        startWorker()
    }

    /// 記下這一組（已下載的歌直接掛上這組）、下載封面，回傳還沒下載的歌。
    /// 傳輸由呼叫的一方負責：Mac 用上面的 `download` 一首一首下；iOS 交給背景 URLSession，完成後用 `commit` 記錄。
    func register(
        _ songs: [Song], as collection: DownloadCollection, coverArt: String?, client: SubsonicClient, serverID: UUID
    ) -> [Song] {
        let key = collection.key
        if let i = collections.firstIndex(where: { $0.serverID == serverID && $0.key == key }) {
            collections[i].songIDs = songs.map(\.id)
            collections[i].name = collection.name
        } else {
            collections.append(
                CollectionInfo(
                    serverID: serverID, key: key, name: collection.name, isPlaylist: collection.isPlaylist,
                    coverArt: coverArt, songIDs: songs.map(\.id), date: Date()))
        }
        var pending: [Song] = []
        for song in songs {
            let id = "\(serverID.uuidString)/\(song.id)"
            if records[id] != nil, localEntry(for: song, serverID: serverID) != nil {
                records[id]?.collections.insert(key)
            } else {
                pending.append(song)
            }
        }
        save()
        if let coverArt { downloadCover(coverArt, client: client, serverID: serverID) }
        for song in songs { if let c = song.coverArt { downloadCover(c, client: client, serverID: serverID) } }
        return pending
    }

    /// 下載好的檔案（已經放在 `fileURL(serverID:fileName:)`）記進索引。
    /// 下載途中整組被移除了：丟掉這個檔案（除非它也屬於其他組），回傳 false。
    @discardableResult
    func commit(_ song: Song, key: String, serverID: UUID, fileName: String, size: Int64) -> Bool {
        let id = "\(serverID.uuidString)/\(song.id)"
        guard collections.contains(where: { $0.serverID == serverID && $0.key == key }) else {
            if records[id] == nil { try? FileManager.default.removeItem(at: fileURL(serverID: serverID, fileName: fileName)) }
            return false
        }
        var keys = records[id]?.collections ?? []
        keys.insert(key)
        records[id] = Record(
            serverID: serverID, song: song, fileName: fileName, size: size,
            sizeMismatch: AudioCache.isSizeMismatch(fileSize: size, expected: song.size), collections: keys)
        save()
        return true
    }

    /// 下載檔的檔名：`<歌曲 ID>.<副檔名>`。
    static func fileName(for song: Song) -> String {
        let ext = song.suffix.flatMap { $0.isEmpty ? nil : $0 } ?? "audio"
        return "\(AudioCache.safeName(song.id)).\(ext)"
    }

    /// 移除一組下載；只刪掉沒有被其他組引用的檔案。
    /// 移除一組下載（下載中就是取消）：排隊中的不再下載，正在下載的那首立刻中斷。
    func remove(_ info: CollectionInfo) {
        queue.removeAll { $0.serverID == info.serverID && $0.key == info.key }
        for job in running.values where job.serverID == info.serverID && job.key == info.key { job.task.cancel() }
        progress[info.key] = nil
        collections.removeAll { $0.id == info.id }
        for songID in info.songIDs {
            let id = "\(info.serverID.uuidString)/\(songID)"
            guard var r = records[id] else { continue }
            r.collections.remove(info.key)
            if r.collections.isEmpty {
                try? FileManager.default.removeItem(at: fileURL(serverID: r.serverID, fileName: r.fileName))
                records[id] = nil
            } else {
                records[id] = r
            }
        }
        save()
    }

    func removeAll() {
        queue.removeAll()
        for job in running.values { job.task.cancel() }
        progress.removeAll()
        records.removeAll()
        collections.removeAll()
        try? FileManager.default.removeItem(at: root)
        save()
    }

    // MARK: 內部

    /// 名額還沒滿就從佇列開始下一首。
    private func startWorker() {
        while running.count < parallel, !queue.isEmpty {
            let job = queue.removeFirst()
            let id = UUID()
            let task = Task { [weak self] in
                await self?.run(job, id: id)
                self?.finished(id)
            }
            running[id] = (job.serverID, job.key, task)
        }
    }

    private func finished(_ id: UUID) {
        let key = running.removeValue(forKey: id)?.key
        fractions[id] = nil
        if let key { updateCurrent(key) }
        startWorker()
    }

    /// 已經結束的歌晚到的進度不算（`running` 裡已經沒有它）。
    private func setFraction(_ value: Double, job id: UUID) {
        guard let key = running[id]?.key else { return }
        fractions[id] = value
        updateCurrent(key)
    }

    private func updateCurrent(_ key: String) {
        progress[key]?.current = running.reduce(0) { $0 + ($1.value.key == key ? fractions[$1.key] ?? 0 : 0) }
    }

    private func run(_ job: (serverID: UUID, song: Song, key: String, client: SubsonicClient), id: UUID) async {
        let fileName = Self.fileName(for: job.song)
        let destination = fileURL(serverID: job.serverID, fileName: fileName)
        let key = job.key
        do {
            let size = try await FileDownloader.download(
                from: job.client.streamURL(songID: job.song.id), to: destination
            ) { p in
                Task { @MainActor [weak self] in self?.setFraction(p, job: id) }
            }
            // 下載途中整組被移除了：commit 會丟掉這個檔案（除非它也屬於其他組）
            guard commit(job.song, key: key, serverID: job.serverID, fileName: fileName, size: size) else { return }
            progress[key]?.done += 1
        } catch {
            // 整組被移除（取消）的不算失敗：同一組馬上又按下載時，不能算到新的那一輪
            if !Task.isCancelled { progress[key]?.failed += 1 }
        }
        if let p = progress[key], p.done + p.failed >= p.total, p.failed == 0 { progress[key] = nil }
    }

    private func coverURL(id: String, serverID: UUID) -> URL {
        root.appending(path: serverID.uuidString).appending(path: "covers").appending(path: AudioCache.safeName(id))
    }

    private func downloadCover(_ id: String, client: SubsonicClient, serverID: UUID) {
        let destination = coverURL(id: id, serverID: serverID)
        guard !FileManager.default.fileExists(atPath: destination.path) else { return }
        Task {
            _ = try? await FileDownloader.download(from: client.coverArtURL(id: id, size: 600), to: destination) { _ in }
        }
    }

    private var indexURL: URL { root.appending(path: "index.json") }

    private struct Index: Codable {
        var records: [Record]
        var collections: [CollectionInfo]
    }

    private func load() {
        guard let data = try? Data(contentsOf: indexURL), let index = try? JSONDecoder().decode(Index.self, from: data)
        else { return }
        records = Dictionary(index.records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        collections = index.collections
    }

    private func save() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let index = Index(records: Array(records.values), collections: collections)
        try? JSONEncoder().encode(index).write(to: indexURL, options: .atomic)
    }
}
