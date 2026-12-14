# LosslessPlayer：Navidrome 無損播放 Android APP — 規劃與技術選型

## Context
- 目標：個人自用的 Android APP，連線自架 Navidrome，以**原始格式（不轉碼）**播放 FLAC/ALAC 等無損音樂。
- 主要裝置：**Cayin N7（Android 12 / API 31）**，DAP 本身就是 DAC。
- 必要能力：原始格式串流、Bit-exact 輸出、Gapless + ReplayGain、離線下載快取、歌詞。
- 不做：Android Auto（使用者確認不需要）。
- 介面：簡約、有質感，參考 Apple Music 的設計原則。
- 使用者可接受「先下載完整 FLAC 再播放」。
- 音樂庫以 **MP3、FLAC 居多**（2026-11-08 使用者確認）。
- 下載/快取要能放在 **SD 卡**（2026-11-08 使用者新增）。專案目錄目前是空的。

---

## 研究結論：無損播放器到底怎麼做（2026-11-08 調查）

### A. 「成熟」不等於「無損」：現有 Navidrome 客戶端全部在播放端截成 16-bit（已查原始碼）
| 客戶端 | 串流參數 | 引擎 | 24-bit 能保留嗎 |
|---|---|---|---|
| Tempus 4.31 | ✅ 預設 `format=raw&maxBitRate=0` | Media3 1.9.2 + ffmpeg | ❌ 沒開 float → 16-bit |
| Tempo 3.9（2025-01 後停更） | ✅ raw | Media3 1.5.1 | ❌ 16-bit |
| Ultrasonic | ⚠️ 串流不帶參數；**下載/快取預設轉成 320 kbps 有損** | Media3 1.11.1 | ❌ 16-bit |
| DSub2000 / Youamp | 原檔 | Media3 1.11.x 預設 | ❌ 16-bit |
| Auxio（本機） | — | Media3 1.11.0 | ❌ ReplayGain processor 只接受 16-bit |
| mpv-android | — | mpv audiotrack | ❌ 整數轉成 S16，**取樣率還會被壓到裝置原生率** |
| **Gramophone**（本機） | — | **nift4 自己 fork 的 Media3** | ✅ 優先輸出原生 int24/int32，不支援才退回 float |

**根本原因**（Media3 1.11.1 原始碼 `DefaultAudioSink` L755-760）：沒開 float 時一律加上 `ToInt16PcmAudioProcessor`；開了 float 又會**跳過所有自訂 AudioProcessor**（ReplayGain、EQ 都會悄悄失效）。

### B. 專業無損播放器的共同模式（UAPP、Neutron、Poweramp、Symfonium 15）
1. 高精度內部管線（float32/64），不在 APP 端截位元。
2. **輸出取樣率跟著每首歌走**（Neutron「Follow Source Frequency」、Poweramp「Follow Track Sample Rate」），換取樣率就重開輸出。
3. Bit-perfect 模式一律關掉：EQ/DSP、軟體音量（含 ReplayGain）、dither、淡入淡出/crossfade（Poweramp「Perfect Bit Perfect」的清單最完整）。
4. 反例：Roon ARC 只走標準 Android 介面，官方人員承認在 DAP 上常常輸出 48k；有人回報 Roon ARC 在 N7 上被降到 44.1k。

### C. N7 的 DTA 其實就是 HiBy 的 DTA
- HiBy 官方手冊：「DTA (Direct Transport Audio) is HiBy's full-time bitperfect android audio framework… modifying its audio stack」。N7 內建的 Cayin Music 是 HiBy Music 的輕量版，「Direct Transport Audio」這個名字也一模一樣。
- HiBy 手冊明確警告：**APP 只要自己在內部重新取樣，有 DTA 也救不回 bit-perfect**。FiiO FAQ 也這樣說。
- **N7 的 PCM 在 Android 之後一定會被 FPGA + 硬體 SRC 轉成 DSD512**（Cayin 官方「convert PCM to 1 bit bitstream」）。所以合理的目標是 **「送到 HAL 的資料 bit-exact」**，不是「送到 DAC 的資料 bit-perfect」。
- N7 韌體 v1.6（2024-05）新增的系統 PEQ 對第三方 APP 也有效 → 開著就不可能 bit-exact。
- 風險：HiBy R6 III 有一次韌體更新後，HiBy Music 以外的 APP 全部被降到 24/48 → **每次韌體更新都要重新驗證**。

