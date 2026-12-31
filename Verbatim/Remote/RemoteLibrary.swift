import AudioCore
import Foundation

/// 手機遙控的媒體庫 API：由 Mac 代為查詢 Navidrome，手機不需要伺服器帳密。
/// 只開放「讀取」與「播放」；編輯播放清單、伺服器管理留在 Mac 上。
enum RemoteDTO {
    struct ArtistRef: Codable, Equatable, Sendable {
        var id: String
        var name: String
    }

    struct Song: Codable, Sendable {
        var id: String
        var title: String
        var artist: String?
        var album: String?
        var albumID: String?
        var coverID: String?
        var duration: Int?
        var format: String
        var starred: Bool
        var rating: Int
        var artists: [ArtistRef]
    }

    struct Album: Codable, Sendable {
        var id: String
        var name: String
        var artist: String?
        var artistID: String?
        var coverID: String?
        var year: Int?
        var songCount: Int?
    }

    struct Artist: Codable, Sendable {
        var id: String
        var name: String
        var coverID: String?
        var albumCount: Int?
    }

    struct Playlist: Codable, Sendable {
        var id: String
        var name: String
        var coverID: String?
        var songCount: Int?
        var duration: Int?
        var owner: String?
    }

    struct Section<T: Codable & Sendable>: Codable, Sendable {
        var letter: String
        var items: [T]
    }

    struct LetterCount: Codable, Sendable {
        var letter: String
        var count: Int
    }

    struct AlbumDetail: Codable, Sendable {
        var album: Album
        var songs: [Song]
    }

    struct ArtistDetail: Codable, Sendable {
        var artist: Artist
        var albums: [Album]
        var appearances: [Song]
    }

    struct PlaylistDetail: Codable, Sendable {
        var playlist: Playlist
        var songs: [Song]
    }

    struct SearchResult: Codable, Sendable {
        var artists: [Artist]
        var albums: [Album]
        var songs: [Song]
    }

    struct Starred: Codable, Sendable {
        var artists: [Artist]
        var albums: [Album]
        var songs: [Song]
    }

    struct Lyrics: Codable, Sendable {
        struct Group: Codable, Sendable {
            var time: Double?
            var lines: [String]
        }
        var songID: String?
        var synced: Bool
        var groups: [Group]
    }

    struct Output: Codable, Sendable {
        struct Device: Codable, Sendable {
            var uid: String
            var name: String
        }
        struct Node: Codable, Sendable {
            var title: String
            var lines: [String]
            var notes: [String]
            var color: String
        }
        var mode: String
        var deviceUID: String
        var devices: [Device]
        var hogMode: Bool
        var quality: String?
        var qualityColor: String?
        var qualityExplanation: String?
        var nodes: [Node]
    }
}

extension RemoteControl {
    // MARK: 轉換（同時記住歌曲，之後手機用 ID 下播放指令時可以找回完整資料）

    func dto(_ song: Song) -> RemoteDTO.Song {
        songCache[song.id] = song
        return RemoteDTO.Song(
            id: song.id, title: song.title, artist: song.artist, album: song.album, albumID: song.albumId,
            coverID: song.coverArt, duration: song.duration, format: song.formatLabel,
            starred: model.isStarred(song), rating: model.rating(song),
            artists: song.artistLinks.map { RemoteDTO.ArtistRef(id: $0.id, name: $0.name) })
    }

    func dto(_ album: Album) -> RemoteDTO.Album {
        RemoteDTO.Album(
            id: album.id, name: album.name, artist: album.artist, artistID: album.artistId, coverID: album.coverArt,
            year: album.year, songCount: album.songCount)
    }

    func dto(_ artist: Artist) -> RemoteDTO.Artist {
        RemoteDTO.Artist(id: artist.id, name: artist.name, coverID: artist.coverArt, albumCount: artist.albumCount)
    }

    func dto(_ playlist: Playlist) -> RemoteDTO.Playlist {
        RemoteDTO.Playlist(
            id: playlist.id, name: playlist.name, coverID: playlist.coverArt, songCount: playlist.songCount,
            duration: playlist.duration, owner: playlist.owner)
    }

    // MARK: 路由

