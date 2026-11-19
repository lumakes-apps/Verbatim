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

    func request<Body: Decodable>(
        _ method: String, _ params: [URLQueryItem] = [], bodyKey: String?, as: Body.Type = Body.self
    ) async throws -> SubsonicResponse<Body> {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(from: url(method, params))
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
