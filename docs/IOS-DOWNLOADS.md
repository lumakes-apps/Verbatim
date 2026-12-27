# iOS 離線下載（規劃）

> **排程和介面已由 [DOWNLOADS-V2](DOWNLOADS-V2.md) 取代**（2026-12-27）：不再一次把整組交給系統，改成 App 自己排隊、自動重試；「已下載」頁改成兩層（任務列表 → 下載詳情）。本文的資料格式、檔案位置、移除規則、背景叫醒的處理仍然適用。

2026-12-26。對應 `docs/IOS-PLAN.md` 第 2 階段「離線」。iOS 目前只有「聽過的歌自動暫存」（快取，滿了會刪），沒有使用者可以控制、永久保存的下載。

## 目標

- 下載整張專輯或整個播放清單，開飛航模式也能播。
- **背景下載**：鎖定螢幕、切到別的 App 也繼續下載（iOS 的 App 離開前景約 30 秒就會被暫停，用一般的下載方式整張專輯會卡住）。
- 管理已下載的內容、看佔用空間、一次全部移除。
- 「只在 Wi‑Fi 下載」設定。

## 參考

| 項目 | Mac | Android | iOS（這次） |
|---|---|---|---|
| 資料與檔案 | `Verbatim/Cache/DownloadStore.swift`：`Application Support/<bundle>/downloads/<伺服器>/`，`index.json` 記錄歌曲與專輯／清單，一首歌可屬於多組，移除時只刪沒有被其他組用到的檔案 | Media3 DownloadService | **共用 Mac 的 `DownloadStore`**（只用 Foundation），資料格式和移除規則一樣 |
| 傳輸 | `FileDownloader`，一次一首，App 開著才下載 | 背景服務 | **背景 URLSession**（下面） |
| 播放 | `player.localLookup` 優先用下載的檔案 | 同 | 同 Mac（`PlayerController` 本來就共用） |
| 入口 | 側邊欄「已下載」 | 首頁「已下載」卡片、專輯列表「已下載」篩選、設定「下載與儲存空間」 | 照 Android |
| 專輯／清單頁 | 下載鈕 | 右上角下載鈕（下載／進度／已下載）、每首歌標示已下載 | 照 Android，用 iOS 工具列 |
| 離線 | — | 專輯頁只顯示已下載的曲目 | 照 Android |
| Wi‑Fi | — | 「只在 Wi‑Fi 下載」，預設關 | 照 Android |

## 做法

### 背景下載

- `URLSessionConfiguration.background(withIdentifier: "com.lumakes.verbatim.downloads")`，`isDiscretionary = false`、`sessionSendsLaunchEvents = true`，每台主機同時 2 個連線。
- 按下載時把整組沒下載過的歌**一次**建成下載任務（App 被暫停時無法再排下一首；系統對背景中新增的任務會越來越慢）。
- 每個任務的 `taskDescription` 存伺服器 ID、歌曲 ID、專輯／清單鍵，App 被系統關掉再叫醒時，用 `getAllTasks` 對回去。
- 完成時把暫存檔搬進 `DownloadStore` 的位置、寫進 `index.json`；失敗計入 `failed`，可以重試。
- SwiftUI 的 `.backgroundTask(.urlSession(...))` 處理系統在背景叫醒 App。
- 「只在 Wi‑Fi 下載」：任務的 `allowsCellularAccess = false`。
- 串流網址和 Mac 一樣用 `client.streamURL(songID:)`（原始檔，不轉碼）。

### 和 Mac 共用 `DownloadStore`

`DownloadStore` 只用 Foundation，iOS 直接編譯它（加進 `ios/project.yml`）。傳輸部分 Mac 用 `FileDownloader` 一首一首下，iOS 要換成背景 URLSession：可以把傳輸抽成可替換的一層，或 iOS 包一層管背景任務、只呼叫 `DownloadStore` 的記錄與移除。**Mac 的行為不變，`VerbatimTests` 要全過。**

### 存放位置

- `Application Support/<bundle>/downloads/`（和 Mac 相同），系統不會清掉。
- 設定 `isExcludedFromBackup`，免得幾 GB 的音樂被備份到 iCloud。

### 介面

- **專輯、播放清單頁**：工具列下載鈕，三種狀態：
  - 下載：Light 圖示。
  - 下載中：進度圈，按了問要不要取消。
  - 已下載：Fill 圖示加強調色，按了問要不要移除下載。
  - 每首歌旁邊標示已下載。
- **首頁**：「已下載」入口（照 Android 的卡片，顯示首數）。
- **專輯列表**：篩選加「已下載」。
- **「已下載」頁**：
  - 下載中的區塊：進度、取消、失敗的重試。
  - 已下載的專輯和播放清單：封面、名稱、大小，左滑移除，點進去是專輯／清單頁。
  - 最上面顯示總大小。
