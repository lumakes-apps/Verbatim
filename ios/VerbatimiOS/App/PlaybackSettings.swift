import AudioCore
import Foundation
import Observation

/// 播放與暫存設定：模式（Bit-perfect／一般）、ReplayGain、防止破音、串流暫存上限。存在 UserDefaults，鍵名和 Mac 相同。
/// iOS 沒有 App 內音量（用系統音量），所以一般模式的軟體音量固定 1。
@MainActor @Observable
final class PlaybackSettings {
    var mode: OutputMode {
        didSet { if mode != oldValue { defaults.set(mode.rawValue, forKey: "output.mode"); onChange?() } }
    }
    var replayGain: ReplayGainMode {
        didSet {
            if replayGain != oldValue { defaults.set(replayGain.rawValue, forKey: "output.replayGain"); onChange?() }
        }
    }
    var preventClipping: Bool {
        didSet {
            if preventClipping != oldValue { defaults.set(preventClipping, forKey: "output.preventClipping"); onChange?() }
        }
    }

    /// 串流暫存音檔的上限（GB）。Mac 預設 20 GB，手機空間小，預設 2 GB。
    var audioCacheLimitGB: Int {
        didSet {
            if audioCacheLimitGB != oldValue {
                defaults.set(audioCacheLimitGB, forKey: "cache.audioLimitGB")
                onCacheLimitChange?()
            }
        }
    }
    static let audioCacheLimitChoices = [1, 2, 5, 10, 20]

    /// 設定改變時由 AppModel 重新套用增益到播放器（目前這首與已預載的下一首）。
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onCacheLimitChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = defaults.string(forKey: "output.mode").flatMap(OutputMode.init(rawValue:)) ?? .bitPerfect
        replayGain = defaults.string(forKey: "output.replayGain").flatMap(ReplayGainMode.init(rawValue:)) ?? .album
        preventClipping = defaults.object(forKey: "output.preventClipping") as? Bool ?? true
        audioCacheLimitGB = defaults.object(forKey: "cache.audioLimitGB") as? Int ?? 2
    }

    func gain(for song: Song) -> GainDecision {
        GainPolicy.decide(song: song, mode: mode, replayGain: replayGain, preventClipping: preventClipping, volume: 1)
    }
}
