import Foundation

/// 實測裝置「實際取用資料的速率」：定期記下 render callback 累計被要求的 frame 數與當時的時間，
/// 用一段時間的差值算出每秒幾個 frame。裝置時脈沒有跟著切換取樣率時（例如 DAC 卡在 48 kHz、資料是 44.1 kHz），
/// 這個數字會跟送出的取樣率不同，播放速度與音高也會跟著錯。
public struct OutputRateProbe: Sendable {
    /// 剛開始輸出時 AUHAL 會一次要求一批資料把 buffer 填滿，先丟掉這段時間的樣本。
    public static let warmUp: TimeInterval = 1
    /// 至少累積這麼長才給出結果；IO buffer 的量化誤差（約 512 frames）在 5 秒內小於 0.3%。
    public static let minimumSpan: TimeInterval = 5
    /// 只用最近這段時間的樣本，裝置中途變化時能反映出來。
    public static let window: TimeInterval = 10

    private var startTime: TimeInterval?
    private var samples: [(time: TimeInterval, frames: Int)] = []

    public init() {}

    /// time：單調遞增的秒數（例如 systemUptime）；frames：render callback 至今累計被要求的 frame 數。
    public mutating func add(time: TimeInterval, frames: Int) {
        if let last = samples.last, frames < last.frames || time <= last.time {
            // 計數器重來了（換了一首新的 render state）：重新量
            self = OutputRateProbe()
        }
        if startTime == nil { startTime = time }
        guard let start = startTime, time - start >= Self.warmUp else { return }
        samples.append((time, frames))
        samples.removeAll { time - $0.time > Self.window }
    }

    /// 每秒實際取用的 frame 數；累積不夠長時為 nil。
    public var measuredRate: Double? {
        guard let first = samples.first, let last = samples.last, last.time - first.time >= Self.minimumSpan else {
            return nil
        }
        return Double(last.frames - first.frames) / (last.time - first.time)
    }
}
