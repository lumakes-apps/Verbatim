import CryptoKit
import Foundation

struct SubsonicCredentials: Sendable {
    let baseURL: URL
    let username: String
    let password: String
}

enum AlbumListType: String, Sendable {
    case newest
    case alphabeticalByName
    case recent
    case frequent
    case random
}

/// Subsonic REST client。驗證用 token：`t = md5(password + salt)`。
/// 同一個 client 的 salt 固定，讓封面 URL 穩定、可被 URLCache 快取。
struct SubsonicClient: Sendable {
    static let apiVersion = "1.16.1"
    static let clientName = "LosslessPlayer"

    let credentials: SubsonicCredentials
    let salt: String
    let session: URLSession
    /// 伺服器支援 OpenSubsonic formPost 擴充時，參數多的請求改用 POST（避免網址過長）。
    var supportsFormPost = false

    /// API 請求用：15 秒逾時，連不上就盡快回報錯誤，不要讓畫面一直停在「連線中」。
    static let apiSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    init(
        credentials: SubsonicCredentials, salt: String = SubsonicClient.makeSalt(),
        session: URLSession = SubsonicClient.apiSession
    ) {
        self.credentials = credentials
        self.salt = salt
        self.session = session
    }

    // MARK: URL

    /// 使用者輸入的伺服器網址 → 正規化的 base URL（補上 https、去掉結尾斜線）。
    static func normalizeServerURL(_ input: String) -> URL? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https", url.host() != nil
        else { return nil }
        return url
    }

    static func makeSalt() -> String {
        (0..<12).map { _ in String(format: "%x", Int.random(in: 0..<16)) }.joined()
    }

    static func token(password: String, salt: String) -> String {
        Insecure.MD5.hash(data: Data((password + salt).utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func url(_ method: String, _ params: [URLQueryItem] = []) -> URL {
        var components = URLComponents(
            url: credentials.baseURL.appending(path: "rest/\(method).view"), resolvingAgainstBaseURL: false)!
        components.queryItems =
            [
                URLQueryItem(name: "u", value: credentials.username),
                URLQueryItem(name: "t", value: Self.token(password: credentials.password, salt: salt)),
                URLQueryItem(name: "s", value: salt),
                URLQueryItem(name: "v", value: Self.apiVersion),
                URLQueryItem(name: "c", value: Self.clientName),
                URLQueryItem(name: "f", value: "json"),
            ] + params
        return components.url!
    }

    /// 原始檔案串流。**一定帶 `format=raw&maxBitRate=0`**：Navidrome 若對這個 player 設了 MaxBitRate，
    /// 不帶參數也會被強制轉碼（navidrome issue #5583）。
    func streamURL(songID: String) -> URL {
        url(
            "stream",
            [
                URLQueryItem(name: "id", value: songID),
                URLQueryItem(name: "format", value: "raw"),
                URLQueryItem(name: "maxBitRate", value: "0"),
            ])
    }

    func coverArtURL(id: String, size: Int) -> URL {
        url("getCoverArt", [URLQueryItem(name: "id", value: id), URLQueryItem(name: "size", value: String(size))])
    }

    /// 給 log / 錯誤訊息用：遮掉帳號、token、salt、密碼。
    static func redacted(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "<url>" }
        components.queryItems = components.queryItems?.map { item in
            ["u", "t", "s", "p", "apiKey"].contains(item.name) ? URLQueryItem(name: item.name, value: "***") : item
        }
        return components.string ?? "<url>"
    }

    // MARK: 請求

    /// 把請求做成 URLRequest：GET 參數放網址；POST 參數放 body（application/x-www-form-urlencoded）。
    func urlRequest(_ method: String, _ params: [URLQueryItem], post: Bool) -> URLRequest {
        let full = url(method, params)
        guard post, var components = URLComponents(url: full, resolvingAgainstBaseURL: false) else {
            return URLRequest(url: full)
        }
        // URLComponents 不會編碼「+」，但表單裡的「+」代表空白，要手動編碼
        let body = (components.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        components.query = nil
        var request = URLRequest(url: components.url!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(body.utf8)
        return request
    }

    func request<Body: Decodable>(
        _ method: String, _ params: [URLQueryItem] = [], bodyKey: String?, as: Body.Type = Body.self,
        post: Bool = false
    ) async throws -> SubsonicResponse<Body> {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: urlRequest(method, params, post: post && supportsFormPost))
        } catch let error as URLError {
            throw SubsonicError.network(error)
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw SubsonicError.http(http.statusCode)
        }
        let decoded = try SubsonicResponse<Body>.decode(data, bodyKey: bodyKey)
        if decoded.status != "ok" {
            throw SubsonicError.api(decoded.error ?? SubsonicAPIError(code: 0, message: "未知錯誤"))
        }
        return decoded
    }

    private func body<Body: Decodable>(
        _ method: String, _ params: [URLQueryItem] = [], key: String, as type: Body.Type = Body.self
    ) async throws -> Body {
        guard let body = try await request(method, params, bodyKey: key, as: type).body else {
            throw SubsonicError.invalidResponse("缺少 \(key)")
        }
        return body
    }

    func ping() async throws -> ServerInfo {
        try await request("ping", bodyKey: nil, as: EmptyBody.self).info
    }

    func scanStatus() async throws -> ScanStatus {
        try await body("getScanStatus", key: "scanStatus")
    }

    func openSubsonicExtensions() async throws -> [OpenSubsonicExtension] {
        (try? await body("getOpenSubsonicExtensions", key: "openSubsonicExtensions", as: [OpenSubsonicExtension].self))
            ?? []
    }

    func artistIndex() async throws -> [ArtistIndex.Entry] {
        try await body("getArtists", key: "artists", as: ArtistIndex.self).index ?? []
    }

    func artist(id: String) async throws -> Artist {
        try await body("getArtist", [URLQueryItem(name: "id", value: id)], key: "artist")
    }

    func albumList(_ type: AlbumListType, size: Int = 60, offset: Int = 0) async throws -> [Album] {
        try await body(
            "getAlbumList2",
            [
                URLQueryItem(name: "type", value: type.rawValue),
                URLQueryItem(name: "size", value: String(size)),
                URLQueryItem(name: "offset", value: String(offset)),
            ],
            key: "albumList2", as: AlbumList.self
        ).album ?? []
    }

    func album(id: String) async throws -> Album {
        try await body("getAlbum", [URLQueryItem(name: "id", value: id)], key: "album")
    }

    // MARK: 播放清單

    func playlists() async throws -> [Playlist] {
        try await body("getPlaylists", key: "playlists", as: PlaylistList.self).playlist ?? []
    }

    func playlist(id: String) async throws -> Playlist {
        try await body("getPlaylist", [URLQueryItem(name: "id", value: id)], key: "playlist")
    }

    @discardableResult
    func createPlaylist(name: String, songIDs: [String]) async throws -> Playlist? {
        try await request(
            "createPlaylist",
            [URLQueryItem(name: "name", value: name)] + songIDs.map { URLQueryItem(name: "songId", value: $0) },
            bodyKey: "playlist", as: Playlist.self, post: true
        ).body
    }

    /// 新增歌曲到結尾、依索引移除歌曲、改名。
    func updatePlaylist(id: String, name: String? = nil, adding: [String] = [], removingIndexes: [Int] = [])
        async throws
    {
        var params = [URLQueryItem(name: "playlistId", value: id)]
        if let name { params.append(URLQueryItem(name: "name", value: name)) }
        params += adding.map { URLQueryItem(name: "songIdToAdd", value: $0) }
        params += removingIndexes.map { URLQueryItem(name: "songIndexToRemove", value: String($0)) }
        _ = try await request("updatePlaylist", params, bodyKey: nil, as: EmptyBody.self, post: true)
    }

    func deletePlaylist(id: String) async throws {
        _ = try await request("deletePlaylist", [URLQueryItem(name: "id", value: id)], bodyKey: nil, as: EmptyBody.self)
    }

    // MARK: 星號、評分、播放紀錄

    enum StarTarget: Sendable {
        case song(String), album(String), artist(String)
        var item: URLQueryItem {
            switch self {
            case .song(let id): URLQueryItem(name: "id", value: id)
            case .album(let id): URLQueryItem(name: "albumId", value: id)
            case .artist(let id): URLQueryItem(name: "artistId", value: id)
            }
        }
    }

    func setStarred(_ starred: Bool, _ target: StarTarget) async throws {
        _ = try await request(starred ? "star" : "unstar", [target.item], bodyKey: nil, as: EmptyBody.self)
    }

    /// rating 0 = 清除評分。
    func setRating(songID: String, rating: Int) async throws {
        _ = try await request(
            "setRating", [URLQueryItem(name: "id", value: songID), URLQueryItem(name: "rating", value: String(rating))],
            bodyKey: nil, as: EmptyBody.self)
    }

    func starred() async throws -> Starred {
        try await body("getStarred2", key: "starred2")
    }

    /// submission=false：「正在播放」；true：播放完成，計入播放次數。
    func scrobble(songID: String, submission: Bool, at date: Date = Date()) async throws {
        _ = try await request(
            "scrobble",
            [
                URLQueryItem(name: "id", value: songID),
                URLQueryItem(name: "submission", value: submission ? "true" : "false"),
                URLQueryItem(name: "time", value: String(Int64(date.timeIntervalSince1970 * 1000))),
            ],
            bodyKey: nil, as: EmptyBody.self)
    }

    // MARK: 播放佇列（跨裝置）

    func playQueue() async throws -> SavedPlayQueue? {
        try await request("getPlayQueue", bodyKey: "playQueue", as: SavedPlayQueue.self).body
    }

    func savePlayQueue(songIDs: [String], current: String?, positionMs: Int) async throws {
        var params = songIDs.map { URLQueryItem(name: "id", value: $0) }
        if let current { params.append(URLQueryItem(name: "current", value: current)) }
        params.append(URLQueryItem(name: "position", value: String(positionMs)))
        _ = try await request("savePlayQueue", params, bodyKey: nil, as: EmptyBody.self, post: true)
    }

    // MARK: 歌詞

    /// 先用 OpenSubsonic 的 getLyricsBySongId（可能有時間軸），沒有再退回舊的 getLyrics（純文字）。
    func lyrics(for song: Song) async throws -> StructuredLyrics? {
        if let list = try? await body(
            "getLyricsBySongId", [URLQueryItem(name: "id", value: song.id)], key: "lyricsList", as: LyricsList.self),
            let all = list.structuredLyrics, !all.isEmpty
        {
            // 有多份同步歌詞（例如原文＋翻譯）就依時間合併
            return LyricsTimeline.merged(all)
        }
        guard let artist = song.artist else { return nil }
        let plain = try await request(
            "getLyrics", [URLQueryItem(name: "artist", value: artist), URLQueryItem(name: "title", value: song.title)],
            bodyKey: "lyrics", as: PlainLyrics.self
        ).body
        guard let text = plain?.value, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return StructuredLyrics(
            lang: nil, synced: false, offset: nil,
            line: text.components(separatedBy: .newlines).map { .init(start: nil, value: $0) })
    }

    func search(
        _ query: String, artistCount: Int = 20, albumCount: Int = 20, songCount: Int = 50, songOffset: Int = 0
    ) async throws -> SearchResult {
        try await body(
            "search3",
            [
                URLQueryItem(name: "query", value: query),
                URLQueryItem(name: "artistCount", value: String(artistCount)),
                URLQueryItem(name: "albumCount", value: String(albumCount)),
                URLQueryItem(name: "songCount", value: String(songCount)),
                URLQueryItem(name: "songOffset", value: String(songOffset)),
            ],
            key: "searchResult3")
    }
}
