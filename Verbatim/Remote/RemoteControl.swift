import AppKit
import AudioCore
import Foundation
import Observation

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
    var title: String?
    var artist: String?
    var album: String?
    var coverID: String?
    var isPlaying: Bool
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

    private(set) var status: Status = .off
    /// 目前開著遙控頁面的手機數（事件串流的連線數）。
    private(set) var connectedClients = 0
    private(set) var token: String
    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            defaults.set(isEnabled, forKey: "remote.enabled")
            isEnabled ? start() : stop()
        }
    }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private unowned let model: AppModel
    @ObservationIgnored private var server: HTTPServer?
    @ObservationIgnored private var pushTask: Task<Void, Never>?
    @ObservationIgnored private var lastPushed: RemoteState?

    init(model: AppModel, defaults: UserDefaults = .standard) {
        self.model = model
        self.defaults = defaults
        token = defaults.string(forKey: "remote.token") ?? Self.makeToken()
        isEnabled = defaults.bool(forKey: "remote.enabled")
        defaults.set(token, forKey: "remote.token")
        if isEnabled { start() }
    }

    /// 24 個英數字的隨機配對碼（約 143 bits）。
    nonisolated static func makeToken() -> String {
        let chars = Array("abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var rng = SystemRandomNumberGenerator()
        return String((0..<24).map { _ in chars[Int.random(in: 0..<chars.count, using: &rng)] })
    }

    /// 換一組配對碼：已經開著遙控頁的手機會失效，要重新掃描。
    func regenerateToken() {
        token = Self.makeToken()
        defaults.set(token, forKey: "remote.token")
        if isEnabled {
            stop()
            start()
        }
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
        let server = HTTPServer(token: token) { [weak self] request in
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
            title: song?.title, artist: song?.artist, album: song?.album, coverID: song?.coverArt,
            isPlaying: player.isPlaying,
            position: (player.position * 2).rounded() / 2,
            duration: player.duration,
            quality: player.quality?.title,
            qualityColor: player.quality.map(Self.hex),
            format: player.track.map { FormatBadge(track: $0, quality: nil).label },
            starred: song.map(model.isStarred) ?? false,
            rating: song.map(model.rating) ?? 0,
            repeatMode: player.repeatMode.rawValue,
            volume: model.output.mode == .bitPerfect ? nil : model.output.volume,
            currentIndex: player.currentIndex,
            upcoming: upcoming.enumerated().map { i, s in
                RemoteState.Item(index: base + i, title: s.title, artist: s.artist, coverID: s.coverArt)
            },
            upcomingCount: player.upcoming.count)
    }

    static func hex(_ quality: SignalQuality) -> String {
        switch quality {
        case .bitPerfect: "#A78BFA"
        case .lossless: "#34D399"
        case .enhanced: "#60A5FA"
        case .highQuality: "#FBBF24"
        case .lowQuality: "#F87171"
        }
    }

    // MARK: 請求

    private func handle(_ request: HTTPRequest) async -> HTTPResponse {
        switch (request.method, request.path) {
        case ("GET", "/"), ("GET", "/index.html"):
            return HTTPResponse(status: 200, contentType: "text/html; charset=utf-8", body: Self.page)
        case ("GET", "/api/state"):
            return .json(snapshot())
        case ("POST", "/api/command"):
            guard let command = try? JSONDecoder().decode(RemoteCommand.self, from: request.body) else {
                return .text(400, "指令格式不正確")
            }
            perform(command)
            return .json(snapshot())
        case ("GET", "/api/cover"):
            return await cover(id: request.query["id"], pixels: Int(request.query["size"] ?? "") ?? 600)
        default:
            return .text(404, "找不到")
        }
    }

    func perform(_ command: RemoteCommand) {
        let player = model.player
        switch command.action {
        case "toggle": player.togglePlayPause()
        case "next": player.next()
        case "previous": player.previous()
        case "seek": if let v = command.value { player.seek(to: v) }
        case "jump": if let i = command.index { player.jump(to: i) }
        case "star":
            if let song = player.current { model.setStarred(!model.isStarred(song), songs: [song]) }
        case "rate":
            if let song = player.current, let v = command.value { model.setRating(max(0, min(5, Int(v))), songs: [song]) }
        case "repeat": player.cycleRepeat()
        case "shuffle": player.shuffleUpcoming()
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

    static let page: Data = {
        guard let url = Bundle.main.url(forResource: "remote", withExtension: "html"),
            let data = try? Data(contentsOf: url)
        else { return Data("<h1>找不到遙控頁面</h1>".utf8) }
        return data
    }()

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
