import Foundation

/// 一次「配對新裝置」：Mac 顯示六位數字，手機輸入後換到自己專屬的長配對碼。
///
/// 安全性：六位數只有一百萬種組合，所以
/// - 只有在 Mac 上按了「配對新裝置」之後的 `lifetime`（2 分鐘）內有效；
/// - 錯 `maxAttempts`（5）次就作廢，要在 Mac 上重新產生；
/// - 成功一次也作廢（一組數字只能配一台）。
/// 在這些條件下，猜中的機率約 5／1,000,000。
struct PairingSession: Equatable, Sendable {
    static let lifetime: TimeInterval = 120
    static let maxAttempts = 5

    let code: String
    let expires: Date
    private(set) var attemptsLeft: Int
    private(set) var used = false

    enum Result: Equatable {
        case success
        /// 數字錯誤；還可以再試幾次。
        case wrong(attemptsLeft: Int)
        /// 過期、用完次數或已經用過：要在 Mac 上重新按「配對新裝置」。
        case inactive
    }

    init(now: Date = Date(), code: String = PairingSession.makeCode()) {
        self.code = code
        expires = now.addingTimeInterval(Self.lifetime)
        attemptsLeft = Self.maxAttempts
    }

    static func makeCode() -> String {
        var rng = SystemRandomNumberGenerator()
        return String(format: "%06d", Int.random(in: 0..<1_000_000, using: &rng))
    }

    func isActive(at now: Date = Date()) -> Bool { !used && attemptsLeft > 0 && now < expires }

    /// 驗證手機輸入的數字（會消耗一次嘗試；成功後這組數字作廢）。
    mutating func verify(_ input: String, at now: Date = Date()) -> Result {
        guard isActive(at: now) else { return .inactive }
        let digits = input.filter(\.isNumber)
        if HTTPServer.constantTimeEqual(digits, code) {
            used = true
            return .success
        }
        attemptsLeft -= 1
        return attemptsLeft > 0 ? .wrong(attemptsLeft: attemptsLeft) : .inactive
    }
}

/// 已配對的裝置：每台有自己的長配對碼，可以單獨移除。
struct PairedDevice: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var token: String
    var created = Date()
    var lastUsed: Date?

    /// 從瀏覽器的 User-Agent 猜一個好認的名字，例如「iPhone · Safari」。
    static func name(fromUserAgent ua: String, standalone: Bool) -> String {
        let device: String =
            if ua.contains("iPhone") { "iPhone" }
            else if ua.contains("iPad") { "iPad" }
            else if ua.contains("Android") { "Android" }
            else if ua.contains("Macintosh") { "Mac" }
            else if ua.contains("Windows") { "Windows" }
            else { "裝置" }
        if standalone { return "\(device) · 主畫面 App" }
        let browser: String =
            if ua.contains("Edg/") { "Edge" }
            else if ua.contains("CriOS") || ua.contains("Chrome/") { "Chrome" }
            else if ua.contains("FxiOS") || ua.contains("Firefox/") { "Firefox" }
            else if ua.contains("Safari/") { "Safari" }
            else { "瀏覽器" }
        return "\(device) · \(browser)"
    }
}
