import AudioToolbox
import XCTest

@testable import AudioCore

/// 固定輸出取樣率：解碼時由 ExtAudioFile 重新取樣。
final class ResamplingTests: XCTestCase {
    private func testFile(_ name: String) throws -> URL {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "testdata/\(name)")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "缺少測試檔，先執行 scripts/make-test-files.sh")
        return url
    }

    /// 讀完剩下的所有 frame（以送出的取樣率計）。
    private func readAll(_ track: OpenedTrack) -> Int {
        let channels = track.format.channelCount
        let chunk = 4096
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: chunk * channels)
        defer { buffer.deallocate() }
        var list = AudioBufferList(
            mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: 0, mData: buffer))
        var total = 0
        while true {
            list.mBuffers.mDataByteSize = UInt32(chunk * channels * 4)
            var frames = UInt32(chunk)
            guard ExtAudioFileRead(track.ext, &frames, &list) == noErr, frames > 0 else { break }
            total += Int(frames)
        }
        return total
    }

    func testFollowFileRateDoesNotResample() throws {
        let track = try OpenedTrack.open(url: testFile("sine_16_44100.flac"))
        XCTAssertFalse(track.isResampling)
        XCTAssertEqual(track.playbackRate, 44100)
        XCTAssertEqual(readAll(track), track.format.frameCount)
    }

    func testResampleTo48kProducesProportionalFrames() throws {
        let track = try OpenedTrack.open(url: testFile("sine_16_44100.flac"), outputRate: 48000)
        XCTAssertTrue(track.isResampling)
        XCTAssertEqual(track.playbackRate, 48000)
        XCTAssertEqual(track.format.sampleRate, 44100)  // 檔案資訊不變
        let expected = Double(track.format.frameCount) * 48000 / 44100
        XCTAssertEqual(Double(readAll(track)), expected, accuracy: expected * 0.001)
    }

    /// ExtAudioFileSeek 的單位是「檔案的 frame」：引擎的 seek 依此換算播放位置。
    func testSeekIsInFileFrames() throws {
        let track = try OpenedTrack.open(url: testFile("sine_16_44100.flac"), outputRate: 48000)
        let seekTo = 44100 * 2  // 檔案的第 2 秒
        XCTAssertEqual(ExtAudioFileSeek(track.ext, Int64(seekTo)), noErr)
        let remaining = Double(readAll(track))
        let expectedIfFileFrames = Double(track.format.frameCount - seekTo) * 48000 / 44100
        XCTAssertEqual(remaining, expectedIfFileFrames, accuracy: 48000 * 0.01)
    }
}
