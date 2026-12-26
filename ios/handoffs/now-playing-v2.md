# 交接：正在播放 v2（拿掉頂部列、往下滑收合、四顆切換鈕）

2026-12-26。接續 `now-playing.md`；那份裡「頂部列」「更多選單在右上」「往下拖要實機試」的部分以這份為準。最後一次 `ios/dev/shot.sh build` 成功，NowPlaying 與 UI 測試沒有新警告（剩下的警告都在 AudioCore、PlayerController，原本就有）。沒有做任何 git 操作。

## 改了什麼

| 檔案 | 改動 |
|---|---|
| `Features/NowPlaying/NowPlayingView.swift` | 拿掉 `TopBar`、`GlassIcon`。頂部改成 `NowPlayingGrabber`：36×5 膠囊（`Sakura.text3`），本身是按鈕（點擊範圍 120×28），點一下收合、讀屏「收合」。根畫面加 `.accessibilityAction(.escape)` 收合。`PanelSwitcher` 改四顆：歌詞／訊號路徑／播放佇列／更多，每顆 `frame(maxWidth: .infinity)` 平均分布，樣式共用（Light，開啟時 Fill＋`overlayStrong` 圓底）。「更多」是 `Menu`（`.menuStyle(.button)`＋`.plain`），內容是 `NowPlayingMenuItems`。`DetailPanel` 上方留白 16 → 4（把手已經佔了位置）。 |
| `Features/NowPlaying/NowPlayingCoverPanel.swift` | 上方留白 20 → 8。封面的左右滑從 SwiftUI `DragGesture` 換成私有的 `HorizontalPan`（`UIGestureRecognizerRepresentable` 包 `UIPanGestureRecognizer`）：`gestureRecognizerShouldBegin` 只在水平位移大於垂直時開始，否則失敗、讓系統接手。點一下播放／暫停、門檻、滑出滑回動畫都沒變。 |
| `Features/NowPlaying/NowPlayingControls.swift` | `NowPlayingMenuItems` 拿掉 `openSignalPath` 參數和「訊號路徑」項目（底部已經有）；圖示改用 `Label(_:ph:)`；分隔線移到「喜愛」前面（測試音沒有喜愛時不會多一條分隔線）。進度條加 `accessibilityIdentifier("nowPlaying.seek")`。 |
| `Features/NowPlaying/MiniPlayer.swift` | 標題加 `accessibilityIdentifier("miniPlayer.title")`，其他沒動。 |
| `ios/project.yml` | 新 target `VerbatimiOSUITests`（`bundle.ui-testing`）；`VerbatimiOS` target 加 `scheme: testTargets`，所以現在有明確的 shared scheme `VerbatimiOS`（以前是 xcodebuild 自動產生）。build 動作只有 App，`shot.sh build` 不會編測試（看過產生的 xcscheme、也實際跑過）。已 `xcodegen generate`。 |
| `ios/VerbatimiOSUITests/NowPlayingUITests.swift` | 新增，11 個測試（見下）。 |
| `ios/dev/uitest.sh` | 新增：拿 `/tmp/verbatim-ios-ui.lock`（和 shot.sh 同一把、同一台模擬器）跑 `xcodebuild test`；可以指定單一測試、`VERBATIM_APPEARANCE=light｜dark`。不在原本列的範圍裡，但只是新增檔案，不影響其他人。 |
| `docs/IOS-UI.md` | 第一節表格那一列、第三節「正在播放」、第七節「頂部列保留」那條改成現況。 |
| `ios/README.md` | 新增「UI 測試」一節。 |

加的 accessibilityIdentifier：`nowPlaying.grabber`、`nowPlaying.cover`、`nowPlaying.title`、`nowPlaying.seek`、`nowPlaying.headerTitle`（歌詞／佇列小封面列的歌名）、`nowPlaying.lyrics`、`nowPlaying.signalPath`、`nowPlaying.queue`、`nowPlaying.more`、`miniPlayer.title`。

## 版面（iPhone 17 Pro，402×874）

- 把手列 y 62–90（膠囊在中間），封面 24,111、354×354，歌名 y≈499。改之前封面上緣約 129、邊長約 350。現在封面被寬度限制（左右各 24 留白），多出來的高度平均分到封面上下（各約 21pt）。要再大只能縮左右留白，但封面就不會和歌名、進度條對齊，所以沒改。
- 歌詞／佇列：小封面列往上移約 32pt，內容區多約 32pt。小封面列（歌名、愛心）、點小封面回封面都保留。
- 淺色、深色都看過：把手兩種模式都清楚但不搶眼；底部四顆中心約在 x 68／157／245／334。

## 系統 zoom 手勢實測與處理

用 UI 測試一步一步確認（`press(forDuration: 0.05, thenDragTo: +350pt, withVelocity: .default)`）：

1. **原本的程式**：在封面上往下拖，完全沒反應（錄影裡封面一動也不動，正在播放沒關）。
2. **對照組**：在歌詞的小封面列、佇列的把手、封面面板的歌名上往下拖，都會收合，所以系統 zoom 轉場的拖曳關閉本身可以用，XCUITest 也拖得動。
3. **把封面的 `.gesture(DragGesture)` 改成 `.simultaneousGesture`**：還是不行。
4. **暫時拿掉封面的 DragGesture**：封面上往下拖就會收合，確定是 SwiftUI `DragGesture` 把往下拖整個吃掉（`onTapGesture` 不會擋）。
5. **處理**：改用 UIKit pan，一開始是垂直就讓它失敗，系統接手。結果：封面上往下拖收合、左右滑照樣換歌（往左下一首、往右回上一首）、斜著滑（−220, +70）換歌不收合、大致往下（+80, +300）收合、點封面仍然播放／暫停、進度條上往下拖不收合（進度條的 `DragGesture(minimumDistance: 0)` 剛好擋住系統，這是要的）。

