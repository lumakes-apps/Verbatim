# 交接：搜尋、播放清單、喜愛的歌曲、設定、診斷工具（第三組）

2026-12-26。只改了 `ios/VerbatimiOS/Features/{Search,Playlists,Settings,Diagnostics}/`，沒有動 App/、Shared/、其他 Features、project.yml、Mac 程式、Packages。最後一次 `ios/dev/shot.sh build` 成功，這四個資料夾沒有編譯警告。

## 檔案

| 檔案 | 內容 |
|---|---|
| `Search/SearchView.swift` | 搜尋分頁：`.searchable`＋`.searchScopes`（全部／歌曲／專輯／藝人／播放清單）、350 ms debounce、最佳結果卡片、各範圍完整清單、最近搜尋（UserDefaults `search.recent`，最多 10 筆，可左滑刪單筆、可全部清除）、找不到／失敗狀態 |
| `Playlists/PlaylistsView.swift` | 播放清單分頁：喜愛的歌曲（StarredCover＋「N 首」）→「所有播放清單 · N 個」（依名稱排序）；工具列＋→ alert 輸入名稱 →`app.createPlaylist`；`.refreshable` |
| `Playlists/PlaylistDetailView.swift` | `PlaylistDetailView(playlist:)`、`StarredSongsView`，以及兩頁共用的 `SongCollectionPage`（private）：置中封面 176、名稱、「N 首 · X 小時 Y 分」、PlayShuffleButtons、歌曲列（`SongRow` 副標藝人＋`.songMenu`） |
| `Settings/SettingsView.swift` | 設定 sheet（自己的 `NavigationStack(path:)`、inline 標題、完成）、`SettingsPage` 子頁 enum、`SettingsLabel`／`SettingsIcon`（設定列圖示）、目前伺服器列、關於；Debug 自動推進子頁 |
| `Settings/ServerSettingsPage.swift` | 伺服器頁：已加入的伺服器（打勾、點一下切換、左滑移除＋確認）、加入伺服器、資訊（網址、帳號、版本、API、延遲）、重新整理媒體庫、登出並移除（確認） |
| `Settings/PlaybackSettingsPage.swift` | 模式（inline Picker，各選項有一行說明）、ReplayGain、防止破音 |
| `Settings/CacheSettingsPage.swift` | 串流暫存（已使用、上限 Picker、清除＋確認）、封面（已使用、清除）、媒體庫快取（清除＋確認） |
| `Settings/LoginView.swift` | 只改標題：`dismissOnSuccess` 時叫「加入伺服器」，第一次登入維持「連線到 Navidrome」 |
| `Diagnostics/DiagnosticsView.swift` | 拿掉外層 `NavigationStack`（從設定推進來，不再堆疊套堆疊），標題改「診斷工具」inline；內容與測試音不變 |

對外的型別與初始化方式沒變：`SearchView()`、`PlaylistsView()`、`PlaylistDetailView(playlist:)`、`StarredSongsView()`、`SettingsView()`、`LoginView(dismissOnSuccess:)`、`DiagnosticsView()`。

## 對照 docs/IOS-UI.md

- **搜尋**：提示「歌曲、專輯、藝人」、範圍五個、350 ms、全部＝最佳結果（封面 72、「最佳結果 · 歌曲／專輯／藝人」、歌曲有圓形播放鈕）→ 歌曲 5 首 → 專輯橫向卡片（140）→ 藝人 3 位 → 播放清單（本機名稱比對）。各區塊還有更多時標題帶 ›，點了切到該範圍。點歌曲＝整份結果從這首開始播。沒輸入顯示最近搜尋；找不到「找不到「q」」；失敗「搜尋失敗」＋錯誤訊息。`DebugLaunch.search` 預填。
  - 最佳結果的選法：名稱和關鍵字完全相同（不分大小寫、全半形）的藝人 → 專輯 → 歌曲；都沒有就第一首歌 → 第一張專輯 → 第一位藝人。最佳結果不會在下面的區塊重複出現。
  - 最近搜尋在按鍵盤「搜尋」、點歌曲播放、從結果點進任何一頁時記下（很少人按「搜尋」鍵）。
