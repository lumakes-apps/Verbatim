# 交接：正在播放（第 2 組）

2026-12-26。範圍只有 `ios/VerbatimiOS/Features/NowPlaying/`，其他資料夾沒有動。最後一次 `shot.sh build` 成功。

## 檔案

| 檔案 | 內容 |
|---|---|
| `NowPlayingView.swift` | `NowPlayingView`（無參數）：主題漸層背景、頂部列（收合／「正在播放」＋專輯名／更多選單）、三種面板切換（`NowPlayingPanel`）、歌詞與佇列面板的版面（小封面 60＋歌名＋愛心、細進度條、小一號控制）、底部三顆切換鈕、訊號路徑 sheet、Debug 啟動參數 |
| `NowPlayingCoverPanel.swift` | 封面面板：大封面（吃掉剩下的高度，矮螢幕自動縮小）、歌名列、品質列、進度條、控制列；`GestureCover`（點一下播放／暫停並閃一下圖示、左右滑切歌、第一次顯示操作提示） |
| `NowPlayingControls.swift` | `NowPlayingSeekBar`、`NowPlayingThinProgress`、`NowPlayingPlayButton`、`NowPlayingSkipButton`、`NowPlayingShuffleButton`、`NowPlayingRepeatButton`、`NowPlayingStarButton`、`NowPlayingMenuItems`（更多選單）、`NowPlayingText`（副標、格式、輸出文字）、`RepeatMode.repeatIcon／repeatTitle` |
| `NowPlayingLyrics.swift` | `NowPlayingLyrics`：載入中／沒有歌詞／同步／未同步；DEBUG 用的假歌詞 `LyricsTimeline.debugSample` |
| `NowPlayingQueue.swift` | `NowPlayingQueue`：隨機、重複膠囊、「接下來播放 · N 首」＋清除（確認）、List（拖曳排序、左滑刪除、點一下跳過去）、空狀態 |
| `SignalPathSheet.swift` | `SignalPathSheet`（單一 large 高度＋關閉鈕）、`SignalPathList(nodes:)`（簽名不變，診斷頁照用）、等級說明（fileprivate） |
| `MiniPlayer.swift` | 沒改（截圖看起來正常）；`PlayerStatusText` 仍在這裡，診斷頁有用到 |

## 對照規劃（docs/IOS-UI.md 三「正在播放」）

