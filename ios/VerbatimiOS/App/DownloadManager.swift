import Foundation
import Network
import Observation
import UIKit
import os

/// iOS 的離線下載。記錄、檔案位置、一首歌屬於多組時的移除規則和 Mac 共用 `DownloadStore`；
/// 傳輸用背景 URLSession（App 離開前景約 30 秒就會被暫停），但 **App 自己排隊**，不再一次把整組交給系統
/// （HTTP/2 下上千個任務同時跑，伺服器撐不住，大量 -1017）。見 docs/DOWNLOADS-V2.md「一、可靠性」。
/// - 佇列：還沒建任務的歌照按下載的順序（同一組照曲序）留在 `jobs`，存在 `pending.json`（格式見 `DownloadJob`，舊版也讀得進來）。
/// - 混合排程（`fill`）：前景同時「同時下載」首；進背景、背景被叫醒時補到一批 `backgroundBatch`；回前景時已經在跑的不取消。
/// - 錯誤照 `DownloadPolicy` 分類：等待網路不算失敗；暫時性的自動重試（2、4、8…秒）；404 直接失敗；登入失效、空間不足暫停整個佇列。
///   熔斷（同一組連續 10 首重試用完）暫停這一組；前景碰到暫時性錯誤時降速。
/// - 每個任務的 `taskDescription` 記伺服器、專輯／清單、歌曲；App 被系統關掉再叫醒時用 `allTasks` 對回去。
/// - 系統在背景叫醒 App 時由 `VerbatimiOSApp` 的 `.backgroundTask(.urlSession)` 呼叫 `handleBackgroundEvents()`。
/// - 「同時下載」也是 session 的每台主機連線數（對 http:// 伺服器有效），改了要換一個 session（`rebuildSession`）。
@MainActor @Observable
final class DownloadManager {
    static let sessionID = "com.lumakes.verbatim.downloads"

    typealias Job = DownloadJob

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

    /// 專輯／播放清單頁下載鈕的狀態。
    enum CollectionState: Equatable {
        case notDownloaded
        /// 下載過但缺歌（停止下載了、清單後來加了歌）：再按一次下載補齊。
        case partial(missing: Int)
        case downloading(DownloadStore.Progress)
        case downloaded
    }

    /// 一組下載現在的狀況（「已下載」頁、下載詳情頁的標示）。不把整組標成失敗：有失敗時照樣在下載。
    enum GroupStatus: Equatable {
        case downloading
        case waitingNetwork
        case waitingWifi
        /// reason：熔斷、登入失效、空間不足；使用者自己暫停是 nil。
        case paused(reason: String?)
        /// 其他都完成了，只剩失敗的。
        case partlyFailed
    }

    enum NetworkState: Equatable { case available, offline, noWifi }

    /// 下載中的歌收到多少（畫面的進度條、MB）。
    struct Received: Equatable {
        var written: Int64
        var expected: Int64
        var fraction: Double { expected > 0 ? min(1, Double(written) / Double(expected)) : 0 }
    }

    let store: DownloadStore
    /// 只在 Wi‑Fi 下載（預設關，和 Android 一樣）。改了之後下載中的歌重新開始，套用新設定。
    var wifiOnly: Bool {
        didSet {
            guard wifiOnly != oldValue else { return }
            defaults.set(wifiOnly, forKey: Self.wifiOnlyKey)
            applyWifiSetting()
        }
    }
    /// 同時下載幾首（1–6、預設 2，和 Android 一樣）：App 在前景時同時建幾個任務。
    /// 也是背景 session 的 `httpMaximumConnectionsPerHost`（對 http:// 伺服器有效），session 建好後改不了，改了要換一個（`rebuildSession`）。
    var parallel: Int {
        didSet {
            guard parallel != oldValue else { return }
            defaults.set(parallel, forKey: Self.parallelKey)
            rebuildSession()
        }
    }
    static let parallelChoices = [1, 2, 3, 4, 6]
    /// 目前這首正在邊下載邊播（由 AppModel 設定）：同時下載暫時降到 1 首，背景的一批也一樣，頻寬先給播放。
    /// 已經在跑的任務不取消，只是不再補新的；這首下載完、或換成本機檔案、快取時恢復。
    @ObservationIgnored var playbackStreaming = false {
        didSet {
            guard playbackStreaming != oldValue else { return }
            #if DEBUG
            if DebugLaunch.playbackLog {
                DebugLaunch.log(playbackStreaming ? "離線下載讓路：邊下載邊播中，同時只補到 1 首（進行中 \(tasks.count)）" : "離線下載恢復原本的同時數")
            }
            #endif
            fill()
        }
    }
    /// 向伺服器要歌用的 client（只有目前登入的伺服器有）。由 AppModel 設定。
    @ObservationIgnored var clientFor: ((UUID) -> SubsonicClient?)?

