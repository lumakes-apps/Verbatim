# iOS 小工具（規劃與實作結果）

2026-12-27。Android 版已經有正在播放小工具（`android/.../widget/`），iOS 照它的經驗，用 iOS 的 WidgetKit、App Intents 做。

## 一、免費帳號能不能做（2026-12-27 查證）

可以，不用等付費：

- 小工具本身不需要任何 capability。
- App 和小工具共享資料要用 **App Group**，Apple 的 capability 表格裡免費帳號（Apple Developer）那欄有打勾。
- AltStore 就是用使用者自己的免費 Apple ID 簽，本身帶小工具和 App Group。

代價與要注意的：

| 項目 | 影響 |
|---|---|
| App ID | 小工具是另一個 bundle ID，**多用 1 個**（免費帳號 7 天內最多 10 個）。之後是 Verbatim、小工具、香譜共 3 個 |
| 每台 3 個 App | 小工具包在 App 裡面一起裝，**應該不算**（沒有官方明文，AltStore 帶小工具也只佔 1 個） |
| 第一次編譯 | Xcode 會自動註冊新的 App ID 和 App Group，這是唯一一次真的向 Apple 申請；名稱要**第一次就定案**，改名等於又用掉 1 個 App ID |
| 每晚自動重裝 | `ios/dev/nightly-install.sh` 刪即將到期描述檔時只比對 `W8R8MN2P83.com.lumakes.verbatim`，要改成比對開頭，小工具的描述檔才會一起更新，不然小工具會比 App 先失效 |
| 付費後才有的 | 推播（Live Activity 遠端更新）、TestFlight、上架。小工具、App Group、控制中心控制項都不需要 |

萬一 Xcode 註冊 App Group 失敗（沒找到 2025 年之後的失敗回報，但不能完全排除）：小工具退回「只有按鈕、不顯示歌名」，正在播放的資訊交給系統鎖定畫面。

## 二、做哪些

| 種類 | 尺寸 | 內容 | 對應 Android |
|---|---|---|---|
| **主畫面：小** | 2×2 | 封面、歌名、藝人、播放／暫停 | 2×3 直式 |
| **主畫面：中** | 4×2 | 封面、歌名、藝人、音質圓點＋格式、進度條、隨機／上一首／播放／下一首／重複 | 3×2 播放器 |
| 主畫面：大 | 4×4 | 大封面＋中尺寸的全部內容 | — |
| 鎖定畫面 | 長方形、圓形 | 歌名藝人／播放鍵 | — |
| **控制中心** | 按鈕 | 播放／暫停（顯示目前狀態）、下一首。也能放到鎖定畫面下方、iPhone 的動作按鈕 | — |
| Live Activity（動態島） | — | **不做**：音樂 App 本來就會在鎖定畫面、動態島顯示系統的「正在播放」，功能重複 | — |

粗體是第一批要做的；大尺寸、鎖定畫面之後再說（見最後「已決定」）。

Android 的 4×1 長條 iOS 沒有這個尺寸，中尺寸取代。

## 三、畫面

- 配色用 App 的櫻粉（`Sakura`），深色、淺色跟系統。
- 圖示照規則：Phosphor，Light 一般；播放中、隨機開著、重複開著用 Fill。
- **兩種樣式**（照 Android）：
  - 卡片：櫻粉底，封面在左。
  - 封面：封面當背景加暗化漸層，字和按鈕在上面。
  - 長按小工具 →「編輯小工具」切換。Android 的「透明度」「白天／晚上」iOS 不做：iOS 26 主畫面本身有淺色、深色、染色、透明（Liquid Glass）幾種外觀，由系統套用。
- **系統外觀**：染色、透明模式下封面會被系統處理成單色，字和按鈕要標成可以被染色的（`widgetAccentable`），兩種外觀都要截圖確認。
- **沒有在播**：顯示上次播的那首（App 重開會從伺服器還原佇列），按播放就從那裡接著播；完全沒播過就顯示「還沒有播放」，點了打開 App。
- **點小工具（按鈕以外的地方）**：打開 App 並展開「正在播放」。

## 四、做法

### 專案

- 新增 widget extension target：
  - bundle ID：`com.lumakes.verbatim.widgets`。
  - App Group：`group.com.lumakes.verbatim`。
  - App 和小工具各自一個 entitlements 檔，都加這個 App Group。
- 用 XcodeGen 寫在 `ios/project.yml`，App target 把它嵌進去。
- 小工具要用的圖示（播放、暫停、上一首、下一首、隨機、重複）放一份小的素材目錄給小工具，不要整份 App 的素材都包進去。
- 小工具和 App 共用的程式（資料格式、App Intents、畫面）放在一個資料夾，兩個 target 都編譯。

