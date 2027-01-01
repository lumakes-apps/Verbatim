import AVFoundation
import AudioCore
import Observation
import XCTest

@testable import Verbatim

/// 裝置事件後的名稱更新、邊下載邊播時不預載下一首（docs/IOS-PLAN.md「實機問題：播放卡一下、裝置名稱沒更新」）。
@MainActor
final class PlayerEventsTests: XCTestCase {
    private func songs(_ n: Int) -> [Song] {
        (0..<n).map {
            Song(
                id: "s\($0)", title: "t\($0)", album: nil, albumId: nil, artist: nil, artistId: nil, track: nil,
                discNumber: nil, duration: 100, year: nil, suffix: "flac", contentType: nil, bitRate: nil, size: nil,
                coverArt: nil, bitDepth: nil, samplingRate: nil, channelCount: nil, replayGain: nil, starred: nil,
                userRating: nil)
        }
    }

    /// iOS 的 `AudioDevice.name` 每次向系統讀目前的路由；Mac 的名稱固定，所以把 player 記住的裝置換成另一台來模擬路由改名。
    func testDeviceEventRefreshesNameAndLostMessageUsesOldName() throws {
        let devices = try AudioDevice.outputDevices()
        let a = try XCTUnwrap(devices.first)
        let b = try XCTUnwrap(devices.first { $0.name != a.name }, "需要兩個名稱不同的輸出裝置")
        let p = PlayerController(device: a, hogMode: false)
        XCTAssertEqual(p.deviceName, a.name)

        // 名稱沒變：不重新指定，不會觸發重畫
        let reassigned = expectation(description: "deviceName 被重新指定")
        reassigned.isInverted = true
        withObservationTracking { _ = p.deviceName } onChange: { reassigned.fulfill() }
        p.handle(.propertiesChanged)
        wait(for: [reassigned], timeout: 0.1)

        // 路由因為其他原因變了（只更新訊號路徑的那種事件）：名稱也跟著換
        p.device = b
        p.handle(.propertiesChanged)
        XCTAssertEqual(p.deviceName, b.name)

        // 拔掉目前的裝置：訊息用拔掉前的名稱，名稱換成新的路由
        p.device = a
        p.handle(.deviceDied(a.id))
        XCTAssertEqual(p.status, .deviceLost("輸出裝置「\(b.name)」已中斷連線"))
        XCTAssertEqual(p.deviceName, a.name)
    }

    /// 目前這首還在邊下載邊播（transportPending）時不開始預載下一首；下載完成後（stream 會再呼叫一次）才開始。
    /// 預載一開始會先查本機下載（localLookup），用它判斷有沒有開始。
    func testPrefetchWaitsUntilCurrentDownloadFinishes() throws {
        let device = try XCTUnwrap(AudioDevice.defaultOutput() ?? AudioDevice.outputDevices().first)
        let root = FileManager.default.temporaryDirectory.appending(path: "lp-prefetch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let p = PlayerController(device: device, hogMode: false, cache: AudioCache(root: root))
        p.play(songs(3))  // 還沒有 source：只設定佇列，不會真的播
        var looked: [String] = []
        p.localLookup = { song, _ in
            looked.append(song.id)
            return nil
        }
        // 連不上的位址：預載開始後下載會馬上失敗，不會真的下載
        p.source = (
            SubsonicClient(
                credentials: SubsonicCredentials(
                    baseURL: URL(string: "http://127.0.0.1:9")!, username: "u", password: "p")),
            UUID()
        )

        p.transportPending = true
        p.prefetchNext()
        XCTAssertEqual(looked, [], "目前這首還在下載：不預載")

        p.transportPending = false
        p.prefetchNext()
        XCTAssertEqual(looked, ["s1"], "下載完成：預載下一首")
    }
}

extension PlayerEventsTests {
    private func outputPair() throws -> (OutputSettings, AudioDevice, AudioDevice) {
        let devices = try AudioDevice.outputDevices().filter(\.isAlive)
        guard let a = devices.first, let b = devices.first(where: { $0.id != a.id }) else {
            throw XCTSkip("需要兩個輸出裝置")
        }
        let suite = "VerbatimTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let output = OutputSettings(defaults: defaults)
        output.deviceUID = a.uid
        return (output, a, b)
    }

