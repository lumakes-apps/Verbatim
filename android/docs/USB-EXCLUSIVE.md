# USB 獨占模式（自帶 USB 驅動）技術評估

> 2026-12-15。對象：Verbatim Android 版。結論先講：**可行，但是一個獨立的大功能**；建議先做「只支援 UAC2 + 非同步回饋、只測 RZ500S」的 MVP，驗證可行後再決定要不要擴大。

## 1. 為什麼需要

現在的做法（`playback/UsbDac.kt`）是用 Android 14 的 `setPreferredMixerAttributes` 請系統照歌曲格式開 DAC，再實測播放速度，不對就退回系統轉換。在 Pixel 7 + ROSE RZ500S 上實測（2026-12-15）：

| 格式 | 48 / 96 / 192 kHz | 44.1 kHz | 88.2 / 176.4 kHz |
|---|---|---|---|
| 24 / 32-bit | ✅ ×1.000 | ❌ ×1.089（DAC 實際以 48k 在跑） | ❌ ×0.49 |
| 16-bit | ❌ ×1.5 | ❌ | ❌ |

- 重插 DAC 後第一首就播 44.1k 也一樣錯，不是「切不回低取樣率」的問題。
- 同一台 DAC 接 Mac 正常；**Symfonium 15.1 的 USB Exclusive 模式在同一支手機播 44.1k 音高正確**，播放時 `dumpsys media.audio_flinger` 沒有任何輸出在跑——完全繞過 Android。

所以：硬體沒問題，問題在 Android 的 USB 音訊 HAL／混音器那層，App 透過 Android API 修不了。CD 音源（44.1k）是音樂庫的大宗，這是 Bit-perfect 模式目前最大的缺口。

## 2. 別人怎麼做

| App | 做法 | 備註 |
|---|---|---|
| USB Audio Player Pro | 自帶 USB 驅動，完全繞過 Android | 付費，最常被當成標準答案 |
| Symfonium 15.x | 兩種模式：USB Exclusive（自帶驅動 `libsfndrv.so`）、Android direct USB（Android 14 API） | 開發者：「不是 USB 獨占就不在 App 控制範圍內」；15.x 測試版修了一長串各家 DAC 的問題 |
| Neutron、HiBy、FiiO Music、Onkyo HF | 自帶驅動 | 多半付費或 DAC 廠商出資 |
| Poweramp | 不切換取樣率，固定一個最高值由 App 升頻 | 避免換歌爆音、跟 crossfade 衝突 |
| 開源：Flick（Rust，UAC2）、BitPerfect（C++ + libusb）、tsrossa、sh.hnet.music | 自帶驅動或 Android 14 API | 還沒細讀原始碼，實作前要先看授權與品質 |

## 3. 技術路線

### 3.1 拿到 DAC

1. `UsbManager` 偵測 DAC（`USB_DEVICE_ATTACHED` intent filter 或 `getDeviceList()`），`requestPermission()` 取得權限（使用者會看到一次系統對話框，可勾「預設使用」）。
2. `openDevice()` 取得 `UsbDeviceConnection`，`claimInterface(audioStreamingInterface, force = true)` —— `force` 會把核心的 `snd-usb-audio` 從這個介面卸下，系統從此看不到這台 DAC 的輸出。
3. Java 的 USB API **不支援等時（isochronous）傳輸**，音訊一定要走原生層：把 `connection.fileDescriptor` 交給 NDK。

### 3.2 原生層：libusb 或直接 usbdevfs

| 選項 | 優點 | 缺點 |
|---|---|---|
| **libusb**（`LIBUSB_OPTION_NO_DEVICE_DISCOVERY` + `libusb_wrap_sys_device(fd)`） | 免 root 的官方用法；等時傳輸、描述元解析都有現成 API；LGPL-2.1，動態連結即可與 GPL-3.0 共存 | 多一個 C 依賴，要自己用 CMake 建 arm64 版 |
| 直接 `ioctl(USBDEVFS_SUBMITURB)` | 沒有額外依賴 | 等於重寫 libusb 的一部分，除錯成本高 |

