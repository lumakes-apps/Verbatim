import Foundation

/// iOS 需要、Mac 的 SubsonicClient 還沒有的 API。放在這裡，不改共用的 Mac 檔案。
extension SubsonicClient {
    private struct TopSongs: Decodable, Sendable {
        let song: [Song]?
    }

    /// 藝人的熱門歌曲（getTopSongs，依 Last.fm 或伺服器播放次數；Navidrome 沒有資料時回空的）。
    func topSongs(artist name: String, count: Int = 10) async throws -> [Song] {
        try await request(
            "getTopSongs", [URLQueryItem(name: "artist", value: name), URLQueryItem(name: "count", value: String(count))],
            bodyKey: "topSongs", as: TopSongs.self
        ).body?.song ?? []
    }
}
