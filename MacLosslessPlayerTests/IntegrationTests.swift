import AudioCore
import XCTest

@testable import LosslessPlayer

/// 端到端：Navidrome 公開 demo 伺服器 → format=raw 下載 → PlaybackEngine 輸出到 BlackHole。
/// 需要網路與 BlackHole，預設跳過；執行方式：
///   TEST_RUNNER_LP_INTEGRATION=1 xcodebuild test -scheme MacLosslessPlayer -only-testing:MacLosslessPlayerTests/IntegrationTests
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
