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
        p.handle(.deviceDied)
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