- **播放清單**：照規劃；空的時候「伺服器上還沒有播放清單／按右上角的＋新增一個。」，第一次更新前顯示轉圈。
- **播放清單內頁／喜愛**：照規劃。名稱已在頁首，捲過頁首才在導覽列顯示標題（`onScrollGeometryChange`）。內頁以 `client.playlist(id:)` 載入，`playlistRevision`／`libraryRevision` 變了重新載入（畫面不清空）。喜愛的歌曲用 `isStarred` 過濾，取消喜愛立刻從清單消失。只瀏覽，不編輯。
- **設定**：照規劃的五塊。主頁「播放」列顯示目前模式、「快取」列顯示串流暫存＋封面總大小。打開設定與伺服器頁時 `app.ping()` 更新延遲。
- **歌曲列**：都用 `Button { app.play(list, startAt:) } label: { SongRow }`＋`.songMenu(song)`，放在 List 裡，所以有滑動動作。

## 和規劃不同的地方

1. **搜尋欄在上面，不在底部**。搜尋分頁的 `.searchable` 掛在 SearchView（分頁裡的 NavigationStack）上，iOS 27.2 模擬器把搜尋欄放在大標題下的 drawer，而且預設要往下拉才出現。我改成 `placement: .navigationBarDrawer(displayMode: .always)`，打開分頁就看得到。要做到 Apple Music 那樣搜尋欄在底部，`.searchable` 可能得掛在 RootView 的 TabView 上（見下面「核心改動」第 3 點），沒有驗證。
2. **範圍列只在搜尋欄使用中出現**（`activation: .onSearchPresentation`）。用 `.automatic` 時，範圍列在沒使用搜尋欄、但欄裡有字時也會顯示，而且浮在清單上面、蓋住第一列約 37 pt（試過讓 List 一直存在也一樣）。使用中（有取消鈕）時版面正確。點最近搜尋會同時讓搜尋欄進入使用中；捲動結果會收起鍵盤（`.scrollDismissesKeyboard(.immediately)`），但搜尋仍在使用中，範圍列還在。
3. **授權沒有獨立一列**：圖示集裡沒有適合「授權」的圖示，所以關於區只放「版本」（info）、「原始碼」（code，開 GitHub），授權寫在區塊說明：「Verbatim 是開放原始碼軟體，以 GPL-3.0（連到 LICENSE）授權釋出。」要獨立一列請把 Phosphor 的 `scales` 或 `file-text` 加進 `scripts/icons/ios_icons.txt`。
4. **設定列的圖示**用圓角方塊（28，主頁伺服器 48）：`primaryFill` 底＋`onPrimary` 的 Phosphor Light，和 Android 釘選卡片同一組顏色；「登出」用 `danger` 底＋白色。沒有用 `Label`，原因見下面已知問題 1。
5. **防止破音**除了 Bit-perfect 以外，ReplayGain 關閉時也停用（只影響 ReplayGain，和 Mac 一樣）。
6. **區塊標題**（搜尋的「歌曲」「專輯」…、播放清單的「所有播放清單」）是一般的列，不是 section header：plain List 的 header 會黏在頂端、字被系統改成灰色。
7. 喜愛的歌曲列多了「N 首」副標（另外呼叫一次 `client.starred()`，失敗就不顯示）。
8. 「重新整理媒體庫」照規劃呼叫 `app.refreshLibrary()`（只讓本機快取過期、重新抓），**不會**要求伺服器重新掃描（Android 會呼叫 startScan）。說明文字照實寫。

## 核心改動請求

1. **`Image.toolbar` 深色模式下圖示是黑的**（第一組也發現了，見 `Features/Albums/ToolbarImage.swift`）。請改成
   ```swift
   static func toolbar(_ ph: Ph) -> Image { Image(uiImage: UIImage(ph: ph).withRenderingMode(.alwaysTemplate)) }
   ```
   改好後把 `Playlists/PlaylistsView.swift` 工具列那行換回 `Image.toolbar(.plus)`。
