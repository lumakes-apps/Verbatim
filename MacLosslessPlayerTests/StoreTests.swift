import XCTest

@testable import LosslessPlayer

final class InMemoryPasswordStore: PasswordStore, @unchecked Sendable {
    private var storage: [UUID: String] = [:]
    func setPassword(_ password: String, for id: UUID) throws { storage[id] = password }
    func password(for id: UUID) -> String? { storage[id] }
    func deletePassword(for id: UUID) { storage[id] = nil }
}

@MainActor
final class ServerStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "ServerStoreTests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testSaveSelectsAndPersistsAcrossInstances() throws {
        let passwords = InMemoryPasswordStore()
        let store = ServerStore(defaults: defaults, passwords: passwords)
        let url = URL(string: "https://music.example.com")!
        let profile = try store.save(name: "家裡", baseURL: url, username: "alice", password: "pw")

        XCTAssertEqual(store.current, profile)
        XCTAssertEqual(store.credentials(for: profile)?.password, "pw")

        // 重新建立 = 重開 APP：設定與目前伺服器都要還在，密碼不在 UserDefaults 裡
        let reopened = ServerStore(defaults: defaults, passwords: passwords)
        XCTAssertEqual(reopened.current, profile)
        XCTAssertEqual(reopened.credentials(for: profile)?.password, "pw")
        let raw = String(data: defaults.data(forKey: "servers.v1") ?? Data(), encoding: .utf8) ?? ""
        XCTAssertFalse(raw.contains("pw"))
    }

    func testSavingSameServerAndUserUpdatesInsteadOfDuplicating() throws {
        let store = ServerStore(defaults: defaults, passwords: InMemoryPasswordStore())
        let url = URL(string: "https://music.example.com")!
        let first = try store.save(name: "A", baseURL: url, username: "alice", password: "old")
        let second = try store.save(name: "B", baseURL: url, username: "alice", password: "new")
        XCTAssertEqual(first.id, second.id)
        XCTAssertEqual(store.profiles.count, 1)
        XCTAssertEqual(store.credentials(for: second)?.password, "new")
    }

    func testRemoveDeletesPasswordAndFallsBack() throws {
        let passwords = InMemoryPasswordStore()
        let store = ServerStore(defaults: defaults, passwords: passwords)
        let a = try store.save(name: "A", baseURL: URL(string: "https://a.example")!, username: "u", password: "1")
        let b = try store.save(name: "B", baseURL: URL(string: "https://b.example")!, username: "u", password: "2")
        store.remove(b.id)
        XCTAssertNil(passwords.password(for: b.id))
        XCTAssertEqual(store.current, a)
    }
}

final class AudioCacheTests: XCTestCase {
    func testSizeMismatchDetection() {
        XCTAssertFalse(AudioCache.isSizeMismatch(fileSize: 100, expected: 100))
        XCTAssertTrue(AudioCache.isSizeMismatch(fileSize: 80, expected: 100))
        XCTAssertFalse(AudioCache.isSizeMismatch(fileSize: 80, expected: nil), "伺服器沒回報大小就無法判斷")
    }

    func testSongIDIsSanitizedForFileName() {
        XCTAssertEqual(AudioCache.safeName("../a/b c"), "___a_b_c")
    }
}
