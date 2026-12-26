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

    /// 找出這位藝人參與的歌：Subsonic 沒有「依藝人列出歌曲」，所以用名字搜尋，
    /// 再只留下 `artists` 裡真的有這個藝人 ID 的歌（名字相近的其他人不會混進來），並排除他自己專輯裡的歌。
    func appearances(ofArtist id: String, name: String, excluding albumIDs: Set<String>) async -> [Song] {
        var matched: [Song] = []
        var offset = 0
        // 最多看 2000 首搜尋結果，避免很常見的名字一直翻頁
        while offset < 2000 {
            guard
                let page = try? await search(
                    name, artistCount: 0, albumCount: 0, songCount: 500, songOffset: offset
                ).song
            else { break }
            matched += page.filter { song in
                song.artistLinks.contains { $0.id == id } && !albumIDs.contains(song.albumId ?? "")
            }
            if page.count < 500 { break }
            offset += 500
        }
        return matched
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
