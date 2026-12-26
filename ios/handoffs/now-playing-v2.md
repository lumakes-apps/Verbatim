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
| `testPanelSwitching` | （後來加的，見「面板切換動畫」）封面 → 歌詞 → 封面 → 佇列 → 歌詞 → 佇列 → 封面，每一步確認面板對了再停 1.5 秒；帶 `VERBATIM_DEBUG_LYRICS=sample` |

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

## 面板切換動畫（打開／關閉歌詞、切到佇列）

使用者在 iPhone 上回報「打開歌詞、關閉歌詞，還有切換到接下來播放的動畫有點問題」，沒說是哪裡。先錄影逐格找問題，修完再用同樣方法錄一次對照。這一節的程式改動取代 `now-playing.md` 裡「大封面用 matchedGeometryEffect 縮到左上 60」那句。

### 怎麼錄、怎麼看

- 新測試 `testPanelSwitching`（上表）。`launch()` 多一個 `extra:` 參數可以加啟動環境變數。
- 錄影：拿 `/tmp/verbatim-ios-ui.lock`（同 `uitest.sh`）→ `build-for-testing` → 背景 `xcrun simctl io <模擬器> recordVideo --codec h264` → `test-without-building -only-testing:VerbatimiOSUITests/NowPlayingUITests/testPanelSwitching` → 送 SIGINT 停錄 → 放鎖。我用的腳本在 `/tmp/verbatim-anim-tools/`（`rec.sh` 錄影、`segments.py` 找出有動的時段、`rawsheet.sh` 拼 contact sheet；放在 /tmp，沒進 repo），derived data 用 `/tmp/verbatim-dd-anim`。
- `simctl` 錄的是變動幀率（畫面沒變就不寫），動畫期間約 60 fps。用 `-fps_mode passthrough` 把**每一張實際錄到的畫面**依序拼起來，比 `fps=30` 補格準（補格時起點會被吃掉，一開始我就因此漏看了前 0.2 秒）。轉場時間用相鄰畫面差異（`tblend=difference`＋`signalstats`）找。
- 下面的「第 N 張」是 contact sheet 由左到右、由上到下從 0 開始數，每列 8 張，每張間隔約 1/60 秒。

### 找到的問題（修改前）

| # | 現象 | 在哪裡看得到 | 原因 |
|---|---|---|---|
| 1 | **封面沒有縮放**：大封面維持 354pt 原尺寸、整塊往左上滑出螢幕並淡出；同時另一張 60pt 的小封面從大封面中間飛到頁首。看起來是兩張大小不同的封面交錯、重影 | `before-light-1-open-lyrics.png` 第 4–18 張（小封面從第 7 張出現在大封面右下角）；關閉時反過來，`before-light-2-close-lyrics.png` 第 6–17 張，大封面從螢幕外左上角以原尺寸飛回來 | `matchedGeometryEffect` 只給位置和「提議的大小」，兩邊的 `CoverImage(size:)` 內部是固定 `.frame(width: side)`，不會跟著縮放；`if/else` 兩邊同時存在，預設 `.opacity` 交叉淡化，所以兩張都看得到 |
| 2 | **圖層順序錯**：飛行中的大封面被頁首的歌名、副標蓋在上面（字壓在封面上） | `before-light-1` 第 6–10 張 | 封面畫在各自的面板裡，新插入的 DetailPanel 疊在舊面板上面 |
| 3 | **兩組控制列重影**：封面面板的大控制列（隨機、上一首、68 播放、下一首、重複）和歌詞／佇列的小控制列（60 播放）位置不同，交叉淡化約 0.4 秒，上一首、下一首、播放鍵都變成兩個；封面面板的歌名、品質列、進度條也半透明壓在歌詞區 | `before-light-1` 第 5–20 張；`before-light-3-open-queue.png`、`before-light-6-close-queue.png` 同樣 | 兩個面板同時存在、同時用同一個 spring 淡入淡出，沒有先後 |
| 4 | **歌詞 ↔ 佇列文字疊字**：歌詞 → 佇列兩邊都半透明疊在一起約 0.25 秒；佇列 → 歌詞更嚴重，歌詞一開始就是全不透明，壓在還沒開始淡出的佇列上，之後佇列才淡出 | `before-light-5-lyrics-to-queue.png` 第 6–15 張；`before-light-4-queue-to-lyrics.png` 第 3–11 張（兩邊都全不透明）、之後佇列才淡出 | 交叉淡化本身就會疊字；佇列 → 歌詞那個是因為 `NowPlayingLyrics` 的 body 是 `Group { switch state }`，面板轉場被分到每個分支上，載入完才換上的 `LyricsScroll` 是另一個分支、不在轉場裡，直接全不透明出現 |
| 5 | **每次打開歌詞先閃「載入歌詞中…」**，然後整段歌詞沒有任何轉場跳出來，接著目前那行再「變大、變亮」一次 | `before-light-1` 第 7 張起一直是「載入歌詞中…」；原始錄影 `anim-before-light.mp4` 約 25.4 秒歌詞跳出、25.5–26.0 秒目前那行放大 | `NowPlayingLyrics` 每次出現都從 `.loading` 開始，就算有快取也要等一輪 async；第一次設定目前行時套到了 `.animation(_, value: isCurrent)` |

