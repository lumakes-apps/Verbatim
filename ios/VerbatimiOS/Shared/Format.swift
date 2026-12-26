import AudioCore
import SwiftUI

enum Format {
    /// 3:07、1:02:03
    static func time(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// 剩餘時間：−2:34（U+2212 減號，設計系統定案）
    static func remaining(_ seconds: TimeInterval) -> String { "\u{2212}" + time(seconds) }

    /// 總長度：「4 小時 21 分」「37 分鐘」
    static func duration(_ seconds: Int) -> String {
        let minutes = (seconds + 30) / 60
        return minutes >= 60 ? "\(minutes / 60) 小時 \(minutes % 60) 分" : "\(minutes) 分鐘"
    }

    /// 歌曲的格式標籤：FLAC 24/96、MP3 320k（同 `Song.formatLabel`）。
    static func song(_ song: Song) -> String? {
        let label = song.formatLabel
        return label.isEmpty ? nil : label
    }

    /// 格式的兩行：上行編碼（FLAC），下行規格（24/192、320k）。給 `FormatStack` 用。
    static func stack(_ song: Song) -> (codec: String, spec: String?) {
        let codec = (song.suffix ?? "").uppercased()
        if let bits = song.bitDepth, bits > 0, let rate = song.samplingRate, rate > 0 {
            return (codec, "\(bits)/\(Song.kHz(rate))")
        }
        if let kbps = song.bitRate, kbps > 0 { return (codec, "\(kbps)k") }
        return (codec, nil)
    }

    /// 一張專輯（或一份清單）最常見的格式，給資訊行用：「FLAC 24/96」。
    static func dominant(_ songs: [Song]) -> String? {
        let counts = Dictionary(grouping: songs.compactMap(song), by: { $0 }).mapValues(\.count)
        return counts.max { $0.value < $1.value }?.key
    }

    /// 44100 → 44.1、96000 → 96
    static func khz(_ rate: Int) -> String { Song.kHz(rate) }
}

extension SignalQuality {
    /// 品質燈號（tokens.json 的 quality，深淺色相同）。
    var color: Color {
        switch self {
        case .bitPerfect: QualityPalette.bitPerfect
        case .lossless: QualityPalette.lossless
        case .enhanced: QualityPalette.enhanced
        case .highQuality: QualityPalette.highQuality
        case .lowQuality: QualityPalette.lowQuality
        }
    }
}