**建議 libusb。**

### 3.3 要自己實作的 USB Audio 部分

| 項目 | 內容 | 難度 |
|---|---|---|
| 描述元解析 | 找 AudioStreaming 介面、每個 alt setting 的格式（subslot size、bit resolution）、等時 OUT endpoint、回饋 endpoint、Clock Source | 中 |
| 設定取樣率 | UAC2：對 Clock Source 送 `SET_CUR SAM_FREQ`，再讀回確認；UAC1：對 endpoint 送 `SET_CUR` | 中（各家 DAC 怪癖在這裡） |
| 選格式 | 依來源位元深度挑 alt setting；16-bit 來源補 0 成 24/32-bit 送 | 低 |
| 等時傳輸 | high-speed 每 microframe（125 µs）一個封包，44.1k 時每封包 5 或 6 個取樣交替；常駐 4–8 個 URB 輪流送 | **高** |
| 非同步回饋 | 讀 DAC 的回饋 endpoint（16.16 格式），照它調整每個封包的取樣數，讓送的速度跟 DAC 時脈一致 | **高**（做錯就是爆音或漂移） |
| 隱式回饋 | 少數 DAC 用輸入 endpoint 的節奏代替回饋 endpoint | 中（MVP 可先不做） |
| 音量 | 優先用 DAC 的 Feature Unit 硬體音量；沒有就只能固定 100%（不做數位音量才是 bit-perfect） | 中 |
| 斷線、休眠 | DAC 拔掉、螢幕關閉、`ACTION_USB_DEVICE_DETACHED` 時乾淨收尾 | 中 |

**本身就能驗證：** 回饋 endpoint 回報的就是 DAC 實際消耗速度，等於免費得到現在 `UsbDac.watch` 的實測速度。

### 3.4 接上 Media3

- 自訂一個 `AudioSink`（`UsbExclusiveAudioSink`），在 `PlayerHolder.buildAudioSink` 依模式選它或現在的 `DefaultAudioSink`。
- 要實作的介面：`configure`（換格式＝必要時切 alt setting 與取樣率）、`handleBuffer`（PCM 寫進環形緩衝區，USB 執行緒從裡面取）、`getCurrentPositionUs`（用已被 DAC 消耗的取樣數換算）、`play / pause / flush / reset`、`setVolume`（只接受 1.0，不然就不是 bit-perfect）。
- **待確認：** 解碼器給 sink 的格式。目前 16-bit FLAC 經 float 輸出路徑到 AudioTrack 是 FLOAT；自訂 sink 收到的是解碼器原始輸出，24-bit 來源若是 float 也能精確轉回 int24（float 的 24-bit 尾數剛好裝得下）。
- **無縫播放：** 同格式直接接續；換取樣率一定要停下 USB 串流、重設時脈、再開始，會有幾十到幾百毫秒空白（UAPP、Symfonium 也一樣）。

### 3.5 產品面

- **獨占的代價：** 播放時鬧鐘、通知、通話、其他 App 都沒有聲音（DAC 被 App 抓走）。要在設定裡講清楚，暫停一段時間後放開 DAC。
- 模式選擇建議：「一般」／「Bit-perfect（系統）」／「USB 獨占」三選一；獨占模式只在偵測到 USB DAC 時出現。
- 訊號路徑面板直接顯示 DAC 回報的格式與回饋速度，燈號可以真正標 Bit-perfect。
- ReplayGain 在獨占模式不能套（會改數值），跟現在 Bit-perfect 模式一致。

## 4. 風險

