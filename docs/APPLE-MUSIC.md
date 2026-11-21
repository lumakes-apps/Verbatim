# Apple Music 無損播放：可行性評估

> 狀態：**評估完成，排在本機音樂資料夾之後**（2026-11-21）
> 採用方向：**路線 B：控制 Mac 內建的「音樂」APP，並讓 DAC 自動跟隨取樣率**

## 前提

Apple Music 是 FairPlay 加密的串流，Verbatim 自己的播放引擎拿不到解碼後的音訊。所以「Verbatim 自己解碼、bit-perfect 送到 DAC」這條路對 Apple Music 走不通。解除加密以取得原始檔違反授權條款，**不考慮**。

## 三條路線

| 路線 | 做法 | 音質 | 工作量 | 結論 |
|---|---|---|---|---|
| A. MusicKit | 在 Verbatim 內用 `ApplicationMusicPlayer` 播放 | Mac 上很可能只有 AAC 256（見下） | 大，還需要付費開發者帳號 | 不採用，等 Apple 說明 |
| **B. 控制「音樂」APP** | 「音樂」APP 播放（可開 ALAC 無損），Verbatim 負責切換 DAC 取樣率、顯示與遙控 | 無損，取樣率正確 | 中 | **採用** |
| C. 其他串流（Qobuz、TIDAL） | 官方 API | 好 | — | 只開放給合作夥伴，個人專案申請不到 |

### 路線 A 的疑問（2026-11 查到的資料）

- Apple 文件的 `AudioVariant` 列出 `.lossless`（ALAC，最高 24/48）和 `.highResolutionLossless`（最高 24/192），但這只是曲目的屬性，沒有保證第三方 APP 播放時拿得到。
- Bluesound、Cider 等第三方開發者回報：第三方播放實際只有 AAC 256kbps，Apple 沒有開放解密無損音訊。
- Apple 開發者論壇有人回報：同一首無損歌曲在 iPadOS 是 ALAC，在 **macOS 卻是 AAC（`paac`，44.1 kHz）**，沒有官方回覆。
- 播放走系統預設輸出，Verbatim 管不到取樣率與獨占模式。

參考：
- [Is there a way to get lossless music playback on macOS?](https://developer.apple.com/forums/thread/788057)
- [AudioVariant.lossless](https://developer.apple.com/documentation/musickit/audiovariant/lossless)
- [Bluesound confirms Apple Music on BluOS is lossy](https://darko.audio/2026/10/bluesound-confirms-apple-music-on-bluos-is-lossy-blame-apple/)

## 採用方向：路線 B

「音樂」APP 本身能播 Apple Music 無損，但它**不會自動把 DAC 切到歌曲的取樣率**，一律用「音訊 MIDI 設定」裡的值。開源工具 [LosslessSwitcher](https://github.com/vincentneo/LosslessSwitcher) 的做法是讀「音樂」APP 寫出的系統紀錄來得知目前歌曲的取樣率，再切換輸出裝置。

### 分三步

1. **取樣率跟隨**（概念驗證，約 1–2 天）
   - 監看「音樂」APP 的紀錄，取得目前歌曲的取樣率（和位元深度，參考 LosslessSwitcher 的做法與準確度問題）。
   - 用 AudioCore 現有的裝置設定把 DAC 切到該取樣率，並讀回確認。
   - Verbatim 自己在播放時不介入，避免兩邊搶裝置。
2. **控制與顯示**
   - 透過「音樂」APP 的腳本介面（AppleScript／Scripting Bridge）讀取正在播放的資訊，並控制播放、暫停、換曲。
   - 手機遙控也能控制「音樂」APP。
3. **訊號路徑**
   - 顯示「來源：Apple Music（ALAC 24/96）→ 音樂 APP → CoreAudio 96 kHz（讀回）→ DAC」。
   - 標示「解碼由音樂 APP 負責，無法驗證 bit-perfect」，評等最高只到 Lossless，不給 Bit-perfect。

### 要注意的事

- 切換取樣率時會有短暫斷音（LosslessSwitcher 也有）。
- 讀系統紀錄的方式依賴「音樂」APP 的內部行為，macOS 改版可能失效，要有偵測不到時的退路：維持目前取樣率並提示使用者。
- 獨占模式不適用：「音樂」APP 要能輸出到 DAC。
- 「音樂」APP 混音前是否改動樣本無法驗證；音量拉滿、關閉音效與「音量平衡」時一般視為乾淨。
- 控制「音樂」APP 需要使用者授權「自動化」權限（第一次會跳系統詢問）。
