# Verbatim（原音）：Navidrome 無損播放 macOS APP — 規劃與技術選型

> 2026-11-19 起草。之前做過一個 Android 版（Cayin N7），2026-11-19 決定改成 Mac 專案、git 歷史從頭開始（舊程式碼與歷史不保留）。文中「Android 版查到」的結論是當時的研究，與平台無關的部分沿用。

## Context
- 目標：一個類似 **Feishin** 的桌面音樂播放器，跑在 **macOS**，連線自架 Navidrome。
- 三個必要能力：
  1. **Navidrome / Subsonic + OpenSubsonic 協議**。
  2. **無損播放**：以原始格式（不轉碼）串流 FLAC / ALAC / WAV 等。
  3. **儲存登入資訊**：重開 APP 不用再登入，支援多台伺服器。
- 進階目標：
  4. **Bit-perfect 輸出**：從伺服器上的檔案到 DAC 之間，資料不被改動。
  5. **訊號路徑（Signal Path）面板**：像 Roon 一樣，把中間每一個音訊處理步驟列出來，並標示品質等級。
- 範圍（2026-11-19 確認，見「十一、已確認的決定」）：**只做 macOS，最低 macOS 14（Sonoma）**；原生 Swift 開發；個人自用、不上架 Mac App Store；聽音設備是 **Cayin N7 當 USB DAC**；介面採 **Apple Music 式三欄**。

---

## 一、為什麼不直接 fork Feishin
Feishin 是 Electron + React，播放走 mpv 或瀏覽器的 Web Audio。
- Web Audio 一定經過 Chromium 的混音器，**取樣率固定成系統輸出率**，做不到 bit-perfect。
- mpv 可以開 `--audio-exclusive=yes` 走 CoreAudio 獨占，但 mpv 內部的處理鏈是黑盒，**拿不到每一步的格式資訊**，訊號路徑面板做不出來。
- 結論：**介面與功能參考 Feishin，播放引擎自己寫原生的**。

---

## 二、技術選型

| 層 | 選擇 | 理由 |
|---|---|---|
| 語言 / UI | **Swift 6 + SwiftUI**（macOS 14+），必要處用 AppKit | 要直接呼叫 CoreAudio HAL；跨平台框架（Electron / Flutter / Tauri）都隔了一層，管不到裝置取樣率與獨占模式 |
| 音訊輸出 | **CoreAudio AUHAL（`kAudioUnitSubType_HALOutput`）自己接 render callback** | 不用 `AVPlayer`、不用 `AVAudioEngine` 的 mixer：它們會依系統輸出率自動重新取樣，而且不會告訴你 |
| 解碼 | 先用 **AudioToolbox（`ExtAudioFile` / `AudioFile`）**：FLAC、ALAC、WAV、AIFF、MP3、AAC 都內建 | 零依賴。Phase 0 同時評估 **SFBAudioEngine**（MIT，Mac 上最成熟的開源播放引擎，支援 hog mode、更多格式如 WavPack / APE / DSD） |
| 網路 | `URLSession` + `async/await` | Subsonic 是單純 REST，不需要 Alamofire |
| 資料 | SwiftData（或 GRDB）存伺服器設定、媒體庫快取；**Keychain 存密碼 / token** | 見「四、登入資訊」 |
| 快取 | 原始檔案位元組直接存檔（`~/Library/Caches/<bundle-id>/audio/`），LRU 上限可設定 | 快取存原始位元組，不影響 bit-perfect |
| 系統整合 | `MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` | 媒體鍵、控制中心、鎖定畫面 |
| 發佈 | Developer ID 簽章 + notarize，不上架 | 自用；也避開 App Store 審核對 hog mode 等行為的疑慮 |

---

## 三、協議：Navidrome / Subsonic

### 必要 API
| 功能 | 端點 |
|---|---|
| 登入驗證 | `ping`、`getOpenSubsonicExtensions` |
| 媒體庫 | `getArtists`、`getArtist`、`getAlbumList2`、`getAlbum`、`search3`、`getMusicFolders` |
| 播放清單 | `getPlaylists`、`getPlaylist`、`createPlaylist`、`updatePlaylist` |
| 串流 / 下載 | `stream`（**一律帶 `format=raw&maxBitRate=0`**）、`download` |
| 封面 / 歌詞 | `getCoverArt`、`getLyricsBySongId`（OpenSubsonic songLyrics） |
| 互動 | `star` / `unstar`、`setRating`、`scrobble`、`getPlayQueue` / `savePlayQueue`（跨裝置接續播放） |