### 資料：App 寫，小工具讀

App 在 App Group 容器裡寫兩個檔：

- `nowplaying.json`：
  - 歌曲 ID、歌名、藝人、專輯。
  - 播放中或暫停。
  - 位置、長度、記錄的時間（算進度用）。
  - 音質等級和顏色、格式標籤（例：`FLAC 24/96`）。
  - 隨機、重複模式。
- `cover.jpg`：App 先縮成約 300 px 再存。小工具的記憶體只有幾十 MB，不能讀 1200 px 的原圖。

什麼時候寫：換歌、播放／暫停、隨機或重複改變、音質判斷出來時。寫完通知系統重新載入小工具與控制中心控制項。App 正在播音樂時，重新載入不扣每日額度。

進度條用系統的計時顯示（給開始時間和長度，系統自己往前走），不用每秒更新。

接點：iOS 的 `NowPlayingBridge` 本來就在同樣的時機更新鎖定畫面的「正在播放」，從那裡一起寫。

### 按鈕：在 App 裡執行

- 播放／暫停、上一首、下一首、隨機、重複都寫成 App Intent，遵守 `AudioPlaybackIntent`。系統會在 **App 的程序**裡執行它，直接操作 `PlayerController`，不用經過共享資料。
- App 沒在執行時，系統會在背景把 App 叫起來執行。這時候 App 要先從伺服器還原佇列，才能播放；intent 要等還原完成再動作。
- 控制中心控制項用同樣的 intent。

### 打開 App

- 加網址 scheme `verbatim://`，小工具用 `verbatim://now-playing`。
- App 收到就展開「正在播放」。

### 截圖與測試

- 小工具的畫面寫成一般的 SwiftUI view，App 在 debug 模式下可以開一頁把所有尺寸、樣式、外觀（淺色、深色、染色）排在一起，用 `ios/dev/shot.sh` 截圖，就不用每次手動加到主畫面。
- 新的 debug 環境變數補進 `ios/README.md`。
- 實機驗：加到主畫面、按鈕控制、App 被關掉時按播放、鎖定畫面與控制中心、每晚重裝後小工具還在。

## 五、階段

1. **App Group 與專案**：先把 extension target、App Group、entitlements 建好，在實機裝一次，確認免費帳號註冊成功、描述檔裡有 `com.apple.security.application-groups`。同時改好 `nightly-install.sh`。**這一步會用掉 1 個 App ID**。
2. **資料與按鈕**：App 寫 `nowplaying.json`＋封面；App Intents；網址 scheme。
3. **小工具畫面**：小、中（＋你決定要的大、鎖定畫面），兩種樣式，debug 截圖頁。
4. **控制中心控制項**。
5. 實機驗收，更新 `ios/README.md`、`docs/IOS-PLAN.md`。

## 六、已決定（2026-12-27）

1. 第一批：主畫面小、中＋控制中心（播放／暫停、下一首）。大尺寸、鎖定畫面之後再說。
2. 樣式：照 Android 做「卡片」「封面」兩種，長按小工具 →「編輯小工具」切換，預設卡片。
3. 不先畫設計稿（Pencil 額度用完），直接照 Android 小工具的樣子用 SwiftUI 做，看截圖調。

## 七、實作結果（2026-12-27）

第一批（主畫面小、中＋控制中心）都做了。模擬器上建置、UI 測試都過，截圖檢查過淺色、深色與近似的染色外觀。**實機還沒裝**：使用者的 iPhone 正在下載，之後再裝。

### 檔案