**沒有自己加收合手勢**，全部用系統的（會跟手、可以拖回去取消），所以不會和系統手勢重複觸發。

## UI 測試

```sh
VERBATIM_DD=/tmp/verbatim-dd-np2 ios/dev/uitest.sh            # 全部
ios/dev/uitest.sh NowPlayingUITests/testSwipeDownOnCoverCollapses   # 單一
```

最後一次全部跑（淺色）：**Executed 11 tests, with 0 failures in 206 s**。

| 測試 | 驗什麼 |
|---|---|
| `testSwipeDownOnCoverCollapses` | 封面上往下滑 → 把手消失、迷你播放器出現且點得到 |
| `testTapGrabberCollapses` | 把手標籤是「收合」，點一下收合 |
| `testSwipeDownOnLyricsHeaderCollapses` | 切到歌詞，在小封面列往下滑 → 收合 |
| `testSwipeDownOnQueueGrabberCollapses` | 切到佇列，在把手往下滑 → 收合 |
| `testSwipeDownOnQueueHeaderCollapses` | 切到佇列，在小封面列往下滑 → 收合 |
| `testSwipeDownOnTitleCollapses` | 封面面板的歌名上往下滑 → 收合 |
| `testHorizontalSwipeOnCoverSkipsWithoutCollapsing` | 封面左滑歌名換掉、右滑換回來，都不收合 |
| `testTapCoverTogglesPlayback` | 點封面暫停、再點繼續，不收合 |
| `testDiagonalSwipesOnCover` | 斜著往左滑換歌不收合；大致往下滑收合 |
| `testVerticalDragOnSeekBarDoesNotCollapse` | 進度條上往下拖不收合 |
| `testMoreMenuAndSignalPathSheet` | 「更多」標籤正確；選單有前往專輯、前往藝人、喜愛，沒有「訊號路徑」；點外面關選單不收合；點底部「訊號路徑」出現 sheet；存截圖 |

注意：
- 測試自己帶 `VERBATIM_DEBUG_SERVER`／`PLAY=first-album`／`NOWPLAYING=cover`。demo 偶爾載不到專輯（`DebugLaunch` 的 first-album 失敗只印錯誤、不重試，畫面停在首頁沒有迷你播放器，第一次跑就碰到一次），所以 `launch()` 等 45 秒打不開就重新啟動，最多三次。
- 正在播放開著時，迷你播放器還在無障礙樹裡，所以「收合」主要看把手消失，再加上迷你播放器 `isHittable`。
- 迷你播放器整列有 `.accessibilityAddTraits(.isButton)`，標題在無障礙樹裡是 Button 不是 StaticText（測試用 `descendants(matching: .any)` 找）。

## 截圖（模擬器 iPhone 17 Pro，1206×2622）

- 封面：`/tmp/np2-cover-light.png`、`/tmp/np2-cover-dark.png`
- 歌詞（`VERBATIM_DEBUG_LYRICS=sample`）：`/tmp/np2-lyrics-light.png`、`/tmp/np2-lyrics-dark.png`
- 佇列：`/tmp/np2-queue-light.png`、`/tmp/np2-queue-dark.png`
- 「更多」選單打開（UI 測試裡 `XCUIScreen.main.screenshot()`）：`/tmp/np2-more-menu-light.png`、`/tmp/np2-more-menu-dark.png`。三個項目的圖示（愛心 Fill、麥克風、唱片）都有畫出來。
- 訊號路徑 sheet（從底部按鈕打開）：`/tmp/np2-signal-sheet-light.png`、`/tmp/np2-signal-sheet-dark.png`

## 沒做到或有疑慮的地方

1. **`.accessibilityAction(.escape)` 沒驗到**：XCUITest 沒辦法觸發 escape，要實機開 VoiceOver 用兩指 Z 字試。根 VStack 不是無障礙元素，這個動作會套到子元素上（無障礙樹結構沒變，測試都找得到原本的元素）。
2. **「更多」沒有開啟樣式**：SwiftUI 的 `Menu` 讀不到開著沒，asset 裡也沒有 dots-three-fill，所以一直是 Light。
3. **選單順序**：從底部往上開，系統把第一項（前往專輯）放在最靠近按鈕的位置，所以由上往下看是「喜愛 → 前往藝人 → 前往專輯」。這是 `menuOrder` 預設的 `.automatic`；要固定由上往下排可以加 `.menuOrder(.fixed)`。
4. **實機手感沒試**：門檻、速度由系統決定，只用模擬器的合成拖曳（350pt、一般速度）驗過。很短、很慢的往下滑會不會收合，要實機感覺。
5. **歌詞、佇列的內容區往下拖**：沒要求，也沒測；ScrollView／List 會先拿去捲動。
6. 建議核心：`DebugLaunch` 的 first-album 失敗可以重試幾次（或印到看得到的地方），UI 測試就不用重新啟動 App。
7. 迷你播放器整列的 `.isButton`、hint 會套到每個子元素（標題、封面都被當按鈕），讀屏可能逐一讀到好幾個「按鈕」。原本就是這樣，我沒動；可以考慮 `.accessibilityElement(children: .combine)`，但要另外處理裡面的播放、下一首按鈕。