### 沿用 Android 版查到的陷阱
- 客戶端不帶參數時，如果伺服器對這個 player 設了 MaxBitRate，**Navidrome 仍會強制轉碼**（issue #5583，`core/stream/legacy_client.go`）。→ stream / download / 預載三條路徑**用同一個 URL builder**，都明確帶 `format=raw`。
- 歌曲的 `suffix`、`bitRate`、OpenSubsonic 的 `bitDepth`、`samplingRate`、`channelCount`、`replayGain` 欄位就是訊號路徑「來源」節點的資料。
- **偵測轉碼**：下載完成後比對實際位元組數與歌曲的 `size`，再檢查解碼出來的格式是否與 `samplingRate` / `bitDepth` 一致；不一致就在訊號路徑標紅「伺服器有轉碼」。

---

## 四、登入資訊儲存

Subsonic 的標準驗證是 `t = md5(password + salt)`，每次請求換 salt → **客戶端必須保留原始密碼**才能產生 token。

| 資料 | 存放 |
|---|---|
| 伺服器清單（名稱、URL、帳號、上次使用時間） | SwiftData / UserDefaults |
| 密碼 | **Keychain**（`kSecClassInternetPassword`，以 server URL + 帳號為 key），`kSecAttrAccessibleAfterFirstUnlock` |
| OpenSubsonic API key（若伺服器宣告支援 `apiKeyAuthentication` 擴充） | Keychain，優先使用，就不必存密碼 |

- 登入流程：輸入 URL / 帳號 / 密碼 → `ping` 成功 → `getOpenSubsonicExtensions` 記下伺服器能力 → 寫入 Keychain。
- 啟動時自動選上次使用的伺服器；`ping` 失敗（離線）仍可進入，只能播已快取 / 已下載的歌。
- 不在 log、crash report、URL 歷史裡留下 `p=` / `t=` / `s=` 參數（URL builder 統一遮蔽）。
- Navidrome 必須走 HTTPS，或在 ATS 設定中只對使用者自己的區網網域開例外。

---

## 五、Bit-perfect：macOS 上要處理的每一個環節

macOS 的 CoreAudio 對 APP 一律以 **Float32** 交換資料，然後由 HAL / 驅動轉成裝置的實體格式。Float32 有 24-bit 尾數，**int16 / int24 → float32 → int24 是精確可逆的**，所以 Float32 本身不會破壞 bit-perfect。真正會改動資料的是下面這些：

| # | 破壞點 | 對策 |
|---|---|---|
| 1 | **取樣率不符**：裝置的 nominal sample rate（Audio MIDI 設定裡的值）與檔案不同 → CoreAudio 自動重新取樣 | 每首歌開始前設定 `kAudioDevicePropertyNominalSampleRate` = 檔案取樣率；**設完再讀回來確認**（有些 DAC 不支援某些速率，或切換需要時間） |
| 2 | **實體位元深度太低**：裝置的 stream physical format 停在 16-bit | 設定 `kAudioStreamPropertyPhysicalFormat` 為該取樣率下最高的整數格式（通常 24 或 32-bit），讀回確認 |
| 3 | **其他 APP 同時發聲**（系統提示音、瀏覽器）→ 被混音 | **獨占模式（Hog mode，`kAudioDevicePropertyHogMode`）設定頁可開關，預設開啟**；關閉時用 macOS 14 的 process object API 偵測「還有誰在用這個裝置」，並在訊號路徑提示 |
| 4 | **APP 內的音量 / ReplayGain / EQ / 淡入淡出** | Bit-perfect 模式全部關閉，APP 音量固定 0 dB；音量交給 DAC 的硬體音量 |
| 5 | **系統音量**：裝置若有軟體音量（內建喇叭等）會被數位衰減 | 讀 `kAudioDevicePropertyVolumeScalar`；不是 1.0 就在訊號路徑提示。USB DAC 多半有硬體音量或固定輸出 |
| 6 | **聲道數不符**：多聲道檔案降混成立體聲 | 降混 = 改動資料，標示為「高品質（非 bit-perfect）」 |
| 7 | **輸出裝置本身**：藍牙一定是有損（AAC / SBC）；AirPlay 傳輸為 16/44.1；內建喇叭有 Apple 的 DSP | 依 `kAudioDevicePropertyTransportType` 判斷，訊號路徑直接標示 |
| 8 | **換曲時取樣率改變** | 停輸出 → 改裝置速率 → 等 property listener 回報 → 重啟；同取樣率的連續曲目保持 gapless，不同取樣率接受短暫間隙（專業播放器也一樣） |
| 9 | **來源本身有損**（MP3 / AAC）或伺服器轉碼 | 解碼後的資料可以「原樣」送出，但訊號路徑來源節點標為有損 |