| 位置 | 內容 |
|---|---|
| `ios/project.yml` | 新 target `VerbatimWidgets`（app extension，`com.lumakes.verbatim.widgets`），App 嵌入它；兩邊都加 App Group；App 加網址 scheme `verbatim`；版本號移到專案層級（App 和小工具要一樣） |
| `ios/Config/Verbatim.entitlements`、`VerbatimWidgets.entitlements`、`VerbatimWidgets-Info.plist` | XcodeGen 產生 |
| `ios/WidgetShared/`（兩個 target 都編） | `NowPlayingSnapshot.swift`：App Group 路徑、nowplaying.json 的格式；`PlaybackIntents.swift`：按鈕的 App Intents；`NowPlayingWidgetView.swift`：小工具畫面（卡片／封面 × 小／中） |
| `ios/VerbatimWidgets/` | 小工具 extension：timeline、「編輯小工具」的樣式選項、控制中心兩個控制項；`Assets.xcassets` 是從 App 複製的 10 個 Phosphor 圖示。另外也編 App 的 `Shared/Tokens.swift`、`Shared/PhosphorNames.swift`（產生的檔案，留在原位） |
| `ios/VerbatimiOS/Playback/WidgetBridge.swift` | App 寫 nowplaying.json＋cover.jpg、請系統重新載入 |
| `ios/VerbatimiOS/App/AppModel.swift` | 建立 WidgetBridge，在 `trackChanged()`（和 NowPlayingBridge 同一個時機）更新；接上按鈕的指令 `perform(_:)` |
| `ios/VerbatimiOS/App/RootView.swift` | `verbatim://now-playing` 展開正在播放；debug 截圖頁 |
| `ios/VerbatimiOS/App/WidgetGallery.swift`、`DebugLaunch.swift` | `VERBATIM_DEBUG_WIDGETS` 截圖頁 |
| `ios/VerbatimiOSUITests/WidgetUITests.swift` | 開 `verbatim://now-playing` 會展開正在播放 |
| `ios/dev/nightly-install.sh` | 刪快到期描述檔改成比對 `W8R8MN2P83.com.lumakes.verbatim` 或它開頭加「.」，小工具的描述檔一起處理 |

### 資料

- nowplaying.json：歌曲 ID、歌名、藝人、專輯、是否播放中（**載入中也算**，不然每次換曲都會閃一下播放鈕）、位置、長度、記錄時間、音質等級（`bitPerfect`…）和燈的顏色（`#34D399`）、格式標籤（`FLAC 24/96`）、隨機、重複（`off`／`all`／`one`）、cover.jpg 是哪一張封面。
- cover.jpg：最長邊縮到 300 px、JPEG 品質 0.85。已下載的歌用本機的大圖，所以一律重新縮。同一張專輯換歌不重寫封面。
- 什麼時候寫：`PlayerController.onTrackChange`（換曲、播放／暫停、跳轉、佇列改變、載入完成、失敗）；隨機、重複、音質燈不會觸發它，用 Observation 盯著，只改這幾個欄位。內容沒變就不寫、不重新載入。
- 佇列還沒還原（App 剛開）時不寫，小工具保留上次那首。App 啟動時如果上次的記錄還是「播放中」（App 是被關掉的），先改成暫停。
- timeline 有兩筆：現在，和「這首該播完後 15 秒」改成暫停。App 正常運作時換曲就會重新載入，用不到第二筆；App 被關掉時小工具才不會一直停在播放中。

### 按鈕（App Intents）

- 播放／暫停、上一首、下一首、隨機、重複，加上控制中心開關用的 `SetPlayingIntent`（`SetValueIntent`），全部遵守 `AudioPlaybackIntent`。
- 同一份檔案同時編進 App 和小工具（Apple 文件：遵守 `AudioPlaybackIntent` 時系統在 App 的程序裡執行，intent 要加進 App target；小工具需要型別才能畫按鈕）。實際動作由 App 在 `AppModel.init` 設定 `PlaybackCommands.handler`，小工具的程序裡它是 nil，所以小工具不用編播放程式。
- App 沒在跑時：系統把 App 叫起來，`perform` 先等 `connectTask`（ping、還原佇列）做完再動作。
- `isDiscoverable = false`：這幾個 intent 不出現在捷徑 App（App 和小工具各有一份 metadata，打開會出現兩次）。捷徑留到第 3 階段。

### 畫面

- 「編輯小工具」選「卡片」或「封面」，預設卡片（`AppIntentConfiguration`）。
- 卡片：正在播放同一組主題漸層（淺色是櫻粉、深色是深酒紅）。小：封面 64、播放鈕、歌名、藝人、音質燈＋格式。中：封面＋文字一列、進度條、隨機／上一首／播放／下一首／重複。
- 封面：封面當背景、上淡下深的漸層、白字；左上角音質膠囊（小尺寸放不下格式時只留燈）。
- 進度條：播放中用 `ProgressView(timerInterval:)`，系統自己往前走；暫停時固定。
- 沒有任何資料：「還沒有播放／點一下打開 Verbatim」，沒有按鈕。有資料但沒在播：顯示上次那首，按播放會接著播。
- 點按鈕以外的地方：`verbatim://now-playing`，打開 App 並展開正在播放（App 剛被打開時最多等 10 秒，等佇列還原）。
- 染色、透明外觀（`widgetRenderingMode == .accented`）：歌名、播放鈕、進度條、開著的隨機／重複標成 `widgetAccentable`；封面 `widgetAccentedRenderingMode(.accentedDesaturated)`；播放鈕從實心圓改成淡底＋實心圖示（顏色都會變成同一色，實心圓會把圖示蓋掉）；封面樣式改用卡片版面（系統不畫我們的背景）。
- 截圖：`ios/dev/shot.sh /tmp/x.png light 25 VERBATIM_DEBUG_WIDGETS=card VERBATIM_DEBUG_PLAY=first-album`（`cover`、`tinted`、加 `-sample` 用長歌名範例）。照 iPhone 16 Pro Max 的尺寸（小 170、中 364×170）縮成 72% 排在一起。

