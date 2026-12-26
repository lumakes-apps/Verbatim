import XCTest

/// 離線下載：在 demo 伺服器下載一張小專輯 → 狀態變成「已下載」→ 出現在「已下載」頁 → 離線時打開下載詳情能播 → 移除後消失。
/// 小專輯是最近加入裡最短的一張（`VERBATIM_DEBUG_PUSH=small-album`，約 20 MB）；demo 伺服器偶爾很慢，等待都放寬。
/// 下載詳情頁（第二層）的分段、單首重試、全部重試、暫停／繼續、停止下載、移除用 `VERBATIM_DEBUG_DOWNLOAD_STATES` 的假資料（不會真的下載）。
final class DownloadUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testDownloadAlbumPlayOfflineAndRemove() throws {
        let app = XCUIApplication()

        // 1. 打開小專輯，上次測試留下的先移除，再下載
        launch(app, ["VERBATIM_DEBUG_TAB": "albums", "VERBATIM_DEBUG_PUSH": "small-album"]) {
            app.buttons["download.toolbar"].waitForExistence(timeout: 45)
        }
        let button = app.buttons["download.toolbar"]
        let title = app.staticTexts["album.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let albumName = title.label
        let before = button.label
        if before == "下載中" {
            // 下載中：進度圈打開下載詳情，從那裡移除這組
            button.tap()
            removeFromDetail(app)
        } else if before != "下載" {
            // 已下載、缺少 N 首：確認的 popover 打開後讀不到工具列的按鈕，先記下狀態
            button.tap()
            let remove = app.buttons["移除下載"]
            XCTAssertTrue(remove.waitForExistence(timeout: 5), "沒有移除的確認")
            remove.tap()
        }
        XCTAssertTrue(waitUntil(timeout: 10) { button.label == "下載" && button.isEnabled }, "下載鈕不是「下載」（\(button.label)）")
        button.tap()
        XCTAssertTrue(
            waitUntil(timeout: 180) { button.label == "已下載" }, "「\(albumName)」沒有下載完（現在是「\(button.label)」）")
        save(XCUIScreen.main.screenshot(), name: "ios-dl-uitest-downloaded")

        // 2. 離線（VERBATIM_DEBUG_OFFLINE）打開「已下載」頁，點進去是下載詳情（只用本機紀錄，連不上也打得開），
        //    再打開專輯：只顯示已下載的曲目，按播放能播
        app.terminate()
        launch(app, ["VERBATIM_DEBUG_OFFLINE": "1", "VERBATIM_DEBUG_PUSH": "downloads"]) {
            app.navigationBars["已下載"].waitForExistence(timeout: 30)
        }
        let item = app.buttons.matching(
            NSPredicate(format: "identifier == 'downloads.item' AND label CONTAINS %@", albumName)
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "「已下載」頁沒有「\(albumName)」")
        item.tap()
        let status = app.staticTexts["downloadDetail.status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10), "離線時打不開下載詳情")
        XCTAssertEqual(status.label, "已下載")
        XCTAssertFalse(app.buttons["downloadDetail.stop"].exists, "下載完了不該有「停止下載」")
        save(XCUIScreen.main.screenshot(), name: "dl-v2-uitest-offline-detail")
        app.buttons["downloadDetail.open"].tap()
        XCTAssertTrue(app.staticTexts["離線：只顯示已下載的曲目"].waitForExistence(timeout: 20), "專輯頁沒有離線提示")
        XCTAssertEqual(app.buttons["download.toolbar"].label, "已下載")
        app.buttons["播放"].firstMatch.tap()
        XCTAssertTrue(app.buttons["暫停"].waitForExistence(timeout: 20), "離線時已下載的專輯播不起來")
        let mini = app.descendants(matching: .any)["miniPlayer.title"]
        XCTAssertTrue(mini.waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertTrue(app.buttons["暫停"].exists, "播了一下就停了")
        save(XCUIScreen.main.screenshot(), name: "ios-dl-uitest-offline-album")

        // 3. 回到線上，在「已下載」頁左滑移除，這張專輯就不見了
        app.terminate()
        launch(app, ["VERBATIM_DEBUG_PUSH": "downloads"]) {
            app.navigationBars["已下載"].waitForExistence(timeout: 30)
        }
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        item.swipeLeft()
        let remove = app.buttons["移除"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "左滑沒有「移除」")
        remove.tap()
        XCTAssertTrue(item.waitForNonExistence(timeout: 10), "移除後「\(albumName)」還在")
    }

    /// 下載詳情頁：分段（失敗 → 下載中 → 排隊／等待 → 已完成，已完成預設收合）、每首的狀態、單首重試、全部重試、
    /// 暫停／繼續、停止下載（保留已下載的）、回到第一層、移除這組。假資料見 DownloadManager.installDebugStates。
    @MainActor
    func testDownloadDetailSectionsRetryPauseStopRemove() throws {
        let app = XCUIApplication()
        launch(app, ["VERBATIM_DEBUG_DOWNLOAD_STATES": "detail"]) {
            app.buttons["downloadDetail.retryAll"].waitForExistence(timeout: 45)
        }
        let status = app.staticTexts["downloadDetail.status"]
        let counts = app.staticTexts["downloadDetail.counts"]
        let retryAll = app.buttons["downloadDetail.retryAll"]
        XCTAssertEqual(status.label, "下載中")
        XCTAssertTrue(counts.label.hasPrefix("完成 5／失敗 3／剩 4／"), counts.label)
        XCTAssertEqual(retryAll.label, "全部重試（3）")

        // 分段與每首的狀態
        XCTAssertTrue(app.staticTexts["失敗"].exists)
        XCTAssertTrue(app.staticTexts["伺服器上沒有這首"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "downloadDetail.retry").count, 3, "每首失敗的都有重試鈕")
        let list = app.collectionViews.firstMatch
        list.swipeUp()
        XCTAssertTrue(app.staticTexts["排隊／等待"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '重試中（第 2 次）'")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["等待網路"].exists)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' MB' AND label CONTAINS '／'")).firstMatch.exists, "下載中要有 MB")
        // 已完成預設收合，點段標題展開
        let doneRows = app.descendants(matching: .any).matching(identifier: "downloadDetail.done")
        XCTAssertEqual(doneRows.count, 0, "已完成預設要收合")
        app.buttons["downloadDetail.doneHeader"].tap()
        XCTAssertTrue(doneRows.firstMatch.waitForExistence(timeout: 5), "展開後沒有已完成的歌")
        save(XCUIScreen.main.screenshot(), name: "dl-v2-uitest-detail-lower")
        list.swipeDown()
        list.swipeDown()

        // 單首重試：失敗少一首，全部重試的數字跟著變
        app.buttons.matching(identifier: "downloadDetail.retry").firstMatch.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { retryAll.label == "全部重試（2）" }, retryAll.label)
        // 全部重試：失敗段消失
        retryAll.tap()
        XCTAssertTrue(retryAll.waitForNonExistence(timeout: 5), "全部重試後還有失敗")
        XCTAssertFalse(app.staticTexts["失敗"].exists)
        XCTAssertTrue(counts.label.hasPrefix("完成 5／失敗 0／剩 7／"), counts.label)

        // 暫停／繼續
        app.buttons["downloadDetail.pause"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) { status.label == "已暫停" }, status.label)
        app.buttons["downloadDetail.resume"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) { status.label == "下載中" }, status.label)

        // 停止下載：還沒完成的取消，已下載的留著，可以「下載剩下的」
        let stop = app.buttons["downloadDetail.stop"]
        for _ in 0..<4 where !stop.isHittable { list.swipeUp() }
        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 5), "停止下載後按鈕還在")
        list.swipeDown()
        list.swipeDown()
        XCTAssertTrue(waitUntil(timeout: 5) { status.label == "部分下載" }, status.label)
        XCTAssertTrue(app.buttons["downloadDetail.downloadRest"].exists, "沒有「下載剩下的」")
        XCTAssertEqual(app.buttons["downloadDetail.downloadRest"].label, "下載剩下的 7 首")

        // 回到第一層：這一組移到「專輯」，顯示 5／12 首；點進去還是下載詳情，移除這組後消失
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["已下載"].waitForExistence(timeout: 5))
        let item = app.buttons.matching(
            NSPredicate(format: "identifier == 'downloads.item' AND label CONTAINS '5／12 首'")
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "停止下載後第一層沒有「5／12 首」")
        item.tap()
        removeFromDetail(app)
        XCTAssertTrue(item.waitForNonExistence(timeout: 10), "移除後還在")
    }

    /// 專輯頁下載中時，工具列的進度圈打開這一組的下載詳情（不再只問要不要取消）。
    @MainActor
    func testToolbarRingOpensDownloadDetail() throws {
        let app = XCUIApplication()
        launch(app, ["VERBATIM_DEBUG_DOWNLOAD_STATES": "album"]) {
            app.buttons["download.toolbar"].waitForExistence(timeout: 45)
        }
        let button = app.buttons["download.toolbar"]
        XCTAssertTrue(waitUntil(timeout: 10) { button.label == "下載中" }, button.label)
        button.tap()
        XCTAssertTrue(app.staticTexts["downloadDetail.status"].waitForExistence(timeout: 5), "進度圈沒有打開下載詳情")
        XCTAssertTrue(app.buttons["downloadDetail.retryAll"].exists)
    }

    // MARK: - 工具

    /// 在下載詳情頁按「移除這組」並確認，回到上一頁。
    @MainActor
    private func removeFromDetail(_ app: XCUIApplication) {
        let remove = app.buttons["downloadDetail.remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "沒有打開下載詳情")
        let list = app.collectionViews.firstMatch
        for _ in 0..<6 where !remove.isHittable { list.swipeUp() }
        remove.tap()
        let confirm = app.buttons["移除"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "沒有移除的確認")
        confirm.tap()
        XCTAssertTrue(remove.waitForNonExistence(timeout: 10), "移除後沒有回到上一頁")
    }

    /// 帶 demo 伺服器啟動；demo 偶爾載不到（DebugLaunch 不重試），`ready` 沒成立就重新啟動，最多三次。
    @MainActor
    private func launch(_ app: XCUIApplication, _ env: [String: String], ready: () -> Bool) {
        app.launchEnvironment = ["VERBATIM_DEBUG_SERVER": "https://demo.navidrome.org|demo|demo"].merging(env) { $1 }
        var opened = false
        for _ in 1...3 where !opened {
            app.launch()
            opened = ready()
            if !opened { app.terminate() }
        }
        XCTAssertTrue(opened, "畫面沒有打開（demo 伺服器連不上？）")
        sleep(1)
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date.now.addingTimeInterval(timeout)
        while Date.now < deadline {
            if condition() { return true }
            RunLoop.current.run(until: .now.addingTimeInterval(0.25))
        }
        return condition()
    }

    /// 截圖存成附件（xcresult 裡），也寫一份到 /tmp/<name>.png 方便直接看。
    private func save(_ screenshot: XCUIScreenshot, name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        try? screenshot.pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/\(name).png"))
    }
}
