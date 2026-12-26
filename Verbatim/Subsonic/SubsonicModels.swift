import Foundation

// Subsonic / OpenSubsonic 回應模型。只宣告用得到的欄位；Navidrome 回傳的其他欄位會被忽略。

/// OpenSubsonic 的藝人參照（`artists` 陣列裡的一項）。
struct ArtistRef: Codable, Hashable, Sendable {
    let id: String
    let name: String
}

struct Song: Codable, Identifiable, Hashable, Sendable {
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
    /// 加星號的時間；nil = 沒加星號。
    var starred: String?
    /// 1–5；nil / 0 = 沒評分。
    var userRating: Int?
    /// 加入媒體庫的時間（ISO 8601）。
    var created: String? = nil
    /// OpenSubsonic：排序用標題（來自 TITLESORT 標籤，沒有時是小寫標題）。
    var sortName: String? = nil
    /// OpenSubsonic：所有參與的藝人（多歌手時有好幾位）。`artistId` 只是第一位。
    var artists: [ArtistRef]? = nil
    /// OpenSubsonic：上次播放的時間（ISO 8601，可能帶毫秒，例 `2026-12-23T17:32:00.552Z`）；沒播過是 nil。隨機的「少重複」用。
    var played: String? = nil

    /// 可以跳轉的藝人：有 `artists` 用它，否則退回 `artistId`＋`artist`。
    var artistLinks: [ArtistRef] {
        if let artists, !artists.isEmpty { return artists }
        if let artistId, let artist { return [ArtistRef(id: artistId, name: artist)] }
        return []
    }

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
struct ReplayGain: Codable, Hashable, Sendable {
    let trackGain: Double?
    let albumGain: Double?
    let trackPeak: Double?
    let albumPeak: Double?
}

struct Album: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let artist: String?
    let artistId: String?
    let coverArt: String?
    let songCount: Int?
    let duration: Int?
    let year: Int?
    let genre: String?
    let starred: String?
    /// 只有 getAlbum 會帶。
    let song: [Song]?
    /// OpenSubsonic：排序用名稱（來自 ALBUMSORT 標籤）。
    var sortName: String? = nil
}

struct Artist: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let albumCount: Int?
    let coverArt: String?
    /// 只有 getArtist 會帶。
    let album: [Album]?
    /// OpenSubsonic：排序用名稱（Navidrome 會用音樂檔的 ARTISTSORT 標籤，沒有標籤時是小寫的名稱）。
    var sortName: String? = nil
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

struct Playlist: Codable, Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let songCount: Int?
    let duration: Int?
    let owner: String?
    let coverArt: String?
    let readonly: Bool?
    /// 只有 getPlaylist 會帶。
    let entry: [Song]?
}

struct PlaylistList: Decodable, Sendable {
    let playlist: [Playlist]?
}

struct Starred: Decodable, Sendable {
    let artist: [Artist]?
    let album: [Album]?
    let song: [Song]?
}

/// 伺服器上保存的播放佇列（跨裝置接續播放）。
struct SavedPlayQueue: Decodable, Sendable {
    let entry: [Song]?
    let current: String?
    /// 毫秒。
    let position: Int?
    let changedBy: String?
}

/// OpenSubsonic songLyrics 擴充：`getLyricsBySongId`。
struct LyricsList: Decodable, Sendable {
    let structuredLyrics: [StructuredLyrics]?
}

struct StructuredLyrics: Decodable, Sendable, Equatable {
    struct Line: Decodable, Sendable, Equatable {
        /// 毫秒；未同步的歌詞沒有。
        let start: Int?
        let value: String
    }
    let lang: String?
    let synced: Bool
    /// 毫秒，正值代表歌詞要提早。
    let offset: Int?
    let line: [Line]?
}

/// 舊版 `getLyrics`（只有純文字）。
struct PlainLyrics: Decodable, Sendable {
    let value: String?
}

/// getScanStatus：lastScan 是 Navidrome 的擴充欄位，用來判斷本機快取的媒體庫資料是否過期。
struct ScanStatus: Decodable, Sendable {
    let scanning: Bool
    let count: Int?
    let lastScan: String?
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
            case .timedOut: return "連線逾時：確認網址、連接埠，以及「系統設定 › 隱私權與安全性 › 區域網路」是否允許 Verbatim"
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
