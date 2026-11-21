import Foundation

/// 整份媒體庫的抓取方式（Mac 的各頁面與手機遙控共用）。
extension SubsonicClient {
    /// 所有專輯（依名稱），每批 500。
    func allAlbums(progress: @Sendable (Int) async -> Void = { _ in }) async throws -> [Album] {
        var all: [Album] = []
        while true {
            let page = try await albumList(.alphabeticalByName, size: 500, offset: all.count)
            all += page
            await progress(all.count)
            if page.count < 500 { break }
        }
        return all
    }

    func allArtists() async throws -> [Artist] {
        try await artistIndex().flatMap { $0.artist ?? [] }
    }

    /// 所有歌曲：search3 空字串可以列出全部歌曲，每批 500。
    func allSongs(progress: @Sendable (Int) async -> Void = { _ in }) async throws -> [Song] {
        var all: [Song] = []
        while true {
            let page = try await search("", artistCount: 0, albumCount: 0, songCount: 500, songOffset: all.count).song ?? []
            all += page
            await progress(all.count)
            if page.count < 500 { break }
        }
        return all
    }
}

extension AppModel {
    /// 媒體庫清單：有本機快取就用快取（伺服器重新掃描過才重抓），回傳最新拿到的那份。
    func libraryList<T: Codable & Sendable>(_ key: String, fetch: () async throws -> T) async throws -> T {
        var result: T?
        try await cachedLibrary(key, fetch: fetch) { result = $0 }
        guard let result else { throw SubsonicError.invalidResponse("尚未連線") }
        return result
    }
}
