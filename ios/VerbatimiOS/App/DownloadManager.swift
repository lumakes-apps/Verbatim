import Foundation
import Observation

/// iOS 的離線下載。記錄、檔案位置、一首歌屬於多組時的移除規則和 Mac 共用 `DownloadStore`；
/// 傳輸換成背景 URLSession：App 離開前景約 30 秒就會被暫停，Mac 那樣一首一首下，整張專輯會卡住。
/// - 按下載時把整組沒下載過的歌一次建成任務，交給系統在背景下載（App 被暫停時無法再排下一首）。
/// - 每個任務的 `taskDescription` 記伺服器、專輯／清單、歌曲；App 被系統關掉再叫醒時用 `allTasks` 對回去。
/// - 還沒完成的歌（等待中、失敗）存在 `pending.json`（和 index.json 同一個資料夾），重開 App 後進度、重試都還在。
/// - 系統在背景叫醒 App 時由 `VerbatimiOSApp` 的 `.backgroundTask(.urlSession)` 呼叫 `handleBackgroundEvents()`。
/// - 「同時下載」是 session 的每台主機連線數，改了要換一個 session（`rebuildSession`）。
/// 見 docs/IOS-DOWNLOADS.md。
@MainActor @Observable
final class DownloadManager {
    static let sessionID = "com.lumakes.verbatim.downloads"

    /// 一首要下載的歌。完成的先留著（算進度用），整組都完成才清掉；有失敗的留到重試或取消。
    struct Job: Codable, Sendable {
        enum State: String, Codable, Sendable { case waiting, done, failed }
        let serverID: UUID
        let key: String
        let song: Song
        var state: State
        var error: String?
        var tag: Tag { Tag(serverID: serverID, key: key, songID: song.id) }
    }

    /// 存在任務 `taskDescription` 裡的識別（JSON）：伺服器 ID、專輯／清單鍵、歌曲 ID。
    struct Tag: Codable, Hashable, Sendable {
        let serverID: UUID
        let key: String
        let songID: String

        init(serverID: UUID, key: String, songID: String) {
            self.serverID = serverID
            self.key = key
            self.songID = songID
        }

        init?(_ description: String?) {
            guard let data = description?.data(using: .utf8), let tag = try? JSONDecoder().decode(Tag.self, from: data)
            else { return nil }
            self = tag
        }

        var encoded: String { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
    }

    /// 專輯／播放清單頁下載鈕的三種狀態。
    enum CollectionState: Equatable {
        case notDownloaded
        case downloading(DownloadStore.Progress)
        case downloaded
    }

    let store: DownloadStore
    /// 只在 Wi‑Fi 下載（預設關，和 Android 一樣）。改了之後還沒下載完的歌重新排入，套用新設定。
    var wifiOnly: Bool {
        didSet {
            guard wifiOnly != oldValue else { return }
            defaults.set(wifiOnly, forKey: Self.wifiOnlyKey)
            restartWaiting()
        }
    }
    /// 同時下載幾首（每首一條連線，`httpMaximumConnectionsPerHost`），1–6、預設 2，和 Android 一樣。
    /// 背景 session 建好後改不了連線數：改了就換一個 session（`rebuildSession`）。
    /// 只管得到 HTTP/1.1 的伺服器（例如區網 http:// 直連 Navidrome）；HTTP/2、HTTP/3（多數 HTTPS 反向代理）
    /// 所有歌共用一條連線、一起下載，這個上限沒有作用（demo 伺服器設 1 也是 11 首同時下載）。
    var parallel: Int {
        didSet {
            guard parallel != oldValue else { return }
            defaults.set(parallel, forKey: Self.parallelKey)
            rebuildSession()
        }
    }
    static let parallelChoices = [1, 2, 3, 4, 6]
    /// 向伺服器要歌用的 client（只有目前登入的伺服器有）。由 AppModel 設定。
    @ObservationIgnored var clientFor: ((UUID) -> SubsonicClient?)?

