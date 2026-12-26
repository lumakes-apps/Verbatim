import AudioCore
import XCTest

@testable import Verbatim

@MainActor
final class QueueEditingTests: XCTestCase {
    private func songs(_ n: Int, prefix: String = "s", artist: (Int) -> String? = { _ in nil }) -> [Song] {
        (0..<n).map {
            Song(
                id: "\(prefix)\($0)", title: "t\($0)", album: nil, albumId: nil, artist: artist($0), artistId: artist($0),
                track: nil, discNumber: nil, duration: 100, year: nil, suffix: "flac", contentType: nil, bitRate: nil,
                size: nil, coverArt: nil, bitDepth: nil, samplingRate: nil, channelCount: nil, replayGain: nil,
                starred: nil, userRating: nil)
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

    func testClearKeepsHistoryAndCurrent() throws {
        let p = try player(queue: 6, current: 2)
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

    // MARK: 隨機模式（docs/SHUFFLE.md「播放器怎麼用它」）

    private func ids(_ songs: some Collection<Song>) -> [String] { songs.map(\.id) }

    func testShuffleOnKeepsHistoryAndOffRestoresOrder() throws {
        let p = try player(queue: 8, current: 2)
        p.setShuffle(true)
        XCTAssertTrue(p.shuffle)
        XCTAssertEqual(ids(p.queue.prefix(3)), ["s0", "s1", "s2"], "目前這首和之前的不動")
        XCTAssertEqual(p.currentIndex, 2)
        XCTAssertEqual(Set(ids(p.upcoming)), Set((3..<8).map { "s\($0)" }))
        p.next()
        let current = try XCTUnwrap(p.current?.id)
        p.setShuffle(false)
        XCTAssertFalse(p.shuffle)
        XCTAssertEqual(ids(p.queue), (0..<8).map { "s\($0)" }, "關掉回原順序")
        XCTAssertEqual(p.current?.id, current, "從目前這首在原順序的位置接著播")
        XCTAssertEqual(p.currentIndex, Int(current.dropFirst()))
    }

    func testPlayButtonsSetShuffle() throws {
        let p = try player(queue: 3, current: 0)
        p.playShuffled(songs(6))
        XCTAssertTrue(p.shuffle)
        XCTAssertEqual(p.currentIndex, 0)
        XCTAssertEqual(ids(p.queue).sorted(), (0..<6).map { "s\($0)" })
        p.playInOrder(songs(6))
        XCTAssertFalse(p.shuffle, "「播放」鈕關掉隨機")
        XCTAssertEqual(ids(p.queue), (0..<6).map { "s\($0)" })
        XCTAssertEqual(p.currentIndex, 0)
    }

    /// 隨機開著、點同一份清單的歌：那首移到目前這首後面立刻播，其他歌的打亂順序不變。
    func testTapSameListMovesSongNext() throws {
        let list = songs(10)
        let p = try player(queue: 1, current: 0)
        p.playShuffled(list)
        p.next()  // 目前是第 2 首，第 1 首成為聽過的
        let before = p.queue
        // 接下來的歌
        let upcoming = before[5]
        p.play(list, startAt: Int(upcoming.id.dropFirst())!)
        XCTAssertTrue(p.shuffle, "點歌不關隨機")
        XCTAssertEqual(p.currentIndex, 2)
        XCTAssertEqual(p.current?.id, upcoming.id)
        XCTAssertEqual(ids(p.queue.filter { $0.id != upcoming.id }), ids(before.filter { $0.id != upcoming.id }))
        // 聽過的歌
        let played = p.queue[0]
        let snapshot = p.queue
        p.play(list, startAt: Int(played.id.dropFirst())!)
        XCTAssertEqual(p.currentIndex, 2, "聽過的那首拿掉後，目前這首往前一格，點的那首接在後面")
        XCTAssertEqual(p.current?.id, played.id)
        XCTAssertEqual(ids(p.queue.filter { $0.id != played.id }), ids(snapshot.filter { $0.id != played.id }))
    }

    /// 隨機開著、點別的清單：點的那首先播，其他歌打亂接在後面；關掉隨機回到新清單的順序。
    func testTapOtherListShufflesRest() throws {
        let p = try player(queue: 1, current: 0)
        p.playShuffled(songs(5))
        let other = songs(8, prefix: "o")
        p.play(other, startAt: 3)
        XCTAssertTrue(p.shuffle)
        XCTAssertEqual(p.currentIndex, 0)
        XCTAssertEqual(p.current?.id, "o3")
        XCTAssertEqual(ids(p.queue).sorted(), ids(other).sorted())
        p.setShuffle(false)
        XCTAssertEqual(ids(p.queue), ids(other))
        XCTAssertEqual(p.currentIndex, 3)
    }

    func testTapWithShuffleOffPlaysInOrder() throws {
        let p = try player(queue: 1, current: 0)
        p.play(songs(5), startAt: 2)
        XCTAssertFalse(p.shuffle)
        XCTAssertEqual(ids(p.queue), (0..<5).map { "s\($0)" })
        XCTAssertEqual(p.currentIndex, 2)
    }

    /// 重複全部＋隨機：每一輪重新打亂，新一輪的第一首避開上一輪最後一首的藝人；原順序不變。
    func testRepeatAllWithShuffleReshufflesEachRound() throws {
        let list = songs(8) { $0 % 2 == 0 ? "A" : "B" }
        let p = try player(queue: 1, current: 0)
        p.playShuffled(list)
        p.cycleRepeat()
        XCTAssertEqual(p.repeatMode, .all)
        var orders: Set<[String]> = [ids(p.queue)]
        for _ in 0..<5 {
            p.jump(to: p.queue.count - 1)
            let last = try XCTUnwrap(p.current)
            p.next()
            XCTAssertEqual(p.currentIndex, 0)
            XCTAssertEqual(ids(p.queue).sorted(), ids(list).sorted())
            XCTAssertNotEqual(p.current?.artistId, last.artistId, "新一輪的第一首避開上一輪最後一首的藝人")
            orders.insert(ids(p.queue))
        }
        XCTAssertGreaterThan(orders.count, 1, "每一輪重新打亂")
        p.setShuffle(false)
        XCTAssertEqual(ids(p.queue), ids(list), "原順序不變")
    }

    /// 下一首播放一定是下一首，原順序也插在目前這首後面；加到佇列兩邊都加在最後；移除兩邊都移除。
    func testPlayNextEnqueueRemoveWithShuffle() throws {
        let p = try player(queue: 6, current: 2)
        p.setShuffle(true)
        let x = songs(1, prefix: "x")
        let y = songs(1, prefix: "y")
        p.insertNext(x)
        XCTAssertEqual(p.upcoming.first?.id, "x0")
        p.enqueue(y)
        XCTAssertEqual(p.queue.last?.id, "y0")
        let removed = try XCTUnwrap(ids(p.upcoming).firstIndex(of: "s4"))
        p.removeUpcoming(at: [removed])
        XCTAssertFalse(ids(p.queue).contains("s4"))
        p.setShuffle(false)
        XCTAssertEqual(ids(p.queue), ["s0", "s1", "s2", "x0", "s3", "s5", "y0"])
        XCTAssertEqual(p.currentIndex, 2)
    }

    /// 拖曳排序只改佇列；清除接下來後原順序 = 目前的佇列。
    func testMoveAndClearWithShuffle() throws {
        let p = try player(queue: 6, current: 2)
        p.setShuffle(true)
        p.moveUpcoming(from: [2], to: 0)
        p.setShuffle(false)
        XCTAssertEqual(ids(p.queue), (0..<6).map { "s\($0)" }, "拖曳不改原順序")

        p.setShuffle(true)
        p.next()
        let current = try XCTUnwrap(p.current?.id)
        p.clearUpcoming()
        p.setShuffle(false)
        XCTAssertEqual(ids(p.queue), ["s0", "s1", "s2", current], "清除的歌關掉隨機時不會再冒出來")
        XCTAssertEqual(p.currentIndex, 3)
    }

    func testRestoreTurnsShuffleOff() throws {
        let device = try XCTUnwrap(AudioDevice.defaultOutput() ?? AudioDevice.outputDevices().first)
        let p = PlayerController(device: device, hogMode: false)
        p.setShuffle(true)
        p.restore(songs(4), currentID: "s1", position: 0)
        XCTAssertFalse(p.shuffle, "伺服器還原的佇列是關著隨機的")
        XCTAssertEqual(p.currentIndex, 1)
    }
}