- **設定**：新增「下載」一節（或併入「快取」頁）：只在 Wi‑Fi 下載、已下載大小、移除全部下載（要確認）。
- **離線**（連不上伺服器）：
  - 專輯、清單頁只顯示已下載的曲目並註明。
  - 首頁的離線狀態把「已下載」放在明顯位置。
- 圖示照規則：Phosphor，Light 一般、Fill 表示開啟或已完成；iOS 沒有的下載圖示用 `scripts/icons/gen_mac_symbols.py` 產生。

## 驗收

1. 下載一張專輯，下載中鎖定螢幕，解鎖後已完成。
2. 開飛航模式，播已下載的專輯，聽起來正常、訊號路徑照常。
3. 移除專輯時，同時屬於某個已下載清單的歌不會被刪。
4. 「只在 Wi‑Fi 下載」開著時，用行動數據不會下載。
5. 重開 App，或 App 被系統關掉後，已下載的內容和進行中的任務都還在。
6. Mac 的下載功能不受影響（`VerbatimTests` 全過）。

## 實作結果

2026-12-26。程式在 `ios/VerbatimiOS/App/DownloadManager.swift`（傳輸）、`Features/Downloads/DownloadViews.swift`（下載鈕、已下載頁、首頁卡片；首頁卡片 2026-12-27 改成首頁工具列的下載進度）、`Features/Settings/DownloadSettingsPage.swift`。

### 架構

- **`DownloadStore` 拆成兩段**：`register`（記下這一組、已下載的歌直接掛上、下載封面，回傳還沒下載的歌）和 `commit`（下載好的檔案記進 index.json；整組在途中被移除就丟掉檔案）。Mac 的 `download` 改成呼叫這兩個，佇列、一首一首下的行為不變。`FileDownloader` 的回應檢查（HTTP 狀態、Subsonic 用 200 回 JSON 錯誤）抽成 `validate`，iOS 共用。
- **iOS 的 `DownloadManager`**：持有 `DownloadStore` 和背景 URLSession。按下載時 `register` 回傳的歌一次全部建成任務；delegate 在 main queue，下載完成時在回傳前把暫存檔搬到 `DownloadStore.fileURL` 再 `commit`。
- **等待中、失敗的歌存在 `pending.json`**（和 index.json 同一個資料夾，含完整的 `Song`，重開後才能寫紀錄）。進度從這份清單算：完成的先留著，整組完成才清掉；有失敗的留到重試或取消。`Progress.current` 在 iOS 是同時下載的幾首的加總。
- **`taskDescription`** 是 JSON（伺服器 ID、專輯／清單鍵、歌曲 ID）。啟動時 `allTasks` 對回等待中的歌，對不上的任務取消；還在等、系統卻已經沒有任務的標成失敗（「下載中斷」），可以重試。
- **系統取消的背景下載**（使用者從多工畫面滑掉 App 等，錯誤帶 `NSURLErrorBackgroundTaskCancelledReasonKey`）：下次打開 App 時自動重新排入，不算失敗。
- **`.backgroundTask(.urlSession(...))`** 等 `urlSessionDidFinishEvents` 才回傳（最多 25 秒）。實測這個事件常常比 SwiftUI 的 closure 先到，所以有記號處理先到的情況。沒有加 UIApplicationDelegate。
- **不用改 Info.plist**：背景 URLSession 不需要 `UIBackgroundModes`（原本的 `audio` 不變），也不用 `BGTaskSchedulerPermittedIdentifiers`。`ios/project.yml` 只加了 `DownloadStore.swift`。
- **存放位置**照規劃：`Application Support/<bundle>/downloads/`，資料夾設 `isExcludedFromBackup`。「移除全部」會刪掉整個資料夾，所以之後會重設這個標記。
- **播放**：`player.localLookup` 先找測試音，再找已下載的檔案。**封面**：`AppModel.coverURL` 有已下載的封面就給本機檔案網址，`ImageStore` 直接讀檔（不經 URLCache）。

### 跟規劃不同、或規劃沒講到的地方

- **圖示**用 `arrow-circle-down`（Light 下載、Fill 已下載，和 Apple Music 一樣），沒用 Mac 的 `download-simple`／`check`。每首歌的已下載記號也是 Fill，顏色用第三層文字色。
- **取消下載＝移除這一組**（和 Mac 一樣），已經下載的歌也一起刪；確認對話框有寫。全部跑完還有失敗時，對話框多一個「重試失敗的 N 首」。
- **改「只在 Wi‑Fi 下載」時**：還在等的任務換成套用新設定的任務，正在下載的那一兩首會從頭下。
- **「同時下載」**（設定 > 下載，1、2、3、4、6 首，預設 2，照 Android）：就是背景 session 的 `httpMaximumConnectionsPerHost`，存在 UserDefaults `downloads.parallel`。session 建好後改不了，所以改了就換一個同 identifier 的 session：正在下載的歌先 `cancelByProducingResumeData` 取出續傳資料，其他記下原本的請求，`invalidateAndCancel` 後等 `didBecomeInvalidWithError` 才建新的（兩個不能同時存在），再把還在等的歌重新建任務，有續傳資料的接著下載，進度不歸零。換到一半又改了，新 session 用最新的值。
  - **只管得到 HTTP/1.1 的伺服器**（區網 http:// 直連 Navidrome）。HTTP/2、HTTP/3（demo 伺服器、多數 HTTPS 反向代理）所有歌共用一條連線一起下載，這個上限沒有作用：demo 伺服器設 1 時 11 首同時在下載。原本寫死的 2 也一樣管不到。要真的限制首數，得改成 App 自己排隊（只啟動 N 個任務），但 App 在背景時新啟動的任務會被系統當成可延後的（`isDiscretionary`），背景下載會變慢，所以沒做。
  - **決定（2026-12-27）**：保留這個設定（三平台一致，區網 http:// 伺服器用得到），設定頁說明寫清楚「http:// 時照這個數量；HTTPS 由系統自動安排，通常整組一起下載」。
