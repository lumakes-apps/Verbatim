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
    enum Change { case device, hogMode, gain }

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
    }

    func gain(for song: Song) -> GainDecision {
        GainPolicy.decide(
            song: song, mode: mode, replayGain: replayGain, preventClipping: preventClipping, volume: volume)
    }

    /// 設定的裝置；找不到（例如 DAC 沒接）就退回系統預設。
    func resolveDevice() -> AudioDevice? {
        if !deviceUID.isEmpty, let d = try? AudioDevice.outputDevices().first(where: { $0.uid == deviceUID }) {
            return d
        }
        return AudioDevice.defaultOutput() ?? (try? AudioDevice.outputDevices().first)
    }
}

@MainActor @Observable
final class AppModel {
    let servers: ServerStore
    let output: OutputSettings
    let player: PlayerController
    let downloads = DownloadStore()
    private(set) var client: SubsonicClient?
    private(set) var connection: ConnectionState = .noServer
    var showsLogin = false

    @ObservationIgnored private var nowPlaying: NowPlayingBridge?
    @ObservationIgnored private var connectTask: Task<Void, Never>?

    init(servers: ServerStore = ServerStore(), output: OutputSettings = OutputSettings()) {
        self.servers = servers
        self.output = output
        guard let device = output.resolveDevice() else { fatalError("這台 Mac 沒有任何音訊輸出裝置") }
        player = PlayerController(device: device, hogMode: output.hogMode)
        nowPlaying = NowPlayingBridge(player: player)
        player.onTrackChange = { [weak self] in
            self?.updateNowPlaying()
            self?.scheduleQueueSave()
        }
        player.gainFor = { [output] song in output.gain(for: song) }
        player.onDeviceListChange = { [weak self] in self?.deviceListChanged() }
        player.localLookup = { [downloads] song, serverID in downloads.localEntry(for: song, serverID: serverID) }
        player.onScrobble = { [weak self] song, submission in
            guard let client = self?.client else { return }
            Task { try? await client.scrobble(songID: song.id, submission: submission) }
        }
        output.onChange = { [weak self] change in
            switch change {
            case .device: self?.applyOutputDevice()
            case .hogMode: self?.applyHogMode()
            case .gain: self?.applyGainSettings()
            }
        }
        connectCurrent()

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
            connection = .noServer
            showsLogin = true
            return
        }
        guard let credentials = servers.credentials(for: profile) else {
            client = nil
            connection = .failed("Keychain 裡找不到密碼，請重新登入")
            showsLogin = true
            return
        }
        let client = SubsonicClient(credentials: credentials)
        self.client = client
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

    // MARK: 離線下載

    func download(_ songs: [Song], as collection: DownloadCollection, coverArt: String?) {
        guard let client, let serverID = servers.currentID else { return }
        downloads.download(songs, as: collection, coverArt: coverArt, client: client, serverID: serverID)
    }

    /// 封面：已下載就用本機檔案（離線也看得到），否則向伺服器要。
    func coverURL(id: String, size: Int) -> URL? {
        if let serverID = servers.currentID, let local = downloads.localCover(id: id, serverID: serverID) {
            return local
        }
        return client?.coverArtURL(id: id, size: size)
    }

    // MARK: 播放清單、星號、評分

    private(set) var playlists: [Playlist] = []
    /// 播放清單或星號有變動就 +1，讓相關畫面重新載入。
    private(set) var libraryRevision = 0
    /// 使用者剛改過、伺服器資料還沒重新載入前的狀態。
    private var starOverrides: [String: Bool] = [:]
    private var ratingOverrides: [String: Int] = [:]
    var lastActionError: String?

    func refreshPlaylists() async {
        guard let client else { return }
        if let lists = try? await client.playlists() { playlists = lists }
    }

    func isStarred(_ song: Song) -> Bool { starOverrides[song.id] ?? (song.starred != nil) }
    func rating(_ song: Song) -> Int { ratingOverrides[song.id] ?? (song.userRating ?? 0) }

    func setStarred(_ starred: Bool, songs: [Song]) {
        for song in songs { starOverrides[song.id] = starred }
        perform { client in
            for song in songs { try await client.setStarred(starred, .song(song.id)) }
        }
    }

    func setStarred(_ starred: Bool, album: Album) {
        starOverrides["album:" + album.id] = starred
        perform { try await $0.setStarred(starred, .album(album.id)) }
    }

    func isStarred(album: Album, serverValue: Bool) -> Bool { starOverrides["album:" + album.id] ?? serverValue }

    func setRating(_ rating: Int, songs: [Song]) {
        for song in songs { ratingOverrides[song.id] = rating }
        perform { client in
            for song in songs { try await client.setRating(songID: song.id, rating: rating) }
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

    /// 執行寫入伺服器的操作；完成後重新載入播放清單並通知畫面更新，失敗時保留錯誤訊息。
    private func perform(_ action: @escaping @Sendable (SubsonicClient) async throws -> Void) {
        guard let client else { return }
        Task {
            do {
                try await action(client)
                lastActionError = nil
            } catch {
                lastActionError = error.localizedDescription
                starOverrides.removeAll()
                ratingOverrides.removeAll()
            }
            await refreshPlaylists()
            libraryRevision += 1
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

    /// 取得歌詞（同一首只向伺服器要一次）；沒有歌詞回傳 nil。
    func lyrics(for song: Song) async -> LyricsTimeline? {
        if let cached = lyricsCache[song.id] { return cached }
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

    func applyOutputDevice() {
        guard let device = output.resolveDevice() else { return }
        player.setDevice(device)
    }

    func applyHogMode() {
        player.setHogMode(output.hogMode)
    }

    /// 模式、ReplayGain、音量改變時呼叫。
    func applyGainSettings() {
        player.reapplyGain()
    }

    /// 裝置清單變動：設定的 DAC 重新接上時切回去。
    private func deviceListChanged() {
        guard !output.deviceUID.isEmpty,
            let device = try? AudioDevice.outputDevices().first(where: { $0.uid == output.deviceUID }),
            device.name != player.deviceName || player.status.isDeviceFailure
        else { return }
        player.setDevice(device)
    }

    private func updateNowPlaying() {
        let cover = player.current?.coverArt.flatMap { client?.coverArtURL(id: $0, size: 600) }
        nowPlaying?.update(coverURL: cover)
    }
}
