import AudioCore
import XCTest

@testable import Verbatim

/// 端到端：Navidrome 公開 demo 伺服器 → format=raw 下載 → PlaybackEngine 輸出到 BlackHole。
/// 需要網路與 BlackHole，預設跳過；執行方式：
///   TEST_RUNNER_LP_INTEGRATION=1 xcodebuild test -scheme Verbatim -only-testing:VerbatimTests/IntegrationTests
final class IntegrationTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LP_INTEGRATION"] == "1", "設定 LP_INTEGRATION=1 才執行")
    }

    func testDemoServerRawStreamPlaysThroughEngine() async throws {
        let client = SubsonicClient(
            credentials: SubsonicCredentials(
                baseURL: URL(string: "https://demo.navidrome.org")!, username: "demo", password: "demo"))
        let info = try await client.ping()
        XCTAssertEqual(info.type, "navidrome")

        let albums = try await client.albumList(.newest, size: 1)
        let album = try XCTUnwrap(albums.first)
        let songs = try await client.album(id: album.id).song ?? []
        let song = try XCTUnwrap(songs.first)

        let cacheRoot = FileManager.default.temporaryDirectory.appending(path: "lp-integration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cacheRoot) }
        let cache = AudioCache(root: cacheRoot)
        let serverID = UUID()
        let entry = try await cache.download(song, serverID: serverID, from: client.streamURL(songID: song.id)) { _ in }
        XCTAssertFalse(entry.sizeMismatch, "format=raw 下載的大小應該等於伺服器記錄的 size")
        let cached = await cache.cached(song, serverID: serverID)
        XCTAssertNotNil(cached)

        let device = try XCTUnwrap(try AudioDevice.findOutput("BlackHole"), "需要安裝 BlackHole 2ch")
        let engine = PlaybackEngine(device: device, hogMode: true)
        defer { engine.shutdown() }
        let track = try engine.load(url: entry.url)
        if let rate = song.samplingRate { XCTAssertEqual(track.sampleRate, Double(rate)) }
        XCTAssertEqual(engine.output?.nominalSampleRate, track.sampleRate, "裝置取樣率要跟著檔案")
        XCTAssertTrue(engine.output?.hoggedByMe ?? false)

        try engine.play()
        try await Task.sleep(for: .seconds(1))
        try engine.seek(toFrame: Int(track.sampleRate * 30))
        try await Task.sleep(for: .seconds(1))
        XCTAssertGreaterThan(engine.currentFrame, Int(track.sampleRate * 30.5))
        XCTAssertEqual(engine.underrunCount, 0)

        // 用實際讀回值建立的訊號路徑：BlackHole 是虛擬裝置、沒有處理，整條路徑應該是 bit-perfect（MP3 來源則是有損）
        engine.refreshOutput()
        let path = SignalPath.build(
            SignalPathInput(
                source: .init(title: song.title, track: track),
                transport: .init(rawRequested: true, sizeMatches: !entry.sizeMismatch, fromCache: false),
                gains: [], output: engine.output, deviceSideFormat: engine.deviceSideFormat, otherProcesses: [],
                device: .init(
                    name: device.name, transportType: device.transportType,
                    volumes: device.outputVolumes().map(\.scalar))))
        let expected: SignalQuality = track.isLossy ? .lowQuality : .bitPerfect
        XCTAssertEqual(SignalPath.overall(path), expected, path.flatMap(\.notes).joined(separator: "；"))

        // 暫停要釋放獨占（讓其他 APP 出聲），繼續播放要重新取得
        engine.pause()
        XCTAssertEqual(device.hogPID(), -1)
        try engine.play()
        XCTAssertEqual(device.hogPID(), getpid())
    }
}

