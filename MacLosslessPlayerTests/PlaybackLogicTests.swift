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

final class RecentSongsTests: XCTestCase {
    private func song(_ id: String, created: String?, disc: Int? = 1, track: Int?) -> Song {
        Song(
            id: id, title: id, album: nil, albumId: nil, artist: nil, artistId: nil, track: track, discNumber: disc,
            duration: nil, year: nil, suffix: nil, contentType: nil, bitRate: nil, size: nil, coverArt: nil, bitDepth: nil,
            samplingRate: nil, channelCount: nil, replayGain: nil, starred: nil, userRating: nil, created: created)
    }

    func testNewestFirstThenTrackOrder() {
        let older = [song("o2", created: "2025-01-01T10:00:00.1Z", track: 2), song("o1", created: "2025-01-01T10:00:00.9Z", track: 1)]
        let newer = [song("n1", created: "2025-03-26T22:26:49.31Z", track: 1), song("n2", created: "2025-03-26T22:26:49.35Z", track: 2)]
        let sorted = RecentSongsView.sortedByAdded(older + newer)
        XCTAssertEqual(sorted.map(\.id), ["n1", "n2", "o1", "o2"], "同一秒加入的（同一張專輯）依曲目順序，不被小數秒打亂")
    }

    func testMissingDateGoesLast() {
        let sorted = RecentSongsView.sortedByAdded([song("x", created: nil, track: 1), song("a", created: "2024-01-01T00:00:00Z", track: 1)])
        XCTAssertEqual(sorted.map(\.id), ["a", "x"])
    }
}

final class LyricsGroupingTests: XCTestCase {
    func testSameTimestampLinesFormOneGroup() {
        let lyrics = StructuredLyrics(
            lang: nil, synced: true, offset: nil,
            line: [
                .init(start: 1000, value: "낯선 이 거릴 건너면"), .init(start: 1000, value: "陌生的街道對面"),
                .init(start: 5000, value: "스쳐 가는 향기에"), .init(start: 5000, value: "感受掠過的香氣"),
            ])
        let t = LyricsTimeline(lyrics)
        XCTAssertEqual(t.groups.map(\.lines), [["낯선 이 거릴 건너면", "陌生的街道對面"], ["스쳐 가는 향기에", "感受掠過的香氣"]])
        XCTAssertEqual(t.index(at: 1.5), 0)
        XCTAssertEqual(t.index(at: 5.0), 1)
    }

    func testMergesTwoLanguagesByTimeKeepingOriginalFirst() {
        let original = StructuredLyrics(
            lang: "kor", synced: true, offset: nil, line: [.init(start: 0, value: "A"), .init(start: 3000, value: "B")])
        let translation = StructuredLyrics(
            lang: "zho", synced: true, offset: nil, line: [.init(start: 0, value: "甲"), .init(start: 3000, value: "乙")])
        let t = LyricsTimeline(LyricsTimeline.merged([original, translation])!)
        XCTAssertEqual(t.groups.map(\.lines), [["A", "甲"], ["B", "乙"]])
    }

    func testSingleSyncedLyricsUnchanged() {
        let one = StructuredLyrics(lang: nil, synced: true, offset: 200, line: [.init(start: 1000, value: "x")])
        XCTAssertEqual(LyricsTimeline.merged([one]), one)
    }
}

final class ArtistIndexingTests: XCTestCase {
    private func artist(_ name: String, sort: String? = nil) -> Artist {
        Artist(id: name, name: name, albumCount: nil, coverArt: nil, album: nil, sortName: sort)
    }

    func testSortTagWins() {
        XCTAssertEqual(ArtistIndexing.sortKey(name: "周杰倫", sortName: "Jay Chou"), "jay chou")
    }

    func testChineseFallsBackToPinyin() {
        XCTAssertEqual(ArtistIndexing.sortKey(name: "周杰倫", sortName: nil), "zhou jie lun")
        XCTAssertEqual(ArtistIndexing.letter(for: ArtistIndexing.sortKey(name: "蔡恩雨", sortName: nil)), "C")
    }

    func testJapaneseKanaToRomaji() {
        XCTAssertEqual(ArtistIndexing.letter(for: ArtistIndexing.sortKey(name: "あいみょん", sortName: nil)), "A")
    }

    func testNumbersAndSymbolsGoToHash() {
        XCTAssertEqual(ArtistIndexing.letter(for: ArtistIndexing.sortKey(name: "2 Mello", sortName: nil)), "#")
    }

    func testGenericGroupingUsesSortNameForSongs() {
        let songs = [("愛情轉移", nil), ("Bad Day", nil), ("The Show", "show, the")].map { title, sort -> Song in
            var s = Song(
                id: title, title: title, album: nil, albumId: nil, artist: nil, artistId: nil, track: nil, discNumber: nil,
                duration: nil, year: nil, suffix: nil, contentType: nil, bitRate: nil, size: nil, coverArt: nil,
                bitDepth: nil, samplingRate: nil, channelCount: nil, replayGain: nil, starred: nil, userRating: nil)
            s.sortName = sort
            return s
        }
        let groups = ArtistIndexing.grouped(songs, name: \.title, sortName: \.sortName)
        XCTAssertEqual(groups.map(\.letter), ["A", "B", "S"], "TITLESORT「show, the」讓 The Show 排在 S")
    }

    func testSectionsAreOrderedAndMixLanguagesByPinyin() {
        let sections = ArtistIndexing.sections([
            artist("周杰倫"), artist("Adele"), artist("蔡恩雨"), artist("Coldplay"), artist("5566"), artist("張學友"),
        ])
        XCTAssertEqual(sections.map(\.letter), ["A", "C", "Z", "#"])
        XCTAssertEqual(sections[1].artists.map(\.name), ["蔡恩雨", "Coldplay"], "cai en yu 排在 coldplay 前面")
        XCTAssertEqual(sections[2].artists.map(\.name), ["張學友", "周杰倫"], "zhang 在 zhou 前面")
    }
}
