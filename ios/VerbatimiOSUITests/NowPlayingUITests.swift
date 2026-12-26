import XCTest

/// 正在播放的手勢與選單（模擬器不能用滑鼠點，只能用 XCUITest 驗）。
/// 自動登入 Navidrome 公開 demo、播最新一張專輯、打開正在播放；demo 偶爾很慢，等待都放寬。
final class NowPlayingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: - 收合

    /// 在封面上往下滑 → 收合回迷你播放器。
    @MainActor
    func testSwipeDownOnCoverCollapses() throws {
        let app = launch()
        dragDown(app.buttons["nowPlaying.cover"])
        assertCollapsed(app)
    }

    /// 點把手 → 收合。
    @MainActor
    func testTapGrabberCollapses() throws {
        let app = launch()
        let grabber = app.buttons["nowPlaying.grabber"]
        XCTAssertEqual(grabber.label, "收合")
        grabber.tap()
        assertCollapsed(app)
    }

    /// 歌詞面板：在小封面列往下滑 → 收合。
    @MainActor
    func testSwipeDownOnLyricsHeaderCollapses() throws {
        let app = launch()
        open(app, panel: "nowPlaying.lyrics")
        dragDown(app.staticTexts["nowPlaying.headerTitle"])
        assertCollapsed(app)
    }

    /// 佇列面板：在把手往下滑 → 收合。
    @MainActor
    func testSwipeDownOnQueueGrabberCollapses() throws {
        let app = launch()
        open(app, panel: "nowPlaying.queue")
        dragDown(app.buttons["nowPlaying.grabber"])
        assertCollapsed(app)
    }

    /// 佇列面板：在小封面列往下滑 → 收合。
    @MainActor
    func testSwipeDownOnQueueHeaderCollapses() throws {
        let app = launch()
        open(app, panel: "nowPlaying.queue")
        dragDown(app.staticTexts["nowPlaying.headerTitle"])
        assertCollapsed(app)
    }

    /// 封面以外沒有自訂手勢的地方（歌名）往下滑也收合（系統 zoom 轉場的拖曳關閉）。
    @MainActor
    func testSwipeDownOnTitleCollapses() throws {
        let app = launch()
        dragDown(app.staticTexts["nowPlaying.title"])
        assertCollapsed(app)
    }

    // MARK: - 不該收合的手勢

    /// 在封面上左右滑 → 換歌，不收合。
    @MainActor
    func testHorizontalSwipeOnCoverSkipsWithoutCollapsing() throws {
        let app = launch()
        let title = app.staticTexts["nowPlaying.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let before = title.label
        app.buttons["nowPlaying.cover"].swipeLeft()
        XCTAssertTrue(
            waitUntil(timeout: 20) { title.exists && title.label != before },
            "左滑之後歌名沒有變（原本是「\(before)」）")
        XCTAssertTrue(app.buttons["nowPlaying.grabber"].exists, "左滑不應該收合")
        // 往右滑回上一首（剛換歌，播不到 3 秒，所以是真的回上一首）
        app.buttons["nowPlaying.cover"].swipeRight()
        XCTAssertTrue(
            waitUntil(timeout: 20) { title.exists && title.label == before },
            "右滑之後沒有回到「\(before)」")
        XCTAssertTrue(app.buttons["nowPlaying.grabber"].exists, "右滑不應該收合")
    }

    /// 點封面仍然是播放／暫停（換成 UIKit 的 pan 之後，點一下不能被吃掉）。
    @MainActor
    func testTapCoverTogglesPlayback() throws {
        let app = launch()
        let pause = app.buttons["暫停"]
        XCTAssertTrue(pause.waitForExistence(timeout: 20), "沒有在播放")
        app.buttons["nowPlaying.cover"].tap()
        XCTAssertTrue(app.buttons["播放"].waitForExistence(timeout: 5), "點封面沒有暫停")
        app.buttons["nowPlaying.cover"].tap()
        XCTAssertTrue(app.buttons["暫停"].waitForExistence(timeout: 5), "再點一次沒有繼續播放")
        XCTAssertTrue(app.buttons["nowPlaying.grabber"].exists, "點封面不應該收合")
    }

    /// 在封面上斜著滑（大致水平、帶一點往下）→ 換歌，不收合；大致往下、帶一點水平 → 收合。
    @MainActor
    func testDiagonalSwipesOnCover() throws {
        let app = launch()
        let title = app.staticTexts["nowPlaying.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        let before = title.label
        let cover = app.buttons["nowPlaying.cover"]
        let start = cover.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: -220, dy: 70)), withVelocity: .default,
            thenHoldForDuration: 0)
        XCTAssertTrue(
            waitUntil(timeout: 20) { title.exists && title.label != before }, "斜著往左滑之後歌名沒有變")
        XCTAssertTrue(app.buttons["nowPlaying.grabber"].exists, "斜著往左滑不應該收合")

        sleep(1)
        let down = cover.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.3))
        down.press(forDuration: 0.05, thenDragTo: down.withOffset(CGVector(dx: 80, dy: 300)), withVelocity: .default,
            thenHoldForDuration: 0)
        assertCollapsed(app)
    }

    /// 在進度條上往下拖不收合（拖曳留給進度條）。
    @MainActor
    func testVerticalDragOnSeekBarDoesNotCollapse() throws {
        let app = launch()
        let seek = app.descendants(matching: .any)["nowPlaying.seek"]
        XCTAssertTrue(seek.waitForExistence(timeout: 10))
        dragDown(seek, distance: 300)
        sleep(2)
        XCTAssertTrue(app.buttons["nowPlaying.grabber"].exists, "在進度條上往下拖不應該收合")
    }

    // MARK: - 更多選單

    /// 點「更多」→ 選單有前往專輯、前往藝人、喜愛，沒有訊號路徑（在底部切換列）；點底部「訊號路徑」→ sheet。
    @MainActor
    func testMoreMenuAndSignalPathSheet() throws {
        let app = launch()
        let more = app.buttons["nowPlaying.more"]
        XCTAssertEqual(more.label, "更多")
        more.tap()

        XCTAssertTrue(app.buttons["前往專輯"].waitForExistence(timeout: 5), "選單沒有「前往專輯」")
        let artistItems = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '前往' AND label != '前往專輯'"))
        XCTAssertGreaterThan(artistItems.count, 0, "選單沒有「前往藝人」")
        XCTAssertTrue(app.buttons["加入喜愛"].exists || app.buttons["從喜愛移除"].exists, "選單沒有喜愛")
        // 「訊號路徑」只剩底部那顆，選單裡不重複
        let duplicate = NSPredicate(format: "label == '訊號路徑' AND identifier != 'nowPlaying.signalPath'")
        XCTAssertEqual(app.buttons.matching(duplicate).count, 0, "選單裡不該有「訊號路徑」")
        save(XCUIScreen.main.screenshot(), name: "np2-more-menu")

        // 點選單外面關掉選單（點最上面把手的左邊空白處，不會點到任何東西）
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.08)).tap()
        XCTAssertTrue(app.buttons["前往專輯"].waitForNonExistence(timeout: 5), "選單沒有關掉")
        XCTAssertTrue(app.buttons["nowPlaying.grabber"].exists, "關選單不應該收合")

        app.buttons["nowPlaying.signalPath"].tap()
        XCTAssertTrue(app.navigationBars["訊號路徑"].waitForExistence(timeout: 5), "訊號路徑 sheet 沒有出現")
        save(XCUIScreen.main.screenshot(), name: "np2-signal-sheet")
    }

    // MARK: - 隨機

    /// 隨機是開關：封面面板的隨機鈕和佇列面板的「隨機」膠囊顯示同一個狀態，開啟時是 Fill 圖示＋強調色。
    @MainActor
    func testShuffleToggle() throws {
        let app = launch()
        let shuffle = app.buttons["nowPlaying.shuffle"]
        XCTAssertTrue(shuffle.waitForExistence(timeout: 10), "封面面板沒有隨機鈕")
        XCTAssertEqual(shuffle.value as? String, "關閉")
        shuffle.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { shuffle.value as? String == "開啟" }, "點了隨機鈕沒有打開")
        sleep(1)  // 等圖示換成 Fill 的動畫跑完再截圖
        save(XCUIScreen.main.screenshot(), name: "np2-shuffle-on")

        open(app, panel: "nowPlaying.queue")
        let capsule = app.buttons["queue.shuffle"]
        XCTAssertTrue(capsule.waitForExistence(timeout: 5), "佇列面板沒有「隨機」")
        XCTAssertEqual(capsule.value as? String, "開啟", "佇列面板的隨機狀態跟封面面板不一致")
        save(XCUIScreen.main.screenshot(), name: "np2-queue-shuffle-on")
        capsule.tap()
        XCTAssertTrue(waitUntil(timeout: 5) { capsule.value as? String == "關閉" }, "點「隨機」沒有關掉")

        app.buttons["nowPlaying.queue"].tap()
        XCTAssertTrue(shuffle.waitForExistence(timeout: 5))
        XCTAssertEqual(shuffle.value as? String, "關閉")
    }

    // MARK: - 面板切換

    /// 封面 → 歌詞 → 封面 → 佇列 → 歌詞 → 佇列 → 封面，每一步確認面板對了，再停 1.5 秒讓轉場跑完
    /// （錄影檢查轉場也用這個測試：`ios/handoffs/now-playing-v2.md` 的「面板切換動畫」）。
    @MainActor
    func testPanelSwitching() throws {
        let app = launch(extra: ["VERBATIM_DEBUG_LYRICS": "sample"])
        let lyrics = app.buttons["nowPlaying.lyrics"]
        let queue = app.buttons["nowPlaying.queue"]
        sleep(1)

        step(app, tap: lyrics, expect: .lyrics)
        step(app, tap: lyrics, expect: .cover)
        step(app, tap: queue, expect: .queue)
        step(app, tap: lyrics, expect: .lyrics)
        step(app, tap: queue, expect: .queue)
        step(app, tap: queue, expect: .cover)
    }

    private enum Panel { case cover, lyrics, queue }

    @MainActor
    private func step(
        _ app: XCUIApplication, tap button: XCUIElement, expect panel: Panel, file: StaticString = #filePath,
        line: UInt = #line
    ) {
        button.tap()
        let header = app.staticTexts["nowPlaying.headerTitle"]
        let title = app.staticTexts["nowPlaying.title"]
        switch panel {
        case .cover:
            XCTAssertTrue(header.waitForNonExistence(timeout: 5), "小封面列沒有消失", file: file, line: line)
            XCTAssertTrue(title.waitForExistence(timeout: 5), "沒有回到封面面板", file: file, line: line)
            XCTAssertFalse(app.buttons["nowPlaying.lyrics"].isSelected, file: file, line: line)
            XCTAssertFalse(app.buttons["nowPlaying.queue"].isSelected, file: file, line: line)
        case .lyrics:
            XCTAssertTrue(header.waitForExistence(timeout: 5), "歌詞面板沒有打開", file: file, line: line)
            // 假歌詞要等 demo 伺服器回「沒有歌詞」才換上
            XCTAssertTrue(app.staticTexts["清晨的光落在窗台"].waitForExistence(timeout: 10), "沒有歌詞", file: file, line: line)
            XCTAssertTrue(title.waitForNonExistence(timeout: 5), "封面面板還在", file: file, line: line)
            XCTAssertTrue(app.buttons["nowPlaying.lyrics"].isSelected, file: file, line: line)
        case .queue:
            XCTAssertTrue(header.waitForExistence(timeout: 5), "佇列面板沒有打開", file: file, line: line)
            XCTAssertTrue(app.staticTexts["接下來播放"].waitForExistence(timeout: 5), "沒有佇列", file: file, line: line)
            XCTAssertTrue(title.waitForNonExistence(timeout: 5), "封面面板還在", file: file, line: line)
            XCTAssertTrue(app.buttons["nowPlaying.queue"].isSelected, file: file, line: line)
        }
        usleep(1_500_000)
    }

    // MARK: - 工具

    /// 啟動並等到正在播放打開（`VERBATIM_DEBUG_NOWPLAYING`）。
    /// demo 伺服器偶爾載不到專輯（DebugLaunch 失敗不重試，畫面停在首頁），所以打不開就重新啟動，最多三次。
    @MainActor
    private func launch(extra: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "VERBATIM_DEBUG_SERVER": "https://demo.navidrome.org|demo|demo",
            "VERBATIM_DEBUG_PLAY": "first-album",
            "VERBATIM_DEBUG_NOWPLAYING": "cover",
        ].merging(extra) { $1 }
        var opened = false
        for _ in 1...3 where !opened {
            app.launch()
            opened = app.buttons["nowPlaying.grabber"].waitForExistence(timeout: 45)
        }
        XCTAssertTrue(opened, "正在播放沒有打開（demo 伺服器連不上？）")
        XCTAssertTrue(app.buttons["nowPlaying.cover"].waitForExistence(timeout: 10))
        // 等 zoom 轉場跑完
        sleep(1)
        return app
    }

    @MainActor
    private func open(_ app: XCUIApplication, panel: String) {
        app.buttons[panel].tap()
        XCTAssertTrue(app.staticTexts["nowPlaying.headerTitle"].waitForExistence(timeout: 5), "\(panel) 面板沒有打開")
        sleep(1)
    }

    /// 從元素上方 30% 處，用一般手指速度往下拖。
    @MainActor
    private func dragDown(_ element: XCUIElement, distance: CGFloat = 350) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "找不到 \(element)")
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let end = start.withOffset(CGVector(dx: 0, dy: distance))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0)
    }

    @MainActor
    private func assertCollapsed(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            app.buttons["nowPlaying.grabber"].waitForNonExistence(timeout: 8), "正在播放沒有收合", file: file, line: line)
        // 迷你播放器整列是按鈕，標題的型別是 Button 不是 StaticText
        let mini = app.descendants(matching: .any)["miniPlayer.title"]
        XCTAssertTrue(mini.waitForExistence(timeout: 5), "迷你播放器沒有出現", file: file, line: line)
        XCTAssertTrue(mini.isHittable, "迷你播放器點不到（還被正在播放蓋住？）", file: file, line: line)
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
