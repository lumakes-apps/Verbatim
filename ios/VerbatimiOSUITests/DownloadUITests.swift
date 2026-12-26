import XCTest

/// 離線下載：在 demo 伺服器下載一張小專輯 → 狀態變成「已下載」→ 出現在「已下載」頁 → 離線時能播 → 移除後消失。
/// 小專輯是最近加入裡最短的一張（`VERBATIM_DEBUG_PUSH=small-album`，約 20 MB）；demo 伺服器偶爾很慢，等待都放寬。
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
        if before != "下載" {
            // 確認的 popover 打開後讀不到工具列的按鈕：先記下狀態
            button.tap()
            let remove = app.buttons[before == "已下載" ? "移除下載" : "取消下載"]
            XCTAssertTrue(remove.waitForExistence(timeout: 5), "沒有移除的確認")
            remove.tap()
        }
        XCTAssertTrue(waitUntil(timeout: 10) { button.label == "下載" && button.isEnabled }, "下載鈕不是「下載」（\(button.label)）")
        button.tap()
        XCTAssertTrue(
            waitUntil(timeout: 180) { button.label == "已下載" }, "「\(albumName)」沒有下載完（現在是「\(button.label)」）")
        save(XCUIScreen.main.screenshot(), name: "ios-dl-uitest-downloaded")

        // 2. 離線（VERBATIM_DEBUG_OFFLINE）打開「已下載」頁，點進專輯，只顯示已下載的曲目，按播放能播
        app.terminate()
        launch(app, ["VERBATIM_DEBUG_OFFLINE": "1", "VERBATIM_DEBUG_PUSH": "downloads"]) {
            app.navigationBars["已下載"].waitForExistence(timeout: 30)
        }
        let item = app.buttons.matching(
            NSPredicate(format: "identifier == 'downloads.item' AND label CONTAINS %@", albumName)
        ).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "「已下載」頁沒有「\(albumName)」")
        item.tap()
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

    // MARK: - 工具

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
