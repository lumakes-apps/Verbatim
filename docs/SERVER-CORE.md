# Server Core：遙控與伺服器包裝（預期規劃）

> 狀態：**構想階段，尚未排程**（2026-11-25）
> 方向：**曲庫繼續用 Navidrome，自己只做遙控這一層（Hub）**。以後推出自家伺服器包裝時，以這份文件當起點。

## 目標

1. 用手機瀏覽器就能看到各播放器正在播什麼，並控制播放、暫停、上一首、下一首、進度、音量、佇列。
2. 同一個網頁可以控制多台播放器（Verbatim、LosslessPlayer，以及之後的其他播放器）。
3. 以後把「Navidrome + Hub」包成一套自家伺服器（Server Core），讓使用者一次裝好。

## 評估結論：為什麼不用 Navidrome 外掛或 Jukebox

2026-11-25 查過 Navidrome 生態，結論是**沒有現成方案能遙控客戶端**：

| 方案 | 能看 | 能控 | 問題 |
|---|---|---|---|
| Subsonic `getNowPlaying` | ✅ | ❌ | 不準：客戶端暫停時伺服器不知道，會繼續推算進度 |
| Navidrome 外掛（0.60 起，WebAssembly） | 只能監聽事件 | ❌ | 能力只有詮釋資料、Scrobble、排程、事件處理；只能主動往外連，不能開放 API 給瀏覽器 |
| 內建 Jukebox | ✅ | ✅（只限伺服器那一路） | 聲音由伺服器上的 mpv 輸出，繞過 Verbatim 引擎（取樣率跟隨、獨占、訊號路徑全部失效）；Navidrome Web UI 不支援；預設只開放給管理員 |
| Blakeem/Navidrome-MCP 的 Jukebox Remote | ✅ | ✅（只限 mpv） | 第三方 Node 服務，一樣是 mpv 出聲 |
| omarchy-navidrome-remote | ✅ | 只能控 Kodi | Linux 桌面小工具 |

根本原因：**Subsonic 協定沒有「控制另一個客戶端」的指令**。能遙控的方案控制的都是另一個播放器（mpv、Kodi），不是我們的 App。

→ 播放器必須自己回報狀態、自己接收指令。這件事跟曲庫伺服器是分開的，不需要換掉 Navidrome。

## 為什麼曲庫繼續用 Navidrome

- 掃描、標籤、封面、歌詞、帳號、智慧播放清單都已經很穩，自己重寫要好幾個月。
- Verbatim 和 LosslessPlayer 都建立在 Subsonic API 上，串流、`format=raw`、快取都已實測過。
- 手機上的現成 Subsonic 客戶端可以繼續用。
- **重新考慮自建曲庫伺服器的條件**：出現 Navidrome 確定做不到、又很重要的需求（例如曲庫結構和它的資料模型不合，或需要伺服器端音訊處理）。

## 架構

**Hub 只負責傳話，不碰音樂。** 音樂照樣由各播放器直接從 Navidrome 串流。

```
                    ┌──────────────────────┐
                    │      手機瀏覽器       │
                    │   （遙控網頁）        │
                    └──────────┬───────────┘
                               │ ① 看狀態、送指令（WebSocket）
                               ▼
┌──────────────────────────────────────────────────────┐
│  Server Core（NAS／小主機）                           │
│   ┌───────────────┐            ┌─────────────────┐   │
│   │   Navidrome   │            │       Hub       │   │
│   │ 曲庫・串流    │            │ 裝置清單・狀態  │   │
│   │ （上游，不改）│            │ 轉發指令        │   │
│   └───────┬───────┘            └────────┬────────┘   │
└───────────┼─────────────────────────────┼────────────┘
            │ ③ 串流（Subsonic API）       │ ② 回報狀態／接收指令
            │                             │   （播放器主動連上 Hub）
     ┌──────┴─────────────┬───────────────┴──────┐
     ▼                    ▼                      ▼
┌──────────┐      ┌──────────────┐      ┌──────────────┐
│ Verbatim │      │LosslessPlayer│      │  其他播放器   │
│  (Mac)   │      │  (Android)   │      │              │
└────┬─────┘      └──────────────┘      └──────────────┘
     ▼
    DAC
```

| 線 | 誰連誰 | 傳什麼 |
|---|---|---|
| ① 遙控網頁 ↔ Hub | 瀏覽器連 Hub | 裝置清單、目前歌曲、進度；送出指令 |
| ② 播放器 ↔ Hub | **播放器主動連 Hub** | 播放器回報狀態，Hub 轉來指令 |
| ③ 播放器 ↔ Navidrome | 跟現在一樣 | 曲庫資料、音樂串流 |

### 按一次「下一首」

```
手機網頁           Hub                Verbatim           Navidrome
   │  next(Mac)     │                    │                   │
   │──────────────▶│  next              │                   │
   │                │──────────────────▶│  stream 下一首    │
   │                │                    │─────────────────▶│
   │                │  狀態：歌曲 B、0:00 │                   │
   │  畫面更新      │◀──────────────────│                   │
   │◀──────────────│                    │                   │
```

畫面等播放器回報「已經換好」才更新，顯示的一定是真實狀態。

### 設計原則

- **播放器主動連 Hub**：手機和 Mac 不用開放連入埠，換網路不會斷，Hub 不用知道各裝置 IP。
- **Hub 不存曲庫**：只記錄在線裝置與各自狀態，重開沒有資料要遷移。
- **Hub 停了不影響聽歌**：播放器照樣從 Navidrome 播，只是暫時不能遙控。
- **Navidrome 和 Hub 互不依賴**：兩個獨立服務，Navidrome 不知道 Hub 存在。唯一可選的連結是 Hub 借用 Navidrome 帳號驗證登入。