### D. Navidrome 伺服器端的陷阱（已查原始碼 `core/stream/legacy_client.go`）
- 客戶端**什麼參數都不帶**時，如果伺服器上這個 player 被設了 MaxBitRate，伺服器仍然會強制降轉（issue #5583）。
- → stream / download / 預載快取都**一律明確帶 `format=raw`**，而且三條路徑要走同一套規則。

---

## 技術選型

| 層 | 選擇 | 理由／數據 |
|---|---|---|
| 語言/UI | **Kotlin + Jetpack Compose** | 音訊輸出要直接改 Media3 的 sink 設定；Flutter/RN 多一層抽象，管不到這麼底層 |
| 播放引擎 | **Media3 ExoPlayer 1.11.x + `DefaultRenderersFactory.setEnableAudioFloatOutput(true)`** | 開了之後 MediaCodec 會直接輸出 float，平台 FLAC 解碼器不會先截成 16-bit；int16/int24→float32 都是精確轉換。**實測（2026-11-08，API 33 模擬器）：16-bit 來源也會以 float 輸出**，不是研究資料說的 int16，但一樣無損 |
| 升級路線（備案） | **nift4/media fork**（Gramophone 用的） | 原生 int24/int32 輸出，而且自訂 processor 在每條路徑都會執行。Phase 0 驗證 float 路徑不夠時才換 |
| FLAC 解碼 | 平台 MediaCodec | N7 是 API 31，滿足 Media3 FLAC extractor 要求的 API 27+ |
| ALAC 等其他格式 | **MVP 不做，列為選配** | 音樂庫以 MP3/FLAC 為主；N7 有平台 FLAC、MP3 解碼器，**沒有 ALAC**（實測 `media_codecs*.xml`）。遇到其他格式再自己編譯 FFmpeg 模組。原評估： Media3 官方**沒有在 Maven 發布** FFmpeg 解碼模組（查詢回 404），只有 Jellyfin 打包的 1.9.0 版，跟 1.11.1 版本對不上。先用探測 APP 的「列出解碼器」看 N7 有沒有平台 ALAC 解碼器；沒有才自己編譯 FFmpeg 模組 |
| 輸出設定 | AudioTrack 一般模式；**關閉 offload**；播放速度固定 1.0；不開 skip silence；不把 audio session 廣播給 EQ APP | 這些都是研究中確認會破壞位元或取樣率的點（Sonic/skip silence 只支援 int16；offload 的音質取決於韌體；AAudio 低延遲路徑在 Cayin 上有降頻回報） |
| ReplayGain | 「一般模式」用 `player.setVolume()`（AudioTrack 音量，由 AudioFlinger 用 float 套用）；**「Bit-exact 模式」直接關閉** | 避開「float 路徑會跳過 processor」的陷阱，而且 16-bit 和 24-bit 檔案的行為一致。增益值來自 OpenSubsonic Child 的 `replayGain` 欄位 |
| Gapless | Media3 內建（`TrimmingAudioProcessor`）；同取樣率的曲目無縫，不同取樣率接受一小段間隙 | 專業播放器都沒能在換取樣率時保證無縫（UAPP 早期明說會斷） |
| API | Subsonic + OpenSubsonic；stream/download **一律帶 `format=raw&maxBitRate=0`** | 見研究結論 D |
| 網路 | OkHttp + Retrofit + kotlinx.serialization | |
| 快取/離線 | 兩個 `SimpleCache`：**串流快取**（LRU）＋**下載庫**（`NoOpCacheEvictor`，Media3 `DownloadManager`）；播放時依序讀「下載庫 → 串流快取 → HTTP」 | 先完整快取再播；預載下一首讓 gapless 更穩。快取存的是原始位元組，不影響 bit-exact |
| 儲存位置 | 設定頁可選「內部空間 / SD 卡」，預設 SD 卡；用 `getExternalFilesDirs()` 的 APP 專屬目錄，**不需要儲存權限** | 見下方「SD 卡快取設計」 |
| 資料庫 / DI / 圖片 | Room / Hilt / Coil 3 | |
| 介面元件 | Material 3 當底層，用自訂主題蓋掉外觀 | 見下方「介面設計」 |
| 模糊 | `Modifier.blur`（全螢幕背景）＋ Haze 1.7.2（毛玻璃列） | 都靠 API 31 的 RenderEffect，N7 剛好支援；Haze 2.0 還在 alpha |
| 取色 / 字型 | AndroidX Palette / **Inter**（SIL OFL）＋系統 Noto Sans CJK | SF Pro 授權只限 Apple 平台的 APP，不能用在 Android |
| 版本 | minSdk 31、targetSdk 36 | 自用，直接對準 N7 |

---

