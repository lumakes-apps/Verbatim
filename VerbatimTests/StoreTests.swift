import AppKit
import XCTest

@testable import Verbatim

final class InMemoryPasswordStore: PasswordStore, @unchecked Sendable {
    private var storage: [UUID: String] = [:]
    func setPassword(_ password: String, for id: UUID) throws { storage[id] = password }
    func password(for id: UUID) -> String? { storage[id] }
    func deletePassword(for id: UUID) { storage[id] = nil }
}

@MainActor
final class ServerStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "ServerStoreTests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testSaveSelectsAndPersistsAcrossInstances() throws {
        let passwords = InMemoryPasswordStore()
        let store = ServerStore(defaults: defaults, passwords: passwords)
        let url = URL(string: "https://music.example.com")!
        let profile = try store.save(name: "家裡", baseURL: url, username: "alice", password: "pw")

        XCTAssertEqual(store.current, profile)
        XCTAssertEqual(store.credentials(for: profile)?.password, "pw")

        // 重新建立 = 重開 APP：設定與目前伺服器都要還在，密碼不在 UserDefaults 裡
        let reopened = ServerStore(defaults: defaults, passwords: passwords)
        XCTAssertEqual(reopened.current, profile)
        XCTAssertEqual(reopened.credentials(for: profile)?.password, "pw")
        let raw = String(data: defaults.data(forKey: "servers.v1") ?? Data(), encoding: .utf8) ?? ""
        XCTAssertFalse(raw.contains("pw"))
    }

    func testSavingSameServerAndUserUpdatesInsteadOfDuplicating() throws {
        let store = ServerStore(defaults: defaults, passwords: InMemoryPasswordStore())
        let url = URL(string: "https://music.example.com")!
        let first = try store.save(name: "A", baseURL: url, username: "alice", password: "old")
        let second = try store.save(name: "B", baseURL: url, username: "alice", password: "new")
        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(store.profiles.count, 1)
        XCTAssertEqual(store.credentials(for: second)?.password, "new")
    }

    func testRemoveDeletesPasswordAndFallsBack() throws {
        let passwords = InMemoryPasswordStore()
        let store = ServerStore(defaults: defaults, passwords: passwords)
        let a = try store.save(name: "A", baseURL: URL(string: "https://a.example")!, username: "u", password: "1")
        let b = try store.save(name: "B", baseURL: URL(string: "https://b.example")!, username: "u", password: "2")
        store.remove(b.id)
        XCTAssertNil(passwords.password(for: b.id))
        XCTAssertEqual(store.current, a)
    }
}

final class AudioCacheTests: XCTestCase {
    func testSizeMismatchDetection() {
        XCTAssertFalse(AudioCache.isSizeMismatch(fileSize: 100, expected: 100))
        XCTAssertTrue(AudioCache.isSizeMismatch(fileSize: 80, expected: 100))
        XCTAssertFalse(AudioCache.isSizeMismatch(fileSize: 80, expected: nil), "伺服器沒回報大小就無法判斷")
    }

    func testSongIDIsSanitizedForFileName() {
        XCTAssertEqual(AudioCache.safeName("../a/b c"), "___a_b_c")
    }
}

final class LibraryCacheTests: XCTestCase {
    func testRoundTripAndStaleness() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "lp-library-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = LibraryCache(root: root)
        let server = UUID()
        let playlists = [Playlist(id: "p1", name: "通勤", songCount: 3, duration: 600, owner: "me", coverArt: nil, readonly: false, entry: nil)]
        await cache.save(playlists, key: "playlists", serverID: server, lastScan: "2026-11-13T07:49:24Z")
        let loaded = await cache.load("playlists", serverID: server, as: [Playlist].self)
        XCTAssertEqual(loaded?.items, playlists)