    /// 媒體庫相關的 GET；不是媒體庫路徑回傳 nil。
    func libraryRoute(_ request: HTTPRequest) async -> HTTPResponse? {
        guard request.method == "GET" else { return nil }
        let q = request.query
        do {
            switch request.path {
            case "/api/recent":
                guard let client = model.client else { return notConnected }
                let offset = Int(q["offset"] ?? "") ?? 0
                let size = min(60, Int(q["size"] ?? "") ?? 30)
                return .json(try await client.albumList(.newest, size: size, offset: offset).map(dto))
            case "/api/playlists":
                if model.playlists.isEmpty { await model.refreshPlaylists() }
                return .json(model.playlists.map(dto))
            case "/api/playlist":
                guard let client = model.client, let id = q["id"] else { return notConnected }
                let p = try await client.playlist(id: id)
                return .json(RemoteDTO.PlaylistDetail(playlist: dto(p), songs: (p.entry ?? []).map(dto)))
            case "/api/album":
                guard let client = model.client, let id = q["id"] else { return notConnected }
                let a = try await client.album(id: id)
                return .json(RemoteDTO.AlbumDetail(album: dto(a), songs: (a.song ?? []).map(dto)))
            case "/api/artist":
                guard let client = model.client, let id = q["id"] else { return notConnected }
                let a = try await client.artist(id: id)
                let albums = a.album ?? []
                let appearances = await client.appearances(
                    ofArtist: id, name: a.name, excluding: Set(albums.map(\.id)))
                return .json(
                    RemoteDTO.ArtistDetail(artist: dto(a), albums: albums.map(dto), appearances: appearances.map(dto)))
            case "/api/starred":
                guard let client = model.client else { return notConnected }
                let s = try await client.starred()
                return .json(
                    RemoteDTO.Starred(
                        artists: (s.artist ?? []).map(dto), albums: (s.album ?? []).map(dto),
                        songs: (s.song ?? []).map(dto)))
            case "/api/search":
                guard let client = model.client else { return notConnected }
                let text = (q["q"] ?? "").trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { return .json(RemoteDTO.SearchResult(artists: [], albums: [], songs: [])) }
                let r = try await client.search(text, artistCount: 12, albumCount: 20, songCount: 50)
                return .json(
                    RemoteDTO.SearchResult(
                        artists: (r.artist ?? []).map(dto), albums: (r.album ?? []).map(dto),
                        songs: (r.song ?? []).map(dto)))
            case "/api/albums":
                let all = try await model.libraryList("albums") { try await requireClient().allAlbums() }
                return .json(
                    ArtistIndexing.grouped(all, name: \.name, sortName: \.sortName).map {
                        RemoteDTO.Section(letter: $0.letter, items: $0.items.map(dto))
                    })
            case "/api/artists":
                let all = try await model.libraryList("artists") { try await requireClient().allArtists() }
                return .json(
                    ArtistIndexing.grouped(all, name: \.name, sortName: \.sortName).map {
                        RemoteDTO.Section(letter: $0.letter, items: $0.items.map(dto))
                    })
            case "/api/songs/index":
                let sections = try await songSections()
                return .json(sections.map { RemoteDTO.LetterCount(letter: $0.letter, count: $0.items.count) })
            case "/api/songs":
                // 歌曲可能上萬首：一次只給一個字母
                let letter = q["letter"] ?? "A"
                let section = try await songSections().first { $0.letter == letter }
                return .json((section?.items ?? []).map(dto))
            case "/api/lyrics":
                guard let song = model.player.current else {
                    return .json(RemoteDTO.Lyrics(songID: nil, synced: false, groups: []))
                }
                let timeline = await model.lyrics(for: song)
                return .json(
                    RemoteDTO.Lyrics(
                        songID: song.id, synced: timeline?.synced ?? false,
                        groups: (timeline?.groups ?? []).map { .init(time: $0.time, lines: $0.lines) }))
            case "/api/output":
                return .json(outputSnapshot())
            default:
                return nil
            }
        } catch {
            return .text(502, "Navidrome：\(error.localizedDescription)")
        }
    }

    private var notConnected: HTTPResponse { .text(503, "Mac 尚未連線到 Navidrome") }

    private func requireClient() throws -> SubsonicClient {
        guard let client = model.client else { throw SubsonicError.invalidResponse("尚未連線") }
        return client
    }

    /// 歌曲依字母分段（算一次留著；媒體庫重新同步或換伺服器後重算）。
    func songSections() async throws -> [(letter: String, items: [Song])] {
        let key = "\(model.servers.currentID?.uuidString ?? "")-\(model.libraryRevision)"
        if let cached = songSectionsCache, cached.key == key { return cached.sections }
        let all = try await model.libraryList("songs") { try await requireClient().allSongs() }
        let sections = ArtistIndexing.grouped(all, name: \.title, sortName: \.sortName)
        songSectionsCache = (key, sections)
        return sections
    }

    func outputSnapshot() -> RemoteDTO.Output {
        let devices = ((try? AudioDevice.outputDevices()) ?? []).map { RemoteDTO.Output.Device(uid: $0.uid, name: $0.name) }
        let player = model.player
        return RemoteDTO.Output(
            mode: model.output.mode.rawValue, deviceUID: model.output.deviceUID, devices: devices,
            hogMode: model.output.hogMode, quality: player.quality?.title, qualityColor: player.quality.map(Self.hex),
            qualityExplanation: player.outputRateWarning ?? SignalPath.limitingReasons(player.signalPath) ?? player.quality?.explanation,
            nodes: player.signalPath.map {
                RemoteDTO.Output.Node(title: $0.title, lines: $0.lines, notes: $0.notes, color: Self.hex($0.quality))
            })
    }

    // MARK: 播放指令（以歌曲 ID 指定）

    /// 記憶體裡沒有手機指定的歌時（例如 Mac 重開過），依來源重新載入那份清單。
    func loadContext(_ context: String) async {
        let parts = context.split(separator: ":", maxSplits: 1).map(String.init)
        let kind = parts.first ?? ""
        let value = parts.count > 1 ? parts[1] : ""
        guard let client = model.client else { return }
        var songs: [Song] = []
        do {
            switch kind {
            case "album": songs = try await client.album(id: value).song ?? []
            case "playlist": songs = try await client.playlist(id: value).entry ?? []
            case "starred": songs = try await client.starred().song ?? []
            case "search": songs = try await client.search(value, artistCount: 0, albumCount: 0, songCount: 50).song ?? []
            case "songs": songs = try await songSections().first { $0.letter == value }?.items ?? []
            case "artist":
                let artist = try await client.artist(id: value)
                let albums = artist.album ?? []
                for album in albums { songs += (try? await client.album(id: album.id).song) ?? [] }
                songs += await client.appearances(ofArtist: value, name: artist.name, excluding: Set(albums.map(\.id)))
            default: break
            }
        } catch {
            Self.log.error("loadContext \(kind, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
        for song in songs { songCache[song.id] = song }
    }

    func songs(for ids: [String]?) -> [Song] {
        (ids ?? []).compactMap { songCache[$0] }
    }
}
