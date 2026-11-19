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
    var deviceUID: String {
        didSet { defaults.set(deviceUID, forKey: "output.deviceUID") }
    }
    var hogMode: Bool {
        didSet { defaults.set(hogMode, forKey: "output.hogMode") }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        deviceUID = defaults.string(forKey: "output.deviceUID") ?? ""
        hogMode = defaults.object(forKey: "output.hogMode") as? Bool ?? true  // 預設開啟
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
        player.onTrackChange = { [weak self] in self?.updateNowPlaying() }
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

    // MARK: 輸出

    func applyOutputDevice() {
        guard let device = output.resolveDevice() else { return }
        player.setDevice(device)
    }

    func applyHogMode() {
        player.setHogMode(output.hogMode)
    }

    private func updateNowPlaying() {
        let cover = player.current?.coverArt.flatMap { client?.coverArtURL(id: $0, size: 600) }
        nowPlaying?.update(coverURL: cover)
    }
}
