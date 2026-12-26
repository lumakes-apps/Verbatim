# 第一組交接：首頁、專輯、藝人、專輯內頁、藝人內頁

2026-12-26。只改了 `Features/Home/`、`Features/Albums/`、`Features/Artists/` 三個資料夾；外殼用到的型別名稱與 init（`HomeView()`、`AlbumsView()`、`AlbumDetailView(album:)`、`ArtistsView()`、`ArtistDetailView(artistID:name:)`）都沒變。最後一次 `shot.sh build` 成功，我的檔案沒有警告。

## 檔案

| 檔案 | 內容 |
|---|---|
| `Home/HomeView.swift` | 首頁（ScrollView）：最近加入、播放清單、最常播放、喜愛的歌曲；工具列離線紅雲＋齒輪；下拉重新整理。檔內私有的 `PlaylistCard`（150 卡片）、`CompactAlbumCard`（最常播放的小卡） |
| `Albums/AlbumsView.swift` | 專輯分頁：兩欄 LazyVGrid、A–Z 分段（段落標題固定在上緣）、工具列排序／篩選選單、`navigationSubtitle` 說明行、載入／錯誤／空白狀態 |
| `Albums/AlbumsModel.swift` | 專輯分頁的資料（`@Observable`）：整份清單走 `cachedLibrary("albums")`、最近加入一頁 60 張往下捲才抓、喜愛的專輯、背景分段（轉拼音不卡主執行緒） |
| `Albums/AlphabetIndex.swift` | 格子用的右側 A–Z 索引：只列有內容的字母、按住拖曳跳段、換字母 `.sensoryFeedback(.selection)`、VoiceOver 可上下調整 |
| `Albums/AlbumDetailView.swift` | 專輯內頁（List `.plain`）＋檔內私有的 `AlbumTrackRow` |
| `Albums/ToolbarImage.swift` | **暫代** `Image.toolbar` 的 `Image.toolbarTemplate(_:)`，見下面核心改動第 1 點 |
| `Artists/ArtistsView.swift` | 藝人分頁（List `.plain`＋`sectionIndexLabel`＋`listSectionIndexVisibility`＋`.searchable`） |
| `Artists/ArtistDetailView.swift` | 藝人內頁（ScrollView，大圖滿版到狀態列底下） |

## 各畫面和文件的對照

### 首頁
- 大標題「首頁」；工具列：只有 `app.connection.isOffline` 時出現紅色 `cloud-slash`（點一下重新 ping），再來是齒輪 → `nav.showsSettings = true`。
- 區塊順序照文件：最近加入（`albumList(.newest, 15)`，「N 張」，150 卡片，標題箭頭 → `nav.showRecentAlbums()`）→ 播放清單（`app.playlists`，「N 個」，150 卡片 → `Route.playlist`）→ 最常播放（`albumList(.frequent, 4)`，兩欄、`Sakura.field` 底、封面 52）→ 喜愛的歌曲（`starred().song` 前 5 首，「N 首」，標題箭頭 → `nav.open(.starred)`）。
- 橫向卡片列用 `.scrollTargetBehavior(.viewAligned)`，捲動停下時卡片對齊頁邊。
- 空的區塊不顯示；全部空 → 「媒體庫是空的」；四個請求都失敗 → `LoadState` 錯誤＋重試。
- `.task(id: app.libraryRevision)` 重新載入；`.refreshable` 呼叫 `app.refreshLibrary()` 後自己等載入完成（用 `loadedRevision` 避免 `.task` 再抓一次）。

