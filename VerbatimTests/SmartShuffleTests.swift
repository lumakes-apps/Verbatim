import XCTest

@testable import Verbatim

/// docs/SHUFFLE.md「共同測試」1–6（Android 的 SmartShuffleTest.kt 是同一組）。亂數用固定種子，結果可以重現。
final class SmartShuffleTests: XCTestCase {
    /// SplitMix64：固定種子的亂數產生器。
    private struct SeededRandom: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private let now = Date(timeIntervalSince1970: 1_798_300_000)  // 2026-12-26

    private func song(_ id: String, artists: [String], album: String?, played: Date? = nil) -> Song {
        var song = Song(
            id: id, title: id, album: album, albumId: album, artist: artists.first, artistId: artists.first, track: nil,
            discNumber: nil, duration: 100, year: nil, suffix: "flac", contentType: nil, bitRate: nil, size: nil,
            coverArt: nil, bitDepth: nil, samplingRate: nil, channelCount: nil, replayGain: nil, starred: nil,
            userRating: nil)
        song.artists = artists.isEmpty ? nil : artists.map { ArtistRef(id: $0, name: $0) }
        song.played = played.map(Date.ISO8601FormatStyle(includingFractionalSeconds: true).format)
        return song
    }

    private func shuffle(_ songs: [Song], previous: Song? = nil, rng: inout SeededRandom) -> [Song] {
        SmartShuffle.shuffle(songs, previous: previous, now: now, using: &rng)
    }

    /// 相鄰（含 previous 和第一首）同藝人的次數。
    private func artistRepeats(_ list: [Song], previous: Song? = nil) -> Int {
        let all = (previous.map { [$0] } ?? []) + list
        return zip(all, all.dropFirst()).filter { !Set(SmartShuffle.artistKeys($0)).isDisjoint(with: SmartShuffle.artistKeys($1)) }.count
    }

    /// 給 n 首歌各指定一位藝人（0..<k），最多那位不超過 limit。
    private func artistAssignment(n: Int, k: Int, limit: Int, rng: inout SeededRandom) -> [Int] {
        while true {
            let picks = (0..<n).map { _ in Int.random(in: 0..<k, using: &rng) }
            let counts = Dictionary(grouping: picks, by: { $0 }).mapValues(\.count)
            if counts.values.max()! <= limit { return picks }
        }
    }

    // MARK: 1. 是原本那些歌

    func testKeepsSameSongs() {
        var rng = SeededRandom(state: 1)
        XCTAssertEqual(shuffle([], rng: &rng), [])
        let one = song("a", artists: ["x"], album: "p")
        XCTAssertEqual(shuffle([one], previous: one, rng: &rng).map(\.id), ["a"])
        let two = [song("a", artists: ["x"], album: "p"), song("b", artists: ["x"], album: "p")]
        XCTAssertEqual(shuffle(two, previous: two[0], rng: &rng).map(\.id).sorted(), ["a", "b"])

        for _ in 0..<1000 {
            let n = Int.random(in: 0...40, using: &rng)
            let songs = (0..<n).map { i -> Song in
                // ID 可能重複（同一首歌在清單出現兩次）；藝人可能有好幾位、可能沒有；專輯可能沒有
                let artists = (0..<Int.random(in: 0...2, using: &rng)).map { _ in "ar\(Int.random(in: 0..<5, using: &rng))" }
                let album = Bool.random(using: &rng) ? "al\(Int.random(in: 0..<6, using: &rng))" : nil
                let played = Bool.random(using: &rng) ? now.addingTimeInterval(-Double.random(in: 0..<30, using: &rng) * 86400) : nil
                return song("s\(Int.random(in: 0..<(i + 1), using: &rng))", artists: artists, album: album, played: played)
            }
            let previous = Bool.random(using: &rng) ? songs.randomElement(using: &rng) : nil
            let result = shuffle(songs, previous: previous, rng: &rng)
            XCTAssertEqual(result.map(\.id).sorted(), songs.map(\.id).sorted())
        }
    }

    // MARK: 2. 排得開就不相鄰（藝人）

    func testNoAdjacentArtistWhenPossible() {
        var rng = SeededRandom(state: 2)
        var repeats = 0
        for _ in 0..<3000 {
            let n = Int.random(in: 2...60, using: &rng)
            let k = Int.random(in: 2...8, using: &rng)
            let artists = artistAssignment(n: n, k: k, limit: (n + 1) / 2, rng: &rng)
            let songs = artists.enumerated().map { song("s\($0)", artists: ["a\($1)"], album: "al\($0)") }
            repeats += artistRepeats(shuffle(songs, rng: &rng))
        }
        XCTAssertEqual(repeats, 0)
    }

    // MARK: 3. 考慮 previous

    func testNoAdjacentArtistIncludingPrevious() {
        var rng = SeededRandom(state: 3)
        var repeats = 0
        for _ in 0..<3000 {
            let n = Int.random(in: 2...60, using: &rng)
            // 每位最多 ⌊n/2⌋ 首：n 是奇數時至少要 3 位藝人才排得下
            let k = Int.random(in: (n % 2 == 0 ? 2 : 3)...8, using: &rng)
            let artists = artistAssignment(n: n, k: k, limit: n / 2, rng: &rng)
            let songs = artists.enumerated().map { song("s\($0)", artists: ["a\($1)"], album: "al\($0)") }
            let previous = song("prev", artists: ["a\(Int.random(in: 0..<k, using: &rng))"], album: "al-prev")
            repeats += artistRepeats(shuffle(songs, previous: previous, rng: &rng), previous: previous)
        }
        XCTAssertEqual(repeats, 0)
    }

