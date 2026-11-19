import XCTest

@testable import LosslessPlayer

final class GainPolicyTests: XCTestCase {
    private func song(trackGain: Double? = -8, albumGain: Double? = -6, trackPeak: Double? = 0.9, albumPeak: Double? = 0.95)
        -> Song
    {
        Song(
            id: "s", title: "t", album: nil, albumId: nil, artist: nil, artistId: nil, track: nil, discNumber: nil,
            duration: nil, year: nil, suffix: "flac", contentType: nil, bitRate: nil, size: nil, coverArt: nil,
            bitDepth: 24, samplingRate: 96000, channelCount: 2,
            replayGain: ReplayGain(trackGain: trackGain, albumGain: albumGain, trackPeak: trackPeak, albumPeak: albumPeak),
            starred: nil, userRating: nil)
    }

    func testBitPerfectModeIgnoresEverything() {
        let d = GainPolicy.decide(song: song(), mode: .bitPerfect, replayGain: .album, preventClipping: true, volume: 0.3)
        XCTAssertEqual(d.linear, 1)
        XCTAssertTrue(d.steps.isEmpty)
    }

    func testAlbumGain() {
        let d = GainPolicy.decide(song: song(), mode: .normal, replayGain: .album, preventClipping: true, volume: 1)
        XCTAssertEqual(d.steps.map(\.decibels), [-6])
        XCTAssertEqual(d.linear, Float(pow(10, -6.0 / 20)), accuracy: 1e-6)
    }

    func testAlbumModeFallsBackToTrackGain() {
        let d = GainPolicy.decide(
            song: song(albumGain: 0), mode: .normal, replayGain: .album, preventClipping: false, volume: 1)
        XCTAssertEqual(d.steps.first?.reason, "ReplayGain（單曲）")
        XCTAssertEqual(d.steps.first?.decibels, -8)
    }

    func testPositiveGainIsLimitedByPeak() {
        // +6 dB 但峰值 0.9：最多只能 +0.915 dB
        let d = GainPolicy.decide(
            song: song(trackGain: 6, trackPeak: 0.9), mode: .normal, replayGain: .track, preventClipping: true, volume: 1)
        XCTAssertEqual(d.steps.first?.decibels ?? 0, -20 * log10(0.9), accuracy: 1e-9)
        XCTAssertTrue(d.steps.first?.reason.contains("防削波") ?? false)
    }

    func testNormalModeWithoutProcessingIsUnity() {
        let d = GainPolicy.decide(song: song(), mode: .normal, replayGain: .off, preventClipping: true, volume: 1)
        XCTAssertEqual(d, .unity, "一般模式但沒開任何處理：資料仍然原樣送出")
    }

    func testVolumeCurveAndMute() {
        let half = GainPolicy.decide(song: song(), mode: .normal, replayGain: .off, preventClipping: true, volume: 0.5)
        XCTAssertEqual(half.steps.first?.decibels ?? 0, 20 * log10(0.25), accuracy: 1e-9)
        let mute = GainPolicy.decide(song: song(), mode: .normal, replayGain: .off, preventClipping: true, volume: 0)
        XCTAssertLessThan(mute.linear, 1e-5)
    }
}
