import AppKit
import AudioCore
import Foundation
import Observation
import os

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
        case .bitPerfect: "#A78BFA"
        case .lossless: "#34D399"
        case .enhanced: "#60A5FA"
        case .highQuality: "#FBBF24"
        case .lowQuality: "#F87171"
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
        case "jump": if let i = command.index { player.jump(to: i) }
        case "star":
            if let song = player.current { model.setStarred(!model.isStarred(song), songs: [song]) }
        case "rate":
            if let song = player.current, let v = command.value { model.setRating(max(0, min(5, Int(v))), songs: [song]) }
        case "repeat": player.cycleRepeat()
        case "shuffle": player.shuffleUpcoming()
        // 以歌曲 ID 指定的播放（ID 來自手機剛拿到的列表）
        case "play":
            let list = songs(for: command.ids)
            guard !list.isEmpty else { break }
            if command.flag == true {
                player.play(list.shuffled())
            } else {
                player.play(list, startAt: min(max(0, command.index ?? 0), list.count - 1))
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
