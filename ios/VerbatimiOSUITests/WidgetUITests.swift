import XCTest

/// 小工具相關、模擬器上驗得到的部分。小工具本身不能用指令加到主畫面，畫面用 VERBATIM_DEBUG_WIDGETS 截圖檢查。
final class WidgetUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 點小工具會開 verbatim://now-playing → 展開正在播放。
    @MainActor
    func testNowPlayingURLOpensNowPlaying() throws {
        let app = XCUIApplication()
        app.launchEnvironment = [
            "VERBATIM_DEBUG_SERVER": "https://demo.navidrome.org|demo|demo",
            "VERBATIM_DEBUG_PLAY": "first-album",
        ]
        // demo 伺服器偶爾載不到專輯：等迷你播放器出現，最多重新啟動三次
        let mini = app.descendants(matching: .any)["miniPlayer.title"]
        var playing = false
        for _ in 1...3 where !playing {
            app.launch()
            playing = mini.waitForExistence(timeout: 45)
        }
        XCTAssertTrue(playing, "沒有開始播放（demo 伺服器連不上？）")
        XCTAssertFalse(app.buttons["nowPlaying.grabber"].exists)

        app.open(URL(string: "verbatim://now-playing")!)
        XCTAssertTrue(app.buttons["nowPlaying.grabber"].waitForExistence(timeout: 10), "沒有打開正在播放")
    }
}