### 兩種模式
- **Bit-perfect 模式**（預設）：上表 1–4 全部強制；任何一步做不到就在訊號路徑標示原因。
- **一般模式**：允許 APP 音量、ReplayGain（Float64 計算）、未來的 EQ；同樣會在訊號路徑逐項列出。
- **獨占模式**是另一個獨立開關（預設開），兩種模式下都可以用。開啟時播放中其他 APP 與系統提示音不會出聲；暫停超過一段時間或切到別的輸出裝置時自動釋放獨占，避免使用者以為 Mac 壞了。APP 結束或當掉時 CoreAudio 會自動收回獨占。

### 目標裝置：Cayin N7（USB DAC 模式）
- Android 版已查到：**N7 會在內部用 FPGA 把 PCM 轉成 1-bit（DSD512）再送進 DAC**。所以這裡的 bit-perfect 目標是「**送進 N7 USB 輸入的資料完全不變**」，N7 之後的處理不在 APP 能控制的範圍。
- Phase 0 要實測（寫進實測紀錄）：
  - N7 在 macOS 上是否免驅動（USB Audio Class 2.0）、裝置名稱與 transport type。
  - 用 `kAudioStreamPropertyAvailablePhysicalFormats` 列出 N7 宣告支援的**取樣率與位元深度**（決定測試矩陣）。
  - macOS 是否顯示 N7 的音量控制；有的話是硬體音量還是軟體衰減，播放時 `VolumeScalar` 是否 1.0。
  - 切換取樣率時 N7 螢幕顯示是否同步、有沒有爆音或靜音延遲（決定換曲時要不要先送一小段靜音）。
- 對照依據：N7 螢幕上的取樣率顯示，加上 Audio MIDI 設定的格式。

---

## 六、訊號路徑（Signal Path）面板

### 設計原則
1. **每一個節點都要有證據**：只顯示「讀回來的實際值」，不顯示「我們要求的值」。讀不到就標「未知」，不猜。（Android 版的教訓：系統回報的「裝置標準值」不等於實際輸出。）
2. 品質等級採用 Roon 的概念，視覺自己設計：

| 等級 | 意義 | 例子 |
|---|---|---|
| **Bit-perfect** | 資料完全沒變 | FLAC 解碼、原生取樣率輸出 |
| **Lossless** | 表示法改變但可逆 | int24 → Float32、16-bit 補零成 24-bit |
| **Enhanced** | 使用者主動開的處理 | ReplayGain、APP 音量、EQ |
| **High quality** | 不可逆但高品質 | 重新取樣、降混、加 dither |
| **Low quality** | 有損 | MP3 來源、伺服器轉碼、藍牙 |

整條路徑的總評等 = 所有節點中**最差**的那一級。

### 節點（由上到下）
```
① 來源      Navidrome：IU - strawberry moon.flac　FLAC 24/96 2ch　3,214 kbps
② 傳輸      format=raw，下載 92.1 MB = 伺服器 size ✓（未轉碼）　來自：快取
③ 解碼      AudioToolbox FLAC → Int24 96 kHz 2ch
④ 轉換      Int24 → Float32（CoreAudio client format）　Lossless
⑤ 音量      0.0 dB（Bit-perfect 模式鎖定）
⑥ CoreAudio 裝置取樣率 96,000 Hz（讀回 ✓）　實體格式 24-bit Int（讀回 ✓）
            Hog mode：開　其他 APP：無
⑦ 裝置      Cayin N7（USB）　系統音量 1.0
────────────────────────────────────────
總評：Bit-perfect
```