- 背景：playerTop → playerMid（0.45）→ playerBottom，滿版。控制用主要文字色；只有開啟狀態（重複、喜愛）用強調色。
- 頂部：收合（caret-down，`nav.showsNowPlaying = false`）、中間「正在播放」＋專輯名、右邊「更多」：前往專輯（先載入專輯再 `nav.open(.album)`）、前往藝人（多位藝人時每位一項）、訊號路徑、加入／移除喜愛。測試音不顯示喜愛。
- 封面面板：封面 `.elevation(.cover)`；歌名 `.vTitle`＋「藝人 — 專輯」＋愛心；品質列 = 大燈（Dot.large、發光）＋`.vMono` 格式＋右側輸出，整列點一下開訊號路徑；進度條軌道 4、圓點 16、已播放主要文字色、軌道與緩衝分隔線色（緩衝來自 `streamProgress`，nil 視為已全部在本機），拖曳放手才 seek，時間「1:23」「−2:34」；控制列：隨機排序接下來、上一首、播放（68 圓、系統 `.glass`）、下一首、重複（repeat／repeat-fill／repeat-once-fill）。
- 手勢：點封面播放／暫停（中央閃圖示）；左右滑 ≥ max(寬 28%, 48) 切歌，封面滑出再從另一邊滑回；提示「點一下暫停・左右滑動切歌」只在 ≥150 的封面顯示，顯示滿 4 秒才記到 UserDefaults（`nowPlaying.coverHintShown`）。
- 底部切換：歌詞（quotes／quotes-fill）、訊號路徑（path／path-fill）、播放佇列（queue／queue-fill），44 圓，開啟時 overlayStrong 底。歌詞、佇列原地換掉封面面板，大封面用 matchedGeometryEffect 縮到左上 60；再按一次回封面。
- 歌詞：每行用 `.title.bold()` 排版，非目前行縮 0.8125、25% 不透明（翻譯行 `.title3`）；目前行停在 33%；提早 600 ms；手動捲動（`onScrollPhaseChange` 的 interacting／decelerating）後 3 秒內不自動捲；點一行 seek；底部「同步歌詞 · 來自 Navidrome」（未同步是「歌詞 · 來自 Navidrome」，整段 85% 不透明、不能點）；換句用 `TimelineView(.periodic)`＋`livePosition(at:)` 每 0.1 秒算，只有換句才重畫。
- 佇列：只列「接下來」，id 用位置；`.onMove` → `moveUpcoming`（List 放手才呼叫）、`.onDelete` → `removeUpcoming`、點一下 `jump(to: currentIndex + 1 + offset)`；清除用 confirmationDialog；空的時候「接下來沒有歌了」。
- 訊號路徑 sheet：總結（大燈發光＋等級＋說明；實測速率不符時改成「播放速度異常」＋警告，同 Mac）→ 模式 Picker、ReplayGain Picker（Bit-perfect 時停用，footer 說明）→「路徑」各節點 → 「整條路徑取最差的一級」五個等級。
- Debug：`VERBATIM_DEBUG_NOWPLAYING=lyrics｜queue｜signal` 在 `NowPlayingView` 裡讀（signal 等 0.8 秒轉場跑完才開 sheet）。

## 和規劃不同的地方

1. **頂部列在三種面板都保留**。Android 的歌詞／佇列頁首換成小封面列＋「更多」；iOS 這裡收合鈕一定要找得到（往下拖會被歌詞、佇列的捲動吃掉），所以頂部列固定，小封面列只放歌名和愛心。
2. **點小封面回到封面面板**（Apple Music 的做法），不是 Android 的播放／暫停。
3. **輸出文字是「裝置名稱 · 系統取樣率」**（例如「Speaker · 96 kHz」），不是「24-bit · 96 kHz」：iOS 一定經過 Float32 系統混音器，讀不到送進 DAC 的位元深度；取樣率讀 `AVAudioSession.sampleRate`，接 DAC 時看得出有沒有跟著切。
4. **「隨機」沒有開啟狀態**：`PlayerController` 只有 `shuffleUpcoming()`（一次性打亂），沒有隨機模式。控制列的隨機鈕按下跳一下＋觸覺回饋；佇列面板的「隨機」膠囊一直是 `.glass`。少於 2 首時停用。
5. **訊號路徑節點不寫等級名稱**，只用燈的顏色（Android 定案「名稱留給讀屏」）；節點的說明字用主要文字色、只有警告圖示用等級色（黃、綠當字在淺色底看不清楚）；未驗證的節點加「未驗證」標籤（同 Mac）。
6. **重複膠囊開啟時用 `.glassProminent`**，字改 `Sakura.onAccent`（實測淺色、深色都看得清楚）；單曲時文字是「單曲重複」。
7. 播放失敗、裝置拔除時，歌名下面那行改成錯誤訊息（危險色）；載入中播放鍵改成轉圈（不另外加一行，避免版面跳動）。
8. 佇列列沒用 `SongRow`：它用歌曲 id 判斷「播放中」，同一首歌排在後面也會被畫上波形。另寫了等價的私有 `QueueRow`（封面 44、標題、藝人、FormatStack）。
9. 沒有封面時的預設圖是半透明的，大封面先墊一層 `Sakura.surface` 再 `compositingGroup()` 加陰影，否則陰影會變成音符形狀。

## 請核心處理（都不是必要，現在都已在資料夾內繞過）

