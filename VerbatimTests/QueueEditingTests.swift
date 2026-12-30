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

    /// 共同測試 9：隨機關著時點第 5 首，播完 5、正在播 6 時打開：前面沒播過的 1～4 也洗進去。
    func testShuffleOnIncludesEarlierUnplayedSongs() throws {
        let p = try player(queue: 10, current: 4)
        p.next()
        p.setShuffle(true)
        XCTAssertTrue(p.shuffle)
        XCTAssertEqual(ids(p.queue.prefix(2)), ["s4", "s5"], "播過的排在前面，上一首回得去")
        XCTAssertEqual(p.currentIndex, 1)
        XCTAssertEqual(ids(p.upcoming).sorted(), ["s0", "s1", "s2", "s3", "s6", "s7", "s8", "s9"])
    }

    /// 共同測試 7（例子那張表）：隨機播完兩首、正在播第三首時關掉：照原順序從下一首繞一圈，補上沒播過的；
    /// 再播一首後打開：只洗還沒播過的。
    func testShuffleOffWrapsAroundAndOnShufflesOnlyUnplayed() throws {
        let list = songs(10)
        let p = try player(queue: 1, current: 0)
        p.playShuffled(list)
        p.next()
        p.next()
        let heard = ids(p.queue.prefix(3))
        let k = Int(heard[2].dropFirst())!
        let rotation = (1..<10).map { "s\((k + $0) % 10)" }.filter { !heard.contains($0) }
        p.setShuffle(false)
        XCTAssertEqual(ids(p.queue), heard + rotation, "播過的＋目前這首＋原順序繞一圈的")
        XCTAssertEqual(p.currentIndex, 2)
        XCTAssertEqual(p.upcoming.count, 7)
        p.next()
        p.setShuffle(true)
        XCTAssertEqual(ids(p.queue.prefix(4)), heard + [rotation[0]])
        XCTAssertEqual(p.currentIndex, 3)
        XCTAssertEqual(ids(p.upcoming).sorted(), rotation.dropFirst().sorted())
    }

    /// 共同測試 8：開關隨機很多次也不會少歌、不會重播；全部播完時每首剛好播過一次。
    func testTogglingShuffleNeverDropsOrRepeatsSongs() throws {
        let list = songs(12)
        let all = Set(ids(list))
        for _ in 0..<30 {
            let p = try player(queue: 1, current: 0)
            p.play(list, startAt: Int.random(in: 0..<12))
            var heard = [try XCTUnwrap(p.current?.id)]
            for _ in 0..<20 {
                p.setShuffle(!p.shuffle)
                let i = try XCTUnwrap(p.currentIndex)
                XCTAssertEqual(ids(p.queue).sorted(), ids(list).sorted(), "佇列一首都不少")
                XCTAssertEqual(Set(ids(p.queue[...i])), Set(heard), "前面都是播過的")
                XCTAssertEqual(Set(ids(p.upcoming)), all.subtracting(heard), "接下來都是沒播過的")
                for _ in 0..<Int.random(in: 0...2) where !p.upcoming.isEmpty {
                    p.next()
                    heard.append(try XCTUnwrap(p.current?.id))
                }
            }
            while !p.upcoming.isEmpty {
                p.next()
                heard.append(try XCTUnwrap(p.current?.id))
            }
            XCTAssertEqual(heard.sorted(), ids(list).sorted(), "每首剛好播一次")
        }
    }

    /// 共同測試 10：按上一首回去再打開，排在後面但播過的歌移到前面。
    func testShuffleOnAfterGoingBackMovesPlayedToHistory() throws {
        let p = try player(queue: 10, current: 0)
        p.next()
        p.next()
        p.previous()
        XCTAssertEqual(p.current?.id, "s1")
        p.setShuffle(true)
        XCTAssertEqual(ids(p.queue.prefix(3)), ["s0", "s2", "s1"])
        XCTAssertEqual(p.currentIndex, 2)
        XCTAssertEqual(ids(p.upcoming).sorted(), (3..<10).map { "s\($0)" })
    }

    /// 共同測試 11：「接下來」清單點歌：直接跳過去，中間滑過的歌算播過，開關隨機都不會再排進接下來。
    func testTapInUpNextSkipsSongsBetween() throws {
        for shuffleOn in [false, true] {
            let p = try player(queue: 6, current: 0)
            p.setShuffle(shuffleOn)
            let before = ids(p.queue)  // 隨機開著時是 s0＋打亂的 s1～s5
            p.playFromQueue(at: 3)
            XCTAssertEqual(p.current?.id, before[3])
            XCTAssertEqual(ids(p.queue), before, "佇列不動")
            XCTAssertEqual(ids(p.upcoming), Array(before[4...]))
            p.previous()
            XCTAssertEqual(p.current?.id, before[2], "上一首回得到跳過的歌")
            p.next()
            // 切換隨機（關著的切兩次）：跳過的歌留在前面，不會再排進接下來
            p.setShuffle(!shuffleOn)
            if !shuffleOn { p.setShuffle(false) }
            XCTAssertEqual(p.current?.id, before[3])
            XCTAssertEqual(ids(p.queue.prefix(3)), Array(before[..<3]))
            XCTAssertEqual(ids(p.upcoming).sorted(), before[4...].sorted(), "跳過的算播過")
        }
    }

    /// 共同測試 12：同一首歌出現兩次，播了一份還有一份要播。
    func testDuplicateSongCountsCopies() throws {
        let a = songs(1, prefix: "a")[0]
        let b = songs(1, prefix: "b")[0]
        let p = try player(queue: 1, current: 0)
        p.play([a, b, a], startAt: 0)
        p.setShuffle(true)
        XCTAssertEqual(p.currentIndex, 0)
        XCTAssertEqual(ids(p.upcoming).sorted(), ["a0", "b0"])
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

    /// 關掉再打開隨機後（原順序變成從某首繞一圈的），點清單頁的歌還是算同一份清單：不重洗、播過的留著。
    func testTapSameListAfterTogglingKeepsRound() throws {
        let list = songs(10)
        let p = try player(queue: 1, current: 0)
        p.playShuffled(list)
        p.next()
        p.setShuffle(false)
        p.setShuffle(true)
        let history = ids(p.queue.prefix(2))
        let target = try XCTUnwrap(p.upcoming.last)
        p.play(list, startAt: Int(target.id.dropFirst())!)
        XCTAssertTrue(p.shuffle)
        XCTAssertEqual(ids(p.queue.prefix(3)), history + [target.id], "播過的留著，點的那首接在目前這首後面")
        XCTAssertEqual(p.currentIndex, 2)
        XCTAssertEqual(p.queue.count, 10)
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
        XCTAssertEqual(ids(p.queue), ["o3", "o4", "o5", "o6", "o7", "o0", "o1", "o2"], "從點的那首往下繞一圈")
        XCTAssertEqual(p.currentIndex, 0)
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
        let first = try XCTUnwrap(p.current?.id)
        let k = Int(first.dropFirst())!
        p.setShuffle(false)
        XCTAssertEqual(ids(p.queue), (0..<8).map { "s\((k + $0) % 8)" }, "新一輪播過的紀錄清空，原順序不變")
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
        XCTAssertEqual(ids(p.queue), ["s2", "x0", "s3", "s5", "y0", "s0", "s1"])
        XCTAssertEqual(p.currentIndex, 0)
    }

    /// 拖曳排序只改佇列；清除接下來後原順序 = 目前的佇列。
    func testMoveAndClearWithShuffle() throws {
        let p = try player(queue: 6, current: 2)
        p.setShuffle(true)
        p.moveUpcoming(from: [2], to: 0)
        p.setShuffle(false)
        XCTAssertEqual(ids(p.queue), ["s2", "s3", "s4", "s5", "s0", "s1"], "拖曳不改原順序")

        p.setShuffle(true)
        p.next()
        let current = try XCTUnwrap(p.current?.id)
        p.clearUpcoming()
        p.setShuffle(false)
        XCTAssertEqual(ids(p.queue), ["s2", current], "清除的歌關掉隨機時不會再冒出來")
        XCTAssertEqual(p.currentIndex, 1)
    }

    func testRestoreTurnsShuffleOff() throws {
        let device = try XCTUnwrap(AudioDevice.defaultOutput() ?? AudioDevice.outputDevices().first)
        let p = PlayerController(device: device, hogMode: false)
        p.setShuffle(true)
        p.restore(songs(4), currentID: "s1", position: 0)
        XCTAssertFalse(p.shuffle, "伺服器還原的佇列是關著隨機的")
        XCTAssertEqual(p.currentIndex, 1)
        p.setShuffle(true)
        XCTAssertEqual(ids(p.queue.prefix(2)), ["s0", "s1"], "還原時目前這首和前面的算播過")
        XCTAssertEqual(ids(p.upcoming).sorted(), ["s2", "s3"])
    }
}