        let saved = try XCTUnwrap(loaded)
        XCTAssertFalse(LibraryCache.isStale(cachedScan: saved.lastScan, savedAt: saved.savedAt, serverScan: "2026-11-13T07:49:24Z"))
        XCTAssertTrue(LibraryCache.isStale(cachedScan: saved.lastScan, savedAt: saved.savedAt, serverScan: "2026-11-19T00:00:00Z"), "伺服器重新掃描過")
        XCTAssertFalse(LibraryCache.isStale(cachedScan: nil, savedAt: Date(), serverScan: nil), "拿不到 lastScan、快取還很新")
        XCTAssertTrue(LibraryCache.isStale(cachedScan: nil, savedAt: Date().addingTimeInterval(-7200), serverScan: nil), "拿不到 lastScan、快取超過一小時")
    }

    @MainActor
    func testStableSaltIsPerServerAndPersistent() {
        let defaults = UserDefaults(suiteName: "SaltTests")!
        defer { defaults.removePersistentDomain(forName: "SaltTests") }
        let a = UUID(), b = UUID()
        XCTAssertEqual(AppModel.stableSalt(for: a, defaults: defaults), AppModel.stableSalt(for: a, defaults: defaults))
        XCTAssertNotEqual(AppModel.stableSalt(for: a, defaults: defaults), AppModel.stableSalt(for: b, defaults: defaults))
    }
}

final class ImageCacheTests: XCTestCase {
    func testKindFromNavidromeCoverID() {
        XCTAssertEqual(ImageKind(coverID: "ar-33X3V2Xn7Cip7WqqfXNkL8_ff4f9b91900cbc98"), .artist)
        XCTAssertEqual(ImageKind(coverID: "al-6dGMsiesuYw9lti9yGIGWY_ebbb154f246c04a5"), .album)
        XCTAssertEqual(ImageKind(coverID: "mf-51nktFX0kHSJ43J2HySGSS_6ee0ddf46e2cdf61"), .song)
        XCTAssertEqual(ImageKind(coverID: "pl-0mFHbRtotw2agHTrMHKdQw_d51c3cbed5899c76"), .playlist)
        XCTAssertEqual(ImageKind(coverID: "12345"), .other, "其他伺服器沒有前綴")
    }

    func testBucketsRoundUpAndCap() {
        XCTAssertEqual(ImageCache.bucket(for: 80), 120)
        XCTAssertEqual(ImageCache.bucket(for: 340), 400)
        XCTAssertEqual(ImageCache.bucket(for: 1040), 1200)
        XCTAssertEqual(ImageCache.bucket(for: 4000), 1200, "超過最大尺寸就用最大的")
    }

    @MainActor
    func testLocalFileIsLoadedAndServedFromMemoryAfterwards() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "lp-images-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let png = dir.appending(path: "cover.png")
        let image = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.systemPink.setFill(); rect.fill(); return true
        }
        let rep = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: png)

        let cache = ImageCache(root: dir.appending(path: "cache"))
        let server = UUID()
        XCTAssertNil(cache.immediate(serverID: server, coverID: "al-x", pixels: 80))
        let loaded = await cache.image(serverID: server, coverID: "al-x", pixels: 80, local: png, remote: nil)
        XCTAssertNotNil(loaded)
        XCTAssertEqual(cache.immediate(serverID: server, coverID: "al-x", pixels: 80)?.exact, true)
        // 要更大的尺寸：先拿小圖頂著（exact = false）
        XCTAssertEqual(cache.immediate(serverID: server, coverID: "al-x", pixels: 1000)?.exact, false)
        cache.clear([.album])
        XCTAssertNil(cache.immediate(serverID: server, coverID: "al-x", pixels: 80))
    }
}

final class SmartPlaylistTests: XCTestCase {
    /// Feishin／Navidrome 存的規則格式。
    let sample = """
        {"all":[{"is":{"loved":true}},{"inTheRange":{"year":[1990,1999]}},
        {"any":[{"contains":{"genre":"Rock"}},{"contains":{"genre":"Pop"}}]},{"inTheLast":{"lastPlayed":30}}],
        "sort":"playCount","order":"desc","limit":100,"limitPercent":0}
        """

    func testDecodeNestedRules() throws {
        let c = try JSONDecoder().decode(SmartCriteria.self, from: Data(sample.utf8))
        XCTAssertEqual(c.root.match, .all)
        XCTAssertEqual(c.root.rules.count, 4)
        XCTAssertEqual(c.root.rules[0], .condition(.init(op: "is", field: "loved", value: .bool(true))))
        guard case .group(let any) = c.root.rules[2] else { return XCTFail("應該是群組") }
        XCTAssertEqual(any.match, .any)
        XCTAssertEqual(any.rules.count, 2)
        XCTAssertEqual(c.sort, "playCount")
        XCTAssertEqual(c.limit, 100)
        XCTAssertEqual(c.extra["limitPercent"], .number(0))
    }

