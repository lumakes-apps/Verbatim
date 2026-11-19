import AudioCore
import XCTest

@testable import LosslessPlayer

@MainActor
final class QueueEditingTests: XCTestCase {
    private func songs(_ n: Int) -> [Song] {
        (0..<n).map {
            Song(
                id: "s\($0)", title: "t\($0)", album: nil, albumId: nil, artist: nil, artistId: nil, track: nil,
                discNumber: nil, duration: 100, year: nil, suffix: "flac", contentType: nil, bitRate: nil, size: nil,
                coverArt: nil, bitDepth: nil, samplingRate: nil, channelCount: nil, replayGain: nil, starred: nil,
                userRating: nil)
        }
    }

    /// 沒有設定伺服器（source）時 play 只會設定佇列、不會真的下載播放，適合測佇列邏輯。
    private func player(queue n: Int, current: Int) throws -> PlayerController {
        let device = try XCTUnwrap(AudioDevice.defaultOutput() ?? AudioDevice.outputDevices().first)
        let p = PlayerController(device: device, hogMode: false)
        p.play(songs(n), startAt: current)
        return p
    }

    func testMoveAndRemoveOnlyTouchUpcoming() throws {
        let p = try player(queue: 5, current: 1)
        p.moveUpcoming(from: [2], to: 0)  // upcoming: s2 s3 s4 → s4 s2 s3
        XCTAssertEqual(p.queue.map(\.id), ["s0", "s1", "s4", "s2", "s3"])
        XCTAssertEqual(p.current?.id, "s1", "目前曲目不受影響")
        p.removeUpcoming(at: [1])
        XCTAssertEqual(p.queue.map(\.id), ["s0", "s1", "s4", "s3"])
        XCTAssertEqual(p.upcoming.map(\.id), ["s4", "s3"])
    }

    func testClearAndShuffleKeepHistoryAndCurrent() throws {
        let p = try player(queue: 6, current: 2)
        p.shuffleUpcoming()
        XCTAssertEqual(Array(p.queue.prefix(3)).map(\.id), ["s0", "s1", "s2"])
        XCTAssertEqual(Set(p.upcoming.map(\.id)), ["s3", "s4", "s5"])
        p.clearUpcoming()
        XCTAssertEqual(p.queue.map(\.id), ["s0", "s1", "s2"])
        XCTAssertTrue(p.upcoming.isEmpty)
    }

    func testRepeatAllWrapsToStart() throws {
        let p = try player(queue: 3, current: 2)
        p.cycleRepeat()
        XCTAssertEqual(p.repeatMode, .all)
        p.next()
        XCTAssertEqual(p.currentIndex, 0)
        p.cycleRepeat()
        p.cycleRepeat()
        XCTAssertEqual(p.repeatMode, .off)
    }
}
