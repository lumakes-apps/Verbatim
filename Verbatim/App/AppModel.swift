import AppKit
import AudioCore
import Foundation
import Observation

enum ConnectionState: Equatable {
    case noServer
    case connecting
    case connected(ServerInfo)
    case failed(String)
}

/// 播放輸出相關的使用者設定。
@MainActor @Observable
final class OutputSettings {
    /// 空字串 = 跟隨系統預設輸出裝置。
    enum Change { case device, hogMode, gain, outputRate }

    var deviceUID: String {
        didSet { if deviceUID != oldValue { defaults.set(deviceUID, forKey: "output.deviceUID"); onChange?(.device) } }
    }
    var hogMode: Bool {
        didSet { if hogMode != oldValue { defaults.set(hogMode, forKey: "output.hogMode"); onChange?(.hogMode) } }
    }
    var mode: OutputMode {
        didSet { if mode != oldValue { defaults.set(mode.rawValue, forKey: "output.mode"); onChange?(.gain) } }
    }
    var replayGain: ReplayGainMode {
        didSet {
            if replayGain != oldValue { defaults.set(replayGain.rawValue, forKey: "output.replayGain"); onChange?(.gain) }
        }
    }
    var preventClipping: Bool {
        didSet {
            if preventClipping != oldValue {
                defaults.set(preventClipping, forKey: "output.preventClipping")
                onChange?(.gain)
            }
        }
    }
    /// 依裝置（UID）記住的固定輸出取樣率；沒有記錄 = 跟隨歌曲（bit-perfect）。
    /// 給處理某些取樣率有問題的裝置用，例如某些 USB 喇叭播 44.1 kHz 會規律地斷音。
    private(set) var fixedOutputRates: [String: Double] {
        didSet { defaults.set(fixedOutputRates, forKey: "output.fixedRates") }
    }

    func fixedOutputRate(for uid: String) -> Double? { fixedOutputRates[uid] }

    func setFixedOutputRate(_ rate: Double?, for uid: String) {
        guard fixedOutputRates[uid] != rate else { return }
        fixedOutputRates[uid] = rate
        onChange?(.outputRate)
    }

    /// 一般模式的軟體音量（0…1）；Bit-perfect 模式不使用。
    var volume: Double {
        didSet { if volume != oldValue { defaults.set(volume, forKey: "output.volume"); onChange?(.gain) } }
    }

    /// 設定改變時由 AppModel 套用到播放器。放在 model 裡，不管從設定視窗或訊號路徑面板改都只觸發一次。
    @ObservationIgnored var onChange: ((Change) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        deviceUID = defaults.string(forKey: "output.deviceUID") ?? ""
        hogMode = defaults.object(forKey: "output.hogMode") as? Bool ?? true  // 預設開啟
        mode = defaults.string(forKey: "output.mode").flatMap(OutputMode.init(rawValue:)) ?? .bitPerfect
        replayGain = defaults.string(forKey: "output.replayGain").flatMap(ReplayGainMode.init(rawValue:)) ?? .album
        preventClipping = defaults.object(forKey: "output.preventClipping") as? Bool ?? true
        volume = defaults.object(forKey: "output.volume") as? Double ?? 1
        fixedOutputRates = defaults.dictionary(forKey: "output.fixedRates") as? [String: Double] ?? [:]
    }

    func gain(for song: Song) -> GainDecision {
        GainPolicy.decide(
            song: song, mode: mode, replayGain: replayGain, preventClipping: preventClipping, volume: volume)
    }

    /// 保留使用者指定的 UID。自動切換只更新實際輸出，不寫入偏好。
    private(set) var devices: [AudioDevice] = []
    private(set) var activeDevice: AudioDevice?

    var selectedUID: String {
        activeDevice?.uid == deviceUID ? deviceUID : ""
    }

    var deviceLabel: String {
        guard let activeDevice else { return "（裝置未連接）" }
        return selectedUID.isEmpty ? "系統預設（\(activeDevice.name)）" : activeDevice.name
    }

    func refreshDevices(for player: PlayerController? = nil, userInitiated: Bool = false) {
        guard let outputs = try? AudioDevice.outputDevices() else { return }
        updateDevices(
            outputs.filter(\.isAlive), systemDefault: AudioDevice.defaultOutput(),
            player: player, userInitiated: userInitiated)
    }