    private(set) var jobs: [Job] = []
    /// 下載中的歌收到多少。只放記憶體。
    private(set) var received: [Tag: Received] = [:]
    private(set) var network: NetworkState = .available

    @ObservationIgnored private var tasks: [Tag: URLSessionTask] = [:]
    /// 續傳資料：暫停、暫時性錯誤、換 session 時取出，下次建任務時接著下載。只放記憶體。
    @ObservationIgnored private var resumeData: [Tag: Data] = [:]
    @ObservationIgnored private var breakers: [String: DownloadPolicy.CircuitBreaker] = [:]
    @ObservationIgnored private var throttle = DownloadPolicy.Throttle()
    @ObservationIgnored private var isInBackground = false
    /// 啟動時還沒對回系統裡的任務：這段時間不補任務，免得重複。
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var retryTimer: Task<Void, Never>?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var session: URLSession
    @ObservationIgnored private let delegate: SessionDelegate
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var backgroundWaiters: [CheckedContinuation<Void, Never>] = []
    /// `urlSessionDidFinishEvents` 比 `.backgroundTask` 的 closure 先到。
    @ObservationIgnored private var eventsFinishedEarly = false
    /// 正在換 session（舊的還沒失效）：這段時間不建任務。
    @ObservationIgnored private var rebuilding = false
    /// Debug 的假資料（VERBATIM_DEBUG_DOWNLOAD_STATES）：不補任務、不對回系統任務，畫面上的狀態維持原樣。
    @ObservationIgnored private var frozen = false

    private static let wifiOnlyKey = "downloads.wifiOnly"
    private static let parallelKey = "downloads.parallel"
    private static let log = Logger(subsystem: "com.lumakes.verbatim", category: "downloads")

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
        #if DEBUG
        frozen = DebugLaunch.downloadStates != nil
        removeDebugLeftovers()
        if DebugLaunch.downloadLog { startDebugLog() }
        #endif
        startMonitor()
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

    /// 進行中的一組（還有歌要下載，或有失敗、暫停的還沒處理）；沒有就是 nil。
    func progress(_ key: String, serverID: UUID) -> DownloadStore.Progress? {
        var p = DownloadStore.Progress(total: 0, done: 0, failed: 0, current: 0)
        for job in jobs where job.serverID == serverID && job.key == key {
            p.total += 1
            switch job.state {
            case .done: p.done += 1
            case .failed: p.failed += 1
            case .downloading: p.current += received[job.tag]?.fraction ?? 0
            default: break
            }
        }
        return p.total > 0 ? p : nil
    }

    /// 這台伺服器還有歌要下載（排隊、下載中、重試中、等待網路）。
    func isDownloading(serverID: UUID?) -> Bool {
        jobs.contains { $0.serverID == serverID && $0.state.isActive }
    }

    /// 首頁工具列要不要顯示下載圖示：還有歌要下載，或有失敗、被迫暫停（熔斷、登入失效、空間不足）的歌要處理，
    /// 免得下載跑完只剩失敗時使用者不知道。使用者自己按暫停的不算。重試成功或移除那組後就消失。
    /// 只看 `jobs`、不讀每首的進度，首頁整頁不會跟著進度一直重畫。
    func showsHomeStatus(serverID: UUID?) -> Bool {
        jobs.contains { $0.serverID == serverID && Self.showsOnHome($0) }
    }

    private static func showsOnHome(_ job: DownloadJob) -> Bool {
        job.state.isActive || job.state == .failed || (job.state == .paused && job.error != nil)
    }

    /// 僅計入需要處理的暫停，使用者按下暫停不顯示警告。
    func hasForcedPause(serverID: UUID?) -> Bool {
        jobs.contains { $0.serverID == serverID && $0.state == .paused && $0.error != nil }
    }

    /// 首頁工具列的整體進度：還有歌要下載、或有失敗要處理的組合起來算（使用者自己暫停的組不算）。沒有就是 nil。
    func overallProgress(serverID: UUID?) -> DownloadStore.Progress? {
        guard let serverID else { return nil }
        let keys = Set(jobs.filter { $0.serverID == serverID && Self.showsOnHome($0) }.map(\.key))
        guard !keys.isEmpty else { return nil }
        var total = DownloadStore.Progress(total: 0, done: 0, failed: 0, current: 0)
        for p in keys.compactMap({ progress($0, serverID: serverID) }) {
            total.total += p.total
            total.done += p.done
            total.failed += p.failed
            total.current += p.current
        }
        return total
    }

