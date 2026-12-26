import Foundation

/// 下載佇列裡的一首歌，整個佇列存在 `pending.json`（和 index.json 同一個資料夾）。
/// iOS 的 DownloadManager 用；Mac 補恢復機制（docs/DOWNLOADS-V2.md 第 3 步）時也用這份格式。
struct DownloadJob: Codable, Sendable {
    enum State: String, Codable, Sendable {
        /// 還沒建任務，照順序等著。
        case queued
        /// 已經交給系統（包括系統還沒開始收資料的）。
        case downloading
        /// 等待網路（不算次數），`retryAt` 之後、網路恢復時再排。
        case waitingNetwork
        /// 暫時性錯誤，`retryAt` 之後重試，`attempts` 是第幾次。
        case retrying
        /// 已暫停：使用者按暫停（`error` 是 nil），或熔斷、登入失效、空間不足（`error` 寫原因）。
        case paused
        case failed
        case done

        /// 舊版（2026-12-26 起）只有 waiting／done／failed。waiting 是「已經建了背景任務」，當成 downloading，
        /// 啟動時對不到系統裡的任務就放回排隊。不認得的值也放回排隊，不讓整份檔案讀不進來。
        init(from decoder: any Decoder) throws {
            let raw = try decoder.singleValueContainer().decode(String.self)
            self = raw == "waiting" ? .downloading : State(rawValue: raw) ?? .queued
        }

        /// 還要處理的（不是完成、失敗、暫停）。
        var isActive: Bool { self == .queued || self == .downloading || self == .waitingNetwork || self == .retrying }
    }

    let serverID: UUID
    /// 專輯／清單鍵（`DownloadCollection.key`）。
    let key: String
    let song: Song
    var state: State
    /// 給使用者看的短原因（失敗、重試中、等待網路、被暫停時）。
    var error: String?
    /// 完整的錯誤（點失敗的歌時顯示）。
    var detail: String?
    /// 已經重試幾次；有新進度就歸零。
    var attempts = 0
    /// 重試中、等待網路：什麼時候可以再排。
    var retryAt: Date?

    init(serverID: UUID, key: String, song: Song, state: State) {
        self.serverID = serverID
        self.key = key
        self.song = song
        self.state = state
    }

    private enum CodingKeys: String, CodingKey {
        case serverID, key, song, state, error, detail, attempts, retryAt
    }

    /// 新欄位都可以沒有（舊版的檔案）。
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        serverID = try c.decode(UUID.self, forKey: .serverID)
        key = try c.decode(String.self, forKey: .key)
        song = try c.decode(Song.self, forKey: .song)
        state = try c.decode(State.self, forKey: .state)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        attempts = try c.decodeIfPresent(Int.self, forKey: .attempts) ?? 0
        retryAt = try c.decodeIfPresent(Date.self, forKey: .retryAt)
    }

    /// 讀 pending.json：一筆壞掉只略過那一筆，不讓整個佇列消失。整份都不是 JSON 陣列時回傳 nil。
    static func decodeList(_ data: Data) -> [DownloadJob]? {
        struct Lossy: Decodable {
            let job: DownloadJob?
            init(from decoder: any Decoder) throws { job = try? DownloadJob(from: decoder) }
        }
        return (try? JSONDecoder().decode([Lossy].self, from: data))?.compactMap(\.job)
    }
}
