import XCTest

@testable import Verbatim

/// 下載的共用規則（DownloadPolicy）和佇列檔（DownloadJob，含舊版 pending.json）。見 docs/DOWNLOADS-V2.md。
final class DownloadPolicyTests: XCTestCase {
    private func category(_ error: any Error) -> DownloadPolicy.Category { DownloadPolicy.classify(error).category }

    // MARK: 錯誤分類

    func testWaitingErrors() {
        for code: URLError.Code in [.notConnectedToInternet, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed] {
            XCTAssertEqual(category(URLError(code)), .waiting, "\(code)")
        }
        XCTAssertEqual(DownloadPolicy.classify(URLError(.dataNotAllowed)).reason, "等待 Wi‑Fi")
    }

    func testTransientErrors() {
        for code: URLError.Code in [.cannotParseResponse, .timedOut, .networkConnectionLost, .cannotConnectToHost] {
            XCTAssertEqual(category(URLError(code)), .transient, "\(code)")
        }
        XCTAssertEqual(DownloadPolicy.classify(URLError(.cannotParseResponse)).reason, "伺服器回應有問題")
        // 背景 URLSession 交回來的是 NSError
        XCTAssertEqual(category(NSError(domain: NSURLErrorDomain, code: -1017)), .transient)
        // 下載檔驗證失敗（拿到的不是音檔）
        XCTAssertEqual(category(SubsonicError.invalidResponse("預期音訊，收到 application/json")), .transient)
        XCTAssertEqual(category(SubsonicError.api(SubsonicAPIError(code: 0, message: "x"))), .transient)
    }

    func testHTTPStatus() {
        XCTAssertNil(DownloadPolicy.classify(status: 200))
        XCTAssertNil(DownloadPolicy.classify(status: 206))
        for status in [500, 502, 503, 504, 429, 408] {
            XCTAssertEqual(DownloadPolicy.classify(status: status)?.category, .transient, "\(status)")
        }
        for status in [404, 410] {
            XCTAssertEqual(DownloadPolicy.classify(status: status)?.category, .permanent(pausesQueue: false))
            XCTAssertEqual(DownloadPolicy.classify(status: status)?.reason, "伺服器上沒有這首")
        }
        for status in [401, 403] {
            XCTAssertEqual(DownloadPolicy.classify(status: status)?.category, .permanent(pausesQueue: true))
        }
        XCTAssertEqual(DownloadPolicy.classify(status: 400)?.category, .permanent(pausesQueue: false))
        // FileDownloader.validate 丟的 HTTP 錯誤走同一套
        XCTAssertEqual(category(SubsonicError.http(502)), .transient)
        XCTAssertEqual(category(SubsonicError.http(404)), .permanent(pausesQueue: false))
    }

