# Verbatim iOS

iPhone 版的 Verbatim。規劃與進度在 [`docs/IOS-PLAN.md`](../docs/IOS-PLAN.md)，介面規劃在 [`docs/IOS-UI.md`](../docs/IOS-UI.md)。

- iOS 26.1 以上、只做 iPhone、Swift 6、沒有第三方套件。
- 圖示：Phosphor Light（開啟狀態 Fill），清單在 `scripts/icons/ios_icons.txt`，`scripts/icons/gen_mac_symbols.py` 產生到 `VerbatimiOS/Assets.xcassets/Phosphor`。色票、尺寸由 `Design/System/gen_tokens.py` 產生 `Shared/Tokens.swift`。
- 桌面小工具（主畫面小、中）與控制中心按鈕：extension 在 `VerbatimWidgets/`，和 App 共用的程式（nowplaying.json 的格式、按鈕的 App Intents、小工具畫面）在 `WidgetShared/`，兩個 target 都編。App 用 App Group `group.com.lumakes.verbatim` 寫資料給小工具。規劃與實作結果在 [`docs/IOS-WIDGET.md`](../docs/IOS-WIDGET.md)。小工具用的圖示是從 App 的素材複製的一小份（`VerbatimWidgets/Assets.xcassets/Phosphor`），App 那份重新產生時要記得一起換。
- 播放引擎和 Mac 共用：`Packages/AudioCore`（iOS 版輸出層在 `Sources/AudioCore/iOS/`），以及 Mac 的 Subsonic、伺服器、快取、播放邏輯原始檔（清單在 `project.yml`）。Mac App 的程式（`Verbatim/`）沒有為 iOS 改；AudioCore 只把 HAL 相關的部分用 `#if os(macOS)` 包起來。

## 建置