### 控制中心

- 「播放／暫停」：`ControlWidgetToggle`，開＝播放中，值從 nowplaying.json 讀，App 寫完會請系統重新載入。圖示是按下去會做的事（播放中顯示暫停），和 App 的播放鈕一致。
- 「下一首」：`ControlWidgetButton`。
- 兩個都能放到鎖定畫面下方和動作按鈕（系統功能，不用另外做）。
- `ControlWidget` 要 iOS 18，deployment target 是 26.1，不用 `@available`。

### 和規劃不同的地方

1. **App Group 註冊**：命令列的 `-allowProvisioningUpdates` 第一次編譯時註冊了小工具的 App ID（用掉 1 個），也在兩個 App ID 打開了 App Groups，但**沒有註冊 group**：兩個描述檔的 `com.apple.security.application-groups` 是空陣列，編譯失敗（“Provisioning profile … doesn't match the entitlements file's value for the com.apple.security.application-groups entitlement”）。原因是專案檔沒設 `DEVELOPMENT_TEAM`（腳本編譯時才帶），Xcode 畫面上 Team 是 None。使用者在 Xcode 把 VerbatimiOS、VerbatimWidgets 的 Team 選成 Personal Team 之後，group 就註冊並掛上了。在 project.yml 加 `SystemCapabilities` 沒用。`DEVELOPMENT_TEAM` 沒寫進 project.yml：group 已經在 Apple 那邊，不需要。
2. **驗證每晚重裝**：照 `nightly-install.sh` 的比對刪掉 App 和小工具的描述檔，再用命令列（`generic/platform=iOS`，不碰手機）重新申請：兩份新描述檔都有 `group.com.lumakes.verbatim`（到期 2027-01-02 16:57 UTC），簽好的 App 和小工具 entitlements 也有。
3. 小尺寸多放了音質燈＋格式（照 Android 2×3）。
4. 卡片底色用正在播放的主題漸層，不是 Android 的白色卡片（規劃寫「櫻粉底」）。
5. 格式顯示「FLAC 24/96」（照規劃）；Android 只顯示「24/96」。
6. 沒有任何資料時不放播放鈕：小尺寸不能放 `Link`，整個小工具點了就打開 App。

### 已知限制

- **App 完全關掉時按鈕會不會動，還沒驗**。Apple 文件說遵守 `AudioPlaybackIntent` 會在 App 的程序執行；有開發者回報 App 被關掉時改在小工具的程序執行（Apple 沒證實）。如果真的這樣，按鈕會沒反應。
- App 沒在跑時按播放，要先連伺服器、還原佇列才會開始播（等幾秒）。離線時佇列還原不了（佇列只存在伺服器），按了沒反應。
- App 被關掉後，小工具要等這首該播完再 15 秒才會改成暫停。
- 系統的線性進度條軌道是系統灰，不能換成 `Sakura.line`；不能拖。
- 染色外觀的截圖只是近似（灰階），真正樣子要在手機上看。
- 小工具的 10 個圖示是複製的，App 的 Phosphor 素材重新產生時要手動同步。
- App 暫停後的重新載入會算進系統每日額度（播放中不算）；一次暫停只寫一兩次，影響應該很小。

### 要在手機上驗的

1. 長按主畫面加入 Verbatim 的小、中小工具；「編輯小工具」切到封面、切回卡片。
2. 播放／暫停、上一首、下一首、隨機、重複都有反應，小工具跟著更新（含音質燈，開始播放約 1 秒後出現）。
3. **從 App 切換器把 Verbatim 滑掉，再按小工具的播放**：App 應該在背景還原佇列並開始播。這是最需要驗的一項。
4. 點小工具按鈕以外的地方：打開 App 並展開正在播放（App 關掉時也試一次）。
5. 播放中進度條自己往前走，暫停時停住。
6. 主畫面切成「染色」「透明」外觀，看文字、按鈕、封面是不是清楚。
7. 控制中心加入「播放／暫停」「下一首」：開關狀態跟著 App；也試鎖定畫面下方、動作按鈕。
8. 每晚重裝後（或 7 天後）小工具還在、按鈕還能用。