## 音訊輸出規格（APP 端必須遵守，對應研究結論 B/C）
1. AudioTrack 的取樣率 = 檔案原生取樣率；APP 內絕不重新取樣；**不要拿 `PROPERTY_OUTPUT_SAMPLE_RATE` 當目標**（DTA 回報的可能是 48k 這類「裝置標準值」）。
2. 16-bit / 24-bit 檔案 → PCM_FLOAT（Media3 實際行為，int16/int24→float 都精確、不加 dither）；32-bit 整數來源會失去低位元，需要 nift4 fork 才能原生輸出。
3. Bit-exact 模式：音量 1.0、沒有 VolumeShaper、沒有淡入淡出/crossfade、沒有 ReplayGain、session 上不掛任何 AudioEffect。
4. 單聲道檔案在 APP 內先轉成雙聲道再輸出。
5. 只走 N7 內建耳機孔 / Line Out；藍牙和 USB 輸出不在 DTA 的範圍內。
6. Now Playing 顯示實際的輸出鏈路資訊（來源格式 → 輸出格式/取樣率），讓使用者一眼看到有沒有被動過。

**使用者端設定**（寫進 APP 的「Bit-exact 檢查清單」頁）：關閉 N7 的系統 PEQ 和全系統音效。N7 實測媒體音量不會造成數位衰減（見 Phase 0 實測紀錄），其他裝置則要把媒體音量調到最大。

---

## SD 卡快取設計
N7 實測：SD 卡 119 GB（可用 73 GB），**FAT32（vfat）**，掛在 `/storage/F7F7-19F8`；內部空間可用 32 GB。
1. 路徑：`getExternalFilesDirs(null)` 中 `Environment.isExternalStorageRemovable(dir) == true` 的那個 → `<SD>/Android/data/app.losslessplayer/files/{downloads,stream-cache}`。APP 專屬目錄不需要任何儲存權限。
2. FAT32 限制：單檔上限 4 GB（一首歌不會碰到）、單一資料夾檔案數有限 → 下載庫用 `CacheDataSink` 不分段（`setFragmentSize(C.LENGTH_UNSET)`），一首歌一個檔案，減少檔案數。
3. SD 卡被拔掉/沒掛載：`Environment.getExternalStorageState(dir) != MEDIA_MOUNTED` 時不建立下載庫，已下載的歌顯示「SD 卡不在」，播放退回串流；監聽 `ACTION_MEDIA_EJECT / MOUNTED` 釋放或重建快取（SimpleCache 同一資料夾只能有一個實例）。
4. 切換儲存位置：提供「搬移下載」或「清空重下」，搬移期間暫停播放。
5. 提醒使用者：APP 專屬目錄裡的資料**解除安裝 APP 時會被刪除**。
6. 頻寬：24/192 FLAC 約 1 MB/s，一般 Class 10（10 MB/s）的 SD 卡綽綽有餘。

---

## 介面設計：簡約、有質感（借用 Apple Music 的設計原則，不照抄它的圖示、字型、版面）
1. 內容優先：大封面、8–12dp 圓角、柔和陰影，少用卡片和框線。
2. 克制的顏色：中性底色加一個固定強調色；只有 Now Playing 依封面取色。
3. 頁首大標題，捲動時收合；字級少、字重對比明顯。
4. Now Playing：從迷你播放器往上展開成全螢幕，背景是放大模糊的封面加暗色遮罩。
5. 迷你播放器和底部導覽列是半透明毛玻璃。
6. 歌詞頁：大字、目前這行亮、其他行淡；有逐字歌詞就做逐字高亮（songLyrics v2）。
7. 動畫用彈簧曲線，按下時輕微縮放，不用漣漪效果。
8. 自己的特色：格式標籤（`FLAC 24/96 → Float 96k`、`Bit-exact ✓`）。
9. 淺色/深色模式跟隨系統。

---

## 架構
```
app/
  ui/        Compose 畫面（Library、Album、NowPlaying、Lyrics、Settings、Downloads、OutputCheck）
  playback/  PlaybackService (MediaSessionService)、PlayerFactory（float 輸出、關 offload）、OutputModeController（一般 / Bit-exact）、ReplayGainController（player.setVolume）
  data/      remote（SubsonicApi、AuthInterceptor、StreamUrlBuilder：強制 format=raw）、local（Room）、cache（SimpleCache）
  domain/    Repository 介面與模型
```

---

## 分階段計畫