    /// 這一組的狀況；沒有進行中的工作是 nil。
    func status(_ key: String, serverID: UUID) -> GroupStatus? {
        let group = jobs.filter { $0.serverID == serverID && $0.key == key }
        guard !group.isEmpty else { return nil }
        if group.contains(where: \.state.isActive) {
            if network == .offline { return .waitingNetwork }
            if network == .noWifi, wifiOnly { return .waitingWifi }
            return group.contains { $0.state.isActive && $0.state != .waitingNetwork } ? .downloading : .waitingNetwork
        }
        if group.contains(where: { $0.state == .paused }) {
            return .paused(reason: group.first { $0.state == .paused && $0.error != nil }?.error)
        }
        return group.contains { $0.state == .failed } ? .partlyFailed : nil
    }

    /// 這一組還沒完成的工作（下載詳情頁用）。
    func jobs(_ key: String, serverID: UUID) -> [Job] {
        jobs.filter { $0.serverID == serverID && $0.key == key && $0.state != .done }
    }

    func state(of collection: DownloadCollection, songs: [Song], serverID: UUID?) -> CollectionState {
        guard let serverID else { return .notDownloaded }
        if let p = progress(collection.key, serverID: serverID) { return .downloading(p) }
        guard store.collection(collection, serverID: serverID) != nil else { return .notDownloaded }
        // 停止下載了，或伺服器上這組多了歌（專輯補上曲目、清單加了歌）：標示缺幾首，再按一次補齊
        let missing = songs.count { !isDownloaded($0, serverID: serverID) }
        return missing == 0 ? .downloaded : .partial(missing: missing)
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

    /// 這台伺服器所有已下載的歌（「已下載的歌曲」頁），不分是跟著哪個專輯、清單下載的，同一首只出現一次。
    /// 紀錄沒有每首的下載時間，所以照組排：最近下載的組在前面、組內照曲序；
    /// 不在任何一組現在的曲目裡的（例如清單後來拿掉的歌，檔案還在）放最後。只用本機紀錄，離線也能用。
    func downloadedSongs(serverID: UUID?) -> [Song] {
        var seen = Set<String>()
        var songs: [Song] = []
        for info in collections(serverID: serverID) {
            for song in store.songs(in: info) where seen.insert(song.id).inserted { songs.append(song) }
        }
        let rest = store.records.values.filter { $0.serverID == serverID && !seen.contains($0.song.id) }.map(\.song)
        return songs + rest.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// 這台伺服器已下載的專輯與播放清單，最近下載的在前面。
    func collections(serverID: UUID?) -> [DownloadStore.CollectionInfo] {
        store.collections.filter { $0.serverID == serverID }.sorted { $0.date > $1.date }
    }

    func songCount(serverID: UUID?) -> Int { store.records.values.count(where: { $0.serverID == serverID }) }

    func totalSize(serverID: UUID?) -> Int64 {
        store.records.values.reduce(0) { $0 + ($1.serverID == serverID ? $1.size : 0) }
    }

    // MARK: 下載與控制

    /// 下載一組：已下載的歌直接掛上這組，其他的排進佇列（照曲序），由 `fill` 照同時數開始。
    func download(
        _ songs: [Song], as collection: DownloadCollection, coverArt: String?, client: SubsonicClient, serverID: UUID
    ) {
        guard !songs.isEmpty else { return }
        let pending = store.register(songs, as: collection, coverArt: coverArt, client: client, serverID: serverID)
        let key = collection.key
        // 上一次留下的（完成、失敗、暫停）清掉，進度從這一批重新算；還在排、在下載的不重複加
        jobs.removeAll { $0.serverID == serverID && $0.key == key && !$0.state.isActive }
        let existing = Set(jobs.filter { $0.serverID == serverID && $0.key == key }.map(\.song.id))
        for song in pending where !existing.contains(song.id) {
            jobs.append(Job(serverID: serverID, key: key, song: song, state: .queued))
        }
        breakers[groupID(serverID, key)] = nil
        savePending()
        fill()
    }

    /// 重試一首失敗的歌（次數歸零）。
    func retry(_ songID: String, key: String, serverID: UUID) {
        requeue { $0.serverID == serverID && $0.key == key && $0.song.id == songID && $0.state == .failed }
    }

    /// 這一組失敗的全部重試（次數歸零）。
    func retryFailed(_ key: String, serverID: UUID) {
        breakers[groupID(serverID, key)] = nil
        requeue { $0.serverID == serverID && $0.key == key && $0.state == .failed }
    }

    /// 暫停這一組：還沒完成的都停下來，下載到一半的留續傳資料。
    func pause(_ key: String, serverID: UUID) {
        pause(reason: nil) { $0.serverID == serverID && $0.key == key }
        savePending()
        fill()
    }

    /// 繼續這一組（暫停的放回佇列，次數歸零）。
    func resume(_ key: String, serverID: UUID) {
        breakers[groupID(serverID, key)] = nil
        requeue { $0.serverID == serverID && $0.key == key && $0.state == .paused }
    }

    /// 停止下載：取消還沒完成的，已下載的留著（這一組變成「部分下載」，之後可以下載剩下的）。
    func stop(_ key: String, serverID: UUID) {
        cancelJobs { $0.serverID == serverID && $0.key == key }
        fill()
    }

    /// 移除一組下載：停掉這組的任務，再照 DownloadStore 的規則刪檔（同時屬於其他組的歌留著）。
    func remove(_ info: DownloadStore.CollectionInfo) {
        cancelJobs { $0.serverID == info.serverID && $0.key == info.key }
        store.remove(info)
        fill()
    }

    func removeAll() {
        cancelJobs { _ in true }
        store.removeAll()
        // removeAll 會刪掉整個資料夾再重建，排除備份的標記要重設
        excludeFromBackup()
        savePending()
    }

    // MARK: 排程

    /// 補任務：照前景／背景決定同時要有幾個任務，從佇列前面挑可以開始的歌建任務。
    /// 每完成或失敗一首、進出背景、背景被叫醒、網路恢復、重試時間到、伺服器連上時呼叫。
    func fill() {
        guard ready, !rebuilding, !frozen else { return }
        let now = Date()
        // 邊下載邊播時前景、背景都只補到 1 首（playbackStreaming）
        let limit = playbackStreaming ? 1 : throttle.limit(parallel)
        var slots = DownloadPolicy.slotsToFill(
            running: tasks.count, inBackground: isInBackground && !playbackStreaming, limit: limit)
        var started = 0
        for i in jobs.indices where slots > 0 && isReady(jobs[i], now: now) {
            guard let client = clientFor?(jobs[i].serverID) else { continue }
            start(i, client: client)
            slots -= 1
            started += 1
        }
        // 不用存檔：啟動時有任務的「排隊」也會對回來（reconnect）
        if started > 0 {
            let mode =
                playbackStreaming
                ? "邊下載邊播中，上限 1"
                : isInBackground ? "背景，一批 \(DownloadPolicy.backgroundBatch)" : "前景，上限 \(limit)"
            Self.log.notice("開始 \(started) 首，進行中 \(self.tasks.count)（\(mode, privacy: .public)）")
        }
        scheduleRetryTimer()
    }

    /// App 進出背景（VerbatimiOSApp 的 scenePhase）。進背景的那一刻補到一批，用 background task 撐住到任務都交給系統；
    /// 回前景照前景的規則補（背景留下的任務不取消，跑完後數量自然降回設定值）。
    func scenePhaseChanged(background: Bool) {
        guard background != isInBackground else { return }
        isInBackground = background
        guard background else {
            fill()
            return
        }
        let id = UIApplication.shared.beginBackgroundTask(withName: "downloads.fill")
        fill()
        Task {
            try? await Task.sleep(for: .seconds(2))
            if id != .invalid { UIApplication.shared.endBackgroundTask(id) }
        }
    }

    private func isReady(_ job: Job, now: Date) -> Bool {
        switch job.state {
        case .queued: true
        case .retrying: (job.retryAt ?? .distantPast) <= now
        case .waitingNetwork: network == .available && (job.retryAt ?? .distantPast) <= now
        default: false
        }
    }

    /// 建任務。有續傳資料（暫停、出錯、換 session 前下載到一半）就從那裡接著下載，進度不歸零。
    private func start(_ i: Int, client: SubsonicClient) {
        let tag = jobs[i].tag
        let task: URLSessionDownloadTask
        if let data = resumeData.removeValue(forKey: tag) {
            task = session.downloadTask(withResumeData: data)
        } else {
            var request = URLRequest(url: client.streamURL(songID: jobs[i].song.id))
            request.allowsCellularAccess = !wifiOnly
            task = session.downloadTask(with: request)
            received[tag] = nil
        }
        task.taskDescription = tag.encoded
        if let size = jobs[i].song.size, size > 0 { task.countOfBytesClientExpectsToReceive = size }
        tasks[tag] = task
        jobs[i].state = .downloading
        task.resume()
    }

    /// 前景時，下一個重試（或等待網路）的時間到了再補一次。背景時 App 會被暫停，留到下次被叫醒、回前景時一起建。
    private func scheduleRetryTimer() {
        retryTimer?.cancel()
        retryTimer = nil
        let now = Date()
        guard !isInBackground,
            let next = jobs.compactMap({ $0.state == .retrying || $0.state == .waitingNetwork ? $0.retryAt : nil })
                .filter({ $0 > now }).min()
        else { return }
        retryTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.timeIntervalSinceNow + 0.1))
            guard !Task.isCancelled else { return }
            self?.fill()
        }
    }

    private func requeue(where match: (Job) -> Bool) {
        for i in jobs.indices where match(jobs[i]) {
            jobs[i].state = .queued
            jobs[i].error = nil
            jobs[i].detail = nil
            jobs[i].attempts = 0
            jobs[i].retryAt = nil
        }
        savePending()
        fill()
    }

    /// 還沒完成的停下來（下載到一半的留續傳資料），標成已暫停。
    private func pause(reason: String?, where match: (Job) -> Bool) {
        for i in jobs.indices where jobs[i].state.isActive && match(jobs[i]) {
            if let task = tasks.removeValue(forKey: jobs[i].tag) { cancelKeepingData(task, tag: jobs[i].tag) }
            jobs[i].state = .paused
            jobs[i].error = reason
            jobs[i].retryAt = nil
        }
    }

    private func cancelKeepingData(_ task: URLSessionTask, tag: Tag) {
        guard task.countOfBytesReceived > 0, let download = task as? URLSessionDownloadTask else {
            task.cancel()
            return
        }
        download.cancel { [weak self] data in
            guard let data, let self else { return }
            Task { @MainActor in self.resumeData[tag] = data }
        }
    }

    /// 一首失敗了：照 DownloadPolicy 分類。
    private func fail(_ i: Int, error: any Error) {
        let failure = DownloadPolicy.classify(error)
        let ns = error as NSError
        let group = groupID(jobs[i].serverID, jobs[i].key)
        jobs[i].error = failure.reason
        jobs[i].detail = "\(error.localizedDescription)（\(ns.domain) \(ns.code)）"
        jobs[i].retryAt = nil
        switch failure.category {
        case .waiting:
            jobs[i].state = .waitingNetwork
            jobs[i].retryAt = Date() + DownloadPolicy.waitingRecheck
        case .transient:
            if !isInBackground { throttle.transientError(parallel: parallel) }
            jobs[i].attempts += 1
            if let delay = DownloadPolicy.retryDelay(attempt: jobs[i].attempts) {
                jobs[i].state = .retrying
                jobs[i].retryAt = Date() + delay
            } else {
                jobs[i].state = .failed
                if breakers[group, default: .init()].recordExhausted() {
                    breakers[group] = nil
                    let (serverID, key) = (jobs[i].serverID, jobs[i].key)
                    pause(reason: "連續 \(DownloadPolicy.CircuitBreaker.threshold) 首下載失敗") {
                        $0.serverID == serverID && $0.key == key
                    }
                }
            }
        case .permanent(let pausesQueue):
            guard pausesQueue else {
                jobs[i].state = .failed
                break
            }
            // 登入失效、空間不足：整個佇列都下載不了，全部暫停；這首修好之後也要下載
            jobs[i].state = .paused
            pause(reason: failure.reason) { _ in true }
        }
        Self.log.notice(
            "失敗 \(self.jobs[i].song.title, privacy: .public)：\(failure.reason, privacy: .public)（\(ns.code)），第 \(self.jobs[i].attempts) 次，狀態 \(self.jobs[i].state.rawValue, privacy: .public)"
        )
    }

    private func succeeded(serverID: UUID, key: String) {
        breakers[groupID(serverID, key)]?.reset()
        throttle.success(parallel: parallel)
    }

    private func groupID(_ serverID: UUID, _ key: String) -> String { "\(serverID.uuidString)/\(key)" }

    // MARK: 背景

    /// 系統在背景叫醒 App 處理下載事件（`.backgroundTask(.urlSession)`）：等 URLSession 把累積的事件都送完
    /// （`urlSessionDidFinishEvents`）才回傳，回傳後系統就可以再把 App 暫停。最多等 25 秒。
    /// 每個事件都會 `fill`，App 在背景時補到一批。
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
        guard let tag = Tag(task.taskDescription), tasks[tag].map({ $0 === task }) ?? true,
            let i = index(of: tag), jobs[i].state == .downloading
        else { return }
        // 有新進度：重試次數歸零（Media3 的做法）
        if jobs[i].attempts > 0 { jobs[i].attempts = 0 }
        let total = expected > 0 ? expected : (jobs[i].song.size ?? 0)
        guard total > 0 else { return }
        // 變化超過 1% 才更新，免得畫面一直重畫
        if let old = received[tag], abs(Double(written - old.written)) < Double(total) / 100 { return }
        received[tag] = Received(written: written, expected: total)
    }

    /// 一首下載完成：回傳前要把暫存檔搬走（之後系統會刪掉），搬到 DownloadStore 的位置並記錄。
    fileprivate func finished(_ task: URLSessionDownloadTask, location: URL) {
        guard let tag = Tag(task.taskDescription), let i = index(of: tag), jobs[i].state != .done else { return }
        let job = jobs[i]
        // 同一首因為重新排入而有另一個任務：停掉它
        if let other = tasks.removeValue(forKey: tag), other !== task { other.cancel() }
        received[tag] = nil
        resumeData[tag] = nil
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
            jobs[i].detail = nil
            jobs[i].attempts = 0
            jobs[i].retryAt = nil
            succeeded(serverID: job.serverID, key: job.key)
            Self.log.notice("完成 \(job.song.title, privacy: .public)，進行中 \(self.tasks.count)")
        } catch {
            // HTTP 錯誤、拿到的不是音檔：照錯誤分類（`completed` 收到的 error 是 nil，不會重複處理）
            fail(i, error: error)
        }
        clearIfComplete(serverID: job.serverID, key: job.key)
        savePending()
        fill()
    }

    /// 任務結束。成功的已經在 `finished` 處理過，這裡只管失敗。
    /// 只處理目前的任務（或啟動時還沒對回來的）：暫停、停止、換 session 時自己取消的，狀態已經先改掉，這裡略過。
    fileprivate func completed(_ task: URLSessionTask, error: (any Error)?) {
        guard let error, let tag = Tag(task.taskDescription) else { return }
        if let current = tasks[tag], current !== task { return }
        guard let i = index(of: tag), jobs[i].state == .downloading else { return }
        tasks[tag] = nil
        let ns = error as NSError
        if let data = ns.userInfo[NSURLSessionDownloadTaskResumeData] as? Data { resumeData[tag] = data }
        if ns.userInfo[NSURLErrorBackgroundTaskCancelledReasonKey] != nil
            || (ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled)
        {
            // 系統取消了背景下載（使用者從多工畫面把 App 滑掉、關掉背景 App 重新整理）：放回排隊，不算次數
            jobs[i].state = .queued
        } else {
            fail(i, error: error)
        }
        clearIfComplete(serverID: tag.serverID, key: tag.key)
        savePending()
        fill()
    }

    fileprivate func eventsFinished() {
        if backgroundWaiters.isEmpty { eventsFinishedEarly = true } else { resumeWaiters() }
    }

    /// 舊 session 失效了（`rebuildSession` 呼叫 `invalidateAndCancel` 之後的最後一個事件）：
    /// 用最新的「同時下載」建新的，再照規則補任務，下載到一半的從續傳資料接著下載。
    fileprivate func invalidated() {
        guard rebuilding else { return }
        session = Self.makeSession(parallel: parallel, delegate: delegate)
        rebuilding = false
        fill()
    }

    // MARK: 內部

    private func index(of tag: Tag) -> Int? {
        jobs.firstIndex { $0.serverID == tag.serverID && $0.key == tag.key && $0.song.id == tag.songID }
    }

    /// 改了「同時下載」：背景 session 建好後改不了 `httpMaximumConnectionsPerHost`，要換一個同 identifier 的，
    /// 兩個不能同時存在，所以先讓舊的失效（`invalidated` 收到後才建新的）。
    /// 下載中的歌放回排隊（位置不變），有收到資料的先取出續傳資料；換到一半又改了：新 session 建立時讀最新的值。
    private func rebuildSession() {
        guard !rebuilding else { return }
        rebuilding = true
        let old = tasks
        tasks = [:]
        for tag in old.keys {
            if let i = index(of: tag), jobs[i].state == .downloading { jobs[i].state = .queued }
        }
        Task {
            for (tag, task) in old where task.countOfBytesReceived > 0 {
                if let download = task as? URLSessionDownloadTask, let data = await download.cancelByProducingResumeData() {
                    resumeData[tag] = data
                }
            }
            session.invalidateAndCancel()
        }
    }

    /// 改了「只在 Wi‑Fi 下載」：下載中的換成套用新設定的任務（從頭下載：續傳資料裡是舊設定的請求）。
    private func applyWifiSetting() {
        resumeData = [:]
        for i in jobs.indices where jobs[i].state == .downloading {
            tasks.removeValue(forKey: jobs[i].tag)?.cancel()
            jobs[i].state = .queued
        }
        savePending()
        fill()
    }

    private func cancelJobs(where match: (Job) -> Bool) {
        for job in jobs where match(job) {
            tasks.removeValue(forKey: job.tag)?.cancel()
            received[job.tag] = nil
            resumeData[job.tag] = nil
        }
        jobs.removeAll(where: match)
        savePending()
    }

    /// 整組都下載完了就清掉這組的工作（進度跟著消失）；有失敗、暫停的留著，讓使用者重試或繼續。
    private func clearIfComplete(serverID: UUID, key: String) {
        let group = jobs.filter { $0.serverID == serverID && $0.key == key }
        if group.allSatisfy({ $0.state == .done }) { jobs.removeAll { $0.serverID == serverID && $0.key == key } }
    }

    /// App 啟動時（包括被系統在背景叫醒）：把系統還在下載的任務對回佇列裡的歌（舊版的 waiting 也是這樣接回來）。
    /// 最多留一批（`backgroundBatch`，先留已經收到資料的），多的和對不上的取消；沒有任務的「下載中」放回排隊。
    private func reconnect() async {
        let all = await session.allTasks
        isInBackground = UIApplication.shared.applicationState == .background
        guard !frozen else { return }
        var kept = 0
        for task in all.sorted(by: { $0.countOfBytesReceived > $1.countOfBytesReceived }) {
            guard let tag = Tag(task.taskDescription), let i = index(of: tag), jobs[i].state.isActive,
                tasks[tag] == nil, task.state == .running || task.state == .suspended,
                kept < DownloadPolicy.backgroundBatch
            else {
                task.cancel()
                continue
            }
            tasks[tag] = task
            jobs[i].state = .downloading
            if task.state == .suspended { task.resume() }
            kept += 1
        }
        var requeued = 0
        for i in jobs.indices where jobs[i].state == .downloading && tasks[jobs[i].tag] == nil {
            jobs[i].state = .queued
            requeued += 1
        }
        Self.log.notice("啟動：對回 \(kept) 個任務，\(requeued) 首放回排隊，佇列 \(self.jobs.count) 首")
        ready = true
        savePending()
        fill()
    }

    private func startMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let state: NetworkState =
                path.status != .satisfied
                ? .offline
                : path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wifi)
                    && !path.usesInterfaceType(.wiredEthernet) ? .noWifi : .available
            MainActor.assumeIsolated { self?.networkChanged(state) }
        }
        monitor.start(queue: .main)
        self.monitor = monitor
    }

    private func networkChanged(_ state: NetworkState) {
        guard state != network else { return }
        network = state
        guard state == .available else { return }
        // 網路恢復：等待網路的馬上可以再試
        for i in jobs.indices where jobs[i].state == .waitingNetwork { jobs[i].retryAt = nil }
        fill()
    }

    private func resumeWaiters() {
        let waiters = backgroundWaiters
        backgroundWaiters = []
        waiters.forEach { $0.resume() }
    }

    private var pendingURL: URL { store.root.appending(path: "pending.json") }

    /// 讀佇列。整份讀不進來時先把檔案改名留著（之後存檔會覆蓋 pending.json），不讓上千首的清單默默消失。
    private func loadPending() {
        guard let data = try? Data(contentsOf: pendingURL) else { return }
        if let saved = DownloadJob.decodeList(data) {
            jobs = saved
        } else {
            let backup = store.root.appending(path: "pending-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: pendingURL, to: backup)
        }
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

    // MARK: Debug

    #if DEBUG
    private static let debugGroupsKey = "debug.downloadStates"

    /// VERBATIM_DEBUG_DOWNLOAD_STATES：放兩組假的下載給截圖、UI 測試用，不會真的下載（`frozen`）。
    /// 第一組照曲序是：已完成 5 首（假檔案）、失敗 3 首、下載中 2 首、重試中、等待網路各 1 首，其他排隊；第二組整組因熔斷暫停；
    /// 第三組以後整組已下載（假檔案，播放清單的「已下載」篩選、「已下載的歌曲」頁用）。
    /// 下次不帶這個參數啟動時自動清掉（`removeDebugLeftovers`）；帶參數又離線（VERBATIM_DEBUG_OFFLINE）時沿用上次的。
    func installDebugStates(
        _ groups: [(songs: [Song], collection: DownloadCollection, coverArt: String?)], client: SubsonicClient,
        serverID: UUID
    ) {
        // 上次的假資料先清掉（demo 上挑到的播放清單可能換了）
        removeDebugGroups()
        for group in groups {
            if let info = store.collection(group.collection, serverID: serverID) { remove(info) }
        }
        let now = Date()
        for (g, group) in groups.enumerated() {
            let key = group.collection.key
            _ = store.register(group.songs, as: group.collection, coverArt: group.coverArt, client: client, serverID: serverID)
            for (n, song) in group.songs.enumerated() {
                var job = Job(serverID: serverID, key: key, song: song, state: .queued)
                let tag = job.tag
                func failed(_ reason: String, _ detail: String) {
                    job.state = .failed
                    job.error = reason
                    job.detail = detail
                }
                if g > 1 {
                    job.state = .done
                } else if g == 1 {
                    job.state = n < 2 ? .done : .paused
                    if n >= 2 { job.error = "連續 10 首下載失敗" }
                } else {
                    switch n {
                    case 0..<5: job.state = .done
                    case 5: failed("伺服器回應有問題", "無法剖析回應（NSURLErrorDomain -1017），重試 5 次都失敗")
                    case 6: failed("伺服器上沒有這首", "伺服器回應 HTTP 404（SubsonicError）")
                    case 7: failed("連線逾時", "要求逾時（NSURLErrorDomain -1001），重試 5 次都失敗")
                    case 8, 9:
                        job.state = .downloading
                        let size = song.size ?? 30_000_000
                        received[tag] = Received(written: Int64(Double(size) * (n == 8 ? 0.62 : 0.18)), expected: size)
                    case 10:
                        job.state = .retrying
                        job.attempts = 2
                        job.retryAt = now + 30
                        job.error = "伺服器回應有問題"
                    case 11:
                        job.state = .waitingNetwork
                        job.error = "等待網路"
                    default: break
                    }
                }
                if job.state == .done {
                    // 假檔案：只是讓這首算已下載（大小記伺服器回報的，畫面才像真的）
                    let name = DownloadStore.fileName(for: song)
                    let url = store.fileURL(serverID: serverID, fileName: name)
                    try? FileManager.default.createDirectory(
                        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    FileManager.default.createFile(atPath: url.path, contents: Data(count: 16))
                    store.commit(song, key: key, serverID: serverID, fileName: name, size: song.size ?? 0)
                }
                // 整組已下載的不留工作（和真的下載完一樣，clearIfComplete）
                if g <= 1 { jobs.append(job) }
            }
        }
        defaults.set(groups.map { "\(serverID.uuidString)|\($0.collection.key)" }, forKey: Self.debugGroupsKey)
        savePending()
    }

    /// 上次 VERBATIM_DEBUG_DOWNLOAD_STATES 留下的假資料：這次沒帶參數就清掉（假檔案不能播，也不要真的開始下載）。
    /// 帶參數時也先清掉，等這次重新放好（免得畫面先出現上次的、測試搶先點到）；只有離線時沿用（拿不到 demo 的資料）。
    private func removeDebugLeftovers() {
        if !(frozen && DebugLaunch.offline) { removeDebugGroups() }
    }

    private func removeDebugGroups() {
        guard let saved = defaults.stringArray(forKey: Self.debugGroupsKey) else { return }
        defaults.removeObject(forKey: Self.debugGroupsKey)
        for entry in saved {
            let parts = entry.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2, let serverID = UUID(uuidString: parts[0]) else { continue }
            jobs.removeAll { $0.serverID == serverID && $0.key == parts[1] }
            if let info = store.collections.first(where: { $0.serverID == serverID && $0.key == parts[1] }) {
                store.remove(info)
            }
        }
        savePending()
    }

    /// VERBATIM_DEBUG_DOWNLOAD_LOG=1：每秒記一次任務數和真的在收資料的任務數（驗證同時下載的數量，HTTP/2 時特別要看）。
    private func startDebugLog() {
        Task { @MainActor [weak self] in
            var last: [Tag: Int64] = [:]
            while let self {
                var receiving = 0
                var now: [Tag: Int64] = [:]
                for (tag, task) in tasks {
                    now[tag] = task.countOfBytesReceived
                    if task.countOfBytesReceived > (last[tag] ?? 0) { receiving += 1 }
                }
                last = now
                if !tasks.isEmpty || jobs.contains(where: \.state.isActive) {
                    Self.log.notice(
                        "取樣：任務 \(self.tasks.count)、收資料中 \(receiving)、排隊 \(self.jobs.count { $0.state == .queued })、完成 \(self.jobs.count { $0.state == .done })、上限 \(self.throttle.limit(self.parallel))"
                    )
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
    #endif
}

extension DownloadJob {
    var tag: DownloadManager.Tag { DownloadManager.Tag(serverID: serverID, key: key, songID: song.id) }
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
