# Verbatim（原音）iOS App 規劃

> 狀態：**草稿**（2026-12-26）。照香譜 iOS App（`App-Scentlog-ios`，第 0～2 階段 2026-12-24～25 完成）的做法規劃。標「待確認」的項目由 owner 決定後才算定案。

iPhone 上的 Navidrome 無損播放器：原始檔案不轉碼（`format=raw`），外接 USB DAC 時每首歌都請 DAC 切到檔案的取樣率，訊號路徑照實標出 iPhone 改動了哪些地方。

## 一、從香譜帶過來的做法

| 香譜的做法 | 在 Verbatim 怎麼用 |
|---|---|
| 先寫規劃，把決定、免費／付費的界線、各階段的完成標準寫清楚再動工 | 就是這份文件 |
| 放在同一個 repo 的 `ios/`；XcodeGen 產生專案，App 用同步資料夾，不手改 `.pbxproj` | 同樣做法。Mac 版本來就用 XcodeGen |
| iOS 26 起跳，直接用系統的 Liquid Glass 元件，不自己畫卡片和漸層 | 同樣做法 |
| 非畫面的邏輯全放本機 Swift 套件，不 import SwiftUI／UIKit，在 Mac 上 `swift test` 幾秒跑完 | `AudioCore` 套件加上 iOS；Subsonic、伺服器、快取、播放邏輯直接編譯 Mac 的原始檔（見第三節） |
| 本機假伺服器＋灌資料＋從伺服器擷取 fixture，每個區塊用自己的假會員跑 Live 測試 | 改用**本機真的 Navidrome**，曲庫是測試音檔（見第七節） |
| 先做核心，再讓各區塊平行開發（各自一份副本、只能改自己的資料夾、交 HANDOFF.md），最後整合 | 同樣流程（見第八節） |
| 驗收 agent 依 accessibility identifier 寫 XCUITest；截圖逐張看，含深色與最大字級 | 同樣做法 |
| 免費 Apple ID 簽的 App 7 天就打不開，`nightly-install.sh` 每晚自動重裝 | 直接沿用，換 launchd 名稱與時間 |
| 給 owner 的驗收文件：步驟 → 預期，標出哪些有自動化 | 同樣做法 |

## 二、和香譜不一樣的地方

1. **後端不用改。** Navidrome 走標準 Subsonic／OpenSubsonic API，登入就是「網址＋帳號密碼」，Mac 版已有 `ServerStore`（密碼存 Keychain）。香譜第 0 階段花最多力氣的 App 登入橋接，這裡沒有。
2. **最大的風險從「登入」變成「聲音」。** iOS 沒有 CoreAudio HAL：不能獨占裝置，也不能直接設定裝置取樣率，只能透過 `AVAudioSession` 請系統切換。模擬器的聲音走 Mac 的輸出，驗不出 iPhone 的行為，**一定要實機加 DAC 驗證**，需要 owner 在場。
3. **假伺服器換成真的 Navidrome。** 本機跑一台 Navidrome，曲庫用 `Packages/AudioCore/testdata` 的測試音檔（各種取樣率、位元深度，還有 MP3 和 ALAC），補上標籤、ReplayGain、歌詞，比自己寫假 API 更準。
4. **寫入很少。** 只有喜愛、評分、播放清單、播放紀錄（scrobble）。不需要香譜那套完整的離線佇列，只有播放紀錄要在離線時排隊、連線後補送。

## 三、程式怎麼共用

### 現有 Mac 程式能不能搬到 iOS

| 部分 | 行數 | iOS 能不能用 |
|---|---|---|
| `Subsonic/`（API、模型、智慧播放清單、Navidrome 原生 API） | 1,082 | 只用 Foundation，可以直接共用 |
| `Auth/ServerStore`（Keychain） | 130 | 可以 |
| `Cache/`（音檔快取、下載、邊下載邊播、媒體庫快取） | 800 | `ImageCache` 用了 AppKit（`NSImage`），其他可以 |
| `Playback/`（`PlayerController`、`PlaybackLogic`、`GainPolicy`、`NowPlayingBridge`） | 973 | 大部分可以；`NowPlayingBridge` 用 AppKit，要改寫；`PlayerController` 綁定 Mac 的裝置型別，要抽一層 |
| `AudioCore` 套件 | 2,018 | 解碼、環狀緩衝、邊下載邊播、訊號路徑模型、null test 可以；HAL 輸出、裝置控制、裝置監聽只有 macOS |
| `Features/`（畫面） | 4,528 | 不共用，iOS 重畫 |