### 資料模型（草案）
```swift
struct SignalPathNode: Identifiable {
    enum Stage { case source, transport, decoder, conversion, dsp, coreAudio, device }
    enum Quality: Comparable { case bitPerfect, lossless, enhanced, highQuality, lowQuality, unknown }
    let id: UUID
    let stage: Stage
    let title: String
    let input: AudioFormatDescription?
    let output: AudioFormatDescription?
    let quality: Quality
    let notes: [String]       // 為什麼是這個等級
    let verified: Bool        // true = 從 API 讀回；false = 推論
}
```
- 播放引擎每一個元件（Source / Decoder / DSP / Output）都實作 `describe() -> SignalPathNode`，面板只負責組合與渲染，評等邏輯集中在一個**純函式**（可單元測試，對應 Android 版的 `BitExactEvaluator`）。
- 裝置屬性用 `AudioObjectAddPropertyListener` 監聽，使用者在 Audio MIDI 設定改了取樣率、拔掉 DAC、別的 APP 開始發聲，面板都即時更新。

---

## 七、介面：Apple Music 式三欄

借用 Apple Music（macOS）的操作邏輯與版面節奏；圖示用 SF Symbols、字型用系統字（SF Pro 在 Apple 平台 APP 可合法使用），不複製 Apple Music 的品牌元素。

```
┌──────────────────────────────────────────────────────────────────────────────┐
│ ◀◀  ▶  ▶▶   [封面] 歌名 — 藝人 · 專輯   ━━━●━━━━  FLAC 24/96 ● Bit-perfect  🔈  ☰ 💬 ⓘ │ ← 工具列播放器
├───────────────┬──────────────────────────────────────┬───────────────────────┤
│ 🔍 搜尋         │  專輯                                  │ [ 佇列 | 歌詞 | 訊號路徑 ] │
│ 資料庫          │  ┌────┐ ┌────┐ ┌────┐ ┌────┐          │                       │
│  最近加入        │  │    │ │    │ │    │ │    │          │  接下來播放             │
│  藝人           │  └────┘ └────┘ └────┘ └────┘          │  1. ...               │
│  專輯           │  專輯名  專輯名                          │  2. ...               │
│  歌曲           │                                      │                       │
│  已下載         │                                      │                       │
│ 播放清單         │                                      │                       │
│  ♫ 通勤         │                                      │                       │
│ ─────────     │                                      │                       │
│ 伺服器：Home ▾   │                                      │                       │
└───────────────┴──────────────────────────────────────┴───────────────────────┘
     ① 側欄                     ② 內容區                          ③ 右側檢視器（可收合）
```

| 區塊 | 實作 | 內容 |
|---|---|---|
| ① 側欄 | `NavigationSplitView` 的 sidebar | 搜尋、資料庫（最近加入 / 藝人 / 專輯 / 歌曲 / 已下載）、播放清單、底部伺服器切換 |
| ② 內容區 | `NavigationSplitView` 的 detail + `NavigationStack` | 專輯格狀牆、專輯頁（大封面＋曲目表）、藝人頁、歌曲 `Table`（可排序欄位：標題、藝人、專輯、時間、**格式**） |
| ③ 右側檢視器 | macOS 14 的 `.inspector()` | 三個分頁：**佇列**（拖曳排序）、**歌詞**（同步捲動）、**訊號路徑**；用工具列按鈕切換，可整個收合 |
| 工具列播放器 | `ToolbarItem`（同 Apple Music 放在視窗頂端） | 播放控制、目前曲目、進度條、**格式徽章**（點擊直接打開訊號路徑分頁）、音量（Bit-perfect 模式下鎖定並顯示原因） |
| 全螢幕播放 | 另開視窗 / 全螢幕模式 | 大封面＋模糊背景＋歌詞 |

- 格式徽章顏色就是訊號路徑總評等的顏色，一眼看出這首有沒有被動過。
- 鍵盤：空白鍵播放 / 暫停、⌘← / ⌘→ 上下首、⌘F 搜尋、⌘L 跳到目前曲目；選單列提供同樣指令。
- 淺色 / 深色跟隨系統；強調色與設計 token 在 Phase 1 重新定義（Android 版設計稿未保留）。

---

## 八、播放引擎架構

```
URL Builder (format=raw) ──► Downloader / Cache ──► Decoder ──► DSP chain ──► Ring buffer ──► AUHAL render callback ──► Device
                                                       │            │                              ▲
                                                       └────────────┴──── describe() ──► SignalPath │
                                                                                   DeviceController（取樣率、實體格式、hog、listener）
```
- **Render callback 只做 memcpy**：不配置記憶體、不上鎖、不碰 Swift ARC 物件；解碼與 DSP 在另一條執行緒預先填好 lock-free ring buffer。
- **串流策略**：MVP 先「下載完整檔案再播」（Android 版使用者已接受；24/192 一首約 100 MB，區網幾秒就好）；同時預載下一首，確保 gapless。Phase 3 再做邊下載邊播（解碼器讀取成長中的檔案）。
- **Gapless**：同格式連續曲目在 ring buffer 層直接接續；FLAC 沒有 encoder delay，MP3 / AAC 要處理 LAME / iTunSMPB 的 padding。

