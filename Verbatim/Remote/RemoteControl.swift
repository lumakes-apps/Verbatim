import AppKit
import AudioCore
import Foundation
import Observation
import os
import SystemConfiguration
@preconcurrency import UserNotifications

/// 推給手機的播放狀態。
struct RemoteState: Codable, Equatable, Sendable {
    struct Item: Codable, Equatable, Sendable {
        var index: Int
        var title: String
        var artist: String?
        var coverID: String?
    }

    var device: String
    var hasSong: Bool
    var songID: String?
    var albumID: String?
    var artists: [RemoteDTO.ArtistRef]
    var title: String?
    var artist: String?
    var album: String?
    var coverID: String?
    var isPlaying: Bool
    /// 播放器狀態的說明（載入中、錯誤）；正常播放或暫停時是 nil。
    var statusText: String?
    /// 秒；取到 0.5 秒，避免每次輪詢都因為小數變動而推送。
    var position: Double
    var duration: Double
    var quality: String?
    var qualityColor: String?
    var format: String?
    var starred: Bool
    var rating: Int
    /// off／all／one
    var repeatMode: String
    /// 隨機模式是否開著（Android 的隨機鈕靠它顯示開啟狀態）。
    var shuffle: Bool
    /// Bit-perfect 模式是 nil（APP 不調音量）。
    var volume: Double?
    var currentIndex: Int?
    var upcoming: [Item]
    var upcomingCount: Int
}

/// 手機送來的指令。
struct RemoteCommand: Codable, Sendable {
    var action: String
    var value: Double?
    var index: Int?
    var id: String?
    var ids: [String]?
    var flag: Bool?
    /// 這些歌從哪裡來（album:ID、playlist:ID、artist:ID、starred、songs:字母、search:關鍵字）。
    /// Mac 重開過、記憶體裡沒有這些歌時，用它向 Navidrome 重新載入。
    var context: String?
}

/// 手機遙控：在 Mac 上開一個只給區網用的小型網站，手機用瀏覽器開啟就能控制 Verbatim。
/// 預設關閉；配對碼放在 QR code 的網址裡，可以重新產生讓舊手機失效。
@MainActor @Observable
final class RemoteControl {
    enum Status: Equatable {
        case off
        case starting
        case running(port: UInt16)
        case failed(String)
    }

    static let defaultPort: UInt16 = 47812
    /// 遙控的紀錄：`log show --predicate 'subsystem == "com.lumakes.verbatim" AND category == "remote"' --last 10m`
    nonisolated static let log = Logger(subsystem: "com.lumakes.verbatim", category: "remote")