    func testRoundTripKeepsEverything() throws {
        let c = try JSONDecoder().decode(SmartCriteria.self, from: Data(sample.utf8))
        let again = try JSONDecoder().decode(SmartCriteria.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(c, again)
        let raw = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(c))
        let original = try JSONDecoder().decode(JSONValue.self, from: Data(sample.utf8))
        XCTAssertEqual(raw, original)
    }

    func testLabels() throws {
        let c = try JSONDecoder().decode(SmartCriteria.self, from: Data(sample.utf8))
        guard case .condition(let range) = c.root.rules[1], case .condition(let last) = c.root.rules[3] else {
            return XCTFail()
        }
        XCTAssertEqual(SmartPlaylistLabels.describe(range), "年份 介於 1990 – 1999")
        XCTAssertEqual(SmartPlaylistLabels.describe(last), "最後播放 在最近 30 天內")
        XCTAssertEqual(SmartPlaylistLabels.summary(c), "依 播放次數 遞減 · 最多 100 首")
    }

    func testSortFieldsWithDashPrefix() throws {
        var c = try JSONDecoder().decode(
            SmartCriteria.self, from: Data(#"{"all":[{"is":{"library_id":1}}],"sort":"-dateAdded","order":"asc"}"#.utf8))
        XCTAssertEqual(c.sortFields, [.init(key: "dateAdded", descending: true)])
        XCTAssertEqual(SmartPlaylistLabels.summary(c), "依 加入日期 遞減")
        // order=desc 會把每個欄位再反過來
        c.sort = "-year,title"
        c.order = "desc"
        XCTAssertEqual(c.sortFields, [.init(key: "year", descending: false), .init(key: "title", descending: true)])
        // 寫回：一律用 - 前綴、拿掉 order
        c.sortFields = [.init(key: "dateadded", descending: true), .init(key: "title", descending: false)]
        XCTAssertEqual(c.sort, "-dateadded,title")
        XCTAssertNil(c.order)
    }

    /// 排序名稱欄位：編輯器選得到，寫回的是 Navidrome 原生欄位名；Feishin 的 titlesort 寫法也顯示成同一個名稱。
    func testSortNameFields() throws {
        for key in ["sorttitle", "sortartist", "sortalbum", "sortalbumartist"] {
            XCTAssertTrue(SmartFields.sortKeys.contains(key), key)
        }
        var c = try JSONDecoder().decode(
            SmartCriteria.self, from: Data(#"{"all":[{"is":{"library_id":1}}],"sort":"titlesort"}"#.utf8))
        XCTAssertEqual(SmartPlaylistLabels.summary(c), "依 排序標題 遞增")
        c.sortFields = [.init(key: "sortartist", descending: false), .init(key: "sorttitle", descending: false)]
        XCTAssertEqual(c.sort, "sortartist,sorttitle")
        XCTAssertEqual(SmartPlaylistLabels.summary(c), "依 排序藝人 遞增、排序標題 遞增")
    }
}

final class LibraryCacheModifyTests: XCTestCase {
    /// 加星號／評分後改快取：內容要變，但 lastScan 與 savedAt 不能變（否則會影響要不要向伺服器重抓）。
    func testModifyKeepsScanAndSavedAt() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "lc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = LibraryCache(root: root)
        let server = UUID()
        await cache.save([1, 2, 3], key: "nums", serverID: server, lastScan: "scan-1")
        let loadedBefore = await cache.load("nums", serverID: server, as: [Int].self)
        let before = try XCTUnwrap(loadedBefore)
        await cache.modify("nums", serverID: server, as: [Int].self) { $0[1] = 20 }
        let loadedAfter = await cache.load("nums", serverID: server, as: [Int].self)
        let after = try XCTUnwrap(loadedAfter)
        XCTAssertEqual(after.items, [1, 20, 3])
        XCTAssertEqual(after.lastScan, "scan-1")
        XCTAssertEqual(after.savedAt, before.savedAt)
        // 沒有快取時不會憑空建立
        await cache.modify("missing", serverID: server, as: [Int].self) { $0.append(1) }
        let missing = await cache.load("missing", serverID: server, as: [Int].self)
        XCTAssertNil(missing)
    }
}

import Network

final class RemoteServerTests: XCTestCase {
    func testParseRequest() throws {
        let raw = "POST /api/command?t=abc HTTP/1.1\r\nHost: x\r\nContent-Length: 17\r\n\r\n{\"action\":\"next\"}"
        let req = try XCTUnwrap(HTTPRequest.parse(Data(raw.utf8)))
        XCTAssertEqual(req.method, "POST")
        XCTAssertEqual(req.path, "/api/command")
        XCTAssertEqual(req.query["t"], "abc")
        XCTAssertEqual(String(data: req.body, encoding: .utf8), "{\"action\":\"next\"}")
        // body 還沒收完
        XCTAssertNil(HTTPRequest.parse(Data(raw.dropLast(3).utf8)))
        // 標頭還沒收完
        XCTAssertNil(HTTPRequest.parse(Data("GET / HTTP/1.1\r\nHost: x\r\n".utf8)))
    }

    func testOnlyLocalNetworkAllowed() {
        func ep(_ s: String) -> NWEndpoint { .hostPort(host: NWEndpoint.Host(s), port: 80) }
        for ok in ["192.168.1.20", "10.0.0.5", "172.16.3.4", "172.31.255.1", "127.0.0.1", "169.254.10.1", "::1", "fe80::1", "fd12::3", "::ffff:192.168.0.2"] {
            XCTAssertTrue(HTTPServer.isLocalNetwork(ep(ok)), ok)
        }
        for bad in ["8.8.8.8", "172.32.0.1", "100.64.0.1", "2001:4860::8888", "::ffff:8.8.8.8"] {
            XCTAssertFalse(HTTPServer.isLocalNetwork(ep(bad)), bad)
        }
    }

    func testTokenCompare() {
        XCTAssertTrue(HTTPServer.constantTimeEqual("abc", "abc"))
        XCTAssertFalse(HTTPServer.constantTimeEqual("abd", "abc"))
        XCTAssertFalse(HTTPServer.constantTimeEqual("ab", "abc"))
        XCTAssertEqual(RemoteControl.makeToken().count, 24)
    }

    /// 實際在 127.0.0.1 開伺服器：沒配對碼 401、有配對碼交給 handler、事件串流收得到推送。
    func testLoopbackRoundTrip() async throws {
        let server = HTTPServer(token: "secret") { req in
            .json(["path": req.path, "action": String(data: req.body, encoding: .utf8) ?? ""])
        }
        let ready = expectation(description: "ready")
        nonisolated(unsafe) var port: UInt16 = 0
        server.onStateChange = { state in
            if case .ready(let p) = state { port = p; ready.fulfill() }
        }
        server.start(port: 0, loopbackOnly: true)
        await fulfillment(of: [ready], timeout: 5)
        defer { server.stop() }
        let base = "http://127.0.0.1:\(port)"

        let (_, r1) = try await URLSession.shared.data(from: URL(string: "\(base)/api/state")!)
        XCTAssertEqual((r1 as? HTTPURLResponse)?.statusCode, 401)

        var req = URLRequest(url: URL(string: "\(base)/api/command?t=secret")!)
        req.httpMethod = "POST"
        req.httpBody = Data("{\"action\":\"toggle\"}".utf8)
        let (data, r2) = try await URLSession.shared.data(for: req)
        XCTAssertEqual((r2 as? HTTPURLResponse)?.statusCode, 200)
        let json = try JSONDecoder().decode([String: String].self, from: data)
        XCTAssertEqual(json["path"], "/api/command")
        XCTAssertEqual(json["action"], "{\"action\":\"toggle\"}")

        // 事件串流：用原始 TCP 讀（URLSession 會把小量的串流資料先緩衝起來，測不出即時性）
        let streamOpen = expectation(description: "stream")
        server.onStreamCountChange = { count in if count == 1 { streamOpen.fulfill() } }
        let conn = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        conn.start(queue: .global())
        defer { conn.cancel() }
        conn.send(content: Data("GET /api/events?t=secret HTTP/1.1\r\nHost: x\r\n\r\n".utf8), completion: .idempotent)
        await fulfillment(of: [streamOpen], timeout: 5)
        let sentAt = Date()
        server.broadcast(Data("{\"hello\":1}".utf8))
        let gotData = expectation(description: "data")
        nonisolated(unsafe) var buffer = ""
        @Sendable func read() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, error in
                if let data { buffer += String(decoding: data, as: UTF8.self) }
                if buffer.contains("data: {\"hello\":1}\n\n") { gotData.fulfill() } else if error == nil { read() }
            }
        }
        read()
        await fulfillment(of: [gotData], timeout: 3)
        XCTAssertLessThan(Date().timeIntervalSince(sentAt), 1, "推送要立刻送到，不能等到 keep-alive")
        XCTAssertTrue(buffer.contains("Content-Type: text/event-stream"))
    }
}

final class PairingTests: XCTestCase {
    func testCodeIsSixDigits() {
        for _ in 0..<50 {
            let code = PairingSession.makeCode()
            XCTAssertEqual(code.count, 6)
            XCTAssertTrue(code.allSatisfy(\.isNumber))
        }
    }