沒看到的：整頁跳動（兩個面板疊在同一格，底部切換列位置不變）、動畫過程中文字被擠壓或換行、封面先閃預設圖（錄影時封面都已經在磁碟快取裡；但小封面 60 原本要的是 300px，和大封面 1200px 是不同網址，第一次打開某張專輯時會先閃音符預設圖再跳出圖片，這次順便改掉）。

### 怎麼修

照 Android 的 `CoverMorph`／`MorphingCover`：

- **最上層畫一張縮放用的封面**（`NowPlayingView.swift` 的 `MorphingCover`）。兩個位置的封面用 `.nowPlayingCoverSlot(.big／.small, hidden:)` 回報範圍（`anchorPreference`），`overlayPreferenceValue` 讀目前面板那個位置。`MorphingCover` 是 `Animatable`，`rect`（位置＋大小）和陰影一起內插，圓角由 `CoverImage` 依當下邊長算（60 → 10、354 → 16），陰影從大封面的 `.elevation(.cover)` 漸變到小封面的沒有陰影。它一直都在（透明、停在目前位置），所以圖片早就載好；只有縮放期間看得到，那時兩個位置的封面設成透明（不移除）。
- **兩輪切換**：`select()` 先 `morphing = true`（藏起原位置的封面、最上層封面出現在原位，沒有動畫），`onChange(of: pendingPanel)` 下一輪才在 `withAnimation(.spring(duration: 0.4, bounce: 0.1), completionCriteria: .removed)` 裡換面板。原因：被移除的面板會停在最後一次的樣子淡出，同一輪就換的話它帶著沒藏起來的大封面淡出，原地留一張重影。`.removed` 是等 spring 完全停下才換回原位置的封面（實測換回那一格前後畫面沒有差別）。
- **內容換場不疊**：`NowPlayingView.contentTransition` = 舊的 0.12 秒淡出、新的等 0.12 秒再淡入 0.24 秒（0.36 秒結束）。兩個面板、歌詞 ↔ 佇列都放進 `ZStack` 疊在同一格，都用這個轉場。
- **歌詞**：`NowPlayingLyrics` 的 body 改用 `ZStack`（轉場套在整個歌詞面板上，不會分到分支）；載入超過 0.3 秒才顯示「載入歌詞中…」（有快取時不會閃）；載入完成用 0.2 秒淡入；第一次設定目前行用 `disablesAnimations`，打開時目前那行直接是亮的。
- **封面圖同一張**：`CoverImage` 加 `pixels:`（不給就照舊依 size 選級距，其他頁面都沒傳，行為不變）。正在播放的大封面、小封面、縮放中的封面都用 `NowPlayingView.coverPixels = 1200`（大封面本來就是這級），小封面不用另外載入。
- **減少動態效果**：`accessibilityReduceMotion` 時不縮放，封面跟著面板一起淡出淡入（同一個 `contentTransition`）。
- 歌詞 ↔ 佇列封面不動，只換內容。縮放中又點一次（例如剛打開歌詞馬上點回封面），封面從當下的位置轉向，`morphCount` 讓只有最後一次的動畫結束縮放。