| 風險 | 說明 | 降低方式 |
|---|---|---|
| DAC 相容性 | 各家 DAC 描述元與時脈設定有怪癖；Symfonium 15.x 修了很多版 | MVP 只承諾 RZ500S；其他 DAC 標「實驗性」並保留退回系統模式 |
| 只有一台測試 DAC | 沒辦法驗 UAC1、隱式回饋、其他晶片 | 開放測試版收集回報（附 `adb logcat` 指令） |
| 爆音／斷音 | 等時傳輸要準時送；GC、執行緒排程都可能造成斷音 | USB 執行緒全在原生層、提高優先權、緩衝 ≥ 50 ms |
| 耗電 | USB 常駐傳輸 | 暫停時停止串流、閒置放開介面 |
| Android 版本差異 | 強制卸下核心驅動的行為、權限對話框各版本不同 | 先只支援 Android 14+（跟現在 Bit-perfect 模式一致） |

## 5. 工作量估計（以 Claude 寫、你在手機上驗收為準）

| 階段 | 內容 | 估計 | 驗收 |
|---|---|---|---|
| 0. 探測 | 權限、claim、列出 RZ500S 描述元（alt settings、時脈、回饋 endpoint），診斷工具顯示 | 0.5–1 天 | 診斷頁列出正確格式 |
| 1. 送靜音 | libusb 建置、設定 44.1k、等時串流 + 回饋，送靜音 30 秒 | 2–3 天 | 回饋速度穩定在 44100 ±0.1%，無錯誤 |
| 2. 播放 | `UsbExclusiveAudioSink` 接 Media3，播一首 44.1k 與一首 96k | 2–3 天 | 音高正確、進度條準、暫停／跳轉正常 |
| 3. 完整 | 換格式、無縫、拔插、音量、設定頁與訊號路徑 | 3–5 天 | 播一張專輯不爆音，拔掉 DAC 不當機 |
| 4. 擴大 | UAC1、隱式回饋、其他 DAC | 不定 | 看回報 |

MVP（0–2）約 **1 週**，到可日常使用（0–3）約 **2 週**。第 1 階段是最大的不確定點：如果送靜音就卡住（例如時脈設定不生效），要回頭評估。

## 6. 建議的下一步

1. 先讀 Flick（Rust UAC2 引擎）與 BitPerfect（C++ libusb）的原始碼與授權，確認能不能參考或直接用。
2. 做第 0 階段的探測：只讀描述元、不送聲音，風險最低，也能確認 RZ500S 是 UAC2 + 非同步回饋。
3. 第 1 階段過關再決定要不要做到底。

## 參考