    func testSuccessIsSingleUse() {
        let now = Date()
        var s = PairingSession(now: now, code: "123456")
        XCTAssertEqual(s.verify("123 456", at: now), .success)  // 中間的空白會被忽略
        XCTAssertEqual(s.verify("123456", at: now), .inactive)
    }

    func testWrongAttemptsThenLocked() {
        let now = Date()
        var s = PairingSession(now: now, code: "111111")
        for left in (1..<PairingSession.maxAttempts).reversed() {
            XCTAssertEqual(s.verify("000000", at: now), .wrong(attemptsLeft: left))
        }
        XCTAssertEqual(s.verify("000000", at: now), .inactive)  // 第 5 次錯：作廢
        XCTAssertEqual(s.verify("111111", at: now), .inactive)  // 作廢後就算對也不行
    }

    func testExpires() {
        let now = Date()
        var s = PairingSession(now: now, code: "222222")
        XCTAssertEqual(s.verify("222222", at: now.addingTimeInterval(PairingSession.lifetime + 1)), .inactive)
    }

    func testDeviceNames() {
        let iphone = "Mozilla/5.0 (iPhone; CPU iPhone OS 19_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/19.0 Mobile/15E148 Safari/604.1"
        XCTAssertEqual(PairedDevice.name(fromUserAgent: iphone, standalone: false), "iPhone · Safari")
        XCTAssertEqual(PairedDevice.name(fromUserAgent: iphone, standalone: true), "iPhone · 主畫面 App")
        let android = "Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0 Mobile Safari/537.36"
        XCTAssertEqual(PairedDevice.name(fromUserAgent: android, standalone: false), "Android · Chrome")
    }
}

final class RemoteTokenSetTests: XCTestCase {
    /// 多組配對碼都能用；從清單移除後，那組的請求立刻變 401。
    func testMultipleTokensAndRevoke() async throws {
        let server = HTTPServer(tokens: ["qr-token", "device-a"]) { _ in .json(["ok": "1"]) }
        let ready = expectation(description: "ready")
        nonisolated(unsafe) var port: UInt16 = 0
        server.onStateChange = { if case .ready(let p) = $0 { port = p; ready.fulfill() } }
        server.start(port: 0, loopbackOnly: true)
        await fulfillment(of: [ready], timeout: 5)
        defer { server.stop() }
        func status(_ token: String, path: String = "/api/state") async throws -> Int {
            let (_, r) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)\(path)?t=\(token)")!)
            return (r as? HTTPURLResponse)?.statusCode ?? 0
        }
        let a = try await status("qr-token"), b = try await status("device-a"), c = try await status("nope")
        XCTAssertEqual([a, b, c], [200, 200, 401])
        // 配對與首頁不需要配對碼
        let pairStatus = try await status("", path: "/api/pair")
        XCTAssertEqual(pairStatus, 200)
        server.setTokens(["qr-token"])
        try await Task.sleep(for: .milliseconds(100))
        let revoked = try await status("device-a")
        XCTAssertEqual(revoked, 401)
    }
}