### 專輯
- 兩欄、欄距 12、列距 20、頁邊 `Space.page`；卡片 `NavigationLink(value: .album)`＋`AlbumCard`＋`.pressable`。
- 工具列 `Menu`（`sort-ascending`）：「排序」三選一、「篩選」全部／喜愛，兩個 `Picker` 各放在有標題的 `Section`。
- 標題下的說明用 iOS 26 的 `.navigationSubtitle`：「1,234 張專輯 · 依名稱排序」／「依藝人排序」／「最近加入的在前面」；喜愛時「N 張喜愛的專輯 · …」。捲動後縮成導覽列中間的兩行標題（截圖可見）。
- 依名稱、依藝人：`ArtistIndexing.grouped` 分段，段落標題（強調色 `.vSection`）固定在上緣；超過 20 張且不只一段時顯示右側索引。
- 最近加入：`albumList(.newest)` 一頁 60，捲到底部的 footer 出現時抓下一頁；中途失敗有「載入失敗，點一下重試」。
- 喜愛：每次打開篩選都重抓 `starred().album`，再用 `app.isStarred` 過濾（剛取消喜愛的立刻消失）。
- 第一次下載整份清單時中間顯示「已載入 N 張」。
- `nav.albumSortRequest`：`onChange(initial: true)` 讀到就套用、篩選改回全部、清成 nil。換排序或篩選時捲回最上面。

### 藝人
- `List(.plain)`，依字母分段（`ArtistIndexing.sections`，背景執行），每段 `.sectionIndexLabel(letter)`，`.listSectionIndexVisibility(.visible)`。
- 列：`ArtistRow` 包 `NavigationLink(value: .artist(id:name:))`，上下內距 8（大列 72），左右照系統邊距（和段落標題、搜尋欄對齊）。
- `.searchable`，提示「搜尋 N 位藝人」；只在名稱裡過濾，找不到用 `ContentUnavailableView.search`。
- 排序 `Menu`：依名稱／依專輯數（依專輯數時只有一段、沒有標題、索引隱藏）。
- 資料 `cachedLibrary("artists") { allArtists() }`。

### 專輯內頁
- 封面寬 −2×48、最大 280（`containerRelativeFrame`）、`.elevation(.cover)`；專輯名 `.vTitle` 置中最多 3 行；藝人強調色、可點 → `Route.artist`；資訊行「11 首 · 49 分鐘 · MP3 192k」（規格那段 `.vMono`，用 `Format.duration`／`Format.dominant`）。
- `PlayShuffleButtons` 自己一列。
- 曲目：精簡列 52（有客串 56）；曲序或播放中的波形（強調色、播放時有動畫）；標題（播放中強調色＋半粗）；客串藝人只在和專輯藝人不同時顯示；格式只在和專輯主要格式不同時顯示 `FormatStack`；長度 m:ss。分隔線從標題開始（`.alignmentGuide(.listRowSeparatorLeading)`）。多碟時分段「Disc N」。每列 `Button { app.play(songs, startAt:) }`＋`.songMenu(song)`（在 List 裡，所以有滑動動作）。
- 工具列「更多」：前往藝人、隨機播放、加入／移除喜愛（`app.setStarred(_:album:)`）。
- 導覽列標題一開始隱藏，捲過封面和專輯名後才淡入（避免和頁面上的大標題重複）。不顯示年份。

### 藝人內頁
- 大圖：藝人的 coverArt（沒有就第一張專輯封面），`CoverImage` 滿版正方形、`ignoresSafeArea(.top)`，下半部用漸層遮罩淡到底色；上緣再疊一層 35% 系統底色漸層（Android 的做法，讓狀態列在暗或亮的照片上都看得清楚）。大圖在最上面時隱藏系統的捲動邊緣模糊，捲下去才恢復。
- 名稱 `.largeTitle.bold()`，下面「N 張專輯 · N 首」。
- 播放／隨機：按下才平行抓各專輯曲目（`withTaskGroup`，照伺服器給的專輯順序接起來，某張失敗就跳過），抓過留著；準備中按鈕停用。
- 熱門歌曲：`topSongs(artist: name)` 前 5 首，`SongRow(subtitle: .album)`；空的就不顯示。點一下從完整的熱門清單（最多 10 首）的這首開始播。
- 專輯：140 的 `AlbumCard` 橫向捲動，依年份新到舊。
- 標題一樣在名稱捲到導覽列底下後才淡入。