**Phase 0 — 技術驗證（不通過就不往下做）**
0. 不寫程式：在 N7 上用 Neutron 或 Symfonium（關掉所有處理）播 24/96 FLAC，跑 dumpsys 看 DTA 有沒有生效。
1. 最小 Media3 APP（float 輸出開啟），播放本機和 Navidrome 快取的 16/44.1、24/96、24/192 FLAC 以及一首 ALAC。
2. 每個檔案都對照驗收表（見「驗證方式」）。
3. float 路徑不通過 → 改用 nift4/media fork 再測一次。
4. （可選）查 HiBy 有沒有公開 SDK（Symfonium 15 寫了「HiBy SDK 原生支援 >192k、DSD」），評估 N7 能不能用。

**Phase 1 — MVP**：設計稿與設計 token → 登入（token/API key）→ 瀏覽專輯/藝人/播放清單 → raw 串流 + 快取 → MediaSession 通知 → Gapless。

**Phase 2**：離線下載整張專輯（含 SD 卡位置設定）、一般 / Bit-exact 模式切換、ReplayGain（track/album）、輸出鏈路資訊顯示、Bit-exact 檢查清單頁。

**Phase 3**：同步歌詞（songLyrics v2）、介面打磨（毛玻璃、轉場動畫）。

**Phase 4（選配）**：外接 USB DAC → 評估 Gramophone 的 hificore（libusb）或 decent-player（MIT）。

---

## Phase 0 實測紀錄（2026-11-08，Cayin N7，Android 12，韌體 SKQ1.211006.001，有線耳機輸出）
本機檔案（APP 私有空間）、-40 dBFS 正弦波，APP 端判定三者皆 Bit-exact：
| 來源 | APP → AudioTrack | 系統輸出 thread | HAL format | 音效 |
|---|---|---|---|---|
| 16/44.1 | Float 44100 | **MIXER** 44100 Hz（沒有重新取樣） | PCM_16_BIT | Volume listener（旗標 `0x00C00280` 含 `EFFECT_FLAG_NO_PROCESS` = `0x800000`，已對照 AOSP android12 `audio_effect-base.h`） |
| 24/96 | Float 96000 | **DIRECT** 96000 Hz | **PCM_FLOAT** | 同上 |
| 24/192 | Float 192000 | **DIRECT** 192000 Hz | **PCM_FLOAT** | 同上 |
| **Navidrome 串流** FLAC 16/44.1（IU〈Good Day〉，`format=raw`，經 SimpleCache） | Float 44100 | **MIXER** 44100 Hz | PCM_16_BIT | 同上 |
| **Navidrome 串流** FLAC 24/96（IU〈strawberry moon〉，Phase 1 正式 UI 播放） | Float 96000 | **DIRECT** 96000 Hz（N7 狀態列同步顯示「96K」） | **PCM_FLOAT** | 同上 |
| MP3 320k/44.1 | PCM 16-bit 44100（平台解碼器 `c2.android.mp3.decoder` 輸出 int16） | **MIXER** 44100 Hz | PCM_16_BIT | 同上 |
- 所有 thread 的 Stream volumes 都是 0 dB、Master volume 1.0；媒體音量 5/15 也不會造成數位衰減 → N7 的音量在數位路徑之外處理，**不需要把媒體音量調到最大**。
- 16-bit 走 MIXER：float(由 int16 精確轉來) × 1.0 → int16 在數學上可以還原，但這是推論，沒有逐位元比對。
- N7 的 `media_codecs*.xml` **只有 FLAC 解碼器，沒有 ALAC** → ALAC 需要自己打包 FFmpeg 解碼模組。
- Navidrome 串流與本機檔案結果一致；快取寫入 `cache/media`（約 9 MB / 首）。
- **Gapless（2026-11-09，N7）**：同取樣率（《Be Better》24/96 連續兩首）自動換歌時 AudioTrack 不重建、無 underrun → 真正無縫；不同取樣率（96k → 48k）會先建 48k 音軌再釋放 96k，有短暫切換點、無 underrun（符合計畫）。
- **離線**：斷網後已快取的部分可直接重播；跳到未快取處會報 `IO_NETWORK_CONNECTION_FAILED`，畫面顯示「無法連線到伺服器，按播放重試」，網路恢復後按一次播放即從原位置續播。目前只快取聽過的部分，完整離線要等 Phase 2 的下載功能。
- **輸出模式／ReplayGain（2026-11-09，N7）**：預設 Bit-exact（音量 1.0）。一般模式＋單曲 ReplayGain 播 IU（trackGain −10.72 dB）→ 播放器音量 0.291，dumpsys 音軌 G/L/R dB = −11，Now Playing 顯示「ReplayGain −10.7 dB」；播放中切回 Bit-exact 立即回到 0 dB。
- **離線下載（2026-11-09，N7）**：下載庫預設建在 SD 卡 `/storage/F7F7-19F8/Android/data/app.losslessplayer/files/downloads`；《BLOSSOM》2 首 50 MB 約 10 秒下載完，每首一個檔（未分段）；封面另存於同層 `covers/`。斷網後從「已下載」分頁播放（從未串流過的歌）→ 判定 Bit-exact，封面在列表與 Now Playing 都正常；移除下載會刪除 SD 卡上的檔案。尚未實測：SD 卡拔除／插回、切換下載位置。
- **Phase 3（2026-11-09，N7）**：同步歌詞（逐行，Navidrome 0.61.2 無逐字資料）；媒體庫開關（B 人聲／A 純音樂）；Now Playing 依封面取色（Palette）、按壓彈簧縮放、迷你播放器→Now Playing 封面共享轉場（screenrecord 抽格確認）。
- **背景服務重建**：服務被系統關掉再重建時不再產生新播放器（PlaybackService 不釋放共用播放器），畫面狀態不會遺失。