### 專案結構
```
project.yml                 XcodeGen 設定（.xcodeproj 由它產生，不進 git）
Verbatim/          APP target（SwiftUI）
  App/                      進入點、三欄主視窗
  Features/                 Library、Album、Artist、Playlist、Search、NowPlaying、Queue、Lyrics、SignalPath、Settings、Login（Phase 1 起）
  Subsonic/                 API client、URL builder、模型、OpenSubsonic 能力偵測
  Auth/                     ServerStore、KeychainStore
  Cache/                    下載、LRU、離線
Packages/AudioCore/         Swift Package：CoreAudio 裝置控制、解碼、AUHAL 輸出、null test
  Sources/AudioCore/        給 APP 用的 library
  Sources/bitprobe/         命令列驗證工具（devices / play / nulltest）
  Tests/                    AudioCore 單元測試
  scripts/                  產生測試檔
```
建置：`xcodegen generate && open Verbatim.xcodeproj`；AudioCore 測試：`cd Packages/AudioCore && swift test`。

---

## 九、分階段計畫

**Phase 0 — 技術驗證（不通過就不往下做）**
1. 寫一個最小的命令列 / 單視窗程式：AUHAL + AudioToolbox 解碼本機 FLAC，每首歌設定裝置取樣率與實體格式，可開關 hog mode。
2. 測試檔：16/44.1、16/48、24/88.2、24/96、24/176.4、24/192 FLAC，加一首 ALAC、一首 MP3（實際矩陣依 N7 宣告支援的格式調整）。
3. **驗證 bit-perfect**：輸出到 BlackHole（虛擬音訊裝置）錄下來，跟原始檔解碼結果**逐樣本比對**（null test，差值必須全為 0）。再接 **Cayin N7（USB DAC 模式）**，完成「五、目標裝置」列出的實測項目，看 N7 螢幕顯示的取樣率。
4. 獨占模式開 / 關各測一次：開啟時系統提示音不出聲；關閉時播放中觸發提示音，確認訊號路徑會偵測到「其他 APP 正在使用裝置」。
5. 同時評估 SFBAudioEngine：如果它已經做到上面所有事情而且能取得每一步的格式資訊，就直接採用，省掉自寫輸出層。
- **通過標準**：六種取樣率全部 null test = 0；換曲時裝置取樣率正確跟隨；讀回值與實際一致。

**Phase 1 — MVP**
登入（多伺服器、Keychain）→ 瀏覽藝人 / 專輯 / 搜尋 → `format=raw` 下載後播放 + 快取 → 播放佇列 → 媒體鍵 / Now Playing。

Phase 1 進度（2026-11-19）：
- AudioCore 新增串流播放引擎 `PlaybackEngine`：解碼執行緒 → lock-free ring buffer（C11 atomics，2 秒）→ AUHAL；支援 seek、換曲時依檔案重設裝置取樣率。**暫停時釋放獨占、播放時重新取得並重新確認裝置格式**；換曲／seek 期間保留獨占。
- 用新引擎重跑 BlackHole null test：8 個檔案＋ seek 後的資料全部差值 0、underrun 0。
- APP：多伺服器登入（ping 成功才存；密碼在 Keychain）、專輯牆／專輯頁／藝人／歌曲／搜尋、雙擊播放、佇列、預載下一首、LRU 快取（預設 20 GB）、媒體鍵與「正在播放」、設定頁（輸出裝置、獨占開關、快取）、Phase 1 版的輸出鏈路摘要。
- 測試：APP 14 個 unit test ＋ 1 個整合測試（Navidrome 公開 demo → format=raw 下載大小 = 伺服器 size → 引擎輸出到 BlackHole、裝置取樣率跟隨、seek、暫停釋放獨占）。
- 待使用者實測：自己的 Navidrome 登入與瀏覽、經 N7 播放 FLAC 24-bit、換曲時 N7 取樣率切換。

**Phase 2 — Bit-perfect 與訊號路徑**
訊號路徑面板、Bit-perfect / 一般模式切換、gapless + 預載、ReplayGain（一般模式）、轉碼偵測、裝置變更即時更新、「Bit-perfect 檢查清單」說明頁。

