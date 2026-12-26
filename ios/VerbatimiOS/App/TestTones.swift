import Foundation

/// 診斷頁的測試音：App 內附的檔案（`ios/dev/make-test-tones.sh` 產生到 `ios/TestTones/`）。
/// 包成 `Song` 交給 PlayerController，`localLookup` 依假的伺服器 ID 找到檔案，不會連網路。
struct TestTones: Sendable {
    static let serverID = UUID(uuidString: "7E57707E-0000-4000-8000-000000000000")!
    private static let idPrefix = "test-tone:"

    struct Tone: Identifiable, Sendable {
        let file: String
        let title: String
        let url: URL
        let song: Song
        var id: String { file }
    }

    struct Group: Identifiable, Sendable {
        let id: String
        let title: String
        let hint: String
        let tones: [Tone]
    }

    let groups: [Group]

    init(bundle: Bundle = .main) {
        let folder = bundle.url(forResource: "TestTones", withExtension: nil)
        groups = Self.catalog.compactMap { spec in
            let tones = spec.files.compactMap { file -> Tone? in
                guard let url = folder?.appending(path: file.name), FileManager.default.fileExists(atPath: url.path)
                else { return nil }
                return Tone(file: file.name, title: file.title, url: url, song: Self.song(file, url: url))
            }
            return tones.isEmpty ? nil : Group(id: spec.id, title: spec.title, hint: spec.hint, tones: tones)
        }
    }

    func entry(for song: Song) -> AudioCache.Entry? {
        for group in groups {
            if let tone = group.tones.first(where: { $0.song.id == song.id }) {
                return AudioCache.Entry(url: tone.url, sizeMismatch: false)
            }
        }
        return nil
    }

    static func isTestTone(_ song: Song) -> Bool { song.id.hasPrefix(idPrefix) }

    // MARK: 目錄

    private struct File {
        let name: String
        let title: String
        let seconds: Int
    }

    private struct Spec {
        let id: String
        let title: String
        let hint: String
        let files: [File]
    }

    private static let catalog: [Spec] = [
        Spec(
            id: "rate", title: "取樣率",
            hint: "-40 dBFS 的 1 kHz 正弦波，每個 10 秒。看 DAC 面板的取樣率有沒有跟著變；播 6 秒以上，訊號路徑的「實際輸出速率」要等於檔案的取樣率。",
            files: [
                File(name: "rate-16-44100.flac", title: "16-bit／44.1 kHz", seconds: 10),
                File(name: "rate-16-48000.flac", title: "16-bit／48 kHz", seconds: 10),
                File(name: "rate-24-88200.flac", title: "24-bit／88.2 kHz", seconds: 10),
                File(name: "rate-24-96000.flac", title: "24-bit／96 kHz", seconds: 10),
                File(name: "rate-24-176400.flac", title: "24-bit／176.4 kHz", seconds: 10),
                File(name: "rate-24-192000.flac", title: "24-bit／192 kHz", seconds: 10),
            ]),
        Spec(
            id: "gapless", title: "無縫播放",
            hint: "一段連續的 440 Hz 正弦波切成三個檔。無縫的話聽起來是一個不間斷的長音；接縫處聽到「喀」就是有斷點。",
            files: [
                File(name: "gapless-1-24-96000.flac", title: "第 1 段（24-bit／96 kHz）", seconds: 3),
                File(name: "gapless-2-24-96000.flac", title: "第 2 段", seconds: 3),
                File(name: "gapless-3-24-96000.flac", title: "第 3 段", seconds: 3),
            ]),
        Spec(
            id: "change", title: "換取樣率",
            hint: "播完第一首會自動換到不同的取樣率。允許短暫中斷，但兩首的音高要一樣（都是 660 Hz）。也鎖定螢幕再試一次，確認背景換取樣率也正常。",
            files: [
                File(name: "change-1-24-96000.flac", title: "24-bit／96 kHz", seconds: 4),
                File(name: "change-2-16-44100.flac", title: "16-bit／44.1 kHz", seconds: 4),
            ]),
        Spec(
            id: "format", title: "其他格式",
            hint: "MP3 是有損格式，訊號路徑的「來源」應該標 Low quality。",
            files: [
                File(name: "format-mp3-44100.mp3", title: "MP3 320k／44.1 kHz", seconds: 10),
                File(name: "format-alac-24-96000.m4a", title: "ALAC 24-bit／96 kHz", seconds: 10),
            ]),
        Spec(
            id: "dop", title: "DoP 驗位元",
            hint: "先把 DAC 的音量轉小，再把 iPhone 音量調到最大。DAC 顯示 DSD、聽到 1 kHz ＝整條路徑沒有改動任何位元（bit-perfect）；只聽到很小的嘶聲＝路徑上有處理。DAC 的 USB 模式要支援 DoP。",
            files: [File(name: "dop-dsd64-1k.flac", title: "DoP（DSD64）1 kHz", seconds: 6)]),
    ]

    /// Song 只有 Decodable 的初始化方式（欄位都是伺服器給的），所以用 JSON 組一個。
    private static func song(_ file: File, url: URL) -> Song {
        let json: [String: Any] = [
            "id": idPrefix + file.name, "title": file.title, "album": "測試音", "artist": "Verbatim",
            "suffix": url.pathExtension, "duration": file.seconds,
        ]
        let data = try! JSONSerialization.data(withJSONObject: json)
        return try! JSONDecoder().decode(Song.self, from: data)
    }
}