2. **`Label(_:ph:)` 在 List／Form 的列裡、在 `.glass`／`.glassProminent` 按鈕裡，圖示畫不出來**（iOS 27.2 模擬器實測；`ContentUnavailableView` 裡正常）。影響核心的 `PlayShuffleButtons`：「播放」「隨機」膠囊現在只有字、沒有圖示（專輯內頁、藝人頁、播放清單頁、喜愛頁都一樣）。`.songMenu` 的長按選單、滑動動作也用 `Label(_:ph:)`，可能一樣是空的（模擬器不能長按，沒驗證）。我這邊的做法是改用 `HStack { Image(ph:); Text }`。核心可以考慮讓 `Label(_:ph:)` 改用 `Label { Text } icon: { Image(uiImage: UIImage(ph:).withRenderingMode(.alwaysTemplate)) }` 再實測，或在 `PlayShuffleButtons` 裡改用 HStack。
3. （選擇性）要讓搜尋欄放在底部（iOS 26 搜尋分頁的樣子）：在 RootView 的 `TabView` 上掛 `.searchable(text:)`，查詢字串放到 `Navigator`（例如 `var searchQuery = ""`），SearchView 改讀 `nav.searchQuery`，自己不再掛 `.searchable`。需要實測範圍列在那種位置的表現。
4. README 的 Debug 參數表可以補上我加的（都只在 Debug 版、都在我的檔案裡讀）：
   - `VERBATIM_DEBUG_SEARCH_SCOPE=songs|albums|artists|playlists`：搜尋一開始的範圍
   - `VERBATIM_DEBUG_SEARCH_ACTIVE=1`：搜尋欄一開始就進入使用中（看得到範圍列，鍵盤也會出現）
   - `VERBATIM_DEBUG_RECENTS=a|b|c`：預先放幾筆最近搜尋
   - `VERBATIM_DEBUG_SETTINGS=add`：打開設定 > 伺服器 > 加入伺服器（另外三個 `servers|playback|cache` 與 `VERBATIM_DEBUG_TAB=diagnostics` 照規格實作在 SettingsView）

## 已知問題、沒驗證的部分

1. 上面核心改動第 2 點的 `Label` 圖示問題（`PlayShuffleButtons` 沒圖示）。
2. 搜尋欄沒在使用中、但欄裡有字時（目前只有 Debug 預填會出現），範圍列浮在清單上蓋住最佳結果的上緣。實際操作打字一定會先進入使用中，不會碰到。
3. 模擬器不能點按，以下沒實際操作過：新增播放清單的 alert、左滑移除伺服器＋確認、切換伺服器、登出最後一台（會先關設定 sheet，讓 RootView 回到登入畫面）、清除串流暫存／封面／媒體庫快取、點最近搜尋、區塊標題 › 切換範圍、播放清單頁捲動後導覽列出現標題。
4. 播放清單內頁離線時 `client.playlist(id:)` 會失敗，顯示「載入失敗」＋重試（沒有用媒體庫快取）。
5. 新增播放清單失敗時只寫進 `app.lastActionError`，畫面沒有提示。
6. 清除串流暫存時如果正在邊下載邊播，`AudioCache.clear()` 會連 `.part` 一起刪掉，目前這首可能中斷（Mac 也是同一套）。
7. 首頁、其他頁若要顯示伺服器狀態，設定裡的 `ConnectionStatus` 是 private，需要的話再搬到 Shared。

## 最後的截圖

淺色：
- 搜尋（使用中、全部）`/tmp/g3-search-light.png`、藝人當最佳結果 `/tmp/g3-search-artist-light.png`、專輯範圍 `/tmp/g3-search-albums-light.png`、找不到 `/tmp/g3-search-notfound-light.png`、最近搜尋 `/tmp/g3-search-recent-light.png`、沒輸入 `/tmp/g3-search-empty-light.png`
- 播放清單 `/tmp/g3-playlists-light.png`、內頁 `/tmp/g3-playlist-detail-light.png`、喜愛 `/tmp/g3-starred-light.png`（拍到 demo 伺服器還在載入的狀態；載入後的版面看深色那張）
- 設定 `/tmp/g3-settings-light.png`、伺服器 `/tmp/g3-settings-servers-light.png`、播放 `/tmp/g3-settings-playback-light.png`、快取 `/tmp/g3-settings-cache-light.png`、診斷工具 `/tmp/g3-diagnostics-light.png`

深色：
- 搜尋 `/tmp/g3-search-dark.png`、歌曲範圍 `/tmp/g3-search-songs-dark.png`、最近搜尋 `/tmp/g3-search-recent-dark.png`
- 播放清單 `/tmp/g3-playlists-dark.png`、內頁 `/tmp/g3-playlist-detail-dark.png`、喜愛 `/tmp/g3-starred-dark.png`
- 設定 `/tmp/g3-settings-dark.png`、伺服器 `/tmp/g3-settings-servers-dark.png`、播放 `/tmp/g3-settings-playback-dark.png`、快取 `/tmp/g3-settings-cache-dark.png`、診斷工具 `/tmp/g3-diagnostics-dark.png`

重拍：`VERBATIM_DD=/tmp/verbatim-dd-g3 ios/dev/shot.sh <png> light|dark 12 VERBATIM_DEBUG_TAB=search VERBATIM_DEBUG_SEARCH=love VERBATIM_DEBUG_SEARCH_ACTIVE=1`（其他頁面的參數見上面）。
