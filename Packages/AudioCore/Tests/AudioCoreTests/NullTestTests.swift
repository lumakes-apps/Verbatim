import CoreAudio
import XCTest

@testable import AudioCore

final class NullTestTests: XCTestCase {
    /// 把 [[Float]] 轉成 compare 需要的指標，在 body 內使用。
    private func withPointers<R>(_ data: [[Float]], _ body: ([UnsafePointer<Float>]) -> R) -> R {
        let buffers = data.map { ch -> UnsafeMutablePointer<Float> in
            let p = UnsafeMutablePointer<Float>.allocate(capacity: max(ch.count, 1))
            p.initialize(from: ch, count: ch.count)
            return p
        }
        defer { buffers.forEach { $0.deallocate() } }
        return body(buffers.map { UnsafePointer($0) })
    }

    private func compare(_ ref: [[Float]], _ cap: [[Float]], bits: Int = 16) -> NullTest.Result {
        withPointers(ref) { r in
            withPointers(cap) { c in
                NullTest.compare(
                    reference: r, referenceFrames: ref[0].count, captured: c, capturedFrames: cap[0].count, bits: bits)
            }
        }
    }

    func testIdenticalWithLatencyIsBitPerfect() {
        let ref: [[Float]] = [[0.5, -0.25, 0.125], [0.1, 0.2, 0.3]]
        let cap: [[Float]] = [[0, 0, 0.5, -0.25, 0.125, 0], [0, 0, 0.1, 0.2, 0.3, 0]]
        let result = compare(ref, cap)
        XCTAssertEqual(result.offset, 2)
        XCTAssertEqual(result.framesCompared, 3)
        XCTAssertTrue(result.isBitPerfect)
    }

    func testOneLSBDifferenceIsDetected() {
        let lsb: Float = 1.0 / 32768
        let ref: [[Float]] = [[0.5, 0.25, 0.125]]
        let cap: [[Float]] = [[0.5, 0.25 + lsb, 0.125]]
        let result = compare(ref, cap, bits: 16)
        XCTAssertFalse(result.isBitPerfect)
        XCTAssertEqual(result.mismatchedSamples, 1)
        XCTAssertEqual(result.maxDiffLSB, 1, accuracy: 1e-9)
        XCTAssertEqual(result.firstMismatch?.frame, 1)
    }

    func testTruncatedCaptureIsNotBitPerfect() {
        let ref: [[Float]] = [[0.5, 0.25, 0.125]]
        let cap: [[Float]] = [[0, 0.5, 0.25]]
        let result = compare(ref, cap)
        XCTAssertEqual(result.framesMissing, 1)
        XCTAssertFalse(result.isBitPerfect)
    }

    func testSilentCaptureHasNoAlignment() {
        let result = compare([[0.5]], [[0, 0]])
        XCTAssertNil(result.offset)
        XCTAssertFalse(result.isBitPerfect)
    }

    func testLosslessCapacity() {
        var f = DecodedAudio.clientFormat(sampleRate: 96000, channels: 2)
        XCTAssertEqual(losslessCapacityBits(f), 24)
        f.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked
        f.mBitsPerChannel = 16
        XCTAssertEqual(losslessCapacityBits(f), 16)
    }
}
