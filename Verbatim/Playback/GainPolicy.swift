import AudioCore
import Foundation

enum OutputMode: String, CaseIterable, Identifiable, Sendable {
    /// 不做任何軟體處理：增益固定 1.0，音量請用 DAC 調整。
    case bitPerfect
    /// 允許 ReplayGain 與軟體音量。
    case normal

    var id: String { rawValue }
    var title: String {
        switch self {
        case .bitPerfect: "Bit-perfect"
        case .normal: "一般"
        }
    }
}

enum ReplayGainMode: String, CaseIterable, Identifiable, Sendable {
    case off, track, album

    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: "關閉"
        case .track: "單曲"
        case .album: "專輯"
        }
    }
}

/// 依設定算出一首歌的增益。純函式，方便測試。
enum GainPolicy {
    static func decide(
        song: Song, mode: OutputMode, replayGain: ReplayGainMode, preventClipping: Bool, volume: Double
    ) -> GainDecision {
        guard mode == .normal else { return .unity }
        var steps: [SignalPathInput.Gain] = []
        var db = 0.0

        if replayGain != .off, let rg = song.replayGain {
            // 專輯模式沒有專輯增益時退回單曲增益
            let (gain, peak, label): (Double?, Double?, String) =
                replayGain == .album && (rg.albumGain ?? 0) != 0
                ? (rg.albumGain, rg.albumPeak, "ReplayGain（專輯）")
                : (rg.trackGain, rg.trackPeak, "ReplayGain（單曲）")
            if let gain, gain != 0 {
                var applied = gain
                // 避免削波：增益後的峰值不能超過 0 dBFS
                if preventClipping, let peak, peak > 0 {
                    applied = min(applied, -20 * log10(peak))
                }
                if abs(applied) > 0.001 {
                    steps.append(.init(decibels: applied, reason: applied < gain ? "\(label)・防削波" : label))
                    db += applied
                }
            }
        }

        let clamped = min(max(volume, 0), 1)
        if clamped < 1 {
            // 音量滑桿用平方曲線，聽感比較線性；0 = 靜音
            let volumeDB = clamped > 0 ? 20 * log10(clamped * clamped) : -120
            steps.append(.init(decibels: volumeDB, reason: "音量"))
            db += volumeDB
        }
        return GainDecision(linear: steps.isEmpty ? 1 : Float(pow(10, db / 20)), steps: steps)
    }
}