### 實際做法（第 0 階段，2026-12-26）

原本建議搬出 `VerbatimKit` 套件，實作時改成**不動 Mac 程式**的做法：

- **iOS target 直接編譯 Mac 的原始檔**（列在 `ios/project.yml` 的 Shared 群組）：`SubsonicClient`、`SubsonicModels`、`SmartPlaylist`、`ServerStore`、`AudioCache`、`StreamingDownload`、`PlayerController`、`PlaybackLogic`、`GainPolicy`，加上 Mac 的 App 圖示與素材目錄（Phosphor 圖示）。Mac 的 `Verbatim/` 一行都沒改。
- **AudioCore 用「同名替身」**：HAL 相關的型別在 macOS 照舊；iOS 上 `Packages/AudioCore/Sources/AudioCore/iOS/` 提供同名的 `AudioDevice`（讀 `AVAudioSession` 目前的路由）、`OutputConfigurator`（`setPreferredSampleRate` 再讀回）、`DeviceWatcher`（路由變更、媒體服務重設）、`AudioProcesses`、`DeviceSnapshot`、`makeHALUnit`（回傳 RemoteIO）。所以 `PlaybackEngine`、`PlayerController` 在 iOS 不用改，只有設定輸出裝置的那一行加了 `#if os(macOS)`。訊號路徑的 CoreAudio 那一步在 iOS 最高只給 Lossless。
- macOS 行為不變：AudioCore `swift test` 29 個全過，Mac App 編譯通過。
- **之後再評估**：iOS 要改共用檔案的行為時（例如 iOS 專屬的快取上限），再搬成套件；現在先不付這個代價。

以下是原本的提案，留作參考：

- 新增 `Packages/VerbatimKit`（只用 Foundation、Observation、CryptoKit、Security，平台 macOS 26／iOS 26），把 `Subsonic/`、`ServerStore`、`Cache/`（不含 `ImageCache`）、`PlaybackLogic`、`GainPolicy` 搬進去，Mac 改成 import。
- `AudioCore` 加上 iOS 平台：
  - HAL 相關檔案（`AudioDevice`、`CoreAudioProperty`、`DeviceWatcher`、`HALIO`、`AudioProcesses`、`OutputConfigurator`）用 `#if os(macOS)` 包起來。
  - 新增 iOS 輸出層：`AVAudioSession` 加上 RemoteIO audio unit。RemoteIO 和 Mac 用的 AUHAL 是同一套 AudioUnit API，render callback、環狀緩衝、邊下載邊播都能沿用。
  - `PlaybackEngine` 現在建立時要傳 `AudioDevice`，改成傳一個「輸出」介面：Mac 版是 HAL 裝置，iOS 版是 AVAudioSession。
- **代價**：搬進套件的型別要改成 `public`，Mac 會改到不少檔案（行為不變）。搬完要 Mac 的測試全過，並跑 `scripts/install.sh` 用安裝版確認沒壞，才開始寫 iOS 畫面。
- **不建議 iOS 另外複製一份**：Android 和 Mac 已經是兩份程式，再多一份，三邊會各自長歪。

## 四、iOS 上的音質能做到什麼

| 項目 | Mac 現況 | iOS |
|---|---|---|
| 每首歌切換 DAC 取樣率 | 直接設定 HAL 裝置 | 用 `setPreferredSampleRate` 請系統切；有實測報告顯示可行（見下方「其他 App 的做法」），**仍要在自己的設備上驗** |
| 獨占裝置 | hog mode | 做不到，其他 App 的聲音會混進來 |
| 位元深度 | 裝置的實體格式設成檔案格式 | 經過系統混音器；處理全關、音量不縮放時有 App 通過 bit-perfect 驗證。DAC 沒有硬體音量時，系統音量會在軟體裡縮放 |
| 驗證方法 | 輸出到 BlackHole 錄下來逐樣本比對 | iPhone 沒有 loopback：DAC 面板看取樣率、DoP 測試檔驗位元、App 內實測時脈 |
| 輸出路徑 | 任何 CoreAudio 裝置 | USB DAC（USB-C 直插；Lightning 要相機轉接器）、內建喇叭（固定取樣率，會重新取樣）、藍牙（AAC，有損）、AirPlay（系統重新編碼） |
| 自帶 USB 驅動（Android 的「自定義」核心） | — | iOS 不開放，不做 |