1. `DebugLaunch` 加 `VERBATIM_DEBUG_LYRICS=sample`（現在是 `NowPlayingLyrics.swift` 在 `#if DEBUG` 裡直接讀 `ProcessInfo`），並寫進 `ios/README.md` 的表格；README 的 `VERBATIM_DEBUG_TAB` 說明也還是第 0 階段的舊內容。
2. 「前往專輯」要先 `client.album(id:)` 再 `nav.open(.album)`，`SongMenu` 和這裡各寫一次。可以在 `Navigator` 或 `AppModel` 加 `func openAlbum(id: String) async`。
3. 選單項目的圖示：我用 `Image.toolbar(_:)`（UIImage）避免自訂符號在 UIKit 選單裡不見；`Shared/Components.swift` 的 `SongMenu` 用 `Label(_, ph:)`，建議實機確認長按選單的圖示有沒有出現。
4. （可選）`PlayerController` 公開裝置目前的取樣率（OutputConfiguration 的 nominalSampleRate），輸出文字就不用自己讀 `AVAudioSession`。

## 已知問題／沒驗證到的（模擬器不能點）

- zoom 轉場的往下拖關閉，以及它跟封面左右滑（`DragGesture(minimumDistance: 12)`，只在水平位移大於垂直時跟手）、進度條拖曳（`minimumDistance: 0`）會不會互搶：要實機試。
- 佇列 List 不進編輯模式的長按拖曳排序（iOS 16 起有 `.onMove` 就支援）、左滑刪除、清除確認框、點一列跳播：沒點過。
- 歌詞點一行跳轉、手動捲動 3 秒內不搶：沒點過。未同步歌詞的畫面沒有截圖（demo 伺服器沒有歌詞，假資料只有同步版）。
- 「更多」選單沒打開過（看不到圖示是否正常）。
- 播放鍵、頂部圓鈕是系統 `.glass`，系統會在四周加約 7pt 內距，我用 `size − 14` 抵掉讓外圈是 68／60；系統改內距的話尺寸會跟著變。
- 喜愛的愛心在 demo 歌曲上是實心，是 demo 資料本來就有星號。
- 截圖已確認：封面、歌詞（假歌詞、空狀態、中途打開會定位到目前行）、佇列（含重複開啟狀態，用暫時的程式碼開過再移除）、訊號路徑（上半、圖例）、迷你播放器、操作提示、無封面預設圖、診斷頁的 `SignalPathList`，淺色與深色都看過。

## 截圖（模擬器 iPhone，1206×2622）

- 封面：`/tmp/g2-np-light.png`、`/tmp/g2-np-dark.png`；測試音／無封面：`/tmp/g2-tone-light.png`（舊陰影）、`/tmp/g2-tone-dark.png`；操作提示：`/tmp/g2-hint-light.png`
- 歌詞：`/tmp/g2-lyrics-light.png`、`/tmp/g2-lyrics-dark.png`（假歌詞）、`/tmp/g2-lyrics-empty-dark.png`（沒有歌詞）、`/tmp/g2-lyrics-mid.png`（播到一半才打開）
- 佇列：`/tmp/g2-queue-light.png`、`/tmp/g2-queue-dark.png`；重複開啟：`/tmp/g2-queue-repeat-light-crop.png`、`/tmp/g2-queue-repeat-dark-crop.png`
- 訊號路徑：`/tmp/g2-signal-light.png`、`/tmp/g2-signal-dark.png`、`/tmp/g2-tone-signal-light.png`（測試音 FLAC 24/96）、`/tmp/g2-signal-bottom.png`（圖例，暫停時的「檢查中…」文字已改成「播放時顯示訊號路徑」）
- 迷你播放器：`/tmp/g2-mini-light.png`、`/tmp/g2-mini-dark.png`
- 診斷頁的 `SignalPathList`：`/tmp/g2-diag.png`