Phase 2 進度（2026-11-19）：
- Gapless：解碼執行緒讀到檔尾時直接接上預載的下一首（取樣率與聲道數相同時），交界由 render 端的 frame 計數判定。BlackHole null test：3 首連續播放、2 次換曲，**交界處樣本完全連續**（差值 0）。不同取樣率之間照常換曲（有短暫間隙）。
- 增益：Bit-perfect 模式固定 1.0（render callback 不做任何運算）；一般模式套用 ReplayGain（單曲／專輯、防削波）與軟體音量（平方曲線）。null test 驗證增益是精確乘法，且 gapless 交界處會**在正確的 frame 切換**到下一首的增益。
- 訊號路徑：`SignalPath.build`（純函式，11 個測試）依讀回值產生 來源／傳輸／解碼／處理／CoreAudio／輸出裝置 六個節點與五級評等（Bit-perfect／Lossless／Enhanced／High quality／Low quality），整條路徑取最差；面板附 Bit-perfect 檢查清單。
- 裝置監聽：取樣率、實體格式、獨占、音量被改動時即時更新訊號路徑；DAC 被拔掉時停止並提示，重新接上後自動切回。
- 測試：AudioCore 20 個、APP 21 個（含整合測試）全部通過。
- 待使用者實測：N7 上的 gapless（同專輯連續曲目）、一般模式的 ReplayGain、拔插 N7。

**Phase 3 — Feishin 級功能**
播放清單編輯、星號 / 評分、scrobble、同步歌詞、跨裝置佇列（`savePlayQueue`）、離線下載整張專輯 / 播放清單、邊下載邊播、迷你播放器 / 選單列控制。

Phase 3 進度（2026-11-19）：
- 同步歌詞（songLyrics，退回 getLyrics）、scrobble（now playing＋聽滿一半／4 分鐘才計入，拖動不算）。
- 跨裝置播放佇列：登入時還原（不自動播放）、變動後 3 秒存回；伺服器支援 formPost 時改用 POST。
- 播放清單（新增／加入／移除／改名／刪除）、星號與評分、「喜愛」頁。
- 離線下載專輯／播放清單：Application Support，共用檔案、只刪無人引用的檔案、封面一起下載；播放時優先使用。
- **邊下載邊播**：`ProgressiveSource` 經 `AudioFileOpenWithCallbacks` 交給 AudioToolbox，解碼結果與完整檔案相同。總長度必須在開檔前已知（Content-Length 或伺服器 size），否則退回完整下載。seek 打斷讀取後會重新開檔，避免 AudioToolbox 記住失敗狀態。BlackHole 測試：慢速下載、seek 到未下載處（5/5）、MP3、ALAC 皆差值 0；下載卡住時換曲 < 0.5 秒。
- 選單列迷你播放器（可在設定關閉）。
- 測試 host 不建立 AppModel（避免讀取 Keychain 時跳授權視窗而卡住測試）。
- 測試：AudioCore 20 個、APP 35 個（含 4 個整合測試）全部通過。

**Phase 4（選配）**
參數 EQ（Float64，訊號路徑標 Enhanced）、高品質重新取樣（給不支援某些速率的 DAC 用）、AirPlay。DSD（DoP）目前沒有 DSD 檔案，**暫不排程**。

**音源擴充的順序（2026-11-21）**：① 本機音樂資料夾 → ② Apple Music（路線 B）。

**本機音樂資料夾（評估完成，未排程）**
傾向內嵌 Navidrome：APP 管理一個只聽 127.0.0.1 的 Navidrome 程序，介面照常用 Subsonic 連線。評估、三個方案比較與概念驗證步驟見 [`LOCAL-LIBRARY.md`](LOCAL-LIBRARY.md)。

**遙控與 Server Core（構想，未排程）**
曲庫繼續用 Navidrome；Navidrome 外掛與 Jukebox 都無法遙控客戶端，所以由 Verbatim 自帶遙控 API，之後再拆成獨立 Hub，與 Navidrome 包成自家伺服器。見 [`SERVER-CORE.md`](SERVER-CORE.md)。

### Phase 0 實測紀錄（2026-11-19，macOS 27.2.1，Apple Silicon）
程式：`Packages/AudioCore`（`swift run bitprobe devices | play | nulltest`；測試檔由 `Packages/AudioCore/scripts/make-test-files.sh` 產生）。