需要 Xcode 27、[XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）。

```sh
cd ios
./dev/make-test-tones.sh   # 第一次：產生診斷頁的測試音到 TestTones/（需要 sox、flac、ffmpeg）
xcodegen generate          # 改過 project.yml 或新增檔案後要重跑
open VerbatimiOS.xcodeproj
```

`VerbatimiOS.xcodeproj` 是產生的，不進 git，不要手改。

## 裝到 iPhone

```sh
ios/dev/install-device.sh            # 編譯 Debug 版並安裝
ios/dev/install-device.sh --console  # 安裝後開在診斷頁，每 3 秒印出路由、取樣率切換、訊號路徑，並記下播放事件（見下面「播放記錄」）
```

- 用免費 Apple ID 簽章（Team `W8R8MN2P83`），**7 天後 App 會打不開**，重跑一次就好（或用下面的每晚自動重裝）。
- 第一次安裝後要在 iPhone 的「設定 > 一般 > VPN 與裝置管理」信任開發者。
- 換手機或帳號：`VERBATIM_DEVICE=<UDID> VERBATIM_TEAM=<Team ID> ios/dev/install-device.sh`。UDID 用 `xcrun devicectl list devices` 查。
- 和香譜共用編譯鎖 `/tmp/scentlog-xcode.lock`，兩邊不會同時編譯。
- **新增 App Group 或其他 capability 時**：命令列的 `-allowProvisioningUpdates` 只會在 App ID 打開 capability，不會註冊新的 group（描述檔裡會是空陣列，編譯錯誤是 “doesn't match the entitlements file's value for the com.apple.security.application-groups entitlement”）。要在 Xcode 打開 `VerbatimiOS.xcodeproj`，把相關 target 的 Team 選成自己的 Personal Team，讓 Xcode 註冊一次。之後命令列重新申請的描述檔就會帶著（下次 `xcodegen` 會把 GUI 選的 Team 蓋掉，沒關係）。

### 每晚自動重裝

`dev/nightly-install.sh` 每晚把 GitHub 上 main 的最新版編譯後裝到 iPhone，7 天的簽章就不會過期。它用獨立的 worktree（`~/Library/Caches/com.lumakes.verbatim.nightly/src`）跟著 `origin/main`，不會裝到還沒合併的程式，也不動 repo 的工作區。簽章剩不到 2 天時，會先刪掉舊的描述檔（App 和小工具 `.widgets` 的都會刪），讓 Xcode 重新申請一份 7 天的。

- **排程**：`~/Library/LaunchAgents/com.lumakes.verbatim.nightly-install.plist`，每天 03:30（香譜在 03:00）。Mac 在睡眠的話，醒來後補跑。iPhone 要接著線或在同一個 Wi-Fi，最多等一小時。
- **執行方式**：launchd 透過 `~/Applications/Verbatim Nightly Install.app`（`osacompile` 做的小 App，只有一行 `do shell script`）啟動腳本。背景的 zsh 讀不到「文件」資料夾，這個小 App 只需要允許一次「文件」權限。
- **記錄**：`~/Library/Logs/Verbatim/`。失敗時會跳 Mac 通知。
- **馬上跑一次**：`launchctl kickstart gui/$(id -u)/com.lumakes.verbatim.nightly-install`
- **停用**：`launchctl bootout gui/$(id -u)/com.lumakes.verbatim.nightly-install`

## 第 0 階段實機驗證

App 的「診斷」分頁就是驗證清單（`docs/IOS-PLAN.md` 第五節）：

1. 先用 Onkyo HF Player 或 Neutron 在同一台 iPhone＋DAC 上播 24/96、24/192，看 DAC 面板有沒有跟著切，當作基準。
2. 接上 DAC，在「取樣率」依序播放全部：DAC 面板、「系統取樣率」、訊號路徑裡的「實際輸出速率」都要等於檔案的取樣率。
3. 「無縫播放」三段聽起來要是一個不斷的長音；「換取樣率」兩首音高相同（鎖定螢幕再試一次）。
4. 「DoP 驗位元」：iPhone 音量調到最大，DAC 顯示 DSD 並聽到 1 kHz，才代表整條路徑沒有改到任何一個位元。
5. 拔 DAC、來電、Siri 的行為。

「取樣率切換」區可以改切換方式（自動／直接要求／停用再啟用），並列出最近幾次要求與讀回的結果。

## Debug 用的啟動參數

模擬器不能點按，Debug 版可以用環境變數指定啟動行為（Release 版沒有作用，定義在 `App/DebugLaunch.swift`）。`simctl launch` 前面加 `SIMCTL_CHILD_`，`devicectl` 用 `-e '{"…":"…"}'`。

| 變數 | 作用 |
|---|---|
| `VERBATIM_DEBUG_TAB` | `home`、`albums`、`artists`、`playlists`、`search`；`diagnostics` 會打開設定 > 診斷工具 |
| `VERBATIM_DEBUG_PUSH` | `album`、`artist`、`playlist`、`starred`：在目前分頁推進第一個項目；`small-album`：最近加入裡最短的一張專輯（下載測試用）；`downloads`：「已下載」頁；`downloaded-songs`：「已下載的歌曲」頁 |
| `VERBATIM_DEBUG_DOWNLOAD` | `1`：推進專輯後馬上下載它（截下載中、已下載的畫面） |
| `VERBATIM_DEBUG_DOWNLOAD_STATES` | `list`、`detail`、`album`、`none`：放假的下載（兩張專輯：失敗、下載中、重試中、等待網路、排隊、已完成、熔斷暫停；再加一個整組已下載的播放清單），不會真的下載；打開「已下載」頁／下載詳情頁／專輯頁／不打開任何頁面（看首頁的下載進度、播放清單分頁、設定）。下次不帶這個參數啟動時自動清掉 |
| `VERBATIM_DEBUG_DOWNLOAD_LOG` | `1`：每秒記一次下載任務數、真的在收資料的任務數（os_log，subsystem `com.lumakes.verbatim`、category `downloads`，用 `xcrun simctl spawn booted log show --predicate 'category == "downloads"'` 看） |
| `VERBATIM_DEBUG_OFFLINE` | `1`：模擬連不上伺服器（所有請求打到不會回應的位址），只能播已下載、已暫存的歌 |
| `VERBATIM_DEBUG_NOWPLAYING` | `cover`、`lyrics`、`queue`、`signal`：開始播放後打開正在播放的指定面板 |
| `VERBATIM_DEBUG_COVER_OFFSET` | 例如 `0.44`：正在播放的大封面停在滑到一半的位置（封面邊長的倍數，負數往左），截滑動換歌中的畫面 |
| `VERBATIM_DEBUG_COVER_SKIP` | `1`：正在播放打開 3 秒後自動滑到下一首，滑回來的動畫放慢成 20 秒，截換歌途中的畫面（等待秒數給 32 左右） |
| `VERBATIM_DEBUG_SETTINGS` | `1`、`servers`、`playback`、`downloads`、`cache`、`add`（加入伺服器）：打開設定（可指定子頁） |
| `VERBATIM_DEBUG_SEARCH` | 搜尋分頁預先填入的關鍵字 |
| `VERBATIM_DEBUG_SEARCH_SCOPE` | `songs`、`albums`、`artists`、`playlists`：搜尋一開始的範圍 |
| `VERBATIM_DEBUG_SEARCH_ACTIVE` | `1`：搜尋欄一開始就進入使用中（看得到範圍列） |
| `VERBATIM_DEBUG_RECENTS` | `a\|b\|c`：預先放幾筆最近搜尋 |
| `VERBATIM_DEBUG_LYRICS` | `sample`：沒有歌詞時用假的同步歌詞（demo 伺服器沒有歌詞） |
| `VERBATIM_DEBUG_ALBUM_SORT` | `name`、`artist`、`newest`：專輯分頁的排序 |
| `VERBATIM_DEBUG_ALBUM_FILTER` | `starred`、`downloaded`：專輯分頁只看喜愛／已下載 |
| `VERBATIM_DEBUG_ALBUM_LETTER` | 例如 `M`：專輯分頁載入後跳到那個字母 |
| `VERBATIM_DEBUG_SCROLL` | `bottom`：首頁開在最下面 |
| `VERBATIM_DEBUG_HOME_OFFLINE` | `1`：首頁工具列假裝離線（看紅色雲朵） |
| `VERBATIM_DEBUG_PLAY` | 測試音檔名（例如 `rate-24-96000.flac`）；登入伺服器時 `first-album` 播最新一張專輯 |
| `VERBATIM_DEBUG_SERVER` | `網址\|帳號\|密碼`，還沒登入時自動登入（例如 Navidrome 的公開 demo） |
| `VERBATIM_DEBUG_DUMP` | 每 3 秒把時間、路由、取樣率、IO buffer、取樣率切換經過、訊號路徑印到 stdout |
| `VERBATIM_DEBUG_PLAYBACK_LOG` | `1`：播放事件加上時間印到 stdout（測速、斷音、路由改變、被打斷、預載、離線下載讓路），見下面「播放記錄」 |
| `VERBATIM_DEBUG_WIDGETS` | `card`、`cover`、`tinted`：整個畫面換成小工具截圖頁，畫出小、中尺寸的播放中／暫停／沒在播放（資料讀 App Group，搭配 `VERBATIM_DEBUG_PLAY=first-album`）；後面加 `-sample`（例如 `card-sample`）改用長歌名、FLAC 24/192 的範例檢查會不會擠。`tinted` 只是近似，真正的染色外觀要在手機上看 |

截圖用 `ios/dev/shot.sh`：編譯 → 裝到模擬器 → 帶參數啟動 → 截圖，預設自動登入公開 demo。好幾個人同時開發時用同一把鎖輪流，不會同時編譯。

```sh
ios/dev/shot.sh /tmp/album.png dark 10 VERBATIM_DEBUG_TAB=albums VERBATIM_DEBUG_PUSH=album
ios/dev/shot.sh build    # 只編譯
ios/dev/shot.sh /tmp/ios-widget-card-light.png light 25 VERBATIM_DEBUG_WIDGETS=card VERBATIM_DEBUG_PLAY=first-album   # 小工具
```

`shot.sh` 不會跑 `xcodegen`：改過 `project.yml` 要先在 `ios/` 跑一次（`install-device.sh` 會自己跑）。

看狀態輸出：

```sh
SIMCTL_CHILD_VERBATIM_DEBUG_PLAY=gapless-1-24-96000.flac SIMCTL_CHILD_VERBATIM_DEBUG_DUMP=1 \
  xcrun simctl launch --console-pty booted com.lumakes.verbatim
```

模擬器的音訊走 Mac 的輸出，取樣率會照要求切換，但不能代表 iPhone＋DAC 的結果。

### 播放記錄

`VERBATIM_DEBUG_PLAYBACK_LOG=1` 時，播放事件會加上時間（時:分:秒.毫秒）印到 stdout，平常（沒帶這個參數、Release 版）不印。`ios/dev/install-device.sh --console` 已經帶上，手機上直接看；模擬器在上面的指令加 `SIMCTL_CHILD_VERBATIM_DEBUG_PLAYBACK_LOG=1`。記錄的事件：

| 開頭 | 什麼時候記 |
|---|---|
| `測速：` | 實測輸出速率剛量到、從超標恢復時記一次；超標每次都記，並寫明「iOS 略過重建」和第幾次（連續 3 次才顯示警告） |
| `斷音 +N` | 斷音次數增加時，記播放位置和下載進度（檔案已完整在本機時也會寫出來） |
| `路由改變：` | 原因代碼和名稱（例如 `2（oldDeviceUnavailable：拔掉目前的裝置）`）、改變前後的輸出名稱、系統取樣率 |
| `被打斷：` | 來電、Siri 等打斷的開始和結束（系統有沒有說可以接著播） |
| `預載開始`／`預載結束`／`預載略過` | 預載下一首；目前這首還在邊下載邊播時會略過，等下載完才開始 |
| `離線下載讓路`／`恢復` | 邊下載邊播開始、結束時，離線下載的同時數降到 1 首、恢復原本的設定 |

查「播到一半卡一下」時，看卡的時間點附近有沒有 `斷音 +N`，以及前面有沒有 `測速：…超標`（原因見 docs/IOS-PLAN.md「實機問題：播放卡一下、裝置名稱沒更新」）。

## UI 測試

模擬器不能用滑鼠點，手勢（往下拖收合、左右滑換歌）、選單只能用 XCUITest 驗。測試在 `VerbatimiOSUITests/`（target `VerbatimiOSUITests`，掛在 `VerbatimiOS` scheme 的 test 裡；`build` 不會編它）。測試自己帶 `VERBATIM_DEBUG_SERVER`（公開 demo）、`VERBATIM_DEBUG_PLAY=first-album`、`VERBATIM_DEBUG_NOWPLAYING=cover` 啟動；demo 偶爾載不到專輯，打不開正在播放會重新啟動，最多三次。元素用 `accessibilityIdentifier` 找（`nowPlaying.grabber`、`nowPlaying.cover`、`nowPlaying.more`、`miniPlayer.title`…）。

```sh
ios/dev/uitest.sh                                             # 全部（19 個，約 8 分鐘）
ios/dev/uitest.sh NowPlayingUITests/testSwipeDownOnCoverCollapses   # 只跑一個，可以給好幾個
ios/dev/uitest.sh DownloadUITests                             # 離線下載：下載小專輯 → 已下載頁 → 離線打開下載詳情、播放、從「已下載的歌曲」播放 → 移除；下載詳情的分段、重試、暫停、停止、移除；首頁下載進度、設定的已下載的項目；播放清單篩選與離線自動切換
VERBATIM_APPEARANCE=dark ios/dev/uitest.sh                    # 先把模擬器切到深色
```

和 `shot.sh` 共用同一把鎖、同一台模擬器。記錄在 `$VERBATIM_DD.test.log`，結果（含失敗時的畫面、錄影）在 `$VERBATIM_DD.xcresult`，用 `xcrun xcresulttool export attachments --path … --output-path …` 匯出。測試裡 `save(_:name:)` 的截圖另外寫一份到 `/tmp/<name>.png`。