## 輸出格式 A/B 結論（2026-11-08）
- 內建播放器（HiBy／Cayin Music）走 **OFFLOAD + PCM_32_BIT**；第三方 APP 用公開 API 查詢 PCM offload 全部 `NOT_SUPPORTED`，走不了同一條路（需 HiBy SDK，Symfonium 15 有取得）。
- DTA 對第三方 APP 的 DIRECT 輸出接受 Int32 / Int24 / Float，原樣交給 HAL。
- 使用者用診斷頁的 A/B 實驗播放器盲聽 Int32 vs Float：**差距不大，可接受** → 正式播放維持 DIRECT Float，不做 Int32 輸出。
- 多聲道（5.1）檔案在 float 狀態下混成立體聲（StereoDownmixAudioSink）；被其他 APP 搶走輸出時釋放 AudioTrack（PlaybackRecovery）。

## 驗證方式
播放中執行 `adb shell dumpsys media.audio_flinger`，每種取樣率（44.1/48/88.2/96/176.4/192k）× 每種位元深度（16/24）都要檢查：
- Output thread 的 `Sample rate` = 檔案取樣率
- `HAL format` ≥ 來源位元深度（如果是 PCM_16_BIT，就是硬體限制，APP 救不了）
- Track 表格：`SRate` = thread 的取樣率；`Format` = 00000005（PCM_FLOAT）；`G db / L dB / R dB / VS dB` 全是 0
- `Master volume` = 1.0；這條 output 上沒有任何 Effect Chain
- 同時對照 N7 狀態列的取樣率顯示和 LED 顏色
- Navidrome log 確認 `transcoding=false`
- N7 韌體更新後重跑一次

---

## 主要參考來源
- Media3 原始碼 DefaultAudioSink L755-760：https://github.com/androidx/media/blob/8c6678b657ed/libraries/exoplayer/src/main/java/androidx/media3/exoplayer/audio/DefaultAudioSink.java#L755-L760
- nift4 部落格：https://nift4.org/2025/08/09/android-audio-stack-music-player/
- Gramophone：https://github.com/FoedusProgramme/Gramophone ／ fork：https://github.com/nift4/media
- Tempus 串流參數：https://github.com/eddyizm/tempus/blob/main/app/src/main/java/com/eddyizm/tempus/util/Preferences.kt#L601-L617
- Navidrome legacy_client.go：https://github.com/navidrome/navidrome/blob/master/core/stream/legacy_client.go
- HiBy DTA（R6 III 手冊）：https://cdn.shopify.com/s/files/1/0153/8863/files/Headphone-Zone-HiBy-R6-III-User-Manual.pdf
- FiiO SRC FAQ：https://www.fiio.com/newsinfo/626105.html
- Cayin N7：https://en.cayin.cn/features/7/15/592.html ／ 韌體：https://en.cayin.cn/drive/9/18/639.html
- Neutron bit-perfect：https://neutroncode.com/faq/38-bit-perfect-output
- Poweramp：https://powerampapp.com/
- UAPP HiRes driver：https://www.extreamsd.com/index.php/hires-audio-driver
- Symfonium 15：https://symfonium.app/news/version-1500/
- Roon ARC on DAP：https://community.roonlabs.com/t/arc-on-ibasso-dx180-bit-perfect-possible/276599
- androidx/media #415：https://github.com/androidx/media/issues/415
- OpenSubsonic Child：https://opensubsonic.netlify.app/docs/responses/child/
- Haze：https://chrisbanes.github.io/haze/faq ／ SF Pro 授權：https://developer.apple.com/fonts/