- **「已下載」頁**：下載中的一組只出現在「下載中」，完成後才移到「播放清單」「專輯」。左滑「移除」不能整個滑到底，免得誤刪。標題下面是「N 組 · 共 X MB」（這台伺服器）。進度只到「一組」，沒有 Android 那種每首歌的佇列頁。
- **首頁卡片**只在有下載時出現：平常在「播放清單」後面，離線時移到最上面。首數是這台伺服器已下載的歌，下載中時加「· 下載中」。（2026-12-27 已改掉：首頁卡片拿掉，改成首頁工具列的下載進度（只在下載中出現）；已下載的歌從播放清單分頁的「已下載的歌曲」、篩選「已下載」找。見 docs/DOWNLOADS-V2.md「入口調整」。）
- **專輯列表的「已下載」篩選**只列主動下載的專輯（只因為播放清單而下載的歌不算，同 Android）。排序選「最近加入」時改成依下載時間。
- **離線的專輯頁**列出這張專輯所有已下載的歌，包括跟著播放清單下載的。離線的定義是連不上伺服器（`connection.isOffline`），或這一頁載入失敗。
- **設定**另外開一頁「下載」，沒有併進「快取」。「已使用」和「移除全部下載」包含所有伺服器的下載。
- **封面**仍然用一般的 URLSession 在前景下載（和 Mac 一樣），沒有走背景下載。按下載後馬上切走的話，封面可能沒下載到；再按一次下載會補。
- **沒做**：移除伺服器時一起刪它的下載（Mac 也沒有）。

### 驗證（模擬器、demo 伺服器）

- 下載 11 首（69 MB）的專輯時切到「設定」App，回來時已完成；檔案大小和伺服器回報的一樣，封面都在，資料夾有排除備份的標記。這次模擬器沒有暫停 App（它還在背景收事件）。
- 下載中用 `simctl terminate` 關掉 App：系統繼續下載，下載完在背景重新啟動 App（`UIHandleBackgroundURLSessionAction`），`.backgroundTask(.urlSession)` 收到事件、寫完紀錄才回傳。
- `VERBATIM_DEBUG_OFFLINE`（請求都打到不會回應的位址）：首頁「已下載」卡片在最上面（卡片後來拿掉了，見上），專輯頁只顯示已下載的曲目並有提示，按播放可以播、封面從本機讀。
- UI 測試 `DownloadUITests`：下載小專輯 → 已下載 → 離線從「已下載」頁進去播放 → 線上左滑移除後消失。
- 「同時下載」（暫時加 log 每 0.5 秒數 `allTasks` 裡正在收資料的任務；HTTP/1.1 用本機限速伺服器，伺服器端數同時在送的回應）：
  - 本機 HTTP/1.1 設 4：伺服器同時最多 4 個回應、4 條連線輪流用，11 首分 4＋4＋3 三批。
  - 本機 HTTP/1.1 下載中從 4 改成 1：舊 session 19 ms 失效、11 個任務都重建；下載中的 4 首用 Range 從 1.2–1.28 MB 接著下載，之後一次一首，11 首全部完成。
  - demo 伺服器（HTTP/2）下載中從 4 改成 1：8 首未完成的都拿到續傳資料，從 0.67–6.77 MB 接著下載；11 首大小和伺服器回報的一樣，index.json 11 筆、pending.json 清空。設 4 或 1 都是全部同時下載（見上）。

### 實機要驗的

1. 下載中鎖定螢幕（App 真的被暫停時）：解鎖後已完成，期間 App 被叫醒時沒有被系統警告。
2. 「只在 Wi‑Fi 下載」打開時用行動數據：任務停著不動，連上 Wi‑Fi 才繼續（背景 URLSession 是否照 `URLRequest.allowsCellularAccess`）。
3. 從多工畫面把 App 滑掉後再打開：沒下載完的歌自動重新排入。
4. 飛航模式播已下載的專輯，訊號路徑和串流時一樣。
5. 幾百首的播放清單：一次建幾百個任務時系統會不會延後，進度有沒有卡住。
