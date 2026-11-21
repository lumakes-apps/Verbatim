import Foundation
import Network

/// 一個 HTTP 請求（只支援遙控需要的最小子集：GET／POST、Content-Length、不支援 chunked）。
struct HTTPRequest: Sendable, Equatable {
    var method: String
    var path: String
    var query: [String: String]
    /// key 一律小寫。
    var headers: [String: String]
    var body: Data

    /// 從累積的位元組解析出一個完整請求；資料還不夠（標頭或 body 沒收完）回傳 nil。
    static func parse(_ data: Data) -> HTTPRequest? {
        guard let end = data.firstRange(of: Data("\r\n\r\n".utf8)) else { return nil }
        guard let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return nil }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()] =
                line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = end.upperBound
        guard data.count - (bodyStart - data.startIndex) >= length else { return nil }
        let body = data[bodyStart..<(bodyStart + length)]

        let target = String(requestLine[1])
        let components = URLComponents(string: target)
        var query: [String: String] = [:]
        for item in components?.queryItems ?? [] { query[item.name] = item.value ?? "" }
        return HTTPRequest(
            method: String(requestLine[0]).uppercased(), path: components?.path ?? target, query: query,
            headers: headers, body: Data(body))
    }
}

struct HTTPResponse: Sendable {
    var status: Int
    var contentType: String
    var body: Data
    var headers: [String: String] = [:]

    static func text(_ status: Int, _ text: String) -> HTTPResponse {
        HTTPResponse(status: status, contentType: "text/plain; charset=utf-8", body: Data(text.utf8))
    }

    static func json(_ value: some Encodable) -> HTTPResponse {
        HTTPResponse(
            status: 200, contentType: "application/json; charset=utf-8",
            body: (try? JSONEncoder().encode(value)) ?? Data("{}".utf8))
    }

    func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(Self.reason(status))\r\n"
        head += "Content-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        head += "Cache-Control: \(headers["Cache-Control"] ?? "no-store")\r\n"
        for (k, v) in headers where k != "Cache-Control" { head += "\(k): \(v)\r\n" }
        return Data((head + "\r\n").utf8) + body
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: "OK"
        case 204: "No Content"
        case 400: "Bad Request"
        case 401: "Unauthorized"
        case 403: "Forbidden"
        case 404: "Not Found"
        case 405: "Method Not Allowed"
        default: "Error"
        }
    }
}

/// 手機遙控用的小型 HTTP 伺服器（Network.framework，不需要第三方套件）。
///
/// - 只接受區網（私有位址、link-local、本機）來的連線，其他一律直接斷線。
/// - 除了首頁的「請掃描 QR code」說明以外，所有請求都要帶配對碼（`?t=` 或 `X-Verbatim-Token`）。
/// - `/api/events` 是 Server-Sent Events：連線保持開著，狀態變了就推送一筆 `data:`。
/// - 所有連線狀態都只在 `queue` 上存取。
final class HTTPServer: @unchecked Sendable {
    enum State: Sendable, Equatable {
        case ready(port: UInt16)
        case failed(String)
    }

    typealias Handler = @Sendable (HTTPRequest) async -> HTTPResponse

    private let handler: Handler
    private let queue = DispatchQueue(label: "com.lumakes.verbatim.remote")
    private var listener: NWListener?
    /// 有效的配對碼（QR code 用的那組＋每台配對裝置各自一組）；只在 `queue` 上存取。
    private var tokens: Set<String>
    /// 開著的事件串流，記下是用哪組配對碼連的：移除裝置時要把它的串流一起關掉。
    private var streams: [ObjectIdentifier: (connection: NWConnection, token: String)] = [:]
    private var keepAlive: DispatchSourceTimer?
    /// 事件串流的連線數改變時呼叫（在背景 queue 上）。
    var onStreamCountChange: (@Sendable (Int) -> Void)?
    var onStateChange: (@Sendable (State) -> Void)?

    init(tokens: Set<String>, handler: @escaping Handler) {
        self.tokens = tokens
        self.handler = handler
    }