    // MARK: 4. 排得開就不相鄰（專輯）

    func testNoAdjacentAlbumWhenPossible() {
        var rng = SeededRandom(state: 4)
        var repeats = 0
        for _ in 0..<3000 {
            let n = Int.random(in: 2...60, using: &rng)
            let k = Int.random(in: 2...5, using: &rng)
            let albums = artistAssignment(n: n, k: k, limit: (n + 1) / 2, rng: &rng)
            let songs = albums.enumerated().map { song("s\($0)", artists: ["same"], album: "al\($1)") }
            let list = shuffle(songs, rng: &rng)
            repeats += zip(list, list.dropFirst()).filter { $0.albumId == $1.albumId }.count
        }
        XCTAssertEqual(repeats, 0)
    }

    // MARK: 5. 少重複

    func testRecentlyPlayedSongsMoveBack() {
        var rng = SeededRandom(state: 5)
        let songs = (0..<20).map { i in
            song("s\(i)", artists: ["a\(i)"], album: "al\(i)", played: i < 5 ? now.addingTimeInterval(-86400) : nil)
        }
        var total = 0
        for _ in 0..<1000 {
            total += shuffle(songs, rng: &rng).prefix(3).filter { $0.played != nil }.count
        }
        let average = Double(total) / 1000
        XCTAssertLessThan(average, 0.3, "前 3 首平均有 \(average) 首播過的歌（純隨機是 0.75）")
    }

    func testPenalty() {
        XCTAssertEqual(SmartShuffle.penalty(played: nil, now: now), 0)
        XCTAssertEqual(SmartShuffle.penalty(played: "not a date", now: now), 0)
        let sevenDays = now.addingTimeInterval(-7 * 86400)
        let withMillis = Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(sevenDays)
        XCTAssertEqual(SmartShuffle.penalty(played: withMillis, now: now), 0.5, accuracy: 0.001)
        XCTAssertEqual(SmartShuffle.penalty(played: sevenDays.ISO8601Format(), now: now), 0.5, accuracy: 0.001, "沒有毫秒也要能解析")
        XCTAssertEqual(SmartShuffle.penalty(played: now.addingTimeInterval(-30 * 86400).ISO8601Format(), now: now), 0)
        XCTAssertNotNil(SmartShuffle.parseDate("2026-12-23T17:32:00.552Z"), "Navidrome 實際回傳的格式")
    }

    func testDecodesPlayedAndArtistKeys() throws {
        let json = """
            {"subsonic-response":{"status":"ok","version":"1.16.1","song":{"id":"1","title":"t",
             "played":"2026-12-23T17:32:00.552Z","artistId":"ar1","artist":"A",
             "artists":[{"id":"ar1","name":"A"},{"id":"ar2","name":"B"}]}}}
            """
        let song = try XCTUnwrap(SubsonicResponse<Song>.decode(Data(json.utf8), bodyKey: "song").body)
        XCTAssertEqual(song.played, "2026-12-23T17:32:00.552Z")
        XCTAssertEqual(SmartShuffle.artistKeys(song), ["ar1", "ar2"], "有 artists 用全部的 ID")
        var noArtists = song
        noArtists.artists = nil
        XCTAssertEqual(SmartShuffle.artistKeys(noArtists), ["ar1"], "沒有 artists 用 artistId")
        let nameOnly = Song(
            id: "2", title: "t", album: nil, albumId: nil, artist: "  Some Artist ", artistId: nil, track: nil,
            discNumber: nil, duration: nil, year: nil, suffix: nil, contentType: nil, bitRate: nil, size: nil,
            coverArt: nil, bitDepth: nil, samplingRate: nil, channelCount: nil, replayGain: nil, starred: nil,
            userRating: nil)
        XCTAssertEqual(SmartShuffle.artistKeys(nameOnly), ["some artist"], "再沒有用名稱（去空白、小寫）")
    }

    // MARK: 6. 效能

    func testPerformanceManyArtistsAndAlbums() {
        // 3 位藝人、20 張專輯（每張專輯屬於一位藝人）
        let songs = (0..<5000).map { i in song("s\(i)", artists: ["a\(i % 20 % 3)"], album: "al\(i % 20)") }
        assertFast(songs)
    }

    func testPerformanceSingleAlbum() {
        let songs = (0..<5000).map { i in song("s\(i)", artists: ["a"], album: "al") }
        assertFast(songs)
    }

    private func assertFast(_ songs: [Song], file: StaticString = #filePath, line: UInt = #line) {
        var rng = SeededRandom(state: 6)
        let start = Date.now
        let result = shuffle(songs, rng: &rng)
        let elapsed = Date.now.timeIntervalSince(start)
        XCTAssertEqual(result.count, songs.count, file: file, line: line)
        XCTAssertLessThan(elapsed, 0.5, "5000 首花了 \(elapsed) 秒", file: file, line: line)
    }
}
