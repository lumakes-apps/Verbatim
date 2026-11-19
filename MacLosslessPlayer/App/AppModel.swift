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
        player.gainFor = { [output] song in output.gain(for: song) }
        player.onDeviceListChange = { [weak self] in self?.deviceListChanged() }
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