    func testPermanentErrors() {
        XCTAssertEqual(category(SubsonicError.api(SubsonicAPIError(code: 40, message: nil))), .permanent(pausesQueue: true))
        XCTAssertEqual(category(SubsonicError.api(SubsonicAPIError(code: 70, message: nil))), .permanent(pausesQueue: false))
        let full = DownloadPolicy.classify(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError))
        XCTAssertEqual(full, DownloadPolicy.Failure(category: .permanent(pausesQueue: true), reason: "空間不足"))
        XCTAssertEqual(category(NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))), .permanent(pausesQueue: true))
    }

    // MARK: 重試

    func testRetryDelays() {
        let base = (1...5).map { DownloadPolicy.retryDelay(attempt: $0, jitter: 0) }
        XCTAssertEqual(base, [2, 4, 8, 16, 32])
        XCTAssertNil(DownloadPolicy.retryDelay(attempt: 6, jitter: 0), "最多 5 次")
        XCTAssertNil(DownloadPolicy.retryDelay(attempt: 0, jitter: 0))
        // ±20%
        XCTAssertEqual(DownloadPolicy.retryDelay(attempt: 3, jitter: 1)!, 9.6, accuracy: 1e-9)
        XCTAssertEqual(DownloadPolicy.retryDelay(attempt: 3, jitter: -1)!, 6.4, accuracy: 1e-9)
        for _ in 0..<200 {
            let d = DownloadPolicy.retryDelay(attempt: 5)!
            XCTAssertTrue((25.6...38.4).contains(d) && d <= 60, "\(d)")
        }
    }

    // MARK: 同時進行的任務數

    func testSlotsToFill() {
        // 前景：照設定值，跑滿就不補
        XCTAssertEqual(DownloadPolicy.slotsToFill(running: 0, inBackground: false, limit: 2), 2)
        XCTAssertEqual(DownloadPolicy.slotsToFill(running: 1, inBackground: false, limit: 2), 1)
        XCTAssertEqual(DownloadPolicy.slotsToFill(running: 2, inBackground: false, limit: 2), 0)
        // 背景：補到一批（預設 40）
        XCTAssertEqual(DownloadPolicy.backgroundBatch, 40)
        XCTAssertEqual(DownloadPolicy.slotsToFill(running: 2, inBackground: true, limit: 2), 38)
        XCTAssertEqual(DownloadPolicy.slotsToFill(running: 5, inBackground: true, limit: 2, batch: 10), 5)
        // 回到前景：背景留下的 30 個不取消，等它們跑完才補
        XCTAssertEqual(DownloadPolicy.slotsToFill(running: 30, inBackground: false, limit: 2), 0)
    }

    func testCircuitBreakerOpensAfterTenAndResets() {
        var breaker = DownloadPolicy.CircuitBreaker()
        for _ in 1..<10 { XCTAssertFalse(breaker.recordExhausted()) }
        XCTAssertTrue(breaker.recordExhausted(), "第 10 首")
        breaker.reset()
        XCTAssertEqual(breaker.consecutive, 0)
        XCTAssertFalse(breaker.recordExhausted())
    }

    func testThrottleHalvesAndRecovers() {
        var t = DownloadPolicy.Throttle()
        XCTAssertEqual(t.limit(6), 6)
        t.transientError(parallel: 6)
        XCTAssertEqual(t.limit(6), 3)
        t.transientError(parallel: 6)
        XCTAssertEqual(t.limit(6), 1)
        t.transientError(parallel: 6)
        XCTAssertEqual(t.limit(6), 1, "最少 1")
        for _ in 1..<10 { t.success(parallel: 6) }
        XCTAssertEqual(t.limit(6), 1, "要連續成功 10 首")
        t.success(parallel: 6)
        XCTAssertEqual(t.limit(6), 2)
        // 中途又失敗：重新計算
        for _ in 1...5 { t.success(parallel: 6) }
        t.transientError(parallel: 6)
        XCTAssertEqual(t.limit(6), 1)
        for _ in 1...50 { t.success(parallel: 6) }
        XCTAssertEqual(t.limit(6), 6, "最多回到設定值")
        XCTAssertNil(t.cap)
        // 設定值比降速後的還小：照設定值
        t.transientError(parallel: 6)
        XCTAssertEqual(t.limit(2), 2)
    }

    // MARK: 佇列檔（pending.json）

    /// 舊版的格式（2026-12-26，狀態只有 waiting／done／failed，沒有 attempts 等欄位），欄位照使用者手機上的真實檔案。
    func testDecodesLegacyPendingFile() throws {
        let json = """
            [{"song":{"id":"a","title":"APT.","suffix":"flac","size":40579950,"track":1,"discNumber":1,
              "artists":[{"id":"x","name":"ROSÉ"}],"created":"2026-11-23T15:18:50.441669389Z","sortName":"apt.",
              "played":"2026-12-17T09:00:31.117Z","replayGain":{"trackPeak":1,"trackGain":-9.75}},
              "serverID":"8C6326F9-02F3-4763-932D-5EAE9C131584","key":"playlist:P","state":"done"},
             {"song":{"id":"b","title":"B"},"serverID":"8C6326F9-02F3-4763-932D-5EAE9C131584","key":"playlist:P",
              "state":"waiting"},
             {"song":{"id":"c","title":"C"},"serverID":"8C6326F9-02F3-4763-932D-5EAE9C131584","key":"playlist:P",
              "state":"failed","error":"無法剖析回應"}]
            """
        let jobs = try XCTUnwrap(DownloadJob.decodeList(Data(json.utf8)))
        XCTAssertEqual(jobs.map(\.state), [.done, .downloading, .failed])
        XCTAssertEqual(jobs[2].error, "無法剖析回應")
        XCTAssertEqual(jobs.map(\.attempts), [0, 0, 0])
        XCTAssertEqual(jobs[0].song.size, 40579950)
        XCTAssertEqual(jobs[0].song.artists?.first?.name, "ROSÉ")
    }

    func testRoundTripAndLossyDecode() throws {
        var job = DownloadJob(serverID: UUID(), key: "album:1", song: song("s"), state: .retrying)
        job.attempts = 3
        job.retryAt = Date(timeIntervalSinceReferenceDate: 1000)
        job.error = "伺服器回應有問題"
        job.detail = "NSURLErrorDomain -1017"
        let data = try JSONEncoder().encode([job])
        let back = try XCTUnwrap(DownloadJob.decodeList(data)?.first)
        XCTAssertEqual(back.state, .retrying)
        XCTAssertEqual(back.attempts, 3)
        XCTAssertEqual(back.retryAt, job.retryAt)
        XCTAssertEqual(back.detail, job.detail)

        // 一筆壞掉（少了 song）、一筆狀態不認得：壞的略過，不認得的放回排隊
        let mixed = """
            [{"serverID":"8C6326F9-02F3-4763-932D-5EAE9C131584","key":"k","state":"done"},
             {"song":{"id":"b","title":"B"},"serverID":"8C6326F9-02F3-4763-932D-5EAE9C131584","key":"k","state":"later"}]
            """
        XCTAssertEqual(DownloadJob.decodeList(Data(mixed.utf8))?.map(\.state), [.queued])
        XCTAssertNil(DownloadJob.decodeList(Data("{}".utf8)), "不是陣列")
    }

    /// 使用者手機上的真實檔案（1,099 首，有 waiting／done／failed）：有放在 /tmp/vb-monitor/pending.json 才跑，檔案不進 repo。
    func testDecodesRealLegacySampleIfPresent() throws {
        let url = URL(fileURLWithPath: "/tmp/vb-monitor/pending.json")
        guard let data = try? Data(contentsOf: url) else { throw XCTSkip("沒有 \(url.path)") }
        let raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let jobs = try XCTUnwrap(DownloadJob.decodeList(data))
        XCTAssertEqual(jobs.count, raw.count, "每一筆都要讀得進來")
        func rawCount(_ s: String) -> Int { raw.count { $0["state"] as? String == s } }
        XCTAssertEqual(jobs.count { $0.state == .downloading }, rawCount("waiting"))
        XCTAssertEqual(jobs.count { $0.state == .done }, rawCount("done"))
        XCTAssertEqual(jobs.count { $0.state == .failed }, rawCount("failed"))
        XCTAssertEqual(
            jobs.filter { $0.state == .failed }.compactMap(\.error).count, raw.count { $0["error"] is String },
            "失敗原因都留著")
        // 存回去再讀一次（新版會用新格式覆蓋），筆數和狀態不變
        let again = try XCTUnwrap(DownloadJob.decodeList(try JSONEncoder().encode(jobs)))
        XCTAssertEqual(again.map(\.state), jobs.map(\.state))
        XCTAssertEqual(again.map(\.song.id), jobs.map(\.song.id))
    }

    private func song(_ id: String) -> Song {
        Song(
            id: id, title: id, album: nil, albumId: nil, artist: nil, artistId: nil, track: nil, discNumber: nil,
            duration: nil, year: nil, suffix: "flac", contentType: nil, bitRate: nil, size: nil, coverArt: nil,
            bitDepth: nil, samplingRate: nil, channelCount: nil, replayGain: nil, starred: nil, userRating: nil)
    }
}
