import XCTest

@testable import AudioCore

final class RingBufferTests: XCTestCase {
    func testWriteThenReadAcrossWrapAround() {
        let ring = FloatRingBuffer(capacity: 8)
        var out = [Float](repeating: 0, count: 8)

        XCTAssertEqual(ring.write([1, 2, 3, 4, 5, 6], count: 6), 6)
        XCTAssertEqual(out.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: 4) }, 4)
        XCTAssertEqual(Array(out[0..<4]), [1, 2, 3, 4])

        // 寫入 5 個：跨過尾端繞回開頭
        XCTAssertEqual(ring.write([7, 8, 9, 10, 11], count: 5), 5)
        XCTAssertEqual(ring.availableToRead, 7)
        XCTAssertEqual(out.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: 8) }, 7)
        XCTAssertEqual(Array(out[0..<7]), [5, 6, 7, 8, 9, 10, 11])
    }

    func testWriteStopsWhenFull() {
        let ring = FloatRingBuffer(capacity: 4)
        XCTAssertEqual(ring.write([1, 2, 3, 4, 5, 6], count: 6), 4)
        XCTAssertEqual(ring.availableToWrite, 0)
        XCTAssertEqual(ring.write([9], count: 1), 0)
    }

    func testResetEmptiesBuffer() {
        let ring = FloatRingBuffer(capacity: 4)
        ring.write([1, 2], count: 2)
        ring.reset()
        XCTAssertEqual(ring.availableToRead, 0)
        XCTAssertEqual(ring.availableToWrite, 4)
    }

    func testConcurrentProducerConsumerPreservesOrder() {
        let ring = FloatRingBuffer(capacity: 1024)
        let total = 200_000
        let producer = Thread {
            var next: Float = 0
            var chunk = [Float](repeating: 0, count: 97)
            while next < Float(total) {
                let n = min(chunk.count, total - Int(next))
                for i in 0..<n { chunk[i] = next + Float(i) }
                var written = 0
                while written < n {
                    written += chunk.withUnsafeBufferPointer {
                        ring.write($0.baseAddress! + written, count: n - written)
                    }
                }
                next += Float(n)
            }
        }
        producer.start()

        var expected: Float = 0
        var buffer = [Float](repeating: 0, count: 61)
        var ok = true
        while expected < Float(total) {
            let n = buffer.withUnsafeMutableBufferPointer { ring.read(into: $0.baseAddress!, count: $0.count) }
            for i in 0..<n where buffer[i] != expected + Float(i) { ok = false }
            expected += Float(n)
        }
        XCTAssertTrue(ok)
    }
}
