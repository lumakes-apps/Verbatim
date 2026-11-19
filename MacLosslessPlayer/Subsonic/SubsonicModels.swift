import Foundation

// Subsonic / OpenSubsonic 回應模型。只宣告用得到的欄位；Navidrome 回傳的其他欄位會被忽略。

struct Song: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let album: String?
    let albumId: String?
    let artist: String?
    let artistId: String?
    let track: Int?
    let discNumber: Int?
    let duration: Int?
    let year: Int?
    let suffix: String?
    let contentType: String?
    let bitRate: Int?
    let size: Int64?
    let coverArt: String?
    // OpenSubsonic
    let bitDepth: Int?
    let samplingRate: Int?
    let channelCount: Int?
    let replayGain: ReplayGain?

    /// 例：`FLAC 24/96`、`MP3 320k`。
    var formatLabel: String {
        let codec = (suffix ?? "").uppercased()
        if let bits = bitDepth, bits > 0, let rate = samplingRate, rate > 0 {
            return "\(codec) \(bits)/\(Self.kHz(rate))"
        }
        if let bitRate, bitRate > 0 { return "\(codec) \(bitRate)k" }
        return codec
    }

    static func kHz(_ rate: Int) -> String {
        rate % 1000 == 0 ? "\(rate / 1000)" : String(format: "%.1f", Double(rate) / 1000)
    }
}

/// OpenSubsonic 的 ReplayGain 欄位（dB 與線性峰值）。Navidrome 沒有資料時會給 0。
struct ReplayGain: Decodable, Hashable, Sendable {
    let trackGain: Double?
    let albumGain: Double?
    let trackPeak: Double?
    let albumPeak: Double?
}

struct Album: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let artist: String?
    let artistId: String?
    let coverArt: String?
    let songCount: Int?
    let duration: Int?
    let year: Int?
    let genre: String?
    /// 只有 getAlbum 會帶。
    let song: [Song]?
}

struct Artist: Decodable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let albumCount: Int?
    let coverArt: String?
    /// 只有 getArtist 會帶。
    let album: [Album]?
}

struct ArtistIndex: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let name: String
        let artist: [Artist]?
    }
    let index: [Entry]?
}

struct AlbumList: Decodable, Sendable {
    let album: [Album]?
}

struct SearchResult: Decodable, Sendable {
    let artist: [Artist]?
    let album: [Album]?
    let song: [Song]?
}

struct OpenSubsonicExtension: Decodable, Hashable, Sendable {
    let name: String
    let versions: [Int]
}

struct ServerInfo: Equatable, Sendable {
    let type: String?
    let serverVersion: String?
    let openSubsonic: Bool
}

struct SubsonicAPIError: Decodable, Equatable, Sendable {
    let code: Int
    let message: String?
}

enum SubsonicError: LocalizedError, Equatable {
    case api(SubsonicAPIError)
    case http(Int)
    case invalidResponse(String)
    case invalidServerURL
    case network(URLError)

    var errorDescription: String? {
        switch self {
        case .api(let e):
            switch e.code {
            case 40: return "帳號或密碼錯誤"
            case 41: return "伺服器不支援 token 驗證"
            case 50: return "這個帳號沒有權限"
            case 70: return "找不到資料"
            default: return e.message ?? "伺服器錯誤（\(e.code)）"
            }
        case .http(let status): return "伺服器回應 HTTP \(status)"
        case .invalidResponse(let detail): return "無法解讀伺服器回應：\(detail)"
        case .invalidServerURL: return "伺服器網址格式不正確"
        case .network(let e):
            switch e.code {
            case .timedOut: return "連線逾時：確認網址、連接埠，以及「系統設定 › 隱私權與安全性 › 區域網路」是否允許 LosslessPlayer"
            case .appTransportSecurityRequiresSecureConnection:
                return "這個網址需要 https（只有區網位址可以用 http）"
            case .cannotFindHost: return "找不到伺服器，請確認網址"
            case .cannotConnectToHost: return "伺服器拒絕連線，請確認連接埠與 Navidrome 是否在執行"
            case .notConnectedToInternet: return "目前沒有網路連線"
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot:
                return "伺服器的 HTTPS 憑證不受信任"
            default: return e.localizedDescription
            }
        }
    }
}

/// `{"subsonic-response": {status, error?, <bodyKey>: Body}}`。Body 放在哪個 key 由呼叫端指定。
struct SubsonicResponse<Body: Decodable>: Decodable {
    static var bodyKeyUserInfo: CodingUserInfoKey { CodingUserInfoKey(rawValue: "subsonicBodyKey")! }

    let status: String
    let error: SubsonicAPIError?
    let info: ServerInfo
    let body: Body?

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(_ s: String) { stringValue = s }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        let outer = try decoder.container(keyedBy: Key.self)
        let inner = try outer.nestedContainer(keyedBy: Key.self, forKey: Key("subsonic-response"))
        status = try inner.decode(String.self, forKey: Key("status"))
        error = try inner.decodeIfPresent(SubsonicAPIError.self, forKey: Key("error"))
        info = ServerInfo(
            type: try inner.decodeIfPresent(String.self, forKey: Key("type")),
            serverVersion: try inner.decodeIfPresent(String.self, forKey: Key("serverVersion")),
            openSubsonic: try inner.decodeIfPresent(Bool.self, forKey: Key("openSubsonic")) ?? false)
        if let key = decoder.userInfo[Self.bodyKeyUserInfo] as? String, inner.contains(Key(key)) {
            body = try inner.decode(Body.self, forKey: Key(key))
        } else {
            body = nil
        }
    }

    static func decode(_ data: Data, bodyKey: String?) throws -> SubsonicResponse<Body> {
        let decoder = JSONDecoder()
        if let bodyKey { decoder.userInfo[bodyKeyUserInfo] = bodyKey }
        do {
            return try decoder.decode(Self.self, from: data)
        } catch {
            throw SubsonicError.invalidResponse(String(describing: error))
        }
    }
}

/// ping 之類沒有內容的回應。
struct EmptyBody: Decodable, Sendable {}
