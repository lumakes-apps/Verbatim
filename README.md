# Verbatim（原音）

給自架 [Navidrome](https://www.navidrome.org/) 用的 macOS 原生音樂播放器。原始檔案不轉碼，**bit-perfect** 送到 DAC，並像 Roon 一樣用**訊號路徑**列出從伺服器到喇叭的每一步。

- 原生 Swift 6 + SwiftUI，介面採 macOS 26 的 Liquid Glass，搭配櫻粉配色
- 介面與功能參考 [Feishin](https://github.com/jeffvli/feishin)，播放引擎從零寫起：直接控制 CoreAudio HAL，不經過系統混音器

> Verbatim 是開源軟體，採用 [GPL-3.0](LICENSE) 授權，透過 [GitHub Releases](https://github.com/lumakes-apps/Verbatim/releases) 發布，不上架 Mac App Store。介面目前只有繁體中文。

![專輯牆](docs/images/albums.jpg)

| 正在播放・同步歌詞 | 正在播放・佇列 |
|---|---|
| ![正在播放與同步歌詞](docs/images/now-playing-lyrics.jpg) | ![正在播放與佇列](docs/images/now-playing-queue.jpg) |
| **訊號路徑** | **播放清單** |
| ![訊號路徑面板](docs/images/signal-path.jpg) | ![播放清單](docs/images/playlists.jpg) |

## 為什麼要做這個

Feishin 這類 Electron 播放器透過瀏覽器的 Web Audio 或 mpv 輸出：

- Web Audio 一定會把音訊重新取樣成系統輸出率。
- mpv 雖然能獨占裝置，但內部處理是黑盒，看不到每一步的格式。

Verbatim 改用自己寫的 AUHAL 輸出層，有三個特點：

- **每一首歌都把 DAC 切到該檔案的取樣率與實體格式**，並可獨占裝置（hog mode）。
- **一律以 `format=raw` 串流**：串流、下載、預載共用同一個網址產生器，Navidrome 不會偷偷轉碼。
- **用 null test 驗證輸出沒被改動**：輸出到 BlackHole 錄下來，與原始檔逐樣本比對，差值必須全為 0。

## 功能

### 播放與音質
- **Bit-perfect 輸出**：Bit-perfect 模式下，render callback 不做任何運算。
- **訊號路徑面板**：列出來源 → 傳輸 → 解碼 → 處理 → CoreAudio → 輸出裝置六個節點，每個節點標示五級評等，整條路徑取最差的一級：

  | 評等 | 意思 |
  |---|---|
  | Bit-perfect | 資料完全沒變 |
  | Lossless | 表示法改變但可逆（例如 int24 → Float32） |
  | Enhanced | 使用者主動開啟的處理（ReplayGain、音量） |
  | High quality | 不可逆但品質高（重新取樣、截斷位元） |
  | Low quality | 有損（MP3 來源、伺服器轉碼、藍牙） |

- **Gapless**：同取樣率的曲目無縫銜接。null test 驗證過，交界處樣本完全連續。
- **邊下載邊播**：可以拖到還沒下載的位置，解碼結果與完整檔案相同。
- **一般模式**：ReplayGain（單曲／專輯，防削波）與軟體音量。
- **裝置監聽**：取樣率、格式、獨占狀態被其他程式改動時，訊號路徑會即時更新；拔掉 DAC 會暫停並保留進度，按播放後改用系統預設輸出。接回指定的 DAC 時會自動切回，維持當下的播放或暫停狀態。
- **系統整合**：媒體鍵、控制中心、選單列迷你播放器。

### 媒體庫
- 專輯、藝人、歌曲依名稱分 A–Z，右側有字母索引。中文以拼音排序，也支援 `*SORT` 標籤。
- 「最近加入」、「喜愛」、搜尋。
- 媒體庫資料快取在本機，開啟時先顯示快取內容，再向伺服器更新。
- 封面與藝人圖片存在記憶體與硬碟，可依種類清除。

### Navidrome / OpenSubsonic
- 支援多台伺服器，密碼存在 Keychain。
- 播放清單：新增、加入、移除、改名、刪除；側欄顯示封面縮圖。
- **智慧播放清單編輯器**：類似 Feishin。條件可以分組巢狀（全部／任一），可多欄位排序、限制首數。這部分透過 Navidrome 原生 API 讀寫規則。
- 星號、評分、scrobble（聽完一半或 4 分鐘才計入）。
- 同步歌詞：優先用 OpenSubsonic `getLyricsBySongId`，沒有再改用 `getLyrics`。
- 跨裝置播放佇列（`savePlayQueue`）。
- 離線下載整張專輯或播放清單，下載的檔案是原始檔。

## 安裝

1. 到 [GitHub Releases](https://github.com/lumakes-apps/Verbatim/releases) 下載最新的 `Verbatim-<版本>.dmg`，打開後把 **Verbatim** 拖進「應用程式」資料夾
2. 打開 Verbatim。目前還沒有 Apple 的簽章與公證，macOS 會說無法確認它是否含有惡意軟體，先按「完成」
3. 到 **系統設定 → 隱私權與安全性**，往下捲到「安全性」，按 Verbatim 旁邊的 **「仍要打開」**，再輸入密碼確認

熟悉終端機的話，也可以用這行取代第 2、3 步：

```sh
xattr -dr com.apple.quarantine /Applications/Verbatim.app
```

之後 Verbatim 每天會自動檢查更新，也可以從選單「Verbatim → 檢查更新…」或設定的「一般」頁手動檢查。

## 系統需求

- macOS 26 以上
- Navidrome 伺服器。其他 Subsonic 相容伺服器大部分功能應該可用，但只在 Navidrome 上測過；智慧播放清單只支援 Navidrome。
- 建議使用外接 USB DAC。開發時用 Cayin N7 實測。

## 建置

專案用 [XcodeGen](https://github.com/yonaskolb/XcodeGen) 產生，`.xcodeproj` 不進版控。

建置 Release 版並裝到 `/Applications`（會重新啟動 Verbatim）：

```sh
./scripts/install.sh
```

開發用：

```sh
brew install xcodegen
xcodegen generate
open Verbatim.xcodeproj        # 或直接用命令列建置：
xcodebuild -project Verbatim.xcodeproj -scheme Verbatim -configuration Debug \
  -derivedDataPath build/DerivedData build
```

執行測試：

```sh
xcodebuild test -project Verbatim.xcodeproj -scheme Verbatim -derivedDataPath build/DerivedData
```

整合測試預設略過。要跑的話加上環境變數 `LP_INTEGRATION=1`：它會連線到 Navidrome 公開 demo（`demo.navidrome.org`），並把音訊輸出到 BlackHole 做 null test。

## 發布新版本

Verbatim 用 [Sparkle](https://sparkle-project.org) 自動更新：App 每天讀一次 `https://lumakes.com/apps/verbatim/appcast.xml`（轉到 repo 根目錄的 `appcast.xml`），有新版就從 GitHub Releases 下載 DMG。appcast 和 DMG 都用 EdDSA 私鑰簽章，App 只接受公鑰（`project.yml` 的 `SUPublicEDKey`）驗證得過的更新。

1. 改 `project.yml` 的 `CFBundleShortVersionString`，執行 `xcodegen generate`（會同步更新 `Verbatim/Info.plist`），在 `docs/release-notes/<版本>.md` 寫更新說明，commit
2. `./scripts/release.sh`：建置通用版、打包 `dist/Verbatim-<版本>.dmg`、產生簽好章的 `appcast.xml`
3. `./scripts/publish.sh`：建立標籤、上傳到 GitHub Releases（預設是 Pre-release，加 `--latest` 是正式版），最後才推送 `appcast.xml`

組建編號（`CFBundleVersion`）會自動用 commit 數，每次發布都會變大。

> **私鑰只存在發布者的鑰匙圈裡**（Sparkle 帳號 `verbatim`，和 Tote 的金鑰分開），弄丟就沒辦法再發更新給已安裝的使用者。請用 `generate_keys --account verbatim -x 備份檔` 匯出並妥善保存；換電腦時用 `generate_keys --account verbatim -f 備份檔` 匯入。工具在 `build/SourcePackages/artifacts/sparkle/Sparkle/bin/`（建置過一次就會出現）。

## 專案結構

```
Verbatim/
  App/            進入點、AppModel（狀態與伺服器連線）、主視窗與側欄
  Auth/           伺服器設定與 Keychain
  Subsonic/       Subsonic／OpenSubsonic client、Navidrome 原生 API、智慧播放清單模型
  Playback/       播放控制、佇列、增益策略、Now Playing（媒體鍵、控制中心）
  Cache/          音訊快取、邊下載邊播、離線下載、媒體庫快取、圖片快取
  Features/       各頁面：Library、NowPlaying、Player、Inspector（歌詞）、Settings、Design（主題）
Packages/AudioCore/
  Sources/AudioCore/   播放引擎：AUHAL 輸出、ring buffer、裝置設定與監聽、訊號路徑、null test
  Sources/bitprobe/    命令列驗證工具（列出裝置、null test、gapless、邊下載邊播）
VerbatimTests/    APP 單元測試與整合測試
docs/
  PLAN.md           規劃、技術選型、各階段進度與實測紀錄
  LOCAL-LIBRARY.md  本機音樂資料夾支援的可行性評估
```

### bitprobe

`bitprobe` 是驗證 bit-perfect 用的命令列工具。測試音檔不進版控，先用腳本產生（需要 `sox`、`flac`、`ffmpeg`）：

```sh
Packages/AudioCore/scripts/make-test-files.sh
swift run --package-path Packages/AudioCore bitprobe devices
swift run --package-path Packages/AudioCore bitprobe nulltest Packages/AudioCore/testdata/*.flac
swift run --package-path Packages/AudioCore bitprobe nulltest a.flac b.flac --gapless
```

`nulltest` 會把音訊輸出到 loopback 裝置（預設 BlackHole）並錄回，逐樣本與原始解碼結果比對。

## 規劃中

- 參數 EQ、高品質重新取樣（給不支援某些取樣率的 DAC 用）、AirPlay
- 本機音樂資料夾：傾向在 APP 內嵌一個只開給本機連線的 Navidrome，詳見 [`docs/LOCAL-LIBRARY.md`](docs/LOCAL-LIBRARY.md)

完整的規劃與實測紀錄見 [`docs/PLAN.md`](docs/PLAN.md)，已知限制（例如藝人頁怎麼找參與的歌、智慧播放清單依賴 Navidrome 原生 API）整理在其中的「十二、已知限制」。

## 授權與致謝

Verbatim 以 [GNU General Public License v3.0](LICENSE) 授權釋出：你可以自由使用、修改和散布，但散布修改後的版本時，也必須以 GPL-3.0 公開原始碼。

- [Navidrome](https://www.navidrome.org/)：伺服器與公開 demo
- [Feishin](https://github.com/jeffvli/feishin)：介面與功能的參考
- [BlackHole](https://github.com/ExistentialAudio/BlackHole)：null test 用的虛擬音訊裝置
- [Sparkle](https://sparkle-project.org)：自動更新（MIT 授權）