    private(set) var status: Status = .off
    /// 目前開著遙控頁面的手機數（事件串流的連線數）。
    private(set) var connectedClients = 0
    private(set) var token: String
    /// 用六位數字配對過的裝置（每台各自一組配對碼，可單獨移除）。
    private(set) var devices: [PairedDevice] = []
    /// 目前開放中的配對（Mac 上按了「配對新裝置」之後的 2 分鐘）。
    private(set) var pairing: PairingSession?
    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: "remote.enabled")
            isEnabled ? start() : stop()
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored unowned let model: AppModel
    /// 回給手機過的歌：手機之後用 ID 下「播放／下一首播放／加到佇列」時從這裡找回完整資料。
    @ObservationIgnored var songCache: [String: Song] = [:]
    @ObservationIgnored var songSectionsCache: (key: String, sections: [(letter: String, items: [Song])])?
    @ObservationIgnored private var server: HTTPServer?
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    @ObservationIgnored private var lastPushed: RemoteState?

    init(model: AppModel, defaults: UserDefaults = .standard) {
        self.model = model
        self.defaults = defaults
        token = defaults.string(forKey: "remote.token") ?? Self.makeToken()
        isEnabled = defaults.bool(forKey: "remote.enabled")
        defaults.set(token, forKey: "remote.token")
        if let data = defaults.data(forKey: "remote.devices"),
            let saved = try? JSONDecoder().decode([PairedDevice].self, from: data)
        {
            devices = saved
        }
        if isEnabled { start() }
    }

    /// 所有有效的配對碼：QR code 那組＋每台配對裝置各自一組。
    private var allTokens: Set<String> { Set(devices.map(\.token)).union([token]) }

    private func saveDevices() {
        defaults.set(try? JSONEncoder().encode(devices), forKey: "remote.devices")
        server?.setTokens(allTokens)
    }

    // MARK: 數字配對

    /// 開始一次配對：產生六位數字，2 分鐘內有效。再按一次會換一組新的。
    func startPairing() {
        pairing = PairingSession()
        Self.log.notice("pairing started")
        // 時間到自動收起（讓設定頁的數字消失）
        let session = pairing
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(PairingSession.lifetime + 0.5))
            guard let self, self.pairing == session else { return }
            self.pairing = nil
        }
    }

    func cancelPairing() { pairing = nil }

    func removeDevice(_ id: PairedDevice.ID) {
        devices.removeAll { $0.id == id }
        saveDevices()
    }

    /// 手機送來六位數字：對了就發一組這台裝置專屬的配對碼。
    private func pair(_ request: HTTPRequest) -> HTTPResponse {
        struct Body: Decodable { var code: String; var standalone: Bool? }
        guard let body = try? JSONDecoder().decode(Body.self, from: request.body) else {
            return .text(400, "格式不正確")
        }
        guard var session = pairing else {
            return .text(403, "請先在 Mac 的 Verbatim「設定 › 遙控」按「配對新裝置」，再輸入畫面上的六位數字")
        }
        let result = session.verify(body.code)
        pairing = session.isActive() ? session : nil
        switch result {
        case .success:
            let name = PairedDevice.name(
                fromUserAgent: request.headers["user-agent"] ?? "", standalone: body.standalone ?? false)
            let device = PairedDevice(name: name, token: Self.makeToken(), lastUsed: Date())
            devices.append(device)
            saveDevices()
            pairing = nil
            Self.log.notice("paired \(name, privacy: .public)")
            notifyPaired(name)
            return .json(["token": device.token, "name": name])
        case .wrong(let left):
            Self.log.notice("pairing wrong code, \(left) attempts left")
            return .text(403, "數字不對，還可以再試 \(left) 次")
        case .inactive:
            return .text(403, "這組數字已失效（過期或錯太多次），請在 Mac 上重新按「配對新裝置」")
        }
    }

    /// 配對成功時在 Mac 上通知：不是自己配的可以馬上到設定移除。
    private func notifyPaired(_ name: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = "已配對「\(name)」"
            content.body = "這台裝置現在可以遙控 Verbatim。不是你配對的話，請到「設定 › 遙控」移除。"
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    /// 記錄裝置最後使用時間（每分鐘最多寫一次）。
    private func touch(token: String) {
        guard let i = devices.firstIndex(where: { $0.token == token }) else { return }
        if let last = devices[i].lastUsed, Date().timeIntervalSince(last) < 60 { return }
        devices[i].lastUsed = Date()
        defaults.set(try? JSONEncoder().encode(devices), forKey: "remote.devices")
    }

    /// 這台 Mac 的區網名稱（例如 `Meows-MacBook-Pro.local`）：IP 變了也連得到，iPhone 與 Mac 都支援。
    nonisolated static func localHostName() -> String? {
        guard let name = SCDynamicStoreCopyLocalHostName(nil) as String?, !name.isEmpty else { return nil }
        return name + ".local"
    }

    /// 24 個英數字的隨機配對碼（約 143 bits）。
    nonisolated static func makeToken() -> String {
        let chars = Array("abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var rng = SystemRandomNumberGenerator()
        return String((0..<24).map { _ in chars[Int.random(in: 0..<chars.count, using: &rng)] })
    }

    /// 換一組 QR code 的配對碼：用 QR code 開的手機會失效，要重新掃描；用數字配對的裝置不受影響。
    func regenerateToken() {
        token = Self.makeToken()
        defaults.set(token, forKey: "remote.token")
        server?.setTokens(allTokens)
    }

    /// 給人輸入的短網址（不含配對碼）：區網名稱優先，其次是 IP。
    var shortURLs: [String] {
        guard case .running(let port) = status else { return [] }
        let hosts = [Self.localHostName()].compactMap { $0 } + Self.localIPv4Addresses()
        return hosts.map { "http://\($0):\(port)" }
    }

    /// 手機要開的網址（每個區網位址一個；第一個是 Wi-Fi／乙太網路的主要位址）。
    var pairingURLs: [URL] {
        guard case .running(let port) = status else { return [] }
        return Self.localIPv4Addresses().compactMap { URL(string: "http://\($0):\(port)/?t=\(token)") }
    }

    // MARK: 啟動／停止

    func start(port: UInt16 = RemoteControl.defaultPort, loopbackOnly: Bool = false) {
        stop()
        status = .starting
        let server = HTTPServer(tokens: allTokens) { [weak self] request in
            await self?.handle(request) ?? .text(503, "Verbatim 已關閉")
        }
        server.onStateChange = { [weak self] state in
            Task { @MainActor in
                guard let self, self.server === server else { return }
                switch state {
                case .ready(let port): self.status = .running(port: port)
                case .failed(let message): self.status = .failed(message)
                }
            }
        }
        server.onStreamCountChange = { [weak self] count in
            Task { @MainActor in
                guard let self, self.server === server else { return }
                self.connectedClients = count
                if count > 0 { self.lastPushed = nil }  // 新手機連上：下一輪一定推一次完整狀態
            }
        }
        self.server = server
        server.start(port: port, loopbackOnly: loopbackOnly)
        startPushing()
    }

    func stop() {
        pushTask?.cancel()
        pushTask = nil
        server?.stop()
        server = nil
        connectedClients = 0
        lastPushed = nil
        status = .off
    }

    /// 每 0.25 秒看一次狀態，有變才推送（有手機連著時才做）。
    private func startPushing() {
        pushTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, let server = self.server, self.connectedClients > 0 else { continue }
                let state = self.snapshot()
                if state != self.lastPushed, let data = try? JSONEncoder().encode(state) {
                    self.lastPushed = state
                    server.broadcast(data)
                }
            }
        }
    }

    // MARK: 狀態

    func snapshot() -> RemoteState {
        let player = model.player
        let song = player.current
        let upcoming = Array(player.upcoming.prefix(100))
        let base = (player.currentIndex ?? -1) + 1
        return RemoteState(
            device: player.deviceName,
            hasSong: song != nil,
            songID: song?.id, albumID: song?.albumId,
            artists: (song?.artistLinks ?? []).map { RemoteDTO.ArtistRef(id: $0.id, name: $0.name) },
            title: song?.title, artist: song?.artist, album: song?.album, coverID: song?.coverArt,
            isPlaying: player.isPlaying,
            statusText: Self.statusText(player.status),
            position: (player.position * 2).rounded() / 2,
            duration: player.duration,
            quality: player.quality?.title,
            qualityColor: player.quality.map(Self.hex),
            format: player.track.map { FormatBadge(track: $0, quality: nil).label },
            starred: song.map(model.isStarred) ?? false,
            rating: song.map(model.rating) ?? 0,
            repeatMode: player.repeatMode.rawValue,
            shuffle: player.shuffle,
            volume: model.output.mode == .bitPerfect ? nil : model.output.volume,
            currentIndex: player.currentIndex,
            upcoming: upcoming.enumerated().map { i, s in
                RemoteState.Item(index: base + i, title: s.title, artist: s.artist, coverID: s.coverArt)
            },
            upcomingCount: player.upcoming.count)
    }

    static func statusText(_ status: PlaybackStatus) -> String? {
        switch status {
        case .loading(let p):
            // 進度取到 5%，避免每次輪詢都推送
            return p.map { "Mac 正在下載這首歌… \(Int(($0 * 20).rounded(.down)) * 5)%" } ?? "Mac 正在載入這首歌…"
        case .failed(let message), .deviceLost(let message): return message
        default: return nil
        }
    }

    static func hex(_ quality: SignalQuality) -> String {
        switch quality {
        case .bitPerfect: QualityPalette.bitPerfectHex
        case .lossless: QualityPalette.losslessHex
        case .enhanced: QualityPalette.enhancedHex
        case .highQuality: QualityPalette.highQualityHex
        case .lowQuality: QualityPalette.lowQualityHex
        }
    }

    // MARK: 請求

    private func handle(_ request: HTTPRequest) async -> HTTPResponse {
        let started = Date()
        let response = await route(request)
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        // 不記錄配對碼與查詢參數（搜尋字詞等）
        if response.status >= 400 {
            Self.log.error("\(request.method, privacy: .public) \(request.path, privacy: .public) → \(response.status) (\(ms) ms) \(String(decoding: response.body.prefix(200), as: UTF8.self), privacy: .public)")
        } else if request.path != "/api/cover" {
            Self.log.info("\(request.method, privacy: .public) \(request.path, privacy: .public) → \(response.status) (\(ms) ms)")
        }
        return response
    }

    private func route(_ request: HTTPRequest) async -> HTTPResponse {
        if request.method == "POST", request.path == "/api/pair" { return pair(request) }
        touch(token: HTTPServer.token(of: request))
        switch (request.method, request.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            return HTTPResponse(status: 200, contentType: "text/html; charset=utf-8", body: Self.asset("remote", "html"))
        case ("GET", "/api/state"):
            return .json(snapshot())
        case ("POST", "/api/command"):
            guard let command = try? JSONDecoder().decode(RemoteCommand.self, from: request.body) else {
                return .text(400, "指令格式不正確")
            }
            if let ids = command.ids, !ids.isEmpty {
                // 以歌曲 ID 下的指令：先確認 Mac 這邊找得到這些歌
                let missingBefore = ids.filter { songCache[$0] == nil }.count
                if missingBefore > 0, let context = command.context { await loadContext(context) }
                let found = ids.filter { songCache[$0] != nil }.count
                Self.log.notice("command \(command.action, privacy: .public): \(ids.count) ids, \(missingBefore) missing before, \(found) found, context=\(command.context ?? "-", privacy: .public)")
                if found == 0 {
                    return .text(409, "Mac 上找不到這些歌（Verbatim 可能重開過），請重新整理頁面再試一次")
                }
            } else {
                Self.log.notice("command \(command.action, privacy: .public)")
            }
            perform(command)
            return .json(snapshot())
        case ("GET", "/api/cover"):
            return await cover(id: request.query["id"], pixels: Int(request.query["size"] ?? "") ?? 600)
        default:
            return await libraryRoute(request) ?? .text(404, "找不到")
        }
    }

    func perform(_ command: RemoteCommand) {
        let player = model.player
        switch command.action {
        case "toggle": player.togglePlayPause()
        case "next": player.next()
        case "previous": player.previous()
        case "seek": if let v = command.value { player.seek(to: v) }
        case "jump": if let i = command.index { player.playFromQueue(at: i) }
        case "star":
            if let song = player.current { model.setStarred(!model.isStarred(song), songs: [song]) }
        case "rate":
            if let song = player.current, let v = command.value { model.setRating(max(0, min(5, Int(v))), songs: [song]) }
        case "repeat": player.cycleRepeat()
        // flag 設定開關；沒有 flag 就切換（舊版 Android 只送「開」，收到等於切換）
        case "shuffle": player.setShuffle(command.flag ?? !player.shuffle)
        // 以歌曲 ID 指定的播放（ID 來自手機剛拿到的列表）。
        // flag true =「隨機」鈕、false =「播放」鈕（關掉隨機）；沒有 flag = 點一首歌（照目前的隨機開關）
        case "play":
            let list = songs(for: command.ids)
            guard !list.isEmpty else { break }
            switch command.flag {
            case true?: player.playShuffled(list)
            case false?: player.playInOrder(list)
            case nil: player.play(list, startAt: min(max(0, command.index ?? 0), list.count - 1))
            }
        case "playNext": player.insertNext(songs(for: command.ids))
        case "enqueue": player.enqueue(songs(for: command.ids))
        case "starSong":
            if let id = command.id, let song = songCache[id] ?? (player.current?.id == id ? player.current : nil) {
                model.setStarred(command.flag ?? !model.isStarred(song), songs: [song])
            }
        // 佇列（index 是整個佇列裡的位置）
        case "remove":
            if let i = command.index, let current = player.currentIndex, i > current {
                player.removeUpcoming(at: IndexSet(integer: i - current - 1))
            }
        case "moveNext":
            if let i = command.index, let current = player.currentIndex, i > current + 1 {
                player.moveUpcoming(from: IndexSet(integer: i - current - 1), to: 0)
            }
        case "clear": player.clearUpcoming()
        // 輸出
        case "mode": if let id = command.id, let mode = OutputMode(rawValue: id) { model.output.mode = mode }
        case "device": if let id = command.id { model.output.deviceUID = id }
        case "hog": if let on = command.flag { model.output.hogMode = on }
        case "volume":
            // Bit-perfect 模式不調音量（APP 不碰樣本值）
            if model.output.mode != .bitPerfect, let v = command.value { model.output.volume = max(0, min(1, v)) }
        default: break
        }
        lastPushed = nil  // 指令執行後立刻推一次
    }

    private func cover(id: String?, pixels: Int) async -> HTTPResponse {
        guard let id, !id.isEmpty, let image = await model.loadImage(id, pixels: pixels),
            let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
            let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
        else { return .text(404, "沒有封面") }
        // 封面 ID 帶版本碼，可以讓手機快取
        return HTTPResponse(
            status: 200, contentType: "image/jpeg", body: jpeg, headers: ["Cache-Control": "private, max-age=86400"])
    }

    // MARK: 網頁與位址

    /// 網頁檔放在 APP 的 Resources（remote.html／.css／.js）。
    nonisolated static func asset(_ name: String, _ ext: String) -> Data {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext), let data = try? Data(contentsOf: url)
        else { return Data("找不到遙控頁面檔案 \(name).\(ext)".utf8) }
        return data
    }

    /// 這台 Mac 的區網 IPv4 位址（en0 優先）。
    static func localIPv4Addresses() -> [String] {
        var result: [(name: String, address: String)] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = pointer.pointee
            guard let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                (ifa.ifa_flags & UInt32(IFF_UP)) != 0, (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard
                getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                    == 0
            else { continue }
            let address = String(cString: host)
            let bytes = address.split(separator: ".").compactMap { UInt8($0) }
            guard HTTPServer.isLocalIPv4(bytes), !address.hasPrefix("169.254.") else { continue }
            result.append((String(cString: ifa.ifa_name), address))
        }
        return result.sorted { a, b in (a.name == "en0" ? 0 : 1, a.name) < (b.name == "en0" ? 0 : 1, b.name) }
            .map(\.address)
    }
}