## 偏離文件或交辦的地方

1. **首頁、藝人內頁用 ScrollView**：首頁有橫向卡片列，藝人內頁的大圖要延伸到狀態列底下，List 都不好做。代價是這兩頁的歌曲列只有長按選單、**沒有左右滑動動作**。專輯內頁用 List，滑動動作有。
2. **首頁「播放清單」標題也有 › 箭頭**，切到播放清單分頁（Android 的行為，文件只舉了最近加入和喜愛兩例）。
3. **最常播放沒有箭頭**：Android 會切到專輯分頁的「最常播放」，但 `AlbumSort` 沒有這一項。
4. **最常播放的小卡副標是藝人**：`Album` 模型沒有播放次數（交辦已說明）。
5. **喜愛＋最近加入**：`Album` 沒有加入時間，不能自己排，照 `getStarred2` 回傳的順序；說明行只寫「N 張喜愛的專輯」，不寫排序方式（伺服器的順序不一定是加入時間）。
6. **依藝人排序**：排序字串是「藝人 專輯名」，同一位藝人的專輯接著排；專輯沒有藝人的 sortName，只能用名稱轉拼音。
7. **藝人內頁的專輯卡片照交辦用 `AlbumCard`**，副標是藝人名（在藝人自己的頁面上重複）。Android 這裡副標是年份；要改的話需要 `AlbumCard` 多一個副標參數，或我這邊做私有卡片。
8. **播放全部沒有「參與的歌」**：Mac 版會用搜尋找出這位藝人參與、但不在自己專輯裡的歌，接在後面。iOS 這版只播自己的專輯（照交辦）。
9. **專輯分頁的段落標題用強調色 `.vSection`**（和 Mac 一樣是強調色，字小一級）。

## 核心改動請求

1. **`Image.toolbar(_:)` 要用 template 模式**（`Shared/Theme.swift`）。現在深色模式下工具列圖示是黑的（返回鈕是白的，「…」「齒輪」是黑的），`.foregroundStyle` 也染不了色。請改成：
   ```swift
   static func toolbar(_ ph: Ph) -> Image { Image(uiImage: UIImage(ph: ph).withRenderingMode(.alwaysTemplate)) }
   ```
   改好後把我這邊的 `Image.toolbarTemplate(` 全部換回 `Image.toolbar(`（`HomeView`、`AlbumsView`、`AlbumDetailView`、`ArtistsView` 共 5 處），刪掉 `Features/Albums/ToolbarImage.swift`。第三組的交接也提到同一件事。
   - 另外：工具列按鈕的 `.tint(…)` 只會染玻璃底，**不會**染圖示；要染圖示的顏色必須是 template 圖示＋`.foregroundStyle(...)`（首頁的離線紅雲就是這樣做的，截圖確認是紅色）。`withTintColor(_, renderingMode: .alwaysOriginal)` 在工具列裡沒有效果。