### 其他 App 的做法（2026-12-26 調查）

| 等級 | 做法 | 例子 | 結果 |
|---|---|---|---|
| 0 | AVPlayer／AVAudioEngine 預設，不請求取樣率 | Amperfy（看過原始碼：AudioStreaming 套件＋10 段 EQ，只設 `.playback`）；Arpeggi、LMP 沒公開，看起來也是這一級 | 用系統當下的取樣率，App 或系統會重新取樣 |
| 1 | 每首歌呼叫 `setPreferredSampleRate`，再讀回實際值 | koan、SDAT（開源，PR 都寫「還沒實機驗證」）；Megahertz（DAC 取樣率對上時顯示 bit-perfect） | DAC 支援就跟著切，仍然經過系統混音器 |
| 2 | 第 1 級，加上整條處理全關（EQ、ReplayGain、dither、軟體音量） | Onkyo HF Player；Neutron（要手動關 EQ、dither、SRC） | 有實測報告通過 bit-perfect（見下） |
| 3 | 繞過 iOS，自帶 USB 驅動（Android 版的「自定義」核心） | 沒有 App 清楚宣稱做到 | iOS 不開放 |

- **實測報告**（RME 論壇，2024-12）：iPhone 16 Pro、iOS 18.1.1，USB-C 接 RME ADI-2 DAC FS。Onkyo HF Player 在 16／24／32-bit、192k 以內的取樣率都是 bit-perfect；Neutron 和 Apple Music 取樣率會切，但位元顯示不正常。只有一則使用者報告。
- **相反的說法**：Benefic 部落格（2026-04，用 Apple Music 測）和 Cassette 的維護者說 iOS 把 USB DAC 鎖在 44.1／48k，但都沒有附上可以重做的測試。
- **iOS 改版會壞**：Neutron 2.25.2（2024-11）的更新紀錄寫 iOS 18 以後取樣率切換又能用了，表示 iOS 18 剛出時壞過。網路上也有 iOS 26 USB 輸出變差、iPhone 15 的 USB 送 DoP 會壞的回報（沒讀到原文）。

結論：iOS 的上限是第 2 級，只用公開 API 就做得到。Verbatim 要做第 2 級，第 3 級不做。

### 訊號路徑評等（提案，第 0 階段實測後定案）

- USB DAC、取樣率對上、處理全關、系統音量最大，**而且第 0 階段已用 DoP 或有位元檢測的 DAC 證明過** → Bit-perfect。還沒證明前 → Lossless。
- 系統音量不是最大 → Enhanced（DAC 沒有硬體音量時，系統會用軟體縮放；公開 API 查不到 DAC 有沒有硬體音量）。
- 取樣率沒對上、內建喇叭 → High quality（重新取樣）。
- 藍牙 → Low quality。
- AirPlay → 實測後再定。

## 五、第 0 階段：實機驗證（不通過就要調整方向）

測試檔：`Packages/AudioCore/testdata` 的 16/44.1、16/48、24/88.2、24/96、24/176.4、24/192、MP3、ALAC，以及 gapless 用的 `gapA`～`gapC`。

**寫程式之前先探底（約半天）**：在同一支 iPhone、同一台 DAC 上，用 Onkyo HF Player 或 Neutron 播上面的測試檔，看 DAC 面板會不會跟著切。現成 App 都切不動的話，是系統或設備的限制，自己寫也一樣，就不用往下做第 2 級。

**驗位元**：N7 面板只顯示取樣率，看不出位元有沒有被改。可以用 DoP 測試檔：DSD 包在 24-bit PCM 裡送出，只要有任何位元被改（音量、dither、重新取樣），DAC 就認不出 DSD。DAC 顯示 DSD，就代表整條路徑 bit-perfect。前提是 DAC 的 USB 模式支援 DoP；測試前先把音量轉小，因為 DAC 認不出時會播出雜訊。

每個檔案都要檢查：