**Cayin N7（USB DAC 模式）**
- 免驅動（`AppleUSBAudioEngine`），transport = USB。
- 可用取樣率：32、44.1、48、88.2、96、176.4、192、352.8、384、705.6、768 kHz。
- 實體格式：Int32 / Int24（32-bit 容器）/ Int16（32-bit 容器），各有 mixable 與 non-mixable 版本。程式選 **Int32 mixable**（Float32 → Int32 對 ≤24-bit 來源是精確轉換）。
- **macOS 不提供 N7 的音量控制** → 沒有軟體音量衰減的疑慮，音量在 N7 本機調。
- 16/44.1、16/48、24/88.2、24/96、24/176.4、24/192 FLAC（-40 dBFS 正弦波）：裝置取樣率讀回 = 檔案取樣率、實體格式讀回 Int32、獨占由本程式持有、解碼樣本全在原位元深度格點上。結束後自動還原為 768 kHz、釋放獨占。
- 使用者實機確認（2026-11-19）：每首播 5 秒、六種取樣率依序切換，**N7 螢幕顯示的取樣率與讀回值一致**；使用者沒有回報爆音或開頭被吃掉 → 換取樣率時暫不加前置靜音，Phase 1 實際聽音樂時再留意。

**BlackHole 2ch null test（逐樣本比對，不設容差）**
| 檔案 | 結果 |
|---|---|
| FLAC 16/44.1、16/48、24/88.2、24/96、24/176.4、24/192 | ✅ 全部差值 0 |
| ALAC 24/96（m4a） | ✅ 差值 0 |
| MP3 320k 44.1（解碼結果原樣送出） | ✅ 差值 0 |

反向對照（確認測試抓得到問題）：
| 情境 | 報告 | Null test |
|---|---|---|
| 不改裝置取樣率（檔案 96k、裝置 48k） | ❌ 偵測到「AUHAL 重新取樣 96 → 48 kHz」 | ❌ 幾乎全部樣本不同 |
| 關獨占，sox 同時對同一裝置發聲 | ❌ 偵測到「其他程式：sox」 | ❌ 全部樣本不同 |
| 開獨占，sox 同時發聲 | ✅ 本程式獨占 | ✅ 差值 0（sox 被擋掉） |

**結論**：自寫的 AUHAL 輸出路徑（AudioToolbox 解碼 → Float32 → AUHAL → 裝置）在設對取樣率與實體格式、並獨占裝置時是 bit-perfect，**通過 Phase 0**。SFBAudioEngine 不需要拿來取代輸出層；之後只在需要 WavPack / APE 等 AudioToolbox 不支援的格式時，評估借用它的解碼器。
- 限制：BlackHole 的實體格式是 Float32，所以 null test 驗證的是「APP → HAL」這一段；HAL → N7 的 Float32 → Int32 轉換由 CoreAudio 完成，沒有逐位元驗證（Float32 對 24-bit 整數是精確可逆，屬推論）。

---

## 十、驗證方式
- **自動測試**：Subsonic 回應解析、URL builder 一定帶 `format=raw`、訊號路徑評等純函式（各種節點組合 → 預期等級）、Keychain 存取。
- **Null test**（每次改動播放引擎都跑）：BlackHole 錄音 vs 原始檔解碼，差值全為 0。可寫成腳本自動化。
- **實機**：DAC 面板取樣率、Audio MIDI 設定顯示的格式、Navidrome log `transcoding=false`。
- macOS 大版本更新後重跑一次（CoreAudio 行為可能改變）。

---