@MainActor
final class DownloadIntegrationTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LP_INTEGRATION"] == "1", "設定 LP_INTEGRATION=1 才執行")
    }

    func testDownloadCollectionsShareFilesAndRemoveCleanly() async throws {
        let client = SubsonicClient(
            credentials: SubsonicCredentials(
                baseURL: URL(string: "https://demo.navidrome.org")!, username: "demo", password: "demo"))
        let albums = try await client.albumList(.newest, size: 1)
        let album = try await client.album(id: try XCTUnwrap(albums.first).id)
        let songs = Array((album.song ?? []).prefix(2))
        XCTAssertEqual(songs.count, 2)

        let root = FileManager.default.temporaryDirectory.appending(path: "lp-downloads-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DownloadStore(root: root)
        let server = UUID()
        let albumCollection = DownloadCollection.album(id: album.id, name: album.name)
        store.download(songs, as: albumCollection, coverArt: album.coverArt, client: client, serverID: server)
        try await waitUntil { store.progress[albumCollection.key] == nil }

        for song in songs { XCTAssertNotNil(store.localEntry(for: song, serverID: server)) }
        XCTAssertFalse(store.localEntry(for: songs[0], serverID: server)!.sizeMismatch)

        // 第一首同時屬於一個播放清單：移除專輯後它要留著，第二首要被刪掉
        let playlist = DownloadCollection.playlist(id: "p1", name: "測試")
        store.download([songs[0]], as: playlist, coverArt: nil, client: client, serverID: server)
        store.remove(try XCTUnwrap(store.collection(albumCollection, serverID: server)))
        XCTAssertNotNil(store.localEntry(for: songs[0], serverID: server))
        XCTAssertNil(store.localEntry(for: songs[1], serverID: server))

        // 重新開啟（重開 APP）：索引要還在
        let reopened = DownloadStore(root: root)
        XCTAssertNotNil(reopened.localEntry(for: songs[0], serverID: server))
        XCTAssertEqual(reopened.collections.count, 1)
    }

    func testCancelDownloadLeavesNothingBehind() async throws {
        let client = SubsonicClient(
            credentials: SubsonicCredentials(
                baseURL: URL(string: "https://demo.navidrome.org")!, username: "demo", password: "demo"))
        let albums = try await client.albumList(.newest, size: 1)
        let album = try await client.album(id: try XCTUnwrap(albums.first).id)
        let songs = Array((album.song ?? []).prefix(3))

        let root = FileManager.default.temporaryDirectory.appending(path: "lp-cancel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DownloadStore(root: root)
        let server = UUID()
        let collection = DownloadCollection.album(id: album.id, name: album.name)
        store.download(songs, as: collection, coverArt: nil, client: client, serverID: server)
        try await Task.sleep(for: .milliseconds(300))  // 第一首正在下載
        store.remove(try XCTUnwrap(store.collection(collection, serverID: server)))
        XCTAssertNil(store.progress[collection.key])
        try await Task.sleep(for: .seconds(3))  // 給被中斷的那首時間收尾

        for song in songs { XCTAssertNil(store.localEntry(for: song, serverID: server)) }
        XCTAssertTrue(store.collections.isEmpty)
        let audioFiles = (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { !$0.path.contains("/covers/") && $0.lastPathComponent != "index.json" && !$0.hasDirectoryPath }
        XCTAssertEqual(audioFiles.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }, [])
    }

    func testDownloadsRunInParallel() async throws {
        let client = SubsonicClient(
            credentials: SubsonicCredentials(
                baseURL: URL(string: "https://demo.navidrome.org")!, username: "demo", password: "demo"))
        let albums = try await client.albumList(.newest, size: 1)
        let album = try await client.album(id: try XCTUnwrap(albums.first).id)
        let songs = Array((album.song ?? []).prefix(4))
        XCTAssertEqual(songs.count, 4)

        let root = FileManager.default.temporaryDirectory.appending(path: "lp-parallel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DownloadStore(root: root)
        let saved = store.parallel
        defer { store.parallel = saved }  // 設定存在 UserDefaults，測完還原
        store.parallel = 3
        let server = UUID()
        let collection = DownloadCollection.album(id: album.id, name: album.name)
        store.download(songs, as: collection, coverArt: nil, client: client, serverID: server)
        // 進行中的進度是每首的加總：超過 1 首份，代表真的有好幾首同時在下載
        var peak = 0.0
        try await waitUntil {
            peak = max(peak, store.progress[collection.key]?.current ?? 0)
            return store.progress[collection.key] == nil
        }
        XCTAssertGreaterThan(peak, 1)
        for song in songs { XCTAssertNotNil(store.localEntry(for: song, serverID: server)) }
    }

    private func waitUntil(timeout: TimeInterval = 120, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { throw XCTSkip("下載逾時") }
            try await Task.sleep(for: .milliseconds(200))
        }
    }
}

final class StreamingIntegrationTests: XCTestCase {
    override func setUpWithError() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LP_INTEGRATION"] == "1", "設定 LP_INTEGRATION=1 才執行")
    }

    /// demo 伺服器 → StreamingDownload（邊下載邊播）→ 引擎輸出到 BlackHole；下載完成後存進快取。
    func testStreamWhileDownloading() async throws {
        let client = SubsonicClient(
            credentials: SubsonicCredentials(
                baseURL: URL(string: "https://demo.navidrome.org")!, username: "demo", password: "demo"))
        let albums = try await client.albumList(.newest, size: 1)
        let songs = try await client.album(id: try XCTUnwrap(albums.first).id).song ?? []
        let song = try XCTUnwrap(songs.first)

        let root = FileManager.default.temporaryDirectory.appending(path: "lp-stream-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = AudioCache(root: root)
        let server = UUID()
        let download = StreamingDownload(
            url: client.streamURL(songID: song.id), partURL: cache.partialURL(for: song, serverID: server),
            fallbackLength: song.size, onProgress: { _ in })
        let source = try await download.start()
        XCTAssertEqual(source.totalBytes, song.size, "Content-Length 應等於伺服器記錄的 size（format=raw 未轉碼）")

        let device = try XCTUnwrap(try AudioDevice.findOutput("BlackHole"))
        let engine = PlaybackEngine(device: device, hogMode: true)
        defer { engine.shutdown() }
        let started = Date()
        let track = try engine.load(progressive: source, typeHint: ProgressiveSource.typeHint(forSuffix: song.suffix))
        try engine.play()
        let startupDelay = Date().timeIntervalSince(started)
        try await Task.sleep(for: .seconds(2))
        XCTAssertGreaterThan(engine.currentFrame, Int(track.sampleRate))
        XCTAssertLessThan(startupDelay, 10)

        let size = try await download.completion()
        XCTAssertEqual(size, song.size)
        let entry = await cache.commitPartial(song, serverID: server, size: size)
        XCTAssertNotNil(entry)
        XCTAssertFalse(entry?.sizeMismatch ?? true)
        // 改名之後引擎仍在播（讀取端的檔案描述子不受影響）
        let before = engine.currentFrame
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertGreaterThan(engine.currentFrame, before)
        let cached = await cache.cached(song, serverID: server)
        XCTAssertNotNil(cached)
    }
}