1. 啟用後 `AVAudioSession.sampleRate` 等於檔案的取樣率。
2. DAC 面板顯示的取樣率也一樣（Cayin N7 切到 USB DAC 模式會顯示）。
3. **實測時脈**：render callback 的累計 frame 數對時間的斜率約為 1.000。Android 版學到的教訓：系統說設定成功，DAC 不一定真的照做（Pixel 7 的 44.1k 實際用 48k 在跑，音高偏高）。
4. owner 實際聽音高。
5. 同取樣率連續播放無縫；換取樣率允許短暫中斷，但不能變調。
6. 背景播放、鎖定畫面、控制中心、線控按鍵正常。
7. 來電、Siri 中斷後能恢復；拔掉 DAC 會暫停，插回不會自動播放（iOS 的慣例）。
8. DAC 斷電重插後音量不會變成最大聲（Android 獨占模式遇過爆音）。

完成標準：六種取樣率 DAC 都切對、實測速度正確、上面 8 項都通過。

**如果取樣率切換不可靠**：改成固定用系統的取樣率播放，訊號路徑照實標 High quality。仍然有原檔串流和誠實的訊號路徑，但賣點變弱，到時候由 owner 決定要不要繼續。

### 實機問題：播放卡一下、裝置名稱沒更新（2026-12-27）

**播到十幾秒偶爾卡一下，接著自己繼續**：播已下載的專輯也會，所以主因不是網路。

- 原因：測速（`OutputRateProbe`，暖機 1 秒、量 5 秒、容許 1%）是 Mac 修 44.1k／48k 搞錯時加的（ab85c0b），第一次超標就重建輸出單元再量一次，iOS 直接沿用。註解假設 IO buffer 是 512 frames（Mac 的情況）；iPhone 鎖定或在背景時約 4096 frames，在 44.1／48 kHz 下，5 秒內的誤差可達約 ±1.8%，所以約在 6～11 秒誤判，重建 RemoteIO，聲音就斷一下。
- 修法：iOS 不依測速結果重建輸出（`PlayerController.refreshSignalPath` 的重建只留在 `#if os(macOS)`），iOS 的輸出本來就跟著系統的硬體取樣率走。「播放速度異常」警告要連續 3 次超標才顯示，確認之前訊號路徑也不標低品質。Mac 不變。
- 也查過播放中其他會動到輸出的地方：`refreshSignalPath` 和測速只讀狀態，不會設定 session 或 audio unit。`OutputConfigurator.configure`（設定類別、要求取樣率、必要時停用再啟用 session）和 `unitRateIsStale` 的重建，只在載入和從暫停繼續時執行，那時輸出還沒開始。`.deviceListChanged`（iOS 是「接上新裝置」）會重新載入目前的歌，從原位置接著播。

**邊下載邊播時下載跟不上**（附帶改善）：

- 原因：播放位置追上下載進度時，解碼執行緒每 0.5 秒檢查一次，緩衝區播完就補靜音，斷音次數加 1。離線下載（前景同時 2～6 首、背景一批 40 首）會搶頻寬；編輯佇列、加入佇列、切換重複模式也會馬上開始預載下一首，不等這首下載完。
- 修法：這首還在邊下載邊播時，`DownloadManager.playbackStreaming` 讓同時下載只補到 1 首（背景的一批也一樣；已經在跑的不取消），這首下載完、或換成本機檔或快取時恢復。`prefetchNext` 在這首下載完之前不開始，下載完成時本來就會呼叫。預載是共用程式，Mac 也照這個規則。

**換了輸出裝置，正在播放畫面品質列的裝置名稱沒跟著變**：

- 原因：`PlayerController.deviceName` 是存起來的字串，只在啟動和 `setDevice` 時設定。iOS 只有「接上新裝置」會走 `setDevice`，「拔掉目前的裝置」和其他原因的路由改變都不會更新名稱。
- 修法：PlayerController 記住目前的 `AudioDevice`，每個裝置事件都重新讀一次名稱（iOS 每次向系統讀路由，Mac 的名稱固定），有變才指定；「已中斷連線」的訊息用變之前的名稱。

**在實機上確認**：`ios/dev/install-device.sh --console` 會帶 `VERBATIM_DEBUG_PLAYBACK_LOG=1`，看「測速……iOS 略過重建」和「斷音 +N」這兩種記錄，每 3 秒的狀態裡也有 IO buffer 的長度。修好的話，鎖定播放時可能還是會看到「超標」，但不會再重建，斷音次數也不會增加。