    func testDeviceListBeforeDisconnectPreservesPreferenceAndPosition() throws {
        let (output, dac, speaker) = try outputPair()
        let p = PlayerController(device: dac, hogMode: false)
        p.restore(songs(2), currentID: "s1", position: 32)
        output.updateDevices([speaker], systemDefault: speaker, player: p)
        XCTAssertEqual(p.device.id, speaker.id)
        XCTAssertEqual(p.status, .paused)
        XCTAssertEqual(output.deviceUID, dac.uid)
        XCTAssertEqual(output.selectedUID, "")
        XCTAssertEqual(output.deviceLabel, "系統預設（\(speaker.name)）")
        p.handle(.deviceDied(dac.id))
        XCTAssertEqual(p.status, .paused, "遲到的舊裝置事件不應中斷新裝置")
        output.updateDevices([speaker, dac], systemDefault: speaker, player: p)
        XCTAssertEqual(p.device.id, dac.id)
        XCTAssertEqual(output.deviceLabel, dac.name)
        XCTAssertEqual(p.status, .paused)
        XCTAssertEqual(p.current?.id, "s1")
        XCTAssertEqual(p.position, 32)
    }

    func testSystemDefaultChangesBeforeOldOutputDisappears() throws {
        let (output, old, new) = try outputPair()
        output.deviceUID = ""
        let p = PlayerController(device: old, hogMode: false)
        p.restore(songs(1), currentID: "s0", position: 7)
        output.updateDevices([old, new], systemDefault: new, player: p)
        XCTAssertEqual(p.status, .paused)
        XCTAssertEqual(p.device.id, new.id)
        p.handle(.deviceDied(old.id))
        XCTAssertEqual(p.status, .paused)
        XCTAssertEqual(p.position, 7)
    }

    func testDisconnectBeforeDefaultIsReadyAndManualOverride() throws {
        let (output, dac, speaker) = try outputPair()
        let p = PlayerController(device: dac, hogMode: false)
        p.onDeviceListChange = { [weak p] in
            output.updateDevices([speaker], systemDefault: dac, player: p)
        }
        p.handle(.deviceDied(dac.id))
        XCTAssertTrue(p.status.isDeviceFailure)
        XCTAssertNil(output.activeDevice)
        p.togglePlayPause()
        XCTAssertTrue(p.status.isDeviceFailure)
        output.updateDevices([speaker], systemDefault: speaker, player: p)
        XCTAssertEqual(p.status, .idle)
        XCTAssertEqual(p.device.id, speaker.id)
        output.deviceUID = speaker.uid
        output.updateDevices([speaker, dac], systemDefault: dac, player: p)
        XCTAssertEqual(p.device.id, speaker.id)
        XCTAssertEqual(output.selectedUID, speaker.uid)
        output.deviceUID = ""
        output.updateDevices([speaker, dac], systemDefault: dac, player: p, userInitiated: true)
        XCTAssertEqual(p.device.id, dac.id)
        XCTAssertEqual(output.selectedUID, "")
    }

    /// 用無聲檔在 BlackHole 驗證手動續播。其他裝置僅模擬拔除，不在其上開啟檔案。
    func testDisconnectDuringLoadAndResumeOnDefault() async throws {
        let (output, a, b) = try outputPair()
        guard let sink = try AudioDevice.findOutput("BlackHole") else { throw XCTSkip("需要 BlackHole") }
        let dac = a.id == sink.id ? b : a
        output.deviceUID = dac.uid
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let samples = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48000 * 6))
            samples.frameLength = samples.frameCapacity
            try file.write(from: samples)
        }
        let p = PlayerController(device: dac, hogMode: false)
        defer { p.shutdown() }
        p.localLookup = { _, _ in AudioCache.Entry(url: url, sizeMismatch: false) }
        p.source = (SubsonicClient(credentials: SubsonicCredentials(
            baseURL: URL(string: "http://127.0.0.1:9")!, username: "u", password: "p")), UUID())
        p.restore(songs(1), currentID: "s0", position: 2)
        p.togglePlayPause()
        XCTAssertEqual(p.status, .loading(progress: nil))
        p.onDeviceListChange = { [weak p] in
            output.updateDevices([sink], systemDefault: sink, player: p)
        }
        p.handle(.deviceDied(dac.id))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(p.status, .paused)
        XCTAssertEqual(p.position, 2)
        XCTAssertNil(p.track)
        XCTAssertEqual(p.device.id, sink.id)
        let playing = expectation(description: "從原位置續播")
        p.onTrackChange = { [weak p] in if p?.isPlaying == true { playing.fulfill() } }
        p.togglePlayPause()
        await fulfillment(of: [playing], timeout: 5)
        XCTAssertEqual(p.status, .playing)
        XCTAssertGreaterThanOrEqual(p.position, 2)
        p.onDeviceListChange = nil
        output.updateDevices([dac], systemDefault: dac, player: p)
        XCTAssertEqual(p.status, .paused, "正在播放的輸出消失時，即使指定裝置同時出現也要暫停")
        XCTAssertEqual(p.device.id, dac.id)
        XCTAssertGreaterThanOrEqual(p.position, 2)
    }
}