    private(set) var jobs: [Job] = []
    /// 下載中的歌已經下載的比例（0…1）。只放記憶體。
    private var fractions: [Tag: Double] = [:]
    @ObservationIgnored private var tasks: [Tag: URLSessionTask] = [:]
    @ObservationIgnored private var session: URLSession
    @ObservationIgnored private let delegate: SessionDelegate
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var backgroundWaiters: [CheckedContinuation<Void, Never>] = []
    /// `urlSessionDidFinishEvents` 比 `.backgroundTask` 的 closure 先到。
    @ObservationIgnored private var eventsFinishedEarly = false
    /// 正在換 session（舊的還沒失效）：這段時間不建任務，舊任務的取消事件略過。
    @ObservationIgnored private var rebuilding = false
    /// 換 session 時從舊任務帶過去的：原本的請求，下載到一半的還有續傳資料。
    @ObservationIgnored private var carryOver: [Tag: (request: URLRequest, resumeData: Data?)] = [:]

    private static let wifiOnlyKey = "downloads.wifiOnly"
    private static let parallelKey = "downloads.parallel"

    init(store: DownloadStore = DownloadStore(), defaults: UserDefaults = .standard) {
        self.store = store
        self.defaults = defaults
        wifiOnly = defaults.bool(forKey: Self.wifiOnlyKey)
        let saved = defaults.integer(forKey: Self.parallelKey)
        let parallel = saved > 0 ? min(saved, 6) : 2
        self.parallel = parallel
        // delegate 在 main queue 收事件：下載完成時要在回傳前把暫存檔搬走，直接在 MainActor 上寫進 DownloadStore
        let delegate = SessionDelegate()
        self.delegate = delegate
        session = Self.makeSession(parallel: parallel, delegate: delegate)
        delegate.owner = self
        loadPending()
        excludeFromBackup()
        Task { await reconnect() }
    }

    private static func makeSession(parallel: Int, delegate: SessionDelegate) -> URLSession {
        let config = URLSessionConfiguration.background(withIdentifier: sessionID)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.httpMaximumConnectionsPerHost = parallel
        return URLSession(configuration: config, delegate: delegate, delegateQueue: .main)
    }

    // MARK: 查詢

    /// 進行中的一組（下載中，或有失敗還沒處理）；沒有就是 nil。
    func progress(_ key: String, serverID: UUID) -> DownloadStore.Progress? {
        var p = DownloadStore.Progress(total: 0, done: 0, failed: 0, current: 0)
        for job in jobs where job.serverID == serverID && job.key == key {
            p.total += 1
            switch job.state {
            case .done: p.done += 1
            case .failed: p.failed += 1
            case .waiting: p.current += fractions[job.tag] ?? 0
            }
        }
        return p.total > 0 ? p : nil
    }

    /// 這一組失敗的原因（第一首的）。
    func failure(_ key: String, serverID: UUID) -> String? {
        jobs.first { $0.serverID == serverID && $0.key == key && $0.state == .failed }?.error
    }

    func state(of collection: DownloadCollection, songs: [Song], serverID: UUID?) -> CollectionState {
        guard let serverID else { return .notDownloaded }
        if let p = progress(collection.key, serverID: serverID) { return .downloading(p) }
        guard store.collection(collection, serverID: serverID) != nil else { return .notDownloaded }
        // 伺服器上這組多了歌（專輯補上曲目、清單加了歌）：回到「下載」，再按一次補齊
        return songs.allSatisfy { isDownloaded($0, serverID: serverID) } ? .downloaded : .notDownloaded
    }

    func isDownloaded(_ song: Song, serverID: UUID?) -> Bool {
        guard let serverID else { return false }
        return store.localEntry(for: song, serverID: serverID) != nil
    }

    /// 這台伺服器已下載、屬於這張專輯的歌（不管是跟著專輯還是播放清單下載的），照碟號與曲序排。離線的專輯頁用。
    func downloadedSongs(albumID: String, serverID: UUID?) -> [Song] {
        store.records.values.filter { $0.serverID == serverID && $0.song.albumId == albumID }.map(\.song)
            .sorted { ($0.discNumber ?? 1, $0.track ?? 0) < ($1.discNumber ?? 1, $1.track ?? 0) }
    }