2. **`PlayShuffleButtons` 裡加 `.labelStyle(.titleAndIcon)`**（`Shared/Components.swift`）。實測：放在 **List 的列裡**「播放」「隨機」的圖示不見，只剩字；放在 ScrollView 裡（藝人內頁）圖示正常。我在專輯內頁的呼叫端加了 `.labelStyle(.titleAndIcon)`，圖示就回來了（截圖確認）。核心加進元件後，我那行可以拿掉。播放清單頁、喜愛頁應該也會好。
3. （可選）`AlphabetIndex` 文件原本列在 `Shared/Components`，我放在 `Features/Albums/`。其他畫面要用再搬到 Shared。
4. （可選）`AlbumSort` 加 `case frequent`（「最常播放」）：首頁最常播放的標題就能加箭頭（`AlbumsModel` 照最近加入的分頁方式抓 `albumList(.frequent)` 即可）。
5. （可選）`Album` 加 `var playCount: Int? = nil`（Navidrome 的 getAlbumList2 有這個欄位；共用的 Mac 檔 `SubsonicModels.swift`）：最常播放的小卡就能照文件顯示「N 次」。
6. （可選）`ios/README.md`／`DebugLaunch` 的說明可以補上我加的截圖用環境變數（都只在 `#if DEBUG`，寫在我自己的檔案裡）：
   - `VERBATIM_DEBUG_SCROLL=bottom`：首頁開在最下面
   - `VERBATIM_DEBUG_HOME_OFFLINE=1`：首頁工具列假裝離線（看紅雲）
   - `VERBATIM_DEBUG_ALBUM_SORT=name|artist|newest`、`VERBATIM_DEBUG_ALBUM_FILTER=starred`：專輯分頁的排序與篩選
   - `VERBATIM_DEBUG_ALBUM_LETTER=M`：專輯分頁載入後跳到某個字母（驗證索引跳轉與固定的段落標題）

## 已知問題、沒驗證到的

模擬器不能點按，以下只確認編譯與畫面，**行為沒有實測**：
- 工具列選單（排序／篩選、更多）的內容與勾選；長按選單、滑動動作；A–Z 索引的拖曳與觸覺回饋（跳轉本身用 `VERBATIM_DEBUG_ALBUM_LETTER` 驗證過，會正確捲到該段，段落標題會固定在導覽列下方）；下拉重新整理。
- 專輯內頁、藝人內頁捲動後導覽列標題淡入（門檻是估的：專輯頁 340 pt、藝人頁「大圖高度 − 100」）。
- List 列裡的按鈕：專輯名下的藝人連結用 `.buttonStyle(.plain)`、播放／隨機自成一列，照理不會「點整列誤觸」，沒實測。
- 最近加入的「下一頁」：demo 伺服器只有 50 張專輯，不到一頁 60，沒觸發過翻頁。
- 多碟分段「Disc N」：demo 的專輯都是單碟。Disc 段落標題是系統樣式，左邊距 16，曲目列是 20，可能差 4 pt。
- 熱門歌曲：demo 伺服器的 `getTopSongs` 回空的，區塊沒出現過（列的寫法和首頁「喜愛的歌曲」相同，那邊驗證過）。
- 藝人沒有照片時改用第一張專輯封面：demo 的藝人都有照片，沒看到過。另外 Navidrome 沒有藝人照片時，`ar-…` 封面可能回傳預設圖，而不是空的，那時不會退回專輯封面。
- 離線紅雲只用 debug 參數看過，真的斷線沒試。
- 首頁四個區塊每次都直接向伺服器要，沒有本機快取：離線時首頁只剩播放清單（`AppModel` 有快取）；四個都失敗才顯示錯誤。

## 截圖（最終版）

| 畫面 | 淺色 | 深色 |
|---|---|---|
| 首頁 | `/tmp/g1-final-home-light.png` | `/tmp/g1-final-home-dark.png` |
| 首頁（下半部＋離線紅雲） | `/tmp/g1-final-home-offline-light.png` | `/tmp/g1-home-bottom-dark.png`（較早版本，工具列圖示還是黑的） |
| 專輯（依名稱，有索引） | `/tmp/g1-final-albums-light.png` | `/tmp/g1-final-albums-dark.png`（跳到 M，段落標題固定在上緣） |
| 專輯（最近加入） | `/tmp/g1-albums-newest-light.png` | — |
| 專輯（喜愛、依藝人） | — | `/tmp/g1-albums-starred-dark.png` |
| 藝人 | `/tmp/g1-final-artists-light.png` | `/tmp/g1-final-artists-dark.png` |
| 專輯內頁（播放中，第一首反白） | `/tmp/g1-final-album-light.png` | `/tmp/g1-final-album-dark.png` |
| 藝人內頁 | `/tmp/g1-final-artist-light.png` | `/tmp/g1-final-artist-dark.png` |