    convenience init(token: String, handler: @escaping Handler) {
        self.init(tokens: [token], handler: handler)
    }

    /// 更新有效的配對碼；已經失效的配對碼，開著的事件串流會立刻斷線。
    func setTokens(_ newTokens: Set<String>) {
        queue.async {
            self.tokens = newTokens
            for (key, stream) in self.streams where !newTokens.contains(stream.token) {
                stream.connection.cancel()
                self.streams[key] = nil
            }
            self.onStreamCountChange?(self.streams.count)
        }
    }

    /// 請求帶的配對碼（網址的 `t` 或標頭）。
    static func token(of request: HTTPRequest) -> String {
        request.query["t"] ?? request.headers["x-verbatim-token"] ?? ""
    }

    /// 從 `port` 開始找可用的埠（最多試 10 個）。`loopbackOnly` 給測試用：只綁 127.0.0.1，不會觸發防火牆詢問。
    func start(port: UInt16, loopbackOnly: Bool = false) {
        queue.async { self.listen(port: port, attemptsLeft: 10, sameportRetries: 12, loopbackOnly: loopbackOnly) }
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
            for s in self.streams.values { s.connection.cancel() }
            self.streams.removeAll()
            self.keepAlive?.cancel()
            self.keepAlive = nil
        }
    }

    /// 推送一筆事件給所有開著的事件串流。
    func broadcast(_ json: Data) {
        var payload = Data("data: ".utf8)
        payload.append(json)
        payload.append(Data("\n\n".utf8))
        queue.async {
            for s in self.streams.values { s.connection.send(content: payload, completion: .contentProcessed { _ in }) }
        }
    }

    // MARK: 監聽

    /// 埠被佔用時先在同一個埠重試（每 0.5 秒、最多約 6 秒）：APP 剛重開時舊程序可能還沒放掉埠。
    /// 換埠會讓手機上存的網址失效，所以真的等不到才往下一個埠試。
    private func listen(port: UInt16, attemptsLeft: Int, sameportRetries: Int, loopbackOnly: Bool) {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        if loopbackOnly {
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!)
        }
        let listener: NWListener
        do {
            listener = try loopbackOnly
                ? NWListener(using: params) : NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
        } catch {
            onStateChange?(.failed(error.localizedDescription))
            return
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.onStateChange?(.ready(port: listener?.port?.rawValue ?? port))
                self.startKeepAlive()
            case .failed(let error):
                listener?.cancel()
                if case .posix(.EADDRINUSE) = error, sameportRetries > 0 {
                    self.queue.asyncAfter(deadline: .now() + 0.5) {
                        self.listen(
                            port: port, attemptsLeft: attemptsLeft, sameportRetries: sameportRetries - 1,
                            loopbackOnly: loopbackOnly)
                    }
                } else if attemptsLeft > 1, case .posix(.EADDRINUSE) = error {
                    self.listen(port: port + 1, attemptsLeft: attemptsLeft - 1, sameportRetries: 0, loopbackOnly: loopbackOnly)
                } else {
                    self.onStateChange?(.failed(error.localizedDescription))
                }
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        self.listener = listener
        listener.start(queue: queue)
    }

    /// 每 15 秒送一行註解，避免閒置的事件串流被路由器或瀏覽器斷掉。
    private func startKeepAlive() {
        keepAlive?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 15, repeating: 15)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            for s in self.streams.values { s.connection.send(content: Data(": ping\n\n".utf8), completion: .contentProcessed { _ in }) }
        }
        timer.resume()
        keepAlive = timer
    }

    // MARK: 連線

    private func accept(_ connection: NWConnection) {
        guard Self.isLocalNetwork(connection.endpoint) else {
            connection.cancel()
            return
        }
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .failed, .cancelled: self.removeStream(connection)
            default: break
            }
        }
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if buffer.count > 256 * 1024 {
                connection.cancel()
            } else if let request = HTTPRequest.parse(buffer) {
                self.handle(request, on: connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    /// 不含任何資料的靜態檔（樣式、程式），不需要配對碼；頁面本身和所有 API 都要。
    static let publicAssets: [String: (name: String, ext: String, type: String)] = [
        "/remote.css": ("remote", "css", "text/css; charset=utf-8"),
        "/remote.js": ("remote", "js", "text/javascript; charset=utf-8"),
        // 圖示與主畫面設定：沒有任何資料，瀏覽器抓圖示時不會帶配對碼
        "/remote-icon.svg": ("remote-icon", "svg", "image/svg+xml"),
        "/remote-icon-180.png": ("remote-icon-180", "png", "image/png"),
        "/remote-icon-192.png": ("remote-icon-192", "png", "image/png"),
        "/remote-icon-512.png": ("remote-icon-512", "png", "image/png"),
        "/favicon.ico": ("remote-icon-192", "png", "image/png"),
        "/remote.webmanifest": ("remote", "webmanifest", "application/manifest+json"),
    ]

    private func handle(_ request: HTTPRequest, on connection: NWConnection) {
        if request.method == "GET", let asset = Self.publicAssets[request.path] {
            send(
                HTTPResponse(
                    status: 200, contentType: asset.type, body: RemoteControl.asset(asset.name, asset.ext),
                    headers: ["Cache-Control": "no-cache"]), on: connection)
            return
        }
        let token = Self.token(of: request)
        let authorized = tokens.contains { Self.constantTimeEqual(token, $0) }
        // 首頁本身不含任何資料、配對要在拿到配對碼之前進行：這兩個不需要配對碼，交給 handler
        guard authorized || Self.publicPaths.contains(request.path) else {
            send(.text(401, "需要配對"), on: connection)
            return
        }
        if request.path == "/api/events" {
            openStream(connection, token: token)
            return
        }
        let handler = handler
        Task {
            let response = await handler(request)
            self.queue.async { self.send(response, on: connection) }
        }
    }

    private func send(_ response: HTTPResponse, on connection: NWConnection) {
        connection.send(content: response.serialized(), completion: .contentProcessed { _ in connection.cancel() })
    }

    /// 不需要配對碼的路徑（頁面本身與配對）。
    static let publicPaths: Set<String> = ["/", "/index.html", "/api/pair"]

    private func openStream(_ connection: NWConnection, token: String) {
        let head =
            "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\n"
            + "Connection: keep-alive\r\nX-Accel-Buffering: no\r\n\r\n"
        connection.send(content: Data(head.utf8), completion: .contentProcessed { _ in })
        streams[ObjectIdentifier(connection)] = (connection, token)
        onStreamCountChange?(streams.count)
    }

    private func removeStream(_ connection: NWConnection) {
        if streams.removeValue(forKey: ObjectIdentifier(connection)) != nil {
            onStreamCountChange?(streams.count)
        }
    }

    // MARK: 安全

    /// 只接受區網：IPv4 私有位址（10/8、172.16/12、192.168/16）、link-local（169.254/16）、本機（127/8）；
    /// IPv6 本機、link-local（fe80::/10）、ULA（fc00::/7）與 IPv4 對應位址。
    static func isLocalNetwork(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let address): return isLocalIPv4([UInt8](address.rawValue))
        case .ipv6(let address):
            let b = [UInt8](address.rawValue)
            guard b.count == 16 else { return false }
            if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return true }  // ::1
            if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return true }  // fe80::/10
            if (b[0] & 0xfe) == 0xfc { return true }  // fc00::/7
            if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff {  // ::ffff:a.b.c.d
                return isLocalIPv4(Array(b[12..<16]))
            }
            return false
        default: return false
        }
    }

    static func isLocalIPv4(_ b: [UInt8]) -> Bool {
        guard b.count == 4 else { return false }
        return b[0] == 10 || b[0] == 127 || (b[0] == 172 && (16...31).contains(b[1]))
            || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254)
    }

    /// 比對配對碼時不因為「前面幾個字對了」而提早結束，避免用回應時間猜出配對碼。
    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in x.indices { diff |= x[i] ^ y[i] }
        return diff == 0
    }

}