    func updateDevices(
        _ outputs: [AudioDevice], systemDefault: AudioDevice?, player: PlayerController?, userInitiated: Bool = false
    ) {
        devices = outputs
        let preferred = outputs.first { !deviceUID.isEmpty && $0.uid == deviceUID }
        let fallback = outputs.first { $0.id == systemDefault?.id }
        // 啟動時沿用原有的備援。拔除時等預設裝置就緒，不把聲音送往清單中任意一台。
        let previous = outputs.first { $0.id == player?.device.id }
        activeDevice = preferred ?? fallback ?? (player == nil ? outputs.first : previous)
        guard let player else { return }

        // 預設輸出可能比拔除通知更早變更。自動改用另一台預設裝置時也要先暫停。
        let defaultChanged = !userInitiated && preferred == nil && fallback != nil && fallback?.id != player.device.id
        if (previous == nil || defaultChanged) && !player.status.isDeviceFailure {
            player.outputDisconnected(named: player.deviceName)
        }
        guard let activeDevice, activeDevice.id != player.device.id || player.status.isDeviceFailure else { return }
        player.setFixedOutputRate(fixedOutputRate(for: activeDevice.uid), reload: false)
        player.setDevice(activeDevice)
    }
}

@MainActor @Observable
final class AppModel {
    let servers: ServerStore
    let output: OutputSettings
    /// 手機遙控（區網網頁）。需要 self，所以在 init 最後才建立。
    @ObservationIgnored private(set) var remote: RemoteControl!
    let player: PlayerController
    let downloads = DownloadStore()
    let libraryCache = LibraryCache()
    let images = ImageCache()
    private(set) var client: SubsonicClient?
    /// Navidrome 原生 API（智慧播放清單規則用），跟 `client` 同一組帳密。
    @ObservationIgnored private(set) var native: NavidromeNativeClient?
    private(set) var connection: ConnectionState = .noServer
    var showsLogin = false

    @ObservationIgnored private var nowPlaying: NowPlayingBridge?
    @ObservationIgnored private var connectTask: Task<Void, Never>?

