import Foundation

/// Navidrome 自己的 API（網頁介面、Feishin 用的那套），不是 Subsonic。
/// 只用來做 Subsonic 沒有的功能：智慧播放清單的規則。這套 API 沒有正式公開，失敗時呼叫端要能退回唯讀。
///
/// 驗證：`POST /auth/login` 換一個 JWT，之後放在 `x-nd-authorization: Bearer …`。
actor NavidromeNativeClient {
    let credentials: SubsonicCredentials
    private let session: URLSession
    private var token: String?

    init(credentials: SubsonicCredentials, session: URLSession = SubsonicClient.apiSession) {
        self.credentials = credentials
        self.session = session
    }

    struct NativeError: LocalizedError {
        let message: String
        var status: Int? = nil
        var errorDescription: String? { message }
    }

    /// 原生 API 的播放清單（只取需要的欄位）。
    struct PlaylistInfo: Decodable, Sendable {
        let id: String
        let name: String
        let ownerName: String?
        /// 從音樂資料夾的檔案（.nsp／.m3u）匯入、會隨掃描同步的清單。改了可能被檔案內容蓋回去。
        let sync: Bool?
        let path: String?
        let rules: SmartCriteria?
        /// 使用者上傳的封面檔名；空字串或 nil = 沒有自訂封面（用歌曲封面拼貼）。
        let uploadedImage: String?

        var hasUploadedImage: Bool { !(uploadedImage ?? "").isEmpty }

        var isFileManaged: Bool { sync == true && !(path ?? "").isEmpty }
    }

    func playlist(id: String) async throws -> PlaylistInfo {
        let data = try await request("api/playlist/\(id)")
        return try JSONDecoder().decode(PlaylistInfo.self, from: data)
    }

    /// 新增智慧播放清單，回傳新清單的 ID。
    func createSmartPlaylist(name: String, rules: SmartCriteria) async throws -> String {
        let body: [String: JSONValue] = [
            "name": .string(name),
            "rules": try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(rules)),
        ]
        let data = try await request("api/playlist", method: "POST", body: JSONEncoder().encode(body))
        guard case .object(let object) = try JSONDecoder().decode(JSONValue.self, from: data),
            case .string(let id) = object["id"]
        else { throw NativeError(message: "Navidrome 沒有回傳新清單的 ID") }
        return id
    }

    /// 上傳播放清單封面（Navidrome 0.61 起；multipart 欄位名 `image`，伺服器預設上限 10 MB）。
    /// 伺服器關閉 EnableArtworkUpload 而且使用者不是管理員時回 403。
    func uploadPlaylistImage(id: String, data: Data, filename: String, mimeType: String) async throws {
        let boundary = "Verbatim-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"image\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        _ = try await request(
            "api/playlist/\(id)/image", method: "POST", body: body,
            contentType: "multipart/form-data; boundary=\(boundary)")
    }

    /// 移除自訂封面，恢復成歌曲封面拼貼。
    func removePlaylistImage(id: String) async throws {
        _ = try await request("api/playlist/\(id)/image", method: "DELETE")
    }

    /// 改名稱與規則。原生 API 的 PUT 會用整個物件覆蓋（缺的欄位會被清空），
    /// 所以先拿完整的原始 JSON，只換掉 name 和 rules，其他欄位原樣送回。
    func updateSmartPlaylist(id: String, name: String, rules: SmartCriteria) async throws {
        var object = try JSONDecoder().decode([String: JSONValue].self, from: await request("api/playlist/\(id)"))
        object["name"] = .string(name)
        object["rules"] = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(rules))
        _ = try await request("api/playlist/\(id)", method: "PUT", body: JSONEncoder().encode(object))
    }

    // MARK:

    private func login() async throws -> String {
        var req = URLRequest(url: credentials.baseURL.appending(path: "auth/login"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(["username": credentials.username, "password": credentials.password])
        let (data, response) = try await session.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
            let token = (try? JSONDecoder().decode([String: AnyDecodable].self, from: data))?["token"]?.string
        else { throw NativeError(message: "無法登入 Navidrome 原生 API") }
        self.token = token
        return token
    }

    /// token 過期（401）時重新登入一次再試。
    private func request(
        _ path: String, method: String = "GET", body: Data? = nil, contentType: String = "application/json"
    ) async throws -> Data {
        for attempt in 0..<2 {
            let token: String
            if attempt == 0, let cached = self.token { token = cached } else { token = try await login() }
            var req = URLRequest(url: credentials.baseURL.appending(path: path))
            req.httpMethod = method
            req.setValue("Bearer \(token)", forHTTPHeaderField: "x-nd-authorization")
            if let body {
                req.httpBody = body
                req.setValue(contentType, forHTTPHeaderField: "Content-Type")
            }
            let (data, response) = try await session.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 { self.token = nil; continue }
            guard (200..<300).contains(status) else {
                let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                throw NativeError(message: "Navidrome 回應 \(status)\(text.isEmpty ? "" : "：\(text)")", status: status)
            }
            // 伺服器會在回應標頭換發新 token
            if let fresh = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "x-nd-authorization"),
                fresh.hasPrefix("Bearer ")
            {
                self.token = String(fresh.dropFirst(7))
            }
            return data
        }
        throw NativeError(message: "Navidrome 登入已失效")
    }
}

/// 只為了從登入回應裡取 token 字串。
private struct AnyDecodable: Decodable {
    let string: String?
    init(from decoder: Decoder) throws {
        string = try? decoder.singleValueContainer().decode(String.self)
    }
}