### 修改後（同樣方法錄影）

- 封面從大封面的位置連續縮到頁首（位置、大小、圓角、陰影一起變），一直在最上層，沒有第二張封面；舊內容先淡出、新內容再淡入，控制列、歌詞、佇列都不再疊在一起：`after-light-1-open-lyrics.png` 第 4–17 張縮放、第 9 張起舊內容已經淡完、第 13 張起新內容淡入。
- 佇列 ↔ 歌詞：先淡出再淡入，沒有疊字；打開歌詞時目前那行直接是亮的：`after-light-4-queue-to-lyrics.png`、`after-light-5-lyrics-to-queue.png`。
- 第一次打開某首歌的歌詞（要等伺服器）：「載入歌詞中…」0.3 秒後才出現，歌詞到了 0.2 秒淡入：`after-dark-1-open-lyrics.png`。
- 縮放結束、換回原位置封面那一格：裁切放大逐格比對，沒有跳動。
- 減少動態效果（測試期間在模擬器用 `defaults write com.apple.Accessibility ReduceMotionEnabled`，錄完已改回）：沒有位移，只有淡出淡入：`after-reducemotion-1-open-lyrics.png`。
- 淺色、深色都錄了。

### 檔案

全部在 `/tmp/np-anim/`：

- 修改前（淺色）：`before-light-1-open-lyrics.png`、`-2-close-lyrics`、`-3-open-queue`、`-4-queue-to-lyrics`、`-5-lyrics-to-queue`、`-6-close-queue`；錄影 `anim-before-light.mp4`
- 修改後（淺色）：`after-light-1` 到 `-6`（同上六段）；錄影 `anim-after-light.mp4`
- 修改後（深色）：`after-dark-1` 到 `-6`；錄影 `anim-after-dark.mp4`
- 減少動態效果：`after-reducemotion-1-open-lyrics.png`；錄影 `anim-after-reduce.mp4`

### 驗證

- `ios/dev/uitest.sh` 全部（淺色）：**Executed 12 tests, with 0 failures in 224 s**（原本 11 個＋`testPanelSwitching`）
- `ios/dev/shot.sh build`：成功，NowPlaying、ImageStore 沒有警告（先 touch 改過的檔案強制重編再看記錄）。

### 要在實機確認的

1. **手感與時間**：0.4 秒 spring＋內容 0.12／0.24 秒淡出淡入是在模擬器上調的；實機（120 Hz）看看會不會覺得內容出現得太晚，或中間「只剩封面在動」那一下太空。要調就改 `NowPlayingView.morphAnimation`、`contentTransition`。
2. **縮放期間原位置的封面是透明的**（spring 完全停下才恢復，約 0.4–0.8 秒）：這段時間點封面不會有反應（透明的 view 不吃點擊），一切完馬上點小封面回封面、或點大封面暫停，可能要點第二次。正常使用應該碰不到，實機注意一下。
3. **第一次打開某張專輯的小封面**：現在和大封面共用 1200px，理論上不會再閃預設圖；模擬器的封面都已在快取裡，沒辦法重現「第一次」，實機清除封面快取（設定）後試一次。
4. 縮放中換歌（例如自動播到下一首）：最上層封面會換新歌的封面；新歌的大封面如果還沒載好，縮放那 0.4 秒會是預設圖。很少碰到，沒特別處理。