    init(servers: ServerStore = ServerStore(), output: OutputSettings = OutputSettings()) {
        // 圖片改由 ImageCache 自己存；舊版放在 URLCache 的封面（covers 資料夾）用不到了
        try? FileManager.default.removeItem(
            at: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appending(path: Bundle.main.bundleIdentifier ?? "Verbatim").appending(path: "covers"))
        self.servers = servers
        self.output = output
        output.refreshDevices()
        guard let device = output.activeDevice else { fatalError("這台 Mac 沒有任何音訊輸出裝置") }
        player = PlayerController(device: device, hogMode: output.hogMode)
        player.setFixedOutputRate(output.fixedOutputRate(for: device.uid), reload: false)
        nowPlaying = NowPlayingBridge(player: player)
        player.onTrackChange = { [weak self] in
            self?.updateNowPlaying()
            self?.prefetchNowPlayingArtwork()
            self?.scheduleQueueSave()
        }
        player.gainFor = { [output] song in output.gain(for: song) }
        player.onDeviceListChange = { [weak player, output] in output.refreshDevices(for: player) }
        player.localLookup = { [downloads] song, serverID in downloads.localEntry(for: song, serverID: serverID) }
        player.onScrobble = { [weak self] song, submission in
            guard let client = self?.client else { return }
            Task { try? await client.scrobble(songID: song.id, submission: submission) }
        }
        output.onChange = { [weak self] change in
            switch change {
            case .device: self?.output.refreshDevices(for: self?.player, userInitiated: true)
            case .hogMode: self?.applyHogMode()
            case .gain: self?.applyGainSettings()
            case .outputRate: self?.applyOutputRate()
            }
        }
        connectCurrent()
        remote = RemoteControl(model: self)

        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [player] _ in
            MainActor.assumeIsolated { player.shutdown() }
        }
    }

    // MARK: 伺服器

    func connectCurrent() {
        connectTask?.cancel()
        guard let profile = servers.current else {
            client = nil
            native = nil
            connection = .noServer
            showsLogin = true
            return
        }
        guard let credentials = servers.credentials(for: profile) else {
            client = nil
            native = nil
            connection = .failed("Keychain 裡找不到密碼，請重新登入")
            showsLogin = true
            return
        }
        // 每台伺服器固定一個 salt：token 不變，封面網址才會一樣、才能被快取重複使用
        let client = SubsonicClient(credentials: credentials, salt: Self.stableSalt(for: profile.id))
        self.client = client
        native = NavidromeNativeClient(credentials: credentials)
        player.source = (client, profile.id)
        connection = .connecting
        connectTask = Task {
            do {
                let info = try await client.ping()
                connection = .connected(info)
                let extensions = try await client.openSubsonicExtensions()
                if extensions.contains(where: { $0.name == "formPost" }) {
                    self.client?.supportsFormPost = true
                    if let c = self.client { player.source = (c, profile.id) }
                }
                await refreshPlaylists()
                await restorePlayQueue()
            } catch {
                // 離線時仍可播已快取的歌，只標示狀態
                connection = .failed(error.localizedDescription)
            }
        }
    }

    /// 先 ping 成功才儲存，避免存下錯的密碼。
    func login(name: String, serverURL: String, username: String, password: String) async throws {
        guard let url = SubsonicClient.normalizeServerURL(serverURL) else { throw SubsonicError.invalidServerURL }
        let candidate = SubsonicClient(
            credentials: SubsonicCredentials(baseURL: url, username: username, password: password))
        _ = try await candidate.ping()
        let displayName = name.trimmingCharacters(in: .whitespaces).isEmpty ? (url.host() ?? "Navidrome") : name
        try servers.save(name: displayName, baseURL: url, username: username, password: password)
        showsLogin = false
        connectCurrent()
    }

    func switchServer(_ id: UUID) {
        guard id != servers.currentID else { return }
        servers.select(id)
        connectCurrent()
    }

    func removeServer(_ id: UUID) {
        servers.remove(id)
        connectCurrent()
    }

    /// 每台伺服器固定的 salt（存在 UserDefaults）。Subsonic 伺服器本來就不檢查 salt 是否重複使用。
    static func stableSalt(for serverID: UUID, defaults: UserDefaults = .standard) -> String {
        let key = "server.salt.\(serverID.uuidString)"
        if let saved = defaults.string(forKey: key) { return saved }
        let salt = SubsonicClient.makeSalt()
        defaults.set(salt, forKey: key)
        return salt
    }

    // MARK: 媒體庫快取

    /// 按下「立即同步」的時間：比它舊的快取一律視為過期（但同步期間仍先顯示舊資料，不會變空白）。
    private(set) var forcedSyncAt: Date?
    private(set) var isSyncing = false

    /// 強制重新向伺服器抓取媒體庫資料：各頁面的 task 以 libraryRevision 為 id，會自動重新載入。
    func syncNow() {
        guard client != nil, !isSyncing else { return }
        forcedSyncAt = Date()
        isSyncing = true
        lyricsCache.removeAll()  // 歌詞也重抓（例如伺服器重新掃描後補了 .lrc）
        Task {
            await refreshPlaylists()
            connectCurrentKeepingQueue()
            libraryRevision += 1
            // 頁面各自在背景抓；這裡只讓「同步中」顯示一小段時間給回饋
            try? await Task.sleep(for: .seconds(1.5))
            isSyncing = false
        }
    }

    /// 重新確認連線（ping），但不清空播放器與佇列。
    private func connectCurrentKeepingQueue() {
        guard let client else { return }
        Task {
            if let info = try? await client.ping() { connection = .connected(info) }
        }
    }

    /// 先把本機快取交給 `update`（如果有），再視需要向伺服器重新抓取並更新。
    /// 伺服器的 lastScan 沒變就不重抓；有快取時抓取失敗（例如離線）會保留快取、不丟錯。
    func cachedLibrary<T: Codable & Sendable>(
        _ key: String, fetch: () async throws -> T, update: (T) -> Void
    ) async throws {
        guard let serverID = servers.currentID else { return }
        let cached = await libraryCache.load(key, serverID: serverID, as: T.self)
        if let cached { update(cached.items) }
        guard let client else {
            if cached == nil { throw SubsonicError.invalidResponse("尚未連線") }
            return
        }
        let serverScan = try? await client.scanStatus().lastScan
        // 按過「立即同步」而且快取是在那之前存的 → 一律重抓
        var forced = false
        if let syncAt = forcedSyncAt { forced = (cached?.savedAt).map { $0 < syncAt } ?? true }
        if let cached, !forced,
            !LibraryCache.isStale(cachedScan: cached.lastScan, savedAt: cached.savedAt, serverScan: serverScan)
        {
            return
        }
        do {
            let fresh = try await fetch()
            update(fresh)
            await libraryCache.save(fresh, key: key, serverID: serverID, lastScan: serverScan)
        } catch {
            if cached == nil { throw error }
        }
    }

    // MARK: 離線下載

    func download(_ songs: [Song], as collection: DownloadCollection, coverArt: String?) {
        guard let client, let serverID = servers.currentID else { return }
        downloads.download(songs, as: collection, coverArt: coverArt, client: client, serverID: serverID)
    }

    // MARK: 圖片

    /// 記憶體裡現成的圖（同步，給畫面第一次繪製用）。
    /// 套用播放清單封面的改動（上傳或移除），完成後清掉這個清單的快取圖片。需要 Navidrome 原生 API。
    func applyPlaylistCover(_ change: CoverChange, playlistID: String) async throws {
        guard let native else { throw NavidromeNativeClient.NativeError(message: "尚未連線") }
        switch change {
        case .upload(let url):
            let prepared = try CoverUpload.prepare(url)
            try await native.uploadPlaylistImage(
                id: playlistID, data: prepared.data, filename: prepared.filename, mimeType: prepared.mimeType)
        case .remove:
            try await native.removePlaylistImage(id: playlistID)
        }
        // 伺服器的封面 ID 不一定會變，主動清掉舊圖
        invalidateImages(coverIDPrefix: "pl-\(playlistID)")
    }

    /// 伺服器上的圖換了（例如上傳播放清單封面）就 +1，畫面上的圖會重新載入。
    private(set) var imageRevision = 0

    /// 清掉某個 ID 開頭的快取圖片並讓畫面重新載入。
    func invalidateImages(coverIDPrefix prefix: String) {
        guard let serverID = servers.currentID else { return }
        images.evict(serverID: serverID, coverIDPrefix: prefix)
        imageRevision += 1
    }

    func cachedImage(_ coverID: String, pixels: Int) -> (image: NSImage, exact: Bool)? {
        guard let serverID = servers.currentID else { return nil }
        return images.immediate(serverID: serverID, coverID: coverID, pixels: pixels)
    }

    /// 封面：已下載就用本機檔案（離線也看得到），再來是硬碟快取，最後才向伺服器要。
    func loadImage(_ coverID: String, pixels: Int) async -> NSImage? {
        guard let serverID = servers.currentID else { return nil }
        return await images.image(
            serverID: serverID, coverID: coverID, pixels: pixels,
            local: downloads.localCover(id: coverID, serverID: serverID),
            remote: client?.coverArtURL(id: coverID, size: ImageCache.bucket(for: pixels)))
    }

    /// 換歌時先把「正在播放」要用的大圖和背景圖抓好（下一首也一起），打開時封面就跟著畫面一起出現。
    private func prefetchNowPlayingArtwork() {
        let covers = [player.current?.coverArt, player.upcoming.first?.coverArt].compactMap { $0 }
        Task {
            for cover in covers {
                _ = await loadImage(cover, pixels: NowPlayingArtwork.coverPixels)
                _ = await loadImage(cover, pixels: NowPlayingArtwork.backgroundPixels)
            }
        }
    }

    // MARK: 清除快取

    enum CacheItem: Hashable {
        case images(ImageKind)
        case allImages
        case library
        case streamedAudio
    }

    /// 各項快取佔用的空間；伺服器選單打開前（滑鼠移上去時）更新。
    private(set) var cacheUsage: [CacheItem: Int64] = [:]

    func refreshCacheUsage() {
        Task {
            let imageUsage = await images.usage()
            var usage: [CacheItem: Int64] = [:]
            for (kind, bytes) in imageUsage { usage[.images(kind)] = bytes }
            usage[.allImages] = imageUsage.values.reduce(0, +)
            usage[.library] = ImageCache.directorySize(libraryCache.root)
            usage[.streamedAudio] = await player.cache.totalSize()
            cacheUsage = usage
        }
    }

    func clearCache(_ item: CacheItem) {
        Task {
            switch item {
            case .images(let kind): images.clear([kind])
            case .allImages: images.clear(Set(ImageKind.allCases))
            case .library:
                await libraryCache.clear()
                syncNow()
            case .streamedAudio: await player.cache.clear()
            }
            refreshCacheUsage()
        }
    }

    // MARK: 播放清單、星號、評分

    private(set) var playlists: [Playlist] = []
    /// 播放清單或星號有變動就 +1，讓相關畫面重新載入。
    private(set) var libraryRevision = 0
    /// 使用者剛改過、伺服器資料還沒重新載入前的狀態。
    private var starOverrides: [String: Bool] = [:]
    private var ratingOverrides: [String: Int] = [:]
    var lastActionError: String?

    /// 播放清單列表：先顯示本機快取（離線也看得到），再向伺服器更新。
    /// 播放清單不受媒體庫掃描影響，所以有連線就一律更新。
    func refreshPlaylists() async {
        guard let serverID = servers.currentID else { return }
        if playlists.isEmpty, let cached = await libraryCache.load("playlists", serverID: serverID, as: [Playlist].self) {
            playlists = cached.items
        }
        guard let client, let lists = try? await client.playlists() else { return }
        playlists = lists
        await libraryCache.save(lists, key: "playlists", serverID: serverID, lastScan: nil)
    }

    func isStarred(_ song: Song) -> Bool { starOverrides[song.id] ?? (song.starred != nil) }
    func rating(_ song: Song) -> Int { ratingOverrides[song.id] ?? (song.userRating ?? 0) }

    // 星號、評分：畫面靠 overrides 立刻更新，不重新載入任何頁面（重新載入會讓列表跳回最上面）。
    // 成功後順便改本機快取，重開 APP 時「歌曲」頁不會顯示舊的星號／評分。
    func setStarred(_ starred: Bool, songs: [Song]) {
        for song in songs { starOverrides[song.id] = starred }
        let ids = Set(songs.map(\.id))
        perform(refresh: .none) { client in
            for song in songs { try await client.setStarred(starred, .song(song.id)) }
        } onSuccess: {
            await self.patchCachedSongs(ids) { $0.starred = starred ? ($0.starred ?? Date().ISO8601Format()) : nil }
        }
    }

    func setStarred(_ starred: Bool, album: Album) {
        starOverrides["album:" + album.id] = starred
        perform(refresh: .none) { try await $0.setStarred(starred, .album(album.id)) }
    }

    func isStarred(album: Album, serverValue: Bool) -> Bool { starOverrides["album:" + album.id] ?? serverValue }

    func setRating(_ rating: Int, songs: [Song]) {
        for song in songs { ratingOverrides[song.id] = rating }
        let ids = Set(songs.map(\.id))
        perform(refresh: .none) { client in
            for song in songs { try await client.setRating(songID: song.id, rating: rating) }
        } onSuccess: {
            await self.patchCachedSongs(ids) { $0.userRating = rating }
        }
    }

    func createPlaylist(name: String, songs: [Song]) {
        perform { _ = try await $0.createPlaylist(name: name, songIDs: songs.map(\.id)) }
    }

    func addToPlaylist(_ playlistID: String, songs: [Song]) {
        perform { try await $0.updatePlaylist(id: playlistID, adding: songs.map(\.id)) }
    }

    func removeFromPlaylist(_ playlistID: String, indexes: [Int]) {
        perform { try await $0.updatePlaylist(id: playlistID, removingIndexes: indexes) }
    }

    func renamePlaylist(_ playlistID: String, to name: String) {
        perform { try await $0.updatePlaylist(id: playlistID, name: name) }
    }

    func deletePlaylist(_ playlistID: String) {
        perform { try await $0.deletePlaylist(id: playlistID) }
    }

    /// 寫入操作完成後要刷新什麼。
    enum Refresh {
        /// 不刷新：畫面已經用 overrides 先更新了（星號、評分）。
        case none
        /// 播放清單列表與播放清單頁（新增、加入、移除、改名、刪除）。
        case playlists
    }

    /// 播放清單內容變了就 +1：只有播放清單頁會重新載入，其他頁面（最近加入、歌曲…）不受影響。
    private(set) var playlistRevision = 0

    /// 執行寫入伺服器的操作，依 `refresh` 只刷新受影響的部分；失敗時保留錯誤訊息並撤回 overrides。
    /// 不再碰 `libraryRevision`：那會讓所有頁面重新載入、捲動位置歸零，只留給「立即同步」與換伺服器。
    private func perform(
        refresh: Refresh = .playlists,
        _ action: @escaping @Sendable (SubsonicClient) async throws -> Void,
        onSuccess: (@MainActor () async -> Void)? = nil
    ) {
        guard let client else { return }
        Task {
            do {
                try await action(client)
                lastActionError = nil
                await onSuccess?()
            } catch {
                lastActionError = error.localizedDescription
                starOverrides.removeAll()
                ratingOverrides.removeAll()
            }
            if refresh == .playlists {
                await refreshPlaylists()
                playlistRevision += 1
            }
        }
    }

    /// 修改本機快取的「歌曲」清單裡指定的歌。
    private func patchCachedSongs(_ ids: Set<String>, _ change: @escaping @Sendable (inout Song) -> Void) async {
        guard let serverID = servers.currentID else { return }
        await libraryCache.modify("songs", serverID: serverID, as: [Song].self) { songs in
            for i in songs.indices where ids.contains(songs[i].id) { change(&songs[i]) }
        }
    }

    // MARK: 跨裝置播放佇列

    @ObservationIgnored private var queueSaveTask: Task<Void, Never>?

    /// 本機佇列是空的時候，從伺服器還原上次的佇列（可能是在別台裝置播的）。
    private func restorePlayQueue() async {
        guard player.queue.isEmpty, let client, let saved = try? await client.playQueue(),
            let songs = saved.entry, !songs.isEmpty
        else { return }
        player.restore(songs, currentID: saved.current, position: TimeInterval(saved.position ?? 0) / 1000)
    }

    /// 佇列、曲目、播放狀態改變後 3 秒存回伺服器（連續操作只存最後一次）。
    private func scheduleQueueSave() {
        queueSaveTask?.cancel()
        guard let client, !player.queue.isEmpty else { return }
        queueSaveTask = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            let ids = player.queue.map(\.id)
            // 不支援 POST 時網址長度有限，只存目前曲目附近的 300 首
            let limited = client.supportsFormPost ? ids : Self.window(ids, around: player.currentIndex ?? 0, size: 300)
            try? await client.savePlayQueue(
                songIDs: limited, current: player.current?.id, positionMs: Int(player.position * 1000))
        }
    }

    nonisolated static func window(_ ids: [String], around index: Int, size: Int) -> [String] {
        guard ids.count > size else { return ids }
        let start = min(max(0, index - size / 2), ids.count - size)
        return Array(ids[start..<(start + size)])
    }

    // MARK: 歌詞

    @ObservationIgnored private var lyricsCache: [String: LyricsTimeline?] = [:]

    /// 取得歌詞（同一首只向伺服器要一次，只存在記憶體，重開 APP 或「立即同步」就會重抓）；沒有歌詞回傳 nil。
    /// `refresh` 為 true 時略過快取。
    func lyrics(for song: Song, refresh: Bool = false) async -> LyricsTimeline? {
        if !refresh, let cached = lyricsCache[song.id] { return cached }
        guard let client else { return nil }
        do {
            let timeline = try await client.lyrics(for: song).map(LyricsTimeline.init)
            lyricsCache[song.id] = timeline  // 「沒有歌詞」也快取
            return timeline
        } catch {
            return nil  // 網路錯誤不快取，下次再試
        }
    }

    // MARK: 輸出

    /// 目前輸出裝置的「輸出取樣率」設定改了：重新載入目前的歌，從原位置接著播。
    func applyOutputRate() {
        guard let device = output.activeDevice else { return }
        player.setFixedOutputRate(output.fixedOutputRate(for: device.uid), reload: true)
    }

    func applyHogMode() {
        player.setHogMode(output.hogMode)
    }

    /// 模式、ReplayGain、音量改變時呼叫。
    func applyGainSettings() {
        player.reapplyGain()
    }

    private func updateNowPlaying() {
        let cover = player.current?.coverArt.flatMap { client?.coverArtURL(id: $0, size: 600) }
        nowPlaying?.update(coverURL: cover)
    }
}