## 十一、已確認的決定（2026-11-19）
| 項目 | 決定 |
|---|---|
| 平台 | 只做 macOS |
| 最低版本 | macOS 14（Sonoma）：可用 `.inspector()`、process object API |
| 開發語言 | 原生 Swift + SwiftUI，CoreAudio 直接呼叫 |
| 聽音設備 | Cayin N7，以 USB DAC 模式接 Mac |
| 獨占模式 | 設定頁可開關，**預設開啟** |
| DSD | 目前沒有 DSD 檔案，不排程 |
| 介面 | ~~Apple Music 式三欄~~ → 2026-11-19 改版方向：Roon 式扁平內容 × Liquid Glass 操作層（浮動側欄、底部浮動播放列、全畫面「正在播放」、從播放列展開的訊號路徑面板）。配色：櫻粉（深色強調 #F5BDCB、淺色強調 #A8405F、淺色底 #FFF8F9、深色底 #110E11）。設計稿已於 2026-11-19 實作完成後刪除 |
| 最低版本（改版後） | **macOS 26**（使用 Liquid Glass API）；外觀跟隨系統深淺色 |
| 名稱 | **Verbatim**（繁體中文系統顯示「原音」）；Bundle ID `com.lumakes.verbatim` |
| 本機音樂資料夾 | 傾向**內嵌 Navidrome**（第一次使用時下載），尚未排程，見 `LOCAL-LIBRARY.md` |
| Apple Music（2026-11-21） | 採**路線 B**：控制「音樂」APP＋DAC 自動跟隨取樣率；不用 MusicKit（Mac 上第三方很可能只有 AAC），見 `APPLE-MUSIC.md` |
| 下一步優先順序（2026-11-21） | **先做本機音樂資料夾**（內嵌 Navidrome），再做 Apple Music 路線 B |

---

## 十二、已知限制（2026-11-20）

Subsonic API 沒提供、只能用變通方式做到的功能，以及目前刻意沒做的部分。

### 藝人頁的「參與的歌曲」
- **做法**：Subsonic 沒有「依藝人列出歌曲」的 API，所以用藝人名字 `search3` 搜尋，再只留下 `artists` 裡有這個藝人 ID 的歌，並排除他自己專輯裡的歌。
- **限制**：
  - 最多看 2000 筆搜尋結果，名字很常見的藝人可能找不全。
  - 伺服器沒有提供 OpenSubsonic 的 `artists` 欄位時，只能比對主要藝人（`artistId`），客串的歌會找不到。
  - 搜尋結果依伺服器的全文索引而定；名字被斷詞成搜不到的寫法時會漏掉。
- **更好的做法（未採用）**：Navidrome 原生 API `GET /api/song?artists_id=<id>` 可以精確列出，但回應格式不是 Subsonic 的 `Song`，要另外轉換；之後找不全的情況多了再改。

### 多位歌手的跳轉
- 「前往藝人」在多位歌手時列出每一位，資料來自 OpenSubsonic 的 `artists`；沒有時退回 `artistId`（只有第一位）。
- 「歌曲」頁的資料存在本機快取，2026-11-20 之前的快取沒有 `artists`，要按一次「立即同步」才會更新。

### 智慧播放清單
- 讀取、編輯、新增都透過 **Navidrome 原生 API**（`/auth/login`、`/api/playlist`），這套 API 沒有正式公開，Navidrome 升級時可能改變；讀不到規則時編輯鈕不會出現，歌曲照常顯示。
- 只能編輯**自己的**清單；從音樂資料夾裡 `.nsp` 檔匯入的清單不能改（改了會在下次掃描被檔案內容蓋回去）。
- 原生 API 的 `PUT` 會用整個物件覆蓋，所以存檔時先讀出完整資料、只換掉 `name` 和 `rules` 再送回。
- 只支援 Navidrome，其他 Subsonic 伺服器沒有智慧播放清單。
- 編輯器的欄位目錄只列常用欄位；Feishin 等工具建立的其他欄位可以顯示、保留，但不能從選單選到。`inPlaylist`／`notInPlaylist`（依其他播放清單篩選）還沒有對應的輸入介面。

### 快取
- **歌詞**只存在記憶體：重開 APP、「立即同步」或右鍵「重新載入歌詞」才會重抓。Navidrome 在掃描時才讀 `.lrc` 與內嵌歌詞，補了歌詞要先讓伺服器重新掃描。
- **圖片快取沒有容量上限**，只能從伺服器選單的「清除快取」手動清除。Navidrome 的封面 ID 帶版本碼，換圖時 ID 會變，所以舊圖不會被誤用，但會一直留在硬碟上直到清除。

---

## 參考
- Feishin：https://github.com/jeffvli/feishin
- OpenSubsonic API：https://opensubsonic.netlify.app/
- Navidrome `legacy_client.go`：https://github.com/navidrome/navidrome/blob/master/core/stream/legacy_client.go
- SFBAudioEngine：https://github.com/sbooth/SFBAudioEngine
- BlackHole：https://github.com/ExistentialAudio/BlackHole
- Roon Signal Path 說明：https://help.roonlabs.com/portal/en/kb/articles/signal-path
- Apple Core Audio Overview / AUHAL：https://developer.apple.com/documentation/coreaudio
