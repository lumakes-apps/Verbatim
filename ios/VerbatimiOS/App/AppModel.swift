import AVFoundation
import AudioCore
import Foundation
import Observation

enum ConnectionState: Equatable {
    case noServer
    case connecting
    /// latency：ping 的來回時間（毫秒）。
    case connected(ServerInfo, latency: Int)
    case failed(String)

    var isOffline: Bool { if case .failed = self { true } else { false } }
}

/// iOS 版的 App 狀態：伺服器、媒體庫快取、喜愛、播放清單、歌詞、跨裝置佇列、播放設定、離線下載、音訊中斷。
/// 播放邏輯（佇列、gapless、邊下載邊播、訊號路徑、scrobble）和 Mac 共用 `PlayerController`；
/// 媒體庫快取、喜愛、播放清單的做法照 Mac 的 AppModel（那份 import AppKit，不能直接共用）。
@MainActor @Observable
final class AppModel {
    let servers = ServerStore()
    let player: PlayerController
    let settings = PlaybackSettings()
    let testTones = TestTones()
    let downloads = DownloadManager()
    private(set) var client: SubsonicClient?
    private(set) var connection: ConnectionState = .noServer
    @ObservationIgnored let libraryCache = LibraryCache()

    @ObservationIgnored private var nowPlaying: NowPlayingBridge?
    @ObservationIgnored private var widgets: WidgetBridge?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var connectTask: Task<Void, Never>?
    /// 被來電、Siri 打斷時正在播放：中斷結束後要接著播。
    @ObservationIgnored private var resumeAfterInterruption = false

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        // 封面網址固定（每台伺服器固定 salt），URLCache 才能重複使用
        URLCache.shared = URLCache(memoryCapacity: 32 << 20, diskCapacity: 512 << 20)
        // iOS 不能獨占裝置，hogMode 沒有作用；輸出永遠跟著系統目前的路由
        player = PlayerController(device: .current, hogMode: false)
        nowPlaying = NowPlayingBridge(player: player)
        widgets = WidgetBridge(player: player) { [weak self] art in self?.coverURL(art, size: 300) }
        player.onTrackChange = { [weak self] in
            self?.trackChanged()
            self?.scheduleQueueSave()
        }
        player.onScrobble = { [weak self] song, submission in self?.scrobble(song, submission: submission) }
        player.gainFor = { [settings] song in settings.gain(for: song) }
        settings.onChange = { [weak self] in self?.player.reapplyGain() }
        settings.onCacheLimitChange = { [weak self] in self?.applyAudioCacheLimit() }
        applyAudioCacheLimit()
        // 接上新的輸出（例如插上 DAC）：重新載入目前的歌，讓新路由也切到檔案的取樣率
        player.onDeviceListChange = { [weak self] in self?.player.setDevice(.current) }
        // 已下載的檔案優先（離線也能播），沒有才找串流暫存或向伺服器要
        player.localLookup = { [testTones, downloads] song, serverID in
            serverID == TestTones.serverID
                ? testTones.entry(for: song) : downloads.store.localEntry(for: song, serverID: serverID)
        }
        downloads.clientFor = { [weak self] serverID in serverID == self?.servers.currentID ? self?.client : nil }
        // 目前這首還在邊下載邊播：離線下載先讓出頻寬（同時只補到 1 首），這首下載完或換成本機檔、快取時恢復
        player.onStreamingChange = { [downloads] streaming in downloads.playbackStreaming = streaming }
        // 小工具、控制中心的按鈕（App Intents）由系統在 App 的程序裡執行
        PlaybackCommands.handler = { [weak self] command in await self?.perform(command) }
        observeInterruptions()
        connect()
        DebugLaunch.start(self)
    }

    // MARK: 伺服器

    /// 依目前選的伺服器建立 client、ping、還原佇列。離線時仍可播已快取的歌，只標示狀態。
    func connect() {
        connectTask?.cancel()
        guard let profile = servers.current, let credentials = servers.credentials(for: profile) else {
            client = nil
            connection = .noServer
            return
        }
        var target = credentials
        #if DEBUG
        // VERBATIM_DEBUG_OFFLINE：所有請求打到不會回應的位址，模擬連不上伺服器（只能播已下載、已暫存的歌）
        if DebugLaunch.offline {
            target = SubsonicCredentials(
                baseURL: URL(string: "http://127.0.0.1:9")!, username: credentials.username,
                password: credentials.password)
        }
        #endif
        let client = SubsonicClient(credentials: target, salt: Self.stableSalt(for: profile.id))
        self.client = client
        player.source = (client, profile.id)
        connection = .connecting
        // 換了伺服器：這台還沒下載完的歌接著排
        downloads.fill()
        connectTask = Task {
            await ping()
            guard case .connected = connection else { return }
            // SubsonicClient 是值型別：改完要重新交給播放器
            if (try? await client.openSubsonicExtensions())?.contains(where: { $0.name == "formPost" }) == true {
                self.client?.supportsFormPost = true
                if let updated = self.client { player.source = (updated, profile.id) }
            }
            await refreshPlaylists()
            await restorePlayQueue()
        }
    }

    /// 重新量一次連線狀態與延遲（設定頁、首頁的伺服器狀態用）。
    func ping() async {
        guard let client else { return }
        let start = Date()
        do {
            let info = try await client.ping()
            connection = .connected(info, latency: Int(Date().timeIntervalSince(start) * 1000))
        } catch {
            connection = .failed(error.localizedDescription)
        }
    }

    /// 先 ping 確認帳號密碼，再存進伺服器清單（密碼進 Keychain）並切過去。
    func signIn(name: String, address: String, username: String, password: String) async throws {
        guard let url = SubsonicClient.normalizeServerURL(address) else { throw SubsonicError.invalidServerURL }
        let probe = SubsonicClient(credentials: SubsonicCredentials(baseURL: url, username: username, password: password))
        _ = try await probe.ping()
        let title = name.trimmingCharacters(in: .whitespaces)
        try servers.save(
            name: title.isEmpty ? (url.host() ?? "Navidrome") : title, baseURL: url, username: username,
            password: password)
        serverChanged()
    }

    func switchServer(_ id: UUID) {
        guard id != servers.currentID else { return }
        servers.select(id)
        serverChanged()
    }

    func removeServer(_ id: UUID) {
        let wasCurrent = id == servers.currentID
        servers.remove(id)
        Task { await libraryCache.clear(serverID: id) }
        if wasCurrent { serverChanged() }
    }

    private func serverChanged() {
        // 佇列裡是另一台伺服器的歌：先暫停，避免用新伺服器的帳號去要舊伺服器的歌
        if player.isPlaying { player.togglePlayPause() }
        playlists = []
        starOverrides = [:]
        lyricsCache = [:]
        libraryRevision += 1
        connect()
    }

    /// 每台伺服器固定的 salt（存在 UserDefaults）。Subsonic 伺服器本來就不檢查 salt 是否重複使用。
    static func stableSalt(for serverID: UUID, defaults: UserDefaults = .standard) -> String {
        let key = "server.salt.\(serverID.uuidString)"
        if let saved = defaults.string(forKey: key) { return saved }
        let salt = SubsonicClient.makeSalt()
        defaults.set(salt, forKey: key)
        return salt
    }

    /// 封面：已下載的用本機檔案（離線也看得到），否則向伺服器要。
    func coverURL(_ coverArt: String?, size: Int) -> URL? {
        guard let coverArt else { return nil }
        if let serverID = servers.currentID, let local = downloads.store.localCover(id: coverArt, serverID: serverID) {
            return local
        }
        return client?.coverArtURL(id: coverArt, size: size)
    }

    // MARK: 媒體庫快取（和 Mac 同一套：伺服器的 lastScan 沒變就不重抓）

    /// 媒體庫有大變動（換伺服器、按「重新整理媒體庫」）就 +1，各頁用 `.task(id:)` 重新載入。
    private(set) var libraryRevision = 0
    /// 按過「重新整理媒體庫」的時間：比它舊的快取一律視為過期（期間仍先顯示舊資料）。
    @ObservationIgnored private var forcedSyncAt: Date?

    /// 先把本機快取交給 `update`（如果有），再視需要向伺服器重新抓取並更新。
    /// 有快取時抓取失敗（例如離線）保留快取、不丟錯。`LibraryFetch.swift`（和 Mac 共用）的 `libraryList` 靠這個。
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

    /// 「重新整理媒體庫」：所有快取視為過期，各頁重新載入（先顯示舊資料，不會變空白）。
    func refreshLibrary() {
        forcedSyncAt = Date()
        lyricsCache = [:]
        lyricsStore.clearCache()
        libraryRevision += 1
        Task { await refreshPlaylists() }
    }

    func clearLibraryCache() {
        Task {
            await libraryCache.clear()
            refreshLibrary()
        }
    }

    // MARK: 喜愛

    /// 使用者剛改過、伺服器資料還沒重新載入前的狀態：按下立刻反映，不等伺服器（和 Android、Mac 一樣）。
    private var starOverrides: [String: Bool] = [:]
    /// 寫入伺服器失敗時的訊息（畫面可以顯示一下）。
    var lastActionError: String?

    func isStarred(_ song: Song) -> Bool { starOverrides[song.id] ?? (song.starred != nil) }
    func isStarred(_ album: Album) -> Bool { starOverrides["album:" + album.id] ?? (album.starred != nil) }

    func setStarred(_ starred: Bool, songs: [Song]) {
        for song in songs { starOverrides[song.id] = starred }
        let ids = Set(songs.map(\.id))
        perform { client in
            for song in songs { try await client.setStarred(starred, .song(song.id)) }
        } onSuccess: {
            guard let serverID = self.servers.currentID else { return }
            await self.libraryCache.modify("songs", serverID: serverID, as: [Song].self) { songs in
                for i in songs.indices where ids.contains(songs[i].id) {
                    songs[i].starred = starred ? (songs[i].starred ?? Date().ISO8601Format()) : nil
                }
            }
        }
    }

    func setStarred(_ starred: Bool, album: Album) {
        starOverrides["album:" + album.id] = starred
        perform { try await $0.setStarred(starred, .album(album.id)) }
    }

    func toggleStar(_ song: Song) { setStarred(!isStarred(song), songs: [song]) }

    // MARK: 播放清單

    private(set) var playlists: [Playlist] = []
    /// 播放清單內容變了就 +1：只有播放清單頁會重新載入。
    private(set) var playlistRevision = 0

    /// 先顯示本機快取（離線也看得到），再向伺服器更新。播放清單不受媒體庫掃描影響，有連線就一律更新。
    func refreshPlaylists() async {
        guard let serverID = servers.currentID else { return }
        if playlists.isEmpty, let cached = await libraryCache.load("playlists", serverID: serverID, as: [Playlist].self) {
            playlists = cached.items
        }
        guard let client, let lists = try? await client.playlists() else { return }
        playlists = lists
        await libraryCache.save(lists, key: "playlists", serverID: serverID, lastScan: nil)
    }

    func createPlaylist(name: String, songs: [Song] = []) {
        perform(refreshPlaylists: true) { _ = try await $0.createPlaylist(name: name, songIDs: songs.map(\.id)) }
    }

    func addToPlaylist(_ playlistID: String, songs: [Song]) {
        perform(refreshPlaylists: true) { try await $0.updatePlaylist(id: playlistID, adding: songs.map(\.id)) }
    }

    /// 執行寫入伺服器的操作；失敗時保留錯誤訊息並撤回 overrides。
    private func perform(
        refreshPlaylists refresh: Bool = false,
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
            }
            if refresh {
                await refreshPlaylists()
                playlistRevision += 1
            }
        }
    }

    // MARK: 歌詞

    @ObservationIgnored private var lyricsCache: [String: LyricsTimeline?] = [:]
    @ObservationIgnored private lazy var lyricsStore = LyricsStore(downloads: downloads.store)
    /// 「重新整理封面與歌詞」後 +1：歌詞面板重新載入。
    private(set) var lyricsRevision = 0
    /// 「重新整理封面與歌詞」後 +1：畫面上的封面重新載入（CoverImage）。
    private(set) var coverRevision = 0

    /// 記憶體 → 手機上存的（LyricsStore，離線也有）→ 伺服器；抓到的存起來。
    /// 沒有歌詞回傳 nil，「沒有歌詞」只記在記憶體，網路錯誤不記。
    func lyrics(for song: Song) async -> LyricsTimeline? {
        if let cached = lyricsCache[song.id] { return cached }
        guard let serverID = servers.currentID, !TestTones.isTestTone(song) else { return nil }
        if let saved = lyricsStore.load(songID: song.id, serverID: serverID) {
            let timeline = LyricsTimeline(saved)
            lyricsCache[song.id] = timeline
            return timeline
        }
        guard let client else { return nil }
        do {
            let lyrics = try await client.lyrics(for: song)
            // 下載過的歌（包括這個功能之前下載的）存到下載資料夾，之後離線也看得到
            if lyrics != nil { lyricsStore.save(lyrics, songID: song.id, serverID: serverID, downloaded: isDownloaded(song)) }
            let timeline = lyrics.map(LyricsTimeline.init)
            lyricsCache[song.id] = timeline
            return timeline
        } catch {
            return nil
        }
    }

    /// 下載時把歌詞一起存到下載資料夾（離線也看得到）。已經存過的跳過；Caches 裡有的直接搬過去。
    private func downloadLyrics(_ songs: [Song], client: SubsonicClient, serverID: UUID) {
        Task {
            for song in songs where !lyricsStore.hasDownloaded(songID: song.id, serverID: serverID) {
                if let saved = lyricsStore.load(songID: song.id, serverID: serverID) {
                    lyricsStore.save(saved, songID: song.id, serverID: serverID, downloaded: true)
                } else if let lyrics = try? await client.lyrics(for: song) {
                    lyricsStore.save(lyrics, songID: song.id, serverID: serverID, downloaded: true)
                }
            }
        }
    }

    /// 正在播放「更多 > 重新整理封面與歌詞」：這首的封面、歌詞重新向伺服器要，蓋掉手機上存的（包括已下載的）。
    /// 抓不到（例如離線）就保留原本的。
    func refreshArtworkAndLyrics(for song: Song) async {
        guard let client, let serverID = servers.currentID, !TestTones.isTestTone(song) else { return }
        if let art = song.coverArt {
            await downloads.store.refreshCover(art, client: client, serverID: serverID)
            var urls = CoverImage.pixelTiers.map { client.coverArtURL(id: art, size: $0) }
            if let local = downloads.store.localCover(id: art, serverID: serverID) { urls.append(local) }
            ImageStore.shared.evict(urls)
            coverRevision += 1
            if player.current?.id == song.id {
                nowPlaying?.reloadArtwork(coverURL: coverURL(art, size: 600))
                widgets?.reloadCover()
            }
        }
        do {
            let lyrics = try await client.lyrics(for: song)
            lyricsStore.save(lyrics, songID: song.id, serverID: serverID, downloaded: isDownloaded(song))
            lyricsCache[song.id] = lyrics.map(LyricsTimeline.init)
            lyricsRevision += 1
        } catch {
            // 離線或伺服器錯誤：手機上的歌詞照舊
        }
    }

    // MARK: 播放

    /// 點一首歌：從這份清單的第 index 首開始播（隨機開著時照 Spotify 的做法，見 PlayerController.play）。
    func play(_ songs: [Song], startAt index: Int = 0) {
        guard prepareSource(songs) else { return }
        player.play(songs, startAt: index)
    }

    /// 「播放」鈕：關掉隨機，照順序從第一首播。
    func playInOrder(_ songs: [Song]) {
        guard prepareSource(songs) else { return }
        player.playInOrder(songs)
    }

    /// 「隨機」鈕：打開隨機，從隨機的一首開始播。
    func shufflePlay(_ songs: [Song]) {
        guard prepareSource(songs) else { return }
        player.playShuffled(songs)
    }

    private func prepareSource(_ songs: [Song]) -> Bool {
        guard !songs.isEmpty, let client, let profile = servers.current else { return false }
        player.source = (client, profile.id)
        return true
    }

    /// 下一首播放（佇列是空的就直接播）。
    func playNext(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        if player.current == nil { play(songs) } else { player.insertNext(songs) }
    }

    /// 加到佇列最後（佇列是空的就直接播）。
    func addToQueue(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        if player.current == nil { play(songs) } else { player.enqueue(songs) }
    }

    /// 診斷頁的測試音：用假的伺服器 ID 交給同一個 PlayerController，經過和串流音樂完全相同的播放路徑。
    func playTestTones(_ tones: [TestTones.Tone], startAt index: Int = 0) {
        let offline = SubsonicClient(
            credentials: SubsonicCredentials(baseURL: URL(string: "http://localhost")!, username: "", password: ""))
        player.source = (client ?? offline, TestTones.serverID)
        player.play(tones.map(\.song), startAt: index)
    }

    private func trackChanged() {
        nowPlaying?.update(coverURL: coverURL(player.current?.coverArt, size: 600))
        widgets?.update()
    }

    /// 小工具、控制中心按的按鈕。App 剛被系統叫起來時佇列還是空的：等連線、從伺服器還原佇列做完再動作。
    func perform(_ command: PlaybackCommand) async {
        if player.current == nil { await connectTask?.value }
        switch command {
        case .togglePlayPause: player.togglePlayPause()
        case .setPlaying(let on): if on != player.isPlaying { player.togglePlayPause() }
        case .next: player.next()
        case .previous: player.previous()
        case .toggleShuffle: player.toggleShuffle()
        case .cycleRepeat: player.cycleRepeat()
        }
    }

    private func scrobble(_ song: Song, submission: Bool) {
        guard let client, !TestTones.isTestTone(song) else { return }
        Task { try? await client.scrobble(songID: song.id, submission: submission) }
    }

    // MARK: 跨裝置播放佇列（和 Mac 一樣存在伺服器上）

    @ObservationIgnored private var queueSaveTask: Task<Void, Never>?

    /// 本機佇列是空的時候，從伺服器還原上次的佇列（可能是在別台裝置播的）。
    private func restorePlayQueue() async {
        guard player.queue.isEmpty, let client, let saved = try? await client.playQueue(),
            let songs = saved.entry, !songs.isEmpty
        else { return }
        player.restore(songs, currentID: saved.current, position: TimeInterval(saved.position ?? 0) / 1000)
    }

    /// 換曲後 3 秒存回伺服器（連續操作只存最後一次）。測試音不存。
    private func scheduleQueueSave() {
        queueSaveTask?.cancel()
        guard let client, !player.queue.isEmpty, !player.queue.contains(where: TestTones.isTestTone) else { return }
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

    // MARK: 離線下載

    func download(_ songs: [Song], as collection: DownloadCollection, coverArt: String?) {
        guard let client, let serverID = servers.currentID else { return }
        downloads.download(songs, as: collection, coverArt: coverArt, client: client, serverID: serverID)
        downloadLyrics(songs, client: client, serverID: serverID)
    }

    func downloadState(of collection: DownloadCollection, songs: [Song]) -> DownloadManager.CollectionState {
        downloads.state(of: collection, songs: songs, serverID: servers.currentID)
    }

    func isDownloaded(_ song: Song) -> Bool { downloads.isDownloaded(song, serverID: servers.currentID) }

    // MARK: 暫存

    private func applyAudioCacheLimit() {
        let bytes = Int64(settings.audioCacheLimitGB) << 30
        Task { [cache = player.cache] in await cache.setLimit(bytes) }
    }

    // MARK: 音訊工作階段

    /// 來電、Siri、鬧鐘會打斷播放：iOS 已經停掉輸出，這裡同步播放狀態；結束時系統說可以繼續才接著播。
    private func observeInterruptions() {
        let token = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map(AVAudioSession.InterruptionOptions.init(rawValue:)) ?? []
            MainActor.assumeIsolated { self?.handleInterruption(type, options: options) }
        }
        observers.append(token)
    }

    private func handleInterruption(_ type: AVAudioSession.InterruptionType?, options: AVAudioSession.InterruptionOptions) {
        switch type {
        case .began?:
            resumeAfterInterruption = player.isPlaying
            if player.isPlaying { player.togglePlayPause() }
        case .ended?:
            if resumeAfterInterruption, options.contains(.shouldResume), !player.isPlaying { player.togglePlayPause() }
            resumeAfterInterruption = false
        default:
            break
        }
    }
}