## 分階段

| 階段 | 內容 | 伺服器上跑什麼 |
|---|---|---|
| 現在 | — | 只有 Navidrome |
| **第一步：Verbatim 自帶遙控** | Verbatim 在區網開 HTTP + WebSocket 服務並提供遙控網頁；把指令與狀態格式定下來 | 只有 Navidrome |
| 第二步：獨立 Hub | LosslessPlayer 也要被遙控時，把第一步的格式搬到獨立 Hub；Verbatim 改成主動連 Hub | Navidrome + Hub |
| 第三步：Server Core 包裝 | 一份 compose／安裝程式裝好兩個服務，附遙控網頁 | Navidrome + Hub（打包） |
| 之後（選配） | 轉移播放：把一台裝置的佇列和進度轉給另一台（類似 Spotify Connect） | 同上 |

第一步其實就是「把 Hub 縮小、塞進 Verbatim」，所以指令格式到第二步可以沿用，不用重寫。路線 B 的「音樂」APP（見 [`APPLE-MUSIC.md`](APPLE-MUSIC.md)）也透過同一套指令控制。

## 協定草案（第一步定稿）

**狀態（播放器 → Hub／網頁）**

```json
{
  "type": "state",
  "deviceId": "verbatim-macbook",
  "deviceName": "Verbatim（MacBook）",
  "playback": "playing",
  "song": { "id": "…", "title": "strawberry moon", "artist": "IU", "album": "…", "coverArt": "…", "duration": 214 },
  "position": 37.2,
  "positionAt": "2026-11-25T10:00:00Z",
  "volume": 0.8,
  "queue": { "index": 3, "songIds": ["…"] },
  "source": { "format": "FLAC", "bitDepth": 24, "sampleRate": 96000, "rating": "bit-perfect" }
}
```

- `position` + `positionAt`：網頁自己推算進度條，不用每秒推送；播放器只在狀態改變（播放、暫停、換歌、拖動）時送出。
- `source`：遙控網頁也能顯示訊號路徑等級，這是 Navidrome 現有方案做不到的。

**指令（網頁 → Hub → 播放器）**

| 指令 | 參數 |
|---|---|
| `play`／`pause`／`next`／`prev` | — |
| `seek` | `position`（秒） |
| `volume` | `0.0–1.0` |
| `jump` | 佇列索引（直接跳過去，中間的歌算這一輪播過，見 docs/SHUFFLE.md「修訂（2026-12-30）」） |
| `enqueue` | `songIds`、`mode`（`next`／`last`／`replace`） |
| `remove` | 佇列索引 |

第一步（Verbatim 自帶）時的 HTTP 端點對應：`GET /state`、`POST /play`、`/pause`、`/next`、`/prev`、`/seek`、`/volume`，加上一條 WebSocket 推送狀態。

**曲庫瀏覽**：遙控網頁要搜尋或加入佇列時，由 Verbatim（之後是 Hub）代為呼叫 Subsonic API，Navidrome 帳密不進手機瀏覽器。

## 安全性

- 第一步只聽區網，第一次連線用**配對碼**（Verbatim 畫面顯示 6 位數字，手機輸入後發長期 token，可在設定頁撤銷）。
- 不提供「不驗證」模式（Blakeem 方案的 Open 模式任何連得到的人都能控制，不採用）。
- 第二步起，Hub 可借用 Navidrome 帳號登入；播放器連 Hub 也用 token。
- 對外網開放時一律走 HTTPS／WSS，建議由反向代理或 Tailscale 處理，Hub 本身不做憑證管理。

## Server Core 包裝（第三步）

```yaml
services:
  navidrome:
    image: deluan/navidrome
    ports: ["4533:4533"]
    volumes: ["./data:/data", "/path/to/music:/music:ro"]
  hub:
    image: <自家 Hub 映像>
    ports: ["4600:4600"]
    environment:
      NAVIDROME_URL: http://navidrome:4533
```

- Navidrome 用上游映像，**不改程式**，跟著上游升級。
- **授權**：Navidrome 是 GPL-3.0。原樣散佈上游映像需附授權並指向原始碼；Hub 是獨立程式、透過網路溝通，可以用自家授權。真正推出前再確認一次。
- 和 [`LOCAL-LIBRARY.md`](LOCAL-LIBRARY.md) 的關係：Mac 內嵌 Navidrome 時，Mac 本身就是一台小型 Server Core；Hub 也可以內嵌在 Verbatim 裡，開放區網後手機就能連。

## 待決定

- 第一步的 Swift HTTP／WebSocket 框架（Hummingbird、Vapor，或只用 Network.framework）。
- Hub 用什麼語言寫（Go 和 Navidrome 一致、部署單一執行檔；或 Swift 沿用第一步的程式碼）。
- 遙控網頁要不要做成 PWA（加到主畫面、鎖定畫面控制）。
- 多使用者：每個 Navidrome 帳號只看得到自己的裝置，還是全家共用。

## 參考

- Navidrome Jukebox：https://www.navidrome.org/docs/usage/features/jukebox/
- Navidrome 外掛：https://navidrome-website.pages.dev/docs/usage/features/plugins
- GitHub `navidrome-plugin` topic：https://github.com/topics/navidrome-plugin
- omarchy-navidrome-remote：https://github.com/kyrunner/omarchy-navidrome-remote
- Blakeem/Navidrome-MCP：https://github.com/Blakeem/Navidrome-MCP
