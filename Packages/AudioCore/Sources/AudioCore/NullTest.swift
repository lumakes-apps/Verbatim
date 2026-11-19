/// 比對「解碼後送出的樣本」與「從 loopback 裝置錄回來的樣本」，判斷整條路徑是否 bit-perfect。
public enum NullTest {
    public struct Result: Equatable, Sendable {
        /// 錄音相對於來源的延遲（frame）；找不到對齊點為 nil。
        public var offset: Int?
        public var framesCompared: Int
        /// 錄音太短、比對不到的來源 frame 數。
        public var framesMissing: Int
        public var mismatchedSamples: Int
        /// 最大差值，以來源位元深度的 LSB 為單位。
        public var maxDiffLSB: Double
        public var firstMismatch: (channel: Int, frame: Int)?

        public var isBitPerfect: Bool { offset != nil && framesMissing == 0 && mismatchedSamples == 0 && framesCompared > 0 }

        public static func == (a: Result, b: Result) -> Bool {
            a.offset == b.offset && a.framesCompared == b.framesCompared && a.framesMissing == b.framesMissing
                && a.mismatchedSamples == b.mismatchedSamples && a.maxDiffLSB == b.maxDiffLSB
                && a.firstMismatch?.channel == b.firstMismatch?.channel && a.firstMismatch?.frame == b.firstMismatch?.frame
        }
    }

    /// 以「第一個非零 frame」對齊兩邊，然後逐樣本比對（完全相等才算過，不設容差）。
    public static func compare(
        reference: [UnsafePointer<Float>], referenceFrames: Int,
        captured: [UnsafePointer<Float>], capturedFrames: Int,
        bits: Int
    ) -> Result {
        let channels = min(reference.count, captured.count)
        guard channels > 0,
            let r0 = firstNonZero(reference, frames: referenceFrames, channels: channels),
            let c0 = firstNonZero(captured, frames: capturedFrames, channels: channels)
        else {
            return Result(
                offset: nil, framesCompared: 0, framesMissing: referenceFrames, mismatchedSamples: 0, maxDiffLSB: 0,
                firstMismatch: nil)
        }
        let offset = c0 - r0
        let lsb = Double(1 << max(bits - 1, 0))
        var compared = 0
        var missing = 0
        var mismatches = 0
        var maxDiff = 0.0
        var first: (Int, Int)?
        for f in 0..<referenceFrames {
            let cf = f + offset
            guard cf >= 0, cf < capturedFrames else {
                missing += 1
                continue
            }
            compared += 1
            for c in 0..<channels where reference[c][f] != captured[c][cf] {
                mismatches += 1
                maxDiff = max(maxDiff, abs(Double(reference[c][f]) - Double(captured[c][cf])) * lsb)
                if first == nil { first = (c, f) }
            }
        }
        return Result(
            offset: offset, framesCompared: compared, framesMissing: missing, mismatchedSamples: mismatches,
            maxDiffLSB: maxDiff, firstMismatch: first)
    }

    static func firstNonZero(_ data: [UnsafePointer<Float>], frames: Int, channels: Int) -> Int? {
        for f in 0..<frames {
            for c in 0..<channels where data[c][f] != 0 { return f }
        }
        return nil
    }
}