## 六、第一版範圍

會做（對齊 Android 版的核心功能）：

- 多台伺服器、登入、登出（密碼存 Keychain）
- 媒體庫：專輯、藝人、歌曲、A–Z 字母索引（中文依拼音）、最近加入、喜愛、搜尋
- 專輯頁、藝人頁
- 播放清單（瀏覽、編輯）、智慧播放清單
- 正在播放：同步歌詞、佇列、訊號路徑
- 一般模式／Bit-perfect 模式、ReplayGain、gapless
- 離線：下載整張專輯或整個播放清單、快取管理、媒體庫快取
- 鎖定畫面、控制中心、線控
- 遙控 Mac（和 Android 一樣，把 Mac 當成伺服器的一種）
- App 內診斷頁：輸出路徑、取樣率、實測時脈、系統音量

不做：

- Apple Music：有 FairPlay DRM，拿不到 PCM
- 本機音樂資料夾：Mac 的做法是內嵌 Navidrome，iPhone 上不適用
- 自帶 USB 驅動：iOS 不開放
- iPad 版面：之後再說
- CarPlay：第 3 階段（要付費帳號，並另外向 Apple 申請）。桌面小工具不用等付費，見第九節第 2 階段（2026-12-26 查證：Apple 的 capability 表格裡 App Group 免費帳號可用，小工具本身不需要 capability）

## 七、介面

- **設計稿**：`Design/verbatim.pen` 的手機頁本來就照 iOS 26 的方向畫（懸浮玻璃分頁列、大標題、細線圖示）。新增「iOS」分頁，從 Android 頁複製，再改成 iOS 的系統元件。
- **系統元件優先**：
  - `TabView`：捲動時分頁列會縮小。
  - 迷你播放器用 iOS 26 的 `tabViewBottomAccessory`，和 Apple Music 放在同一個位置。
  - `NavigationStack` 大標題、`.searchable`、sheet、滑動動作、`ContentUnavailableView`。
- **Tokens**：`Design/System/gen_tokens.py` 多產生一份 iOS 用的 Swift，尺寸取 `tokens.json` 的 `phone` 欄位。
- **圖示**：Phosphor（Light 一般、Fill 開啟狀態），和 Mac 共用同一套自訂 SF Symbol，從 `Design/Icons` 的腳本輸出到 iOS 的 asset catalog。
- 品質燈、格式標籤、進度條、列高、按鈕沿用設計系統的定案。

## 八、開發與測試

### 專案結構

```
Packages/
  AudioCore/       Mac 與 iOS 共用：解碼、緩衝、訊號路徑；HAL 只在 macOS，iOS/ 是 AVAudioSession＋RemoteIO 的同名替身
Verbatim/          Mac App；Subsonic、伺服器、快取、播放邏輯的原始檔 iOS 也直接編譯
ios/
  project.yml      XcodeGen 來源
  VerbatimiOS.xcodeproj   產生的，不要手改
  VerbatimiOS/     App（同步資料夾，只有 SwiftUI）：App/、Playback/、Shared/、Features/<區塊>/
  TestTones/       診斷頁的測試音（dev/make-test-tones.sh 產生，不進 git）
  dev/             測試音產生器、裝到 iPhone 的腳本（之後加本機 Navidrome、fixture、每晚安裝）
```

### 測試

- **單元測試**：`VerbatimKit`、`AudioCore` 在 Mac 上用 `swift test`。
- **iOS 輸出層的 null test**：測試直接呼叫 render callback 取資料，和解碼結果逐樣本比對，不需要硬體。驗的是「App 送出去的資料沒被改動」。
- **本機 Navidrome**（取代香譜的假伺服器）：
  - `ios/dev/navidrome-dev.sh`：下載固定版本的 Navidrome 到 repo 外面，曲庫是測試音檔，開在 `localhost:4533`。
  - 灌資料腳本：每個區塊一個使用者（和香譜一樣，避免 Live 測試互相干擾），另外建立播放清單、智慧播放清單、喜愛。
  - 從這台伺服器擷取 fixture；Live 測試用 `VERBATIM_LIVE=1 VERBATIM_LIVE_USER=<區塊>` 才會跑。
  - 想快速看真實資料時，可以連 `demo.navidrome.org`（Mac 的 `IntegrationTests` 已經在用）。