- [AOSP：USB digital audio](https://source.android.com/docs/core/audio/usb)
- [AOSP：Preferred mixer attributes on USB devices](https://source.android.com/docs/core/audio/preferred-mixer-attr)
- [libusb Android README（unrooted 用法）](https://android.googlesource.com/platform/external/libusb/+/refs/heads/android14-release/android/README)
- [UsbIso：用 usbfs 做等時傳輸](https://www.source-code.biz/snippets/java/UsbIso/)
- [Gramophone 作者：The Android audio stack from a music player's perspective](https://nift4.org/2025/08/09/android-audio-stack-music-player/)
- [Symfonium 論壇：Snowsky Retro Nano（兩種 USB 模式的行為）](https://support.symfonium.app/t/usb-dac-issue-snowsky-retro-nano/15038)
- [nori issue #4：Own USB audio driver](https://github.com/filipton/nori/issues/4)
- [Flick（Rust，UAC2）](https://github.com/moss-apps/Flick)、[BitPerfect（C++ + libusb）](https://steve-keep.github.io/BitPerfect/philosophy)、[tsrossa](https://github.com/yukaatsu/tsrossa/releases)、[sh.hnet.music（F-Droid）](https://f-droid.org/packages/sh.hnet.music/)

## 附錄：第 0 階段結果（2026-12-15，ROSE RZ500S，Pixel 7）

診斷工具「USB 獨占：讀取 DAC 描述元」讀到（只讀，未 claim）：

- `262a:0001`，**UAC2**，控制介面 #1，串流介面 #2。
- **一個內部可程式時脈（#1）**，沒有時脈選擇器——設定取樣率只要對時脈 #1 送 `SET_CUR SAM_FREQ`。
- 播放 alt settings（全部 2 聲道、非同步、資料 EP 0x03、**回饋 EP 0x84**、high-speed 間隔 1）：
  - alt 1：16-bit（2 bytes），每 microframe 最多 200 bytes
  - alt 2：24-bit（3 bytes），最多 300 bytes
  - alt 3：32-bit（4 bytes），最多 400 bytes（= 每 microframe 50 個取樣 → 可到 384 kHz）
  - alt 4：非 PCM、32-bit 容器（多半是原生 DSD）
- 音量單元 #10：主控制只有靜音，**左右聲道各有硬體音量**。
- 取樣率查詢（`GET RANGE`）失敗：控制介面仍由系統驅動占用，第 1 階段 claim 後再問。

判讀：這是最好做的類型（UAC2 + 獨立回饋端點 + 單一可程式時脈），不需要隱式回饋或時脈選擇器。
另外，Android 路徑 16-bit 的 ×1.5 剛好等於 3 bytes ÷ 2 bytes，推測系統送 16-bit 時用了 24-bit 的 alt setting（打包格式對不上）；
44.1k 的 ×1.089 則是時脈沒被設成 44.1k。兩者在自帶驅動裡都由 App 自己控制。

## 附錄：第 1 階段結果（2026-12-15）

診斷工具「USB 獨占：44.1k 送靜音 30 秒」：

- 接管：libusb 的 `libusb_kernel_driver_active` 在 Android 上不能用（App 不能問介面掛的是哪個驅動，GETDRIVER 被擋），
  所以改由 Kotlin 端 `UsbDeviceConnection.claimInterface(iface, force = true)` 卸下系統驅動，原生層在同一個 fd 上接手。
- 時脈 `GET RANGE`：44.1 / 48 / 88.2 / 96 / 176.4 / 192 / 352.8 / 384 kHz。接管前時脈停在 88.2 kHz（Android 留下的）。
- `SET_CUR 44100` 成功，切 alt 2（24-bit）後 DAC 回報 44100 Hz。
- 送 28 秒靜音：實際速度 44095.5 Hz（×0.9999，以完成時間量），0 個錯誤封包；DAC 回饋 44099.98 Hz。
- 結束後重新掛上系統驅動，Android 重新加入 ALSA card 1，音樂輸出回到 USB 耳機。

**Android 路徑做不到的 44.1k，自帶驅動一次就成功。**

待查：回饋端點 28 秒只收到 3 筆可用值（格式位移 -1），第 2 階段要確認回饋傳輸有沒有持續送出、值的格式是否判斷正確。

## 附錄：第 2 階段結果（2026-12-15）

實作：

- 原生層 `usb_engine.cpp`：常駐引擎（接管後一條 libusb 事件執行緒）+ 0.5 秒環形緩衝區（單寫單讀、atomic 計數）。
  OUT 傳輸 4 個 × 32 microframe（約 16 ms 在途），每個封包的取樣數依 DAC 回饋決定；暫停或資料不夠時補 0。
  寫入時把 ExoPlayer 的 float 轉回 DAC 的整數格式（`round(x × 2^(bits−1))`，16／24-bit 來源轉回去是精確的）。
- Kotlin：`UsbExclusive`（接管 DAC、依來源位元深度選 alt setting）、`UsbExclusiveAudioSink`（包在官方 DefaultAudioSink 外，
  每次 configure 決定走哪個核心；同格式無縫接續，換格式等環形緩衝區送完再切時脈；位置 = 已送出取樣數 ÷ 取樣率）。
- 設定 `PlaybackSettings.engine`（OFFICIAL／CUSTOM），診斷頁暫時有切換鈕；正式設定頁在第 3 階段。

實測（RZ500S，自動化測試時引擎送 0、照常消耗資料）：

| 情境 | 結果 |
| --- | --- |
| BE《Dynamite》16/44.1 | DAC 回報 44100、alt 1（16-bit），回饋 44099.98 Hz，0 錯誤封包、0 補 0 |
| 《Be Better》24/96 | DAC 回報 96000、alt 2（24-bit），回饋 96000.00 Hz |
| 位置準確度 | 牆上時間 30.38 秒，播放位置前進 30.34 秒（差距是 adb 指令延遲） |
| 暫停、繼續、快轉、倒轉 | 正常；跳轉後剛恢復播放約 4 ms 補 0（緩衝還沒填） |
| 同格式自動換歌（96k → 96k） | 不重開串流，無縫接續，0 補 0 |
| 換格式自動換歌（96k → 48k） | 上一首送完才切時脈，DAC 回報 48000，約 11 ms 補 0 |
| 手動換歌（44.1k → 96k） | flush 後直接切時脈 |
| App 被強制停止 | Android 仍可用官方核心播到 DAC |

修正：第 1 階段「回饋只收到 3 筆」是格式偵測的問題：切時脈時的暫態值讓位移被鎖錯，之後正確的值全被拒。
改為連續 16 筆一致才鎖定、連續 256 筆不合就重新偵測後，回饋每秒約 1000 筆全數可用。

尚未處理（第 3 階段）：

- 音量：獨占時手機音量鍵不作用，實際音量是 DAC 的硬體音量（feature unit #10，目前 −38 dB，上次 Android 設的值）。要接上 UAC2 音量控制。
- 正式設定頁「播放核心」、晶片與訊號路徑顯示、閒置交還 DAC、拔除 DAC 的處理、沒權限時的提示。
- 跳轉後等緩衝區有資料再開始送，避開開頭的幾毫秒補 0。

## 附錄：第 3 階段結果（2026-12-15）

上面第 2 階段列的待辦都已完成，RZ500S 實測（DAC 送靜音）：

| 項目 | 做法 | 結果 |
|---|---|---|
| 設定頁 | 「播放核心」：官方／自定義（實驗性）；訊號路徑也有「獨占 USB」開關 | 兩個方向都能切，暫停中切換不出聲 |
| 硬體音量 | UAC2 feature unit 音量（GET RANGE／CUR、SET CUR），每格 max(2 dB, DAC 解析度)，最低為最大值 −60 dB | 讀到 −38 dB（−60 ~ 0） |
| 音量鍵 | App 前景：`MainActivity.onKeyDown`；背景：`DacVolumePlayer` 回報 remote DeviceInfo，系統音量面板直接調 DAC | 前景 −38→−34、背景 ±1 格都正確 |
| 晶片／訊號路徑 | 晶片「獨占 · 24/96」；路徑：來源 → 處理（無）→ Verbatim USB 驅動 → USB DAC（含硬體音量）；輸出列顯示 DAC 名稱 | DAC 位元數 ≥ 來源 → Bit-perfect |
| 閒置交還 | 暫停 60 秒：取出環形緩衝區還沒送的資料、交還 DAC；繼續播放時重新接管、資料放回去 | 63 秒交還、保留 288000 bytes；繼續後位置連續、補 0 封包 0 |
| 跳轉 | flush 後等 50 ms 資料才開始消耗 | 兩次跳轉都補 0 封包 0 |
| 拔除 | USB_DEVICE_DETACHED → 暫停、改回官方核心 | 0.6 秒內交還，手機不出聲 |
| 插回 | AudioDeviceCallback 偵測；有權限直接接管，沒有就跳權限對話框，允許後接管 | 有權限時插回即接管（暫停狀態） |

插回測試發現：**DAC 斷電後硬體音量回到 0 dB（最大聲）**。官方核心時 Android 會幫忙設回去，獨占時沒有。
改為每台 DAC（USB VID/PID）記住上次的音量，接管時還原；從沒記過而且是最大聲的話先降到 −30 dB。實測存 −40、DAC 為 −38 時，接管後還原為 −40。

已知限制：

- 沒權限的插入流程（跳系統對話框）這次沒實測，因為權限已經給過。
- 獨占時其他 App 的聲音不會從 DAC 出來（設計如此）。
