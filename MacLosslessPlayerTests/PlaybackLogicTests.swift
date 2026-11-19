import XCTest

@testable import LosslessPlayer

final class LyricsTimelineTests: XCTestCase {
    private func synced(_ starts: [Int], offset: Int? = nil) -> StructuredLyrics {
        StructuredLyrics(
            lang: "zh", synced: true, offset: offset,
            line: starts.enumerated().map { .init(start: $1, value: "line\($0)") })
    }

    func testIndexAtTime() {
        let t = LyricsTimeline(synced([1000, 5000, 9000]))
        XCTAssertTrue(t.synced)
        XCTAssertNil(t.index(at: 0.5), "第一行還沒開始")
        XCTAssertEqual(t.index(at: 1.0), 0)
        XCTAssertEqual(t.index(at: 4.99), 0)
        XCTAssertEqual(t.index(at: 5.0), 1)
        XCTAssertEqual(t.index(at: 120), 2)
    }

    func testPositiveOffsetShowsLinesEarlier() {
        let t = LyricsTimeline(synced([1000, 5000], offset: 500))
        XCTAssertEqual(t.lines.map(\.time), [0.5, 4.5])
    }

    func testUnsortedInputIsSorted() {
        let t = LyricsTimeline(synced([5000, 1000]))
        XCTAssertEqual(t.lines.map(\.text), ["line1", "line0"])
    }

    func testUnsyncedLyricsHaveNoIndex() {
        let t = LyricsTimeline(StructuredLyrics(lang: nil, synced: false, offset: nil, line: [.init(start: nil, value: "a")]))
        XCTAssertFalse(t.synced)
        XCTAssertNil(t.index(at: 10))
    }

    func testDecodesOpenSubsonicLyrics() throws {
        let json = """
            {"subsonic-response":{"status":"ok","version":"1.16.1","openSubsonic":true,"lyricsList":{"structuredLyrics":[
            {"displayArtist":"IU","displayTitle":"Good Day","lang":"kor","offset":-100,"synced":true,
             "line":[{"start":0,"value":"어떡하죠"},{"start":2500,"value":"좋은 날"}]}]}}}
            """
        let list = try XCTUnwrap(SubsonicResponse<LyricsList>.decode(Data(json.utf8), bodyKey: "lyricsList").body)
        let t = LyricsTimeline(try XCTUnwrap(list.structuredLyrics?.first))
        XCTAssertEqual(t.lines.map(\.time), [0.1, 2.6], "負的 offset 代表歌詞延後")
    }
}

final class ScrobbleTrackerTests: XCTestCase {
    private func play(_ tracker: inout ScrobbleTracker, from: Double, to: Double, step: Double = 0.25) -> Int {
        var fired = 0
        var t = from
        while t <= to {
            if tracker.update(position: t, isPlaying: true) { fired += 1 }
            t += step
        }
        return fired
    }

    func testSubmitsOnceAfterHalf() {
        var tracker = ScrobbleTracker(songID: "s", duration: 200)
        XCTAssertEqual(play(&tracker, from: 0, to: 99), 0)
        XCTAssertEqual(play(&tracker, from: 99.25, to: 150), 1)
        XCTAssertEqual(play(&tracker, from: 150.25, to: 200), 0, "只送一次")
    }

    func testLongSongCapsAtFourMinutes() {
        let tracker = ScrobbleTracker(songID: "s", duration: 1200)
        XCTAssertEqual(tracker.threshold, 240)
    }

    func testSeekingDoesNotCount() {
        var tracker = ScrobbleTracker(songID: "s", duration: 200)
        _ = tracker.update(position: 0, isPlaying: true)
        XCTAssertFalse(tracker.update(position: 150, isPlaying: true), "直接跳到 150 秒不算聽過")
        XCTAssertEqual(tracker.listened, 0)
    }

    func testPausedTimeDoesNotCount() {
        var tracker = ScrobbleTracker(songID: "s", duration: 200)
        _ = tracker.update(position: 10, isPlaying: false)
        _ = tracker.update(position: 10.25, isPlaying: false)
        XCTAssertEqual(tracker.listened, 0)
    }

    func testShortSongsAreNeverSubmitted() {
        var tracker = ScrobbleTracker(songID: "s", duration: 20)
        XCTAssertEqual(play(&tracker, from: 0, to: 20), 0)
    }
}