    /// 這台伺服器已下載的專輯與播放清單，最近下載的在前面。
    func collections(serverID: UUID?) -> [DownloadStore.CollectionInfo] {
        store.collections.filter { $0.serverID == serverID }.sorted { $0.date > $1.date }
    }

    func songCount(serverID: UUID?) -> Int { store.records.values.count(where: { $0.serverID == serverID }) }

    func totalSize(serverID: UUID?) -> Int64 {
        store.records.values.reduce(0) { $0 + ($1.serverID == serverID ? $1.size : 0) }
    }

    // MARK: 下載與移除

    /// 下載一組：已下載的歌直接掛上這組，其他的一次全部建成背景任務。
    func download(
        _ songs: [Song], as collection: DownloadCollection, coverArt: String?, client: SubsonicClient, serverID: UUID
    ) {
        guard !songs.isEmpty else { return }
        let pending = store.register(songs, as: collection, coverArt: coverArt, client: client, serverID: serverID)
        let key = collection.key
        // 上一次留下的（完成、失敗）清掉，進度從這一批重新算；還在下載的不重複建任務
        jobs.removeAll { $0.serverID == serverID && $0.key == key && $0.state != .waiting }
        for song in pending {
            let job = Job(serverID: serverID, key: key, song: song, state: .waiting)
            guard index(of: job.tag) == nil else { continue }
            jobs.append(job)
            start(job, client: client)
        }
        savePending()
    }

    /// 重試這一組失敗的歌。
    func retry(_ key: String, serverID: UUID) {
        guard let client = clientFor?(serverID) else { return }
        for i in jobs.indices where jobs[i].serverID == serverID && jobs[i].key == key && jobs[i].state == .failed {
            jobs[i].state = .waiting
            jobs[i].error = nil
            start(jobs[i], client: client)
        }
        savePending()
    }

    /// 移除一組下載（下載中就是取消）：停掉這組的任務，再照 DownloadStore 的規則刪檔（同時屬於其他組的歌留著）。
    func remove(_ info: DownloadStore.CollectionInfo) {
        cancelJobs { $0.serverID == info.serverID && $0.key == info.key }
        store.remove(info)
    }

    func removeAll() {
        cancelJobs { _ in true }
        store.removeAll()
        // removeAll 會刪掉整個資料夾再重建，排除備份的標記要重設
        excludeFromBackup()
        savePending()
    }

    // MARK: 背景

    /// 系統在背景叫醒 App 處理下載事件（`.backgroundTask(.urlSession)`）：等 URLSession 把累積的事件都送完
    /// （`urlSessionDidFinishEvents`）才回傳，回傳後系統就可以再把 App 暫停。最多等 25 秒。
    func handleBackgroundEvents() async {
        if eventsFinishedEarly {
            eventsFinishedEarly = false
            return
        }
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            self?.resumeWaiters()
        }
        await withCheckedContinuation { backgroundWaiters.append($0) }
        timeout.cancel()
    }

    // MARK: URLSession 事件（SessionDelegate 在 main queue 呼叫）

    fileprivate func progressed(_ task: URLSessionTask, written: Int64, expected: Int64) {
        guard !rebuilding, let tag = Tag(task.taskDescription), tasks[tag].map({ $0 === task }) ?? true,
            let i = index(of: tag), jobs[i].state == .waiting
        else { return }
        let total = expected > 0 ? expected : (jobs[i].song.size ?? 0)
        guard total > 0 else { return }
        let fraction = min(1, Double(written) / Double(total))
        // 變化超過 1% 才更新，免得畫面一直重畫
        if abs(fraction - (fractions[tag] ?? 0)) >= 0.01 { fractions[tag] = fraction }
    }

