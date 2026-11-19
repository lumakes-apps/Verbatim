import XCTest

@testable import LosslessPlayer

final class SubsonicClientTests: XCTestCase {
    private let client = SubsonicClient(
        credentials: SubsonicCredentials(
            baseURL: URL(string: "https://music.example.com/navidrome")!, username: "alice", password: "sesame"),
        salt: "c19b2d")

    private func query(_ url: URL) -> [String: String] {
        Dictionary(
            uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map {
                ($0.name, $0.value ?? "")
            })
    }

    func testTokenMatchesSubsonicSpecExample() {
        // Subsonic API 文件的範例：md5("sesame" + "c19b2d")
        XCTAssertEqual(SubsonicClient.token(password: "sesame", salt: "c19b2d"), "26719a1196d2a940705a59634eb18eab")
    }

    func testRequestURLCarriesAuthAndKeepsPathPrefix() {
        let url = client.url("ping")
        XCTAssertEqual(url.path(), "/navidrome/rest/ping.view")
        let q = query(url)
        XCTAssertEqual(q["u"], "alice")
        XCTAssertEqual(q["t"], "26719a1196d2a940705a59634eb18eab")
        XCTAssertEqual(q["s"], "c19b2d")
        XCTAssertEqual(q["f"], "json")
        XCTAssertNil(q["p"], "不可以把明文密碼放進 URL")
    }

    func testStreamURLAlwaysRequestsRawFormat() {
        let q = query(client.streamURL(songID: "abc"))
        XCTAssertEqual(q["id"], "abc")
        XCTAssertEqual(q["format"], "raw")
        XCTAssertEqual(q["maxBitRate"], "0")
    }

    func testRedactionHidesCredentials() {
        let text = SubsonicClient.redacted(client.streamURL(songID: "abc"))
        XCTAssertFalse(text.contains("alice"))
        XCTAssertFalse(text.contains("26719a1196d2a940705a59634eb18eab"))
        XCTAssertFalse(text.contains("c19b2d"))
        XCTAssertTrue(text.contains("format=raw"))
    }

    func testNormalizeServerURL() {
        XCTAssertEqual(SubsonicClient.normalizeServerURL("music.example.com")?.absoluteString, "https://music.example.com")
        XCTAssertEqual(
            SubsonicClient.normalizeServerURL(" http://192.168.1.10:4533/ ")?.absoluteString, "http://192.168.1.10:4533")
        XCTAssertNil(SubsonicClient.normalizeServerURL(""))
        XCTAssertNil(SubsonicClient.normalizeServerURL("ftp://example.com"))
    }
}

final class SubsonicDecodingTests: XCTestCase {
    func testDecodesAlbumWithSongs() throws {
        // 取自 Navidrome 0.64 的實際回應（刪減欄位）
        let json = """
            {"subsonic-response":{"status":"ok","version":"1.16.1","type":"navidrome","serverVersion":"0.64.2 (10114574)",
            "openSubsonic":true,"album":{"id":"al1","name":"Blossom","artist":"IU","artistId":"ar1","coverArt":"al-al1",
            "songCount":2,"duration":400,"year":2021,"genres":[],"song":[
            {"id":"s1","title":"Good Day","album":"Blossom","artist":"IU","track":1,"size":30000000,"suffix":"flac",
             "duration":200,"bitRate":1411,"bitDepth":24,"samplingRate":96000,"channelCount":2,"albumId":"al1",
             "replayGain":{"trackGain":0}},
            {"id":"s2","title":"Feijão","suffix":"mp3","bitRate":192,"bitDepth":0,"samplingRate":44100,"size":5365035}]}}}
            """
        let response = try SubsonicResponse<Album>.decode(Data(json.utf8), bodyKey: "album")
        XCTAssertEqual(response.status, "ok")
        XCTAssertEqual(response.info.type, "navidrome")
        XCTAssertTrue(response.info.openSubsonic)
        let album = try XCTUnwrap(response.body)
        XCTAssertEqual(album.name, "Blossom")
        XCTAssertEqual(album.song?.count, 2)
        XCTAssertEqual(album.song?[0].formatLabel, "FLAC 24/96")
        XCTAssertEqual(album.song?[1].formatLabel, "MP3 192k", "bitDepth 0 代表有損格式，改顯示 bitrate")
        XCTAssertEqual(album.song?[1].size, 5_365_035)
    }

    func testDecodesArtistIndex() throws {
        let json = """
            {"subsonic-response":{"status":"ok","version":"1.16.1","artists":{"ignoredArticles":"The","index":[
            {"name":"#","artist":[{"id":"a1","name":"2 Mello","albumCount":1,"coverArt":"ar-a1"}]},
            {"name":"I","artist":[{"id":"a2","name":"IU","albumCount":12}]}]}}}
            """
        let index = try XCTUnwrap(SubsonicResponse<ArtistIndex>.decode(Data(json.utf8), bodyKey: "artists").body)
        XCTAssertEqual(index.index?.map(\.name), ["#", "I"])
        XCTAssertEqual(index.index?[1].artist?.first?.albumCount, 12)
    }

    func testDecodesErrorResponse() throws {
        let json = """
            {"subsonic-response":{"status":"failed","version":"1.16.1","error":{"code":40,"message":"Wrong username or password"}}}
            """
        let response = try SubsonicResponse<EmptyBody>.decode(Data(json.utf8), bodyKey: nil)
        XCTAssertEqual(response.status, "failed")
        XCTAssertEqual(response.error?.code, 40)
        XCTAssertEqual(SubsonicError.api(response.error!).errorDescription, "帳號或密碼錯誤")
    }

    func testFormatLabelWithFractionalRate() {
        let song = Song(
            id: "x", title: "x", album: nil, albumId: nil, artist: nil, artistId: nil, track: nil, discNumber: nil,
            duration: nil, year: nil, suffix: "flac", contentType: nil, bitRate: nil, size: nil, coverArt: nil,
            bitDepth: 24, samplingRate: 88200, channelCount: 2, replayGain: nil, starred: nil, userRating: nil)
        XCTAssertEqual(song.formatLabel, "FLAC 24/88.2")
    }
}

final class FormPostTests: XCTestCase {
    func testPostPutsParametersInBody() throws {
        let client = SubsonicClient(
            credentials: SubsonicCredentials(baseURL: URL(string: "https://m.example.com")!, username: "a", password: "p"),
            salt: "s1")
        let request = client.urlRequest("savePlayQueue", [URLQueryItem(name: "id", value: "a+b c")], post: true)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertNil(request.url?.query, "POST 時網址不帶參數（也不帶 token）")
        let body = String(data: try XCTUnwrap(request.httpBody), encoding: .utf8)!
        XCTAssertTrue(body.contains("id=a%2Bb%20c"), body)
        XCTAssertTrue(body.contains("u=a"))
    }

    func testQueueWindowKeepsCurrentInRange() {
        let ids = (0..<1000).map(String.init)
        let w = AppModel.window(ids, around: 990, size: 300)
        XCTAssertEqual(w.count, 300)
        XCTAssertTrue(w.contains("990"))
        XCTAssertEqual(AppModel.window(["a"], around: 0, size: 300), ["a"])
    }
}
