# 本機音樂資料夾支援：可行性評估

> 狀態：**評估完成，尚未排程**（2026-11-19）
> 傾向方案：**內嵌 Navidrome**（第一次使用時才下載）

## 目標

除了連線到遠端 Navidrome，也能直接播放 Mac 上的音樂資料夾，而且瀏覽、搜尋、星號、播放清單、歌詞的體驗要和伺服器一樣。

## 現況盤點

| 部分 | 現況 | 本機資料夾需要的改動 |
|---|---|---|
| 播放引擎 | AudioToolbox 解碼本機檔案（已下載的歌就是這樣播） | 幾乎不用改 |
| 訊號路徑 | 「來源」節點 | 加一種本機來源，很簡單 |
| 介面 | 4 個頁面檔案、約 23 處直接呼叫 `SubsonicClient` | 自己做音樂庫才需要抽出資料來源層 |
| 資料模型 | `Song`／`Album` 照 Subsonic 格式定義，封面用 ID 換網址 | 同上 |
| A–Z 排序、拼音 | 在 APP 端計算 | 直接沿用 |
| 伺服器選單 | 可切換多台伺服器 | 可以把「本機音樂庫」當成另一個來源 |

## 三個方案

| 方案 | 工作量 | 使用者體驗 | 維護 | Mac App Store |
|---|---|---|---|---|
| 1. 使用者自己安裝 Navidrome，APP 不改 | 0 | 差，要自己架 | 無 | 可以 |
| **2. 內嵌 Navidrome** | 3–5 天 | 好，選資料夾就能用 | 低，跟著上游升級 | 不行（GPL） |
| 3. 自己做音樂庫（SQLite＋TagLib） | 1–2 週以上 | 好 | 高 | 可以 |

### 方案 3 的難點（記錄用，暫不採用）

1. **讀標籤**：AVFoundation 讀 FLAC 標籤不完整（ALBUMARTIST、ARTISTSORT、ReplayGain、碟號常讀不到），要用 TagLib；還有多值欄位、舊 MP3 的 Big5／GBK 亂碼、內嵌封面或 `cover.jpg` 等邊角情況。
2. **專輯歸類**：合輯、多碟、同名專輯。基本規則用「專輯藝人＋專輯名稱」，有 MusicBrainz ID 時優先用它。
3. **掃描與增量更新**：比對修改時間和檔案大小，用 FSEvents 監看；外接硬碟或 NAS 斷線要判斷成「暫時離線」，不能當成刪除。
4. **資料來源抽象化**：定義 `LibrarySource` 協定，Navidrome 和本機各做一份實作。
5. **伺服器端功能改在本機處理**：星號、評分、播放清單存在 SQLite（可匯入／匯出 `.m3u`）；歌詞讀 `.lrc` 或內嵌歌詞；搜尋用 FTS5；scrobble 直接接 Last.fm 或略過。
6. **技術選型**：GRDB.swift（SQLite）＋ TagLib。

## 採用方向：內嵌 Navidrome

### 做法

1. **取得執行檔**：第一次啟用「本機音樂庫」時，從 Navidrome 官方 GitHub Releases 下載對應架構（`darwin_arm64`／`darwin_amd64`）的版本並驗證 checksum，放在 `~/Library/Application Support/com.lumakes.verbatim/navidrome/`。版本由 Verbatim 指定，不自動跟最新版。
2. **啟動與停止**：Verbatim 用 `Process` 帶起 Navidrome，設定都用環境變數傳：
   - `ND_MUSICFOLDER`：使用者選的資料夾
   - `ND_DATAFOLDER`：Application Support 底下的 `navidrome/data`
   - `ND_ADDRESS=127.0.0.1`：只開給本機連
   - `ND_PORT`：啟動時挑一個沒被佔用的埠
   - `ND_ENABLEINSIGHTSCOLLECTOR=false`：關閉匿名使用統計
3. **初次設定**：沒有使用者時，呼叫 Navidrome 建立管理員的 API，帳號和隨機密碼存進 Keychain，使用者不用碰網頁介面。
4. **連線**：在伺服器選單裡多一台「本機音樂庫」，用原本的 `SubsonicClient` 連線，所有頁面不用改。
5. **掃描進度**：沿用 `getScanStatus` 顯示第一次掃描的進度。

### 優點

- 標籤解析、合輯、多碟、ReplayGain、排序名稱等邊角情況直接沿用 Navidrome 的成熟實作。
- 介面和資料層都不用重構。
- 用 `format=raw` 從 localhost 串流，位元完全不變，bit-perfect 不受影響。
- 以後如果開放區網連線，Mac 本身就成了 Navidrome 伺服器，手機也能連。

### 要注意的事

- **授權**：Navidrome 是 GPL-3.0。以獨立程序執行、只透過 HTTP 溝通，一般視為單純並列，Verbatim 本身不需要開源；但要附上 Navidrome 的授權條款與原始碼取得方式。Mac App Store 和 GPL 有已知衝突，所以這個方案只適合 Developer ID 自行散布。若要商業販售，請再確認授權。採用「第一次使用時從官方下載」可以讓散布關係更單純。
- **程序管理**：埠被佔用、啟動失敗、崩潰後自動重啟、APP 強制結束時不能留下孤兒程序（例如用 process group，或啟動時清掉上次殘留的程序）。
- **版本升級**：Navidrome 升級時會自動遷移資料庫；Verbatim 指定的版本要先測過才更新。
- **ffmpeg**：只有轉碼才需要，我們一律播原始檔案，預計不用放。還沒確認 Navidrome 有沒有其他功能依賴它，概念驗證時要確認。
- **資源**：背景多一個程序（約幾十到一百多 MB 記憶體）。預設只在 Verbatim 開著時執行。

### 第一步：概念驗證

1. APP 啟動 Navidrome，指向一個測試資料夾。
2. 自動建立管理員帳號，並存進 Keychain。
3. 用 Verbatim 連上去，播一首 FLAC，確認訊號路徑顯示 Bit-perfect；必要時用 BlackHole 跑 null test。
4. 確認 APP 結束時 Navidrome 一起結束。
5. 確認是否需要 ffmpeg。

概念驗證都通過後，再補：選資料夾的介面、掃描進度、錯誤處理、更新機制。
