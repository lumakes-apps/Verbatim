import Foundation

/// 下載的共用規則（純邏輯，Mac、iOS 共用）：錯誤分類、重試間隔、熔斷、降速、現在該補幾個任務。
/// 見 docs/DOWNLOADS-V2.md「一、可靠性」。
enum DownloadPolicy {
    // MARK: 錯誤分類

    enum Category: Equatable, Sendable {
        /// 沒網路、只在 Wi‑Fi 但目前沒 Wi‑Fi、找不到主機：狀態「等待網路」，不算次數、不算失敗。
        case waiting
        /// 自動重試（`retryDelay`）。
        case transient
        /// 不重試。`pausesQueue`：登入失效、空間不足，要暫停整個佇列；其他（404／410…）只有這首失敗。
        case permanent(pausesQueue: Bool)
    }

    struct Failure: Equatable, Sendable {
        let category: Category
        /// 給使用者看的短原因（「伺服器回應有問題」「伺服器上沒有這首」「空間不足」）。
        let reason: String
    }

    /// 分類一個下載錯誤：URLError、`FileDownloader.validate` 丟的 `SubsonicError`（HTTP 狀態、拿到的不是音檔）、檔案系統的空間不足。
    /// 取消（`URLError.cancelled`）由呼叫的一方先處理，不要交給這裡。
    static func classify(_ error: any Error) -> Failure {
        if let error = error as? SubsonicError {
            switch error {
            case .http(let status): return classify(status: status) ?? Failure(category: .transient, reason: "下載失敗")
            case .api(let e):
                switch e.code {
                case 40, 41, 50: return Failure(category: .permanent(pausesQueue: true), reason: "登入失效")
                case 70: return Failure(category: .permanent(pausesQueue: false), reason: "伺服器上沒有這首")
                default: return Failure(category: .transient, reason: "伺服器回應有問題")
                }
            // 拿到的不是音檔（Subsonic 錯誤以外的 JSON／XML）
            case .invalidResponse: return Failure(category: .transient, reason: "伺服器回應有問題")
            case .network(let e): return classify(urlCode: e.code)
            case .invalidServerURL: return Failure(category: .permanent(pausesQueue: true), reason: "伺服器網址不正確")
            }
        }
        let ns = error as NSError
        switch ns.domain {
        case NSURLErrorDomain: return classify(urlCode: URLError.Code(rawValue: ns.code))
        case NSCocoaErrorDomain where ns.code == NSFileWriteOutOfSpaceError,
            NSPOSIXErrorDomain where ns.code == Int(ENOSPC):
            return Failure(category: .permanent(pausesQueue: true), reason: "空間不足")
        default: return Failure(category: .transient, reason: "下載失敗")
        }
    }

    /// HTTP 狀態碼；2xx 回傳 nil。
    static func classify(status: Int) -> Failure? {
        switch status {
        case 200..<300: nil
        case 404, 410: Failure(category: .permanent(pausesQueue: false), reason: "伺服器上沒有這首")
        case 401, 403: Failure(category: .permanent(pausesQueue: true), reason: "登入失效")
        case 408, 429: Failure(category: .transient, reason: "伺服器忙碌（HTTP \(status)）")
        case 500..<600: Failure(category: .transient, reason: "伺服器錯誤（HTTP \(status)）")
        default: Failure(category: .permanent(pausesQueue: false), reason: "伺服器拒絕（HTTP \(status)）")
        }
    }

    private static func classify(urlCode code: URLError.Code) -> Failure {
        switch code {
        case .notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .internationalRoamingOff, .callIsActive:
            Failure(category: .waiting, reason: "等待網路")
        // 不能用行動數據（只在 Wi‑Fi 下載）
        case .dataNotAllowed: Failure(category: .waiting, reason: "等待 Wi‑Fi")
        case .cannotParseResponse, .badServerResponse, .zeroByteResource:
            Failure(category: .transient, reason: "伺服器回應有問題")
        case .timedOut: Failure(category: .transient, reason: "連線逾時")
        case .networkConnectionLost: Failure(category: .transient, reason: "連線中斷")
        case .cannotConnectToHost: Failure(category: .transient, reason: "連不上伺服器")
        case .userAuthenticationRequired, .userCancelledAuthentication:
            Failure(category: .permanent(pausesQueue: true), reason: "登入失效")
        // 背景下載寫暫存檔失敗，幾乎都是空間不足
        case .cannotCreateFile, .cannotWriteToFile: Failure(category: .permanent(pausesQueue: true), reason: "空間不足")
        case .badURL, .unsupportedURL, .appTransportSecurityRequiresSecureConnection:
            Failure(category: .permanent(pausesQueue: false), reason: "網址不能下載")
        default: Failure(category: .transient, reason: "下載失敗")
        }
    }

    // MARK: 重試

    static let maxRetries = 5

    /// 第 `attempt` 次重試前要等多久（從 1 起）：2、4、8、16、32 秒，±20% 隨機（`jitter` 是 -1…1），最多 60 秒。
    /// 超過 `maxRetries` 回傳 nil（重試用完）。有新進度時呼叫的一方把次數歸零。
    static func retryDelay(attempt: Int, jitter: Double = .random(in: -1...1)) -> TimeInterval? {
        guard (1...maxRetries).contains(attempt) else { return nil }
        return min(60, pow(2, Double(attempt)) * (1 + 0.2 * max(-1, min(1, jitter))))
    }

    /// 「等待網路」的歌在網路看起來恢復後，至少隔這麼久才再試（DNS 一直失敗時不要原地打轉）。
    static let waitingRecheck: TimeInterval = 15

    // MARK: 同時進行的任務數

    /// App 在背景時一次交給系統的任務數（背景中系統叫醒 App 的間隔會越拉越長，所以一次補一批）。
    static let backgroundBatch = 40

    /// 現在該補幾個任務：前景用「同時下載」設定值（降速時更少），背景補到一批。
    /// 已經在跑的不取消：從背景回到前景時，等它們跑完，數量自然降回設定值。
    static func slotsToFill(running: Int, inBackground: Bool, limit: Int, batch: Int = backgroundBatch) -> Int {
        max(0, (inBackground ? batch : limit) - running)
    }

    /// 熔斷：同一組連續 10 首暫時性失敗（重試都用完）就暫停這一組，免得整組變紅。成功一首就歸零。
    struct CircuitBreaker: Sendable {
        static let threshold = 10
        private(set) var consecutive = 0

        /// 一首重試用完還是失敗。回傳 true：該暫停這一組了。
        mutating func recordExhausted() -> Bool {
            consecutive += 1
            return consecutive >= Self.threshold
        }

        mutating func reset() { consecutive = 0 }
    }

    /// 降速：前景碰到暫時性錯誤時同時數減半（最少 1），之後連續成功 10 首加 1，最多回到設定值。
    struct Throttle: Sendable {
        static let recoverAfter = 10
        /// nil：沒有降速，照設定值。
        private(set) var cap: Int?
        private var streak = 0

        /// 照設定值 `parallel` 算出現在的同時數。
        func limit(_ parallel: Int) -> Int { min(parallel, cap ?? parallel) }

        mutating func transientError(parallel: Int) {
            cap = max(1, limit(parallel) / 2)
            streak = 0
        }

        mutating func success(parallel: Int) {
            guard let cap else { return }
            streak += 1
            guard streak >= Self.recoverAfter else { return }
            streak = 0
            self.cap = cap + 1 >= parallel ? nil : cap + 1
        }
    }
}
