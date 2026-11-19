import Foundation
import Observation
import Security

struct ServerProfile: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var baseURL: URL
    var username: String
}

/// 密碼存放處。正式版用 Keychain，測試用記憶體。
protocol PasswordStore: Sendable {
    func setPassword(_ password: String, for id: UUID) throws
    func password(for id: UUID) -> String?
    func deletePassword(for id: UUID)
}

struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        "Keychain 錯誤：\(SecCopyErrorMessageString(status, nil) as String? ?? String(status))"
    }
}

/// Subsonic token 驗證需要原始密碼，所以密碼必須保存；放在 Keychain，以伺服器設定的 UUID 為帳號。
struct KeychainPasswordStore: PasswordStore {
    let service = "app.losslessplayer.mac.server"

    private func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString]
    }

    func setPassword(_ password: String, for id: UUID) throws {
        let data = Data(password.utf8)
        let status = SecItemUpdate(query(id) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(id)
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            item[kSecAttrLabel as String] = "LosslessPlayer 伺服器密碼"
            let addStatus = SecItemAdd(item as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    func password(for id: UUID) -> String? {
        var q = query(id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    func deletePassword(for id: UUID) {
        SecItemDelete(query(id) as CFDictionary)
    }
}

/// 伺服器清單（UserDefaults）＋ 目前使用的伺服器；密碼另存在 PasswordStore。
@MainActor @Observable
final class ServerStore {
    private(set) var profiles: [ServerProfile] = []
    private(set) var currentID: UUID?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let passwords: PasswordStore
    private static let profilesKey = "servers.v1"
    private static let currentKey = "servers.current"

    init(defaults: UserDefaults = .standard, passwords: PasswordStore = KeychainPasswordStore()) {
        self.defaults = defaults
        self.passwords = passwords
        if let data = defaults.data(forKey: Self.profilesKey),
            let saved = try? JSONDecoder().decode([ServerProfile].self, from: data)
        {
            profiles = saved
        }
        currentID = defaults.string(forKey: Self.currentKey).flatMap(UUID.init(uuidString:))
        if current == nil { currentID = profiles.first?.id }
    }

    var current: ServerProfile? { profiles.first { $0.id == currentID } }

    func credentials(for profile: ServerProfile) -> SubsonicCredentials? {
        passwords.password(for: profile.id).map {
            SubsonicCredentials(baseURL: profile.baseURL, username: profile.username, password: $0)
        }
    }

    /// 新增（或以同網址＋帳號覆蓋）伺服器，並設為目前使用。
    @discardableResult
    func save(name: String, baseURL: URL, username: String, password: String) throws -> ServerProfile {
        let existing = profiles.first { $0.baseURL == baseURL && $0.username == username }
        let profile = ServerProfile(id: existing?.id ?? UUID(), name: name, baseURL: baseURL, username: username)
        try passwords.setPassword(password, for: profile.id)
        if let i = profiles.firstIndex(where: { $0.id == profile.id }) {
            profiles[i] = profile
        } else {
            profiles.append(profile)
        }
        currentID = profile.id
        persist()
        return profile
    }

    func select(_ id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        currentID = id
        persist()
    }

    func remove(_ id: UUID) {
        passwords.deletePassword(for: id)
        profiles.removeAll { $0.id == id }
        if currentID == id { currentID = profiles.first?.id }
        persist()
    }

    private func persist() {
        defaults.set(try? JSONEncoder().encode(profiles), forKey: Self.profilesKey)
        defaults.set(currentID?.uuidString, forKey: Self.currentKey)
    }
}