- **XCUITest**：在模擬器連本機 Navidrome，截圖淺色、深色、最大字級；測試時靜音。
- **實機**：第 0 階段的矩陣，加上 App 內診斷頁。

### 平行開發的順序（照香譜）

1. **核心**（一個 agent）：搬出 `VerbatimKit`、AudioCore 的 iOS 輸出層、App 外殼（分頁、迷你播放器、導覽）、各區塊的空白畫面、`CORE-API.md`。
2. **各區塊平行**：媒體庫、播放清單、正在播放（歌詞、佇列、訊號路徑）、下載與設定、遙控 Mac。每個區塊一份副本，只能改自己的資料夾，交 `HANDOFF.md`。
3. **整合**：合併、處理跨區塊的需求、全部測試重跑。
4. **驗收**：依 accessibility identifier 寫 XCUITest。
5. **截圖審查**：淺色、深色、最大字級，逐張看。

注意：

- 第 0 階段的聲音驗證不能平行，也不能交給 agent 自己做，需要 owner 拿 iPhone 和 DAC。
- 這台 Mac 是 16 GB：區塊 agent 不開模擬器，同時最多兩三個在建置（和香譜同樣的規則）。
- 每晚安裝排在 03:30，避開香譜的 03:00，免得兩邊同時建置。

## 九、階段

| 階段 | 內容 | 完成標準 | 費用 |
|---|---|---|---|
| **0｜技術驗證** | 共用 Mac 原始檔（Mac 照常運作）；AudioCore 的 iOS 輸出層；最小的 iOS App：新增伺服器 → 選專輯 → 播放，可以背景播放 | 第五節的矩陣全部通過；Mac 安裝版沒壞 | 免費 |
| **1｜每天能聽** | 媒體庫、專輯、藝人、搜尋、正在播放、佇列、歌詞、訊號路徑、播放清單（瀏覽）、設定（伺服器、模式、ReplayGain）、媒體庫快取 | owner 每天用自己的 iPhone 聽，不用回去開別的 App | 免費 |
| **2｜離線與完整功能** | 下載、快取管理、播放清單編輯、智慧播放清單、喜愛與評分、播放紀錄離線補送、遙控 Mac、桌面小工具（正在播放）與控制中心控制項（免費帳號可做，多用 1 個 App ID） | 開飛航模式能播已下載的專輯；在 iPhone 上改的播放清單，Mac 上看得到 | 免費 |
| **3｜原生功能** | TestFlight、App Intents／捷徑、CarPlay（要另外向 Apple 申請） | 朋友能從 TestFlight 安裝 | US$99／年 |
| **4｜上架** | 隱私標籤、截圖、送審 | 審核通過 | — |

## 十、免費與付費的界線

見 [`docs/IOS-RELEASE.md`](IOS-RELEASE.md)（現況、三條路、費用）。第 0～2 階段都不用付費。

## 十一、上架檢查

見 [`docs/IOS-RELEASE.md`](IOS-RELEASE.md) 第三節（GPL-3.0、名稱與商標、說法、隱私、審查帳號、權限）。

## 十二、待確認

第 0 階段先照建議做：分支 `ios`（從 `android` 開）、主畫面名稱「Verbatim」、Bundle ID `com.lumakes.verbatim`、不改 Mac 程式（見第三節）、最低 iOS 26.1。要改的話都很容易換。

1. **iPhone 型號**（USB-C 或 Lightning），以及第 0 階段要用哪台 DAC。建議用 Cayin N7 的 USB DAC 模式，面板會顯示取樣率。
2. **只給自己用，還是之後要上 App Store？** 決定什麼時候付 US$99，以及 GPL 要不要先處理。
3. **主畫面上的名稱**：「Verbatim」或「原音」。
4. **Bundle ID**：建議 `com.lumakes.verbatim`，和 Mac 同一個；以後兩邊都上架時，可以共用一筆 App 紀錄。
5. **能不能改 Mac 程式**：搬出共用套件會改到不少 Mac 檔案（行為不變，改完會跑測試和安裝版確認）。
6. **分支**：建議從 `android` 開 `ios` 分支（設計 tokens 的最新定案在 `android` 上，比 `main` 多 15 個 commit）；或先把 `android` 合回 `main` 再開。