    /// 一首下載完成：回傳前要把暫存檔搬走（之後系統會刪掉），搬到 DownloadStore 的位置並記錄。
    fileprivate func finished(_ task: URLSessionDownloadTask, location: URL) {
        guard let tag = Tag(task.taskDescription), let i = index(of: tag), jobs[i].state != .done else { return }
        let job = jobs[i]
        do {
            try FileDownloader.validate(task.response, file: location)
            let fileName = DownloadStore.fileName(for: job.song)
            let destination = store.fileURL(serverID: job.serverID, fileName: fileName)
            let fm = FileManager.default
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: destination)
            try fm.moveItem(at: location, to: destination)
            store.commit(
                job.song, key: job.key, serverID: job.serverID, fileName: fileName,
                size: AudioCache.fileSize(destination) ?? 0)
            jobs[i].state = .done
            jobs[i].error = nil
        } catch {
            jobs[i].state = .failed
            jobs[i].error = error.localizedDescription
        }
        // 同一首因為重新排入而有另一個任務：停掉它
        if let other = tasks.removeValue(forKey: tag), other !== task { other.cancel() }
        fractions[tag] = nil
        clearIfComplete(serverID: job.serverID, key: job.key)
        savePending()
    }

    /// 任務結束。成功的已經在 `finished` 處理過，這裡只管失敗。
    /// 換 session 時舊任務被取消的事件略過：那些歌還是等待中，新 session 建好後接著下載。
    fileprivate func completed(_ task: URLSessionTask, error: (any Error)?) {
        guard let error, !rebuilding, let tag = Tag(task.taskDescription), let i = index(of: tag),
            jobs[i].state != .done
        else { return }
        // 被換掉的舊任務（改了 Wi‑Fi 設定、重新排入）
        if let current = tasks[tag], current !== task { return }
        tasks[tag] = nil
        fractions[tag] = nil
        // 系統取消了背景下載（使用者從多工畫面把 App 滑掉、關掉背景 App 重新整理）：App 再打開時重新排入
        if (error as NSError).userInfo[NSURLErrorBackgroundTaskCancelledReasonKey] != nil,
            let client = clientFor?(tag.serverID)
        {
            jobs[i].state = .waiting
            start(jobs[i], client: client)
        } else {
            jobs[i].state = .failed
            jobs[i].error = error.localizedDescription
        }
        clearIfComplete(serverID: tag.serverID, key: tag.key)
        savePending()
    }

    fileprivate func eventsFinished() {
        if backgroundWaiters.isEmpty { eventsFinishedEarly = true } else { resumeWaiters() }
    }

    /// 舊 session 失效了（`rebuildSession` 呼叫 `invalidateAndCancel` 之後的最後一個事件）：
    /// 用最新的「同時下載」建新的，還在等的歌在新 session 重新建任務，下載到一半的從續傳資料接著下載。
    fileprivate func invalidated() {
        guard rebuilding else { return }
        session = Self.makeSession(parallel: parallel, delegate: delegate)
        rebuilding = false
        for job in jobs where job.state == .waiting && tasks[job.tag] == nil {
            if let carry = carryOver[job.tag] {
                // 換 session 期間又改了「只在 Wi‑Fi」：續傳資料裡是舊設定的請求，改從頭下載
                var request = carry.request
                let resumeData = request.allowsCellularAccess == !wifiOnly ? carry.resumeData : nil
                request.allowsCellularAccess = !wifiOnly
                start(job, request: request, resumeData: resumeData)
            } else if let client = clientFor?(job.serverID) {
                // 換 session 期間才按下載、重試的
                start(job, client: client)
            }
        }
        carryOver = [:]
    }

    // MARK: 內部

    private func index(of tag: Tag) -> Int? { jobs.firstIndex { $0.tag == tag } }

    private func start(_ job: Job, client: SubsonicClient) {
        var request = URLRequest(url: client.streamURL(songID: job.song.id))
        request.allowsCellularAccess = !wifiOnly
        start(job, request: request)
    }

    /// 建任務。有續傳資料（換 session 前下載到一半）就從那裡接著下載，進度不歸零。
    /// 換 session 中不建（舊 session 已經不能用），等新的建好後由 `invalidated` 一起開始。
    private func start(_ job: Job, request: URLRequest, resumeData: Data? = nil) {
        guard !rebuilding else { return }
        let task = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: request)
        task.taskDescription = job.tag.encoded
        if let size = job.song.size, size > 0 { task.countOfBytesClientExpectsToReceive = size }
        tasks[job.tag] = task
        if resumeData == nil { fractions[job.tag] = nil }
        task.resume()
    }

    /// 改了「同時下載」：背景 session 建好後改不了 `httpMaximumConnectionsPerHost`，要換一個同 identifier 的，
    /// 兩個不能同時存在，所以先讓舊的失效（`invalidated` 收到後才建新的）。
    /// 正在下載的歌先取出續傳資料（伺服器支援續傳時有，Navidrome 原始檔有）再停掉，其他任務記下原本的請求，
    /// 到新 session 重新建立。換到一半又改了：新 session 建立時讀最新的值，不用再換一次。
    private func rebuildSession() {
        guard !rebuilding else { return }
        rebuilding = true
        let old = tasks
        tasks = [:]
        Task {
            for (tag, task) in old {
                guard let request = task.originalRequest else { continue }
                var resumeData: Data?
                if task.countOfBytesReceived > 0, let download = task as? URLSessionDownloadTask {
                    resumeData = await download.cancelByProducingResumeData()
                }
                carryOver[tag] = (request, resumeData)
            }
            session.invalidateAndCancel()
        }
    }

    /// 改了「只在 Wi‑Fi 下載」：還在等的任務換成套用新設定的（舊任務的取消事件因為 tasks 已經換掉而略過）。
    private func restartWaiting() {
        for job in jobs where job.state == .waiting {
            guard let client = clientFor?(job.serverID) else { continue }
            tasks[job.tag]?.cancel()
            start(job, client: client)
        }
    }

    private func cancelJobs(where match: (Job) -> Bool) {
        for job in jobs where match(job) {
            tasks.removeValue(forKey: job.tag)?.cancel()
            fractions[job.tag] = nil
        }
        jobs.removeAll(where: match)
        savePending()
    }

    /// 整組都下載完了就清掉這組的工作（進度跟著消失）；有失敗的留著，讓使用者重試或取消。
    private func clearIfComplete(serverID: UUID, key: String) {
        let group = jobs.filter { $0.serverID == serverID && $0.key == key }
        if group.allSatisfy({ $0.state == .done }) { jobs.removeAll { $0.serverID == serverID && $0.key == key } }
    }

    /// App 啟動時（包括被系統在背景叫醒）：把系統還在下載的任務對回等待中的歌，對不上的停掉。
    /// 還在等、系統卻已經沒有任務的（App 沒開期間任務遺失）標成失敗，可以重試。
    private func reconnect() async {
        for task in await session.allTasks {
            guard let tag = Tag(task.taskDescription), let i = index(of: tag), jobs[i].state != .done else {
                task.cancel()
                continue
            }
            if tasks[tag] == nil { tasks[tag] = task }
        }
        var lost = false
        for i in jobs.indices where jobs[i].state == .waiting && tasks[jobs[i].tag] == nil {
            jobs[i].state = .failed
            jobs[i].error = "下載中斷"
            lost = true
        }
        if lost { savePending() }
    }

    private func resumeWaiters() {
        let waiters = backgroundWaiters
        backgroundWaiters = []
        waiters.forEach { $0.resume() }
    }

    private var pendingURL: URL { store.root.appending(path: "pending.json") }

    private func loadPending() {
        guard let data = try? Data(contentsOf: pendingURL), let saved = try? JSONDecoder().decode([Job].self, from: data)
        else { return }
        jobs = saved
    }

    private func savePending() {
        try? FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try? JSONEncoder().encode(jobs).write(to: pendingURL, options: .atomic)
    }

    /// 下載的檔案不備份到 iCloud（幾 GB 的音樂，伺服器上本來就有）。
    private func excludeFromBackup() {
        var url = store.root
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }
}

/// 背景 URLSession 的 delegate。delegateQueue 是 main，事件直接在 MainActor 上交給 DownloadManager。
private final class SessionDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    weak var owner: DownloadManager?

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {
        MainActor.assumeIsolated { owner?.finished(downloadTask, location: location) }
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        MainActor.assumeIsolated {
            owner?.progressed(downloadTask, written: totalBytesWritten, expected: totalBytesExpectedToWrite)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        MainActor.assumeIsolated { owner?.completed(task, error: error) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated { owner?.eventsFinished() }
    }

    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
        MainActor.assumeIsolated { owner?.invalidated() }
    }
}
