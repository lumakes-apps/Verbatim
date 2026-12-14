package com.lumakes.verbatim.ui

import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.rememberLazyGridState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.lumakes.verbatim.data.Album
import com.lumakes.verbatim.data.AlbumSort
import com.lumakes.verbatim.data.Artist
import com.lumakes.verbatim.data.ArtistDetail
import com.lumakes.verbatim.data.Indexing
import com.lumakes.verbatim.data.Library
import com.lumakes.verbatim.data.Playlist
import com.lumakes.verbatim.data.SearchResults
import com.lumakes.verbatim.data.Song
import com.lumakes.verbatim.download.DownloadStore
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.weight
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** 右上角的伺服器燈號：平常是伺服器圖示，遙控 Mac 時是遙控器，連不上時換成警告。 */
enum class ServerStatus { NAVIDROME, MAC, OFFLINE }

class ServerIndicator(val status: ServerStatus, val onClick: () -> Unit)

val LocalServerIndicator = compositionLocalOf { ServerIndicator(ServerStatus.NAVIDROME) {} }

/** 各頁共用的導覽動作（前往專輯、藝人…），由 VerbatimApp 提供。 */
class LibraryNav(
    val album: (String) -> Unit = {},
    val artist: (String) -> Unit = {},
    val playlist: (String) -> Unit = {},
    val starred: () -> Unit = {},
    val downloads: (() -> Unit)? = null,
    val settings: () -> Unit = {},
    val albumsTab: (AlbumSort) -> Unit = {},
    val playlistsTab: () -> Unit = {},
)

val LocalLibraryNav = compositionLocalOf { LibraryNav() }

@Composable
fun ServerButton() {
    val s = LocalServerIndicator.current
    when (s.status) {
        ServerStatus.NAVIDROME -> GlassIconButton(Sym.dns, "伺服器", onClick = s.onClick)
        ServerStatus.MAC -> GlassIconButton(Sym.settingsRemote, "遙控 Mac 中", onClick = s.onClick)
        ServerStatus.OFFLINE -> GlassIconButton(Sym.cloudOff, "連不上伺服器", tint = Color(0xFFE5484D), onClick = s.onClick)
    }
}

/** 從其他頁（首頁的「最近加入 ›」）要求專輯頁換成某個篩選。 */
object AlbumsRequest {
    var sort by mutableStateOf<AlbumSort?>(null)
}

// MARK: 首頁（設計稿 06）

/** 首頁各區塊之間多留的空白（加上 LazyColumn 本身的 14dp，區塊間共 36dp） */
private val SECTION_GAP = 22.dp

@Composable
fun HomeScreen(lib: Library, bottomInset: Dp) {
    val c = VerbatimTheme.colors
    val nav = LocalLibraryNav.current
    val context = LocalContext.current
    val recent by produceState<List<Album>?>(null, lib) { value = runCatching { lib.albums(AlbumSort.NEWEST, 15) }.getOrDefault(emptyList()) }
    val frequent by produceState<List<Album>?>(null, lib) {
        value = if (lib.isRemote) emptyList() else runCatching { lib.albums(AlbumSort.FREQUENT, 4) }.getOrDefault(emptyList())
    }
    val favorites by produceState<List<Song>?>(null, lib) { value = runCatching { lib.starredSongs() }.getOrDefault(emptyList()) }
    val playlists by produceState<List<Playlist>?>(null, lib) { value = runCatching { lib.playlists() }.getOrDefault(emptyList()) }
    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(top = statusBarTop(), bottom = bottomInset + 16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item {
            LargeTitle("首頁", Modifier.padding(horizontal = 20.dp)) {
                ServerButton()
                GlassIconButton(Sym.settings, "設定", onClick = nav.settings)
            }
        }
        if (recent == null) item { Loading() }
        recent?.takeIf { it.isNotEmpty() }?.let { list ->
            item(key = "recent") {
                // 第一區緊接大標題，只多留一點
                Column(Modifier.padding(top = 6.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    SectionHeader("最近加入", Modifier.padding(horizontal = 20.dp), meta = "${list.size} 張") { nav.albumsTab(AlbumSort.NEWEST) }
                    LazyRow(contentPadding = PaddingValues(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        items(list, key = { it.id }) { album ->
                            Column(Modifier.width(150.dp).quietClickable { nav.album(album.id) }, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                CoverArt(lib.coverUrl(album.coverArt, 400), Modifier.size(150.dp), corner = 12.dp)
                                Column {
                                    Text(album.name, style = VerbatimTheme.type.headline.weight(700).copy(fontSize = 14.sp), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text(album.artist.orEmpty(), style = VerbatimTheme.type.caption, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                            }
                        }
                    }
                }
            }
        }
        // 播放清單：卡片比「最近加入」小一號，兩排橫向捲動才不會長得一模一樣
        playlists?.takeIf { it.isNotEmpty() }?.let { list ->
            item(key = "playlists") {
                Column(Modifier.padding(top = SECTION_GAP), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    SectionHeader("播放清單", Modifier.padding(horizontal = 20.dp), meta = "${list.size} 個", onClick = nav.playlistsTab)
                    LazyRow(contentPadding = PaddingValues(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        items(list, key = { it.id }) { pl ->
                            Column(Modifier.width(120.dp).quietClickable { nav.playlist(pl.id) }, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                CoverArt(lib.coverUrl(pl.coverArt, 300), Modifier.size(120.dp), corner = 12.dp)
                                Column {
                                    Text(pl.name, style = VerbatimTheme.type.headline.weight(700).copy(fontSize = 14.sp), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    pl.songCount?.let { Text("$it 首", style = VerbatimTheme.type.caption, color = c.textSecondary) }
                                }
                            }
                        }
                    }
                }
            }
        }
        frequent?.takeIf { it.isNotEmpty() }?.let { list ->
            item(key = "frequent") {
                Column(Modifier.padding(start = 20.dp, end = 20.dp, top = SECTION_GAP), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    SectionHeader("最常播放") { nav.albumsTab(AlbumSort.FREQUENT) }
                    list.chunked(2).forEach { row ->
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            row.forEach { album ->
                                Row(
                                    Modifier.weight(1f).quietClickable { nav.album(album.id) }.clip(RoundedCornerShape(14.dp)).background(c.field).padding(6.dp),
                                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    CoverArt(lib.coverUrl(album.coverArt, 200), Modifier.size(52.dp), corner = 9.dp)
                                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        Text(album.name, style = VerbatimTheme.type.caption.weight(700).copy(fontSize = 13.sp), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                        album.playCount?.let { Text("$it 次", style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = c.textSecondary) }
                                    }
                                }
                            }
                            if (row.size == 1) Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }
        }
        favorites?.takeIf { it.isNotEmpty() }?.let { list ->
            item(key = "favorites") {
                Column(Modifier.padding(start = 20.dp, end = 20.dp, top = SECTION_GAP), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    SectionHeader("喜愛的歌曲", meta = "${list.size} 首", onClick = nav.starred)
                    Column {
                        list.take(5).forEachIndexed { i, song ->
                            SongRow(song, lib.coverUrl(song.coverArt, 200), height = 52.dp, trailing = false) { lib.play(context, list, i, source = "starred") }
                        }
                    }
                }
            }
        }
        if (recent?.isEmpty() == true && favorites?.isEmpty() == true) item {
            Text("媒體庫是空的。", style = VerbatimTheme.type.body, color = c.textSecondary, modifier = Modifier.padding(horizontal = 20.dp))
        }
    }
}

// MARK: 專輯（設計稿 02 / 22）

private const val PAGE_SIZE = 60

@Composable
fun AlbumsScreen(lib: Library, bottomInset: Dp) {
    val c = VerbatimTheme.colors
    val nav = LocalLibraryNav.current
    val scope = rememberCoroutineScope()
    var sort by rememberSaveable { mutableStateOf(AlbumSort.ALPHABETICAL) }
    AlbumsRequest.sort?.let { LaunchedEffect(it) { sort = it; AlbumsRequest.sort = null } }
    val albums = remember(lib, sort) { mutableStateListOf<Album>() }
    var hasMore by remember(lib, sort) { mutableStateOf(true) }
    var loading by remember(lib, sort) { mutableStateOf(false) }
    var error by remember(lib, sort) { mutableStateOf<String?>(null) }
    var sortMenu by remember { mutableStateOf(false) }
    val grid = rememberLazyGridState()

    suspend fun loadPage() {
        if (loading || !hasMore) return
        loading = true
        runCatching { lib.albums(sort, PAGE_SIZE, albums.size) }
            .onSuccess { albums += it; hasMore = sort != AlbumSort.STARRED && it.size == PAGE_SIZE; error = null }
            .onFailure { error = it.message }
        loading = false
    }

    val indexed = sort == AlbumSort.ALPHABETICAL || sort == AlbumSort.ARTIST
    fun letterOf(a: Album) = Indexing.letter(Indexing.sortKey(if (sort == AlbumSort.ARTIST) a.artist.orEmpty() else a.name))
    val currentLetter by remember(sort) {
        derivedStateOf { albums.getOrNull((grid.firstVisibleItemIndex - 1).coerceAtLeast(0))?.let(::letterOf) }
    }

    Box(Modifier.fillMaxSize().background(c.bg)) {
        LazyVerticalGrid(
            // 橫向一排放 5 張左右（設計稿 L5），直向 2 張
            columns = if (LocalWide.current) GridCells.Adaptive(130.dp) else GridCells.Fixed(2),
            state = grid,
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 16.dp),
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    LargeTitle("專輯") {
                        Box {
                            GlassIconButton(Sym.sort, "排序") { sortMenu = true }
                            DropdownMenu(sortMenu, onDismissRequest = { sortMenu = false }) {
                                listOf(AlbumSort.ALPHABETICAL to "依名稱", AlbumSort.ARTIST to "依藝人", AlbumSort.NEWEST to "最近加入").forEach { (s, label) ->
                                    DropdownMenuItem(
                                        text = { Text(label) }, onClick = { sort = s; sortMenu = false },
                                        trailingIcon = { if (sort == s) Symbol(Sym.check, 18.dp, tint = c.accent) },
                                    )
                                }
                            }
                        }
                        ServerButton()
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        FilterChip("全部", sort == AlbumSort.ALPHABETICAL || sort == AlbumSort.ARTIST) { sort = AlbumSort.ALPHABETICAL }
                        FilterChip("最近加入", sort == AlbumSort.NEWEST) { sort = AlbumSort.NEWEST }
                        FilterChip("喜愛", sort == AlbumSort.STARRED) { sort = AlbumSort.STARRED }
                        nav.downloads?.let { FilterChip("已下載", false, it) }
                    }
                    val how = when (sort) {
                        AlbumSort.ALPHABETICAL -> "依名稱排序"
                        AlbumSort.ARTIST -> "依藝人排序"
                        AlbumSort.STARRED -> "標了喜愛的專輯"
                        AlbumSort.FREQUENT -> "最常播放的在前面"
                        else -> "最近加入的在前面"
                    }
                    val count = if (!hasMore && albums.isNotEmpty()) "%,d 張專輯 · ".format(albums.size) else ""
                    Text(count + how, style = VerbatimTheme.type.caption, color = c.textTertiary)
                }
            }
            items(albums, key = { it.id }) { album -> AlbumCell(album, lib, Modifier.fillMaxWidth()) { nav.album(album.id) } }
            item(span = { GridItemSpan(maxLineSpan) }) {
                Box(Modifier.fillMaxWidth().padding(vertical = 8.dp), contentAlignment = Alignment.Center) {
                    when {
                        error != null -> TextButton(onClick = { error = null; scope.launch { loadPage() } }) { Text("載入失敗，點此重試（$error）") }
                        hasMore -> {
                            // 捲到底部、這一格出現時才載入下一頁
                            LaunchedEffect(albums.size, sort) { loadPage() }
                            CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp, color = c.accent)
                        }
                        albums.isEmpty() -> Text("沒有專輯", style = VerbatimTheme.type.body, color = c.textSecondary)
                    }
                }
            }
        }
        if (indexed && albums.size > 20) {
            AlphabetIndex(ListOf.letters, currentLetter, Modifier.align(Alignment.CenterEnd).padding(end = 2.dp)) { letter ->
                scope.launch {
                    // 還沒載入到那個字母就繼續往下載
                    var target = albums.indexOfFirst { ListOf.letters.indexOf(letterOf(it)) >= ListOf.letters.indexOf(letter) }
                    var guard = 0
                    while (target < 0 && hasMore && guard++ < 40) {
                        loadPage(); target = albums.indexOfFirst { ListOf.letters.indexOf(letterOf(it)) >= ListOf.letters.indexOf(letter) }
                    }
                    grid.scrollToItem(if (target < 0) albums.size else target + 1)
                }
            }
        }
    }
}

private object ListOf {
    val letters = listOf("#") + Indexing.letters.dropLast(1)
}

@Composable
fun AlbumCell(album: Album, lib: Library, modifier: Modifier, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    Column(modifier.quietClickable(onClick), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        CoverArt(lib.coverUrl(album.coverArt, 400), Modifier.fillMaxWidth().aspectRatio(1f), corner = 12.dp)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(album.name, style = VerbatimTheme.type.headline.weight(700), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(album.artist.orEmpty(), style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

// MARK: 藝人（設計稿 07）

@Composable
fun ArtistsScreen(lib: Library, bottomInset: Dp) {
    val c = VerbatimTheme.colors
    val nav = LocalLibraryNav.current
    val scope = rememberCoroutineScope()
    var reload by remember { mutableIntStateOf(0) }
    val result by produceState<Result<List<Artist>>?>(null, lib, reload) { value = runCatching { lib.artists() } }
    var filter by rememberSaveable { mutableStateOf("") }
    var byCount by rememberSaveable { mutableStateOf(false) }
    var sortMenu by remember { mutableStateOf(false) }
    val list = rememberLazyListState()
    val artists = result?.getOrNull()
    val sections = remember(artists, filter, byCount) {
        val shown = artists.orEmpty().filter { filter.isBlank() || it.name.contains(filter.trim(), ignoreCase = true) }
        if (byCount) listOf("" to shown.sortedByDescending { it.albumCount ?: 0 }) else Indexing.grouped(shown) { it.name }
    }
    // 每個字母標題在列表裡的位置（前面有 2 個固定項目：頁首、搜尋框）
    val headerIndex = remember(sections) {
        var i = 2
        sections.associate { (letter, items) -> (letter to i).also { i += items.size + 1 } }
    }
    val currentLetter by remember(headerIndex) {
        derivedStateOf { headerIndex.entries.lastOrNull { it.value <= list.firstVisibleItemIndex }?.key }
    }
    Box(Modifier.fillMaxSize().background(c.bg)) {
        LazyColumn(
            Modifier.fillMaxSize(),
            state = list,
            contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 16.dp),
        ) {
            item {
                LargeTitle("藝人") {
                    Box {
                        GlassIconButton(Sym.sort, "排序") { sortMenu = true }
                        DropdownMenu(sortMenu, onDismissRequest = { sortMenu = false }) {
                            listOf(false to "依名稱", true to "依專輯數").forEach { (v, label) ->
                                DropdownMenuItem(text = { Text(label) }, onClick = { byCount = v; sortMenu = false },
                                    trailingIcon = { if (byCount == v) Symbol(Sym.check, 18.dp, tint = c.accent) })
                            }
                        }
                    }
                }
            }
            item {
                SearchField(filter, { filter = it }, "搜尋 ${artists?.size ?: ""} 位藝人", Modifier.padding(top = 12.dp, bottom = 4.dp))
            }
            when {
                result == null -> item { Loading() }
                artists == null -> item { LoadError(result?.exceptionOrNull()?.message) { reload++ } }
                else -> sections.forEach { (letter, group) ->
                    item(key = "h-$letter") {
                        if (letter.isNotEmpty()) Text(letter, style = VerbatimTheme.type.caption.weight(700).copy(fontSize = 13.sp), color = c.textTertiary,
                            modifier = Modifier.padding(top = 10.dp, bottom = 4.dp))
                    }
                    itemsIndexed(group, key = { _, a -> a.id }) { i, a ->
                        Column {
                            Row(
                                Modifier.fillMaxWidth().height(64.dp).quietClickable { nav.artist(a.id) },
                                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp),
                            ) {
                                CoverArt(lib.coverUrl(a.coverArt, 200), Modifier.size(48.dp), corner = 24.dp)
                                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(a.name, style = VerbatimTheme.type.headline.copy(fontSize = 16.sp), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    a.albumCount?.let { Text("$it 張專輯", style = VerbatimTheme.type.caption, color = c.textSecondary) }
                                }
                                Symbol(Sym.chevronRight, 20.dp, tint = c.textTertiary)
                            }
                            if (i < group.lastIndex) Divider(Modifier.padding(start = 62.dp))
                        }
                    }
                }
            }
        }
        if (!byCount && filter.isBlank() && (artists?.size ?: 0) > 20) {
            AlphabetIndex(Indexing.letters, currentLetter, Modifier.align(Alignment.CenterEnd).padding(end = 2.dp)) { letter ->
                val target = headerIndex[letter] ?: headerIndex.entries.firstOrNull { Indexing.letters.indexOf(it.key) > Indexing.letters.indexOf(letter) }?.value
                target?.let { scope.launch { list.scrollToItem(it) } }
            }
        }
    }
}

/** 搜尋框（40 高、field 底、圓角 12），藝人頁用來篩選。 */
@Composable
fun SearchField(value: String, onChange: (String) -> Unit, placeholder: String, modifier: Modifier = Modifier) {
    val c = VerbatimTheme.colors
    Row(
        modifier.fillMaxWidth().height(40.dp).clip(RoundedCornerShape(12.dp)).background(c.field).padding(horizontal = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Symbol(Sym.search, 20.dp, tint = c.textTertiary)
        Box(Modifier.weight(1f)) {
            if (value.isEmpty()) Text(placeholder, style = VerbatimTheme.type.body, color = c.textTertiary, maxLines = 1)
            BasicTextField(value, onChange, singleLine = true, textStyle = VerbatimTheme.type.body.copy(color = c.textPrimary),
                cursorBrush = SolidColor(c.accent), modifier = Modifier.fillMaxWidth())
        }
        if (value.isNotEmpty()) Box(Modifier.quietClickable { onChange("") }) { Symbol(Sym.cancel, 18.dp, tint = c.textTertiary, filled = true) }
    }
}

// MARK: 藝人內頁（設計稿 10）

@Composable
fun ArtistScreen(artistId: String, lib: Library, playing: PlayerUiState, bottomInset: Dp, onBack: () -> Unit) {
    val c = VerbatimTheme.colors
    val nav = LocalLibraryNav.current
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var reload by remember { mutableIntStateOf(0) }
    val result by produceState<Result<ArtistDetail>?>(null, artistId, reload) { value = runCatching { lib.artist(artistId) } }
    val detail = result?.getOrNull()
    val top by produceState<List<Song>>(emptyList(), detail) { detail?.let { value = lib.topSongs(it.artist) } }
    fun playAll(shuffle: Boolean) = scope.launch {
        val d = detail ?: return@launch
        val songs = d.albums.flatMap { runCatching { lib.album(it.id).songs }.getOrDefault(emptyList()) }
        if (songs.isNotEmpty()) lib.play(context, songs, if (shuffle) songs.indices.random() else 0, shuffle, "artist:$artistId")
    }
    if (LocalWide.current) {
        // 橫向：跟專輯內頁同一套。左欄藝人照片＋統計＋播放鈕，右欄頂端是名字，下面熱門歌曲和專輯
        Row(Modifier.fillMaxSize().background(c.bg).padding(end = 24.dp), horizontalArrangement = Arrangement.spacedBy(28.dp)) {
            Column(
                Modifier.width(WIDE_COVER).fillMaxHeight().verticalScroll(rememberScrollState()).padding(top = statusBarTop() + 12.dp, bottom = 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                CoverArt(lib.coverUrl(detail?.artist?.coverArt ?: detail?.albums?.firstOrNull()?.coverArt, 600), Modifier.size(WIDE_COVER), corner = 16.dp, elevation = 16.dp)
                detail?.let { d ->
                    val songs = d.albums.sumOf { it.songCount ?: 0 }
                    Text(listOfNotNull("${d.albums.size} 張專輯", songs.takeIf { it > 0 }?.let { "$it 首" }, d.albums.firstNotNullOfOrNull { it.genre })
                        .joinToString(" · "), style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = c.textSecondary)
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        PlayButton("播放", Sym.playArrow, Modifier.weight(1f), primary = true, height = 46.dp) { playAll(false) }
                        PlayButton("隨機", Sym.shuffle, Modifier.weight(1f), height = 46.dp) { playAll(true) }
                    }
                }
            }
            Column(Modifier.weight(1f).fillMaxHeight()) {
                WideTitleBar(detail?.artist?.name.orEmpty(), onBack)
                when {
                    result == null -> Loading()
                    detail == null -> LoadError(result?.exceptionOrNull()?.message) { reload++ }
                    else -> LazyColumn(Modifier.weight(1f), contentPadding = PaddingValues(bottom = bottomInset + 16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                        if (top.isNotEmpty()) item {
                            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                SectionHeader("熱門歌曲")
                                top.forEachIndexed { i, song ->
                                    SongRow(song, lib.coverUrl(song.coverArt, 200), current = playing.item?.mediaId == song.id, subtitle = song.album) {
                                        lib.play(context, top, i, source = "artist:$artistId")
                                    }
                                }
                            }
                        }
                        item {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                SectionHeader("專輯", meta = "${detail.albums.size} 張")
                                LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                                    items(detail.albums.sortedByDescending { it.year ?: 0 }, key = { it.id }) { album ->
                                        Column(Modifier.width(140.dp).quietClickable { nav.album(album.id) }, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                            CoverArt(lib.coverUrl(album.coverArt, 400), Modifier.size(140.dp), corner = 12.dp)
                                            Text(album.name, style = VerbatimTheme.type.caption.weight(700).copy(fontSize = 13.sp), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            album.year?.takeIf { it > 0 }?.let { Text("$it", style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = c.textSecondary) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return
    }
    LazyColumn(Modifier.fillMaxSize().background(c.bg), contentPadding = PaddingValues(bottom = bottomInset + 16.dp)) {
        item {
            Box(Modifier.fillMaxWidth().height(380.dp)) {
                CoverArt(lib.coverUrl(detail?.artist?.coverArt ?: detail?.albums?.firstOrNull()?.coverArt, 1000), Modifier.fillMaxSize(), corner = 0.dp)
                Box(Modifier.fillMaxSize().background(Brush.verticalGradient(0f to c.bg.copy(alpha = 0.35f), 0.25f to Color.Transparent, 0.55f to Color.Transparent, 1f to c.bg)))
                Row(Modifier.fillMaxWidth().padding(top = statusBarTop() + 4.dp, start = 20.dp, end = 20.dp)) {
                    GlassIconButton(Sym.arrowBackIosNew, "返回", onClick = onBack)
                    Spacer(Modifier.weight(1f))
                }
                detail?.let { d ->
                    Column(Modifier.align(Alignment.BottomStart).padding(horizontal = 20.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(d.artist.name, style = VerbatimTheme.type.largeTitle.copy(fontSize = 36.sp, lineHeight = 44.sp), color = c.textPrimary, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        val songs = d.albums.sumOf { it.songCount ?: 0 }
                        Text(listOfNotNull("${d.albums.size} 張專輯", songs.takeIf { it > 0 }?.let { "$it 首" }, d.albums.firstNotNullOfOrNull { it.genre })
                            .joinToString(" · "), style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = c.textSecondary)
                    }
                }
            }
        }
        when {
            result == null -> item { Loading() }
            detail == null -> item { Box(Modifier.padding(horizontal = 20.dp)) { LoadError(result?.exceptionOrNull()?.message) { reload++ } } }
            else -> {
                item {
                    Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 4.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        PlayButton("播放", Sym.playArrow, Modifier.weight(1f), primary = true, height = 46.dp) { playAll(false) }
                        PlayButton("隨機", Sym.shuffle, Modifier.weight(1f), height = 46.dp) { playAll(true) }
                    }
                }
                if (top.isNotEmpty()) item {
                    Column(Modifier.padding(start = 20.dp, end = 20.dp, top = 16.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        SectionHeader("熱門歌曲")
                        top.forEachIndexed { i, song ->
                            SongRow(song, lib.coverUrl(song.coverArt, 200), current = playing.item?.mediaId == song.id, subtitle = song.album) {
                                lib.play(context, top, i, source = "artist:$artistId")
                            }
                        }
                    }
                }
                item {
                    Column(Modifier.padding(top = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        SectionHeader("專輯", Modifier.padding(horizontal = 20.dp), meta = "${detail.albums.size} 張")
                        LazyRow(contentPadding = PaddingValues(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            items(detail.albums.sortedByDescending { it.year ?: 0 }, key = { it.id }) { album ->
                                Column(Modifier.width(140.dp).quietClickable { nav.album(album.id) }, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    CoverArt(lib.coverUrl(album.coverArt, 400), Modifier.size(140.dp), corner = 12.dp)
                                    Text(album.name, style = VerbatimTheme.type.caption.weight(700).copy(fontSize = 13.sp), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    album.year?.takeIf { it > 0 }?.let { Text("$it", style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = c.textSecondary) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: 播放清單（設計稿 08）

@Composable
fun PlaylistsScreen(lib: Library, bottomInset: Dp) {
    val c = VerbatimTheme.colors
    val nav = LocalLibraryNav.current
    val scope = rememberCoroutineScope()
    var reload by remember { mutableIntStateOf(0) }
    val result by produceState<Result<List<Playlist>>?>(null, lib, reload) { value = runCatching { lib.playlists().sortedBy { it.name.lowercase() } } }
    val favorites by produceState<List<Song>?>(null, lib) { value = runCatching { lib.starredSongs() }.getOrNull() }
    val downloads by DownloadStore.downloads.collectAsStateWithLifecycle()
    var creating by remember { mutableStateOf(false) }
    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop(), bottom = bottomInset + 16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item {
            LargeTitle("播放清單") {
                if (lib.canCreatePlaylist) GlassIconButton(Sym.add, "新增播放清單", size = 24.dp) { creating = true }
            }
        }
        item {
            Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                PinnedCard(Sym.favorite, "喜愛", favorites?.let { "${it.size} 首" } ?: "", Modifier.weight(1f), onClick = nav.starred)
                nav.downloads?.let { open ->
                    PinnedCard(Sym.downloadDone, "已下載", "${downloads.values.count { it.completed }} 首", Modifier.weight(1f), onClick = open)
                }
            }
        }
        item {
            Row(Modifier.padding(top = 6.dp)) { SectionHeader("所有播放清單", meta = "依名稱") }
        }
        val playlists = result?.getOrNull()
        when {
            result == null -> item { Loading() }
            playlists == null -> item { LoadError(result?.exceptionOrNull()?.message) { reload++ } }
            playlists.isEmpty() -> item { Text("伺服器上還沒有播放清單。", style = VerbatimTheme.type.body, color = c.textSecondary) }
            else -> item {
                Column {
                    playlists.forEach { p ->
                        Row(
                            Modifier.fillMaxWidth().height(72.dp).quietClickable { nav.playlist(p.id) },
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp),
                        ) {
                            CoverArt(lib.coverUrl(p.coverArt, 200), Modifier.size(56.dp), corner = 10.dp)
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                                Text(p.name, style = VerbatimTheme.type.headline.copy(fontSize = 16.sp), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                Text(
                                    listOfNotNull(p.songCount?.let { "$it 首" }, p.durationSec?.let { formatLongDuration(it) }).joinToString(" · "),
                                    style = VerbatimTheme.type.caption, color = c.textSecondary,
                                )
                            }
                            Symbol(Sym.chevronRight, 20.dp, tint = c.textTertiary)
                        }
                    }
                }
            }
        }
    }
    if (creating) {
        var name by remember { mutableStateOf("") }
        AlertDialog(
            onDismissRequest = { creating = false },
            title = { Text("新增播放清單") },
            text = { SearchField(name, { name = it }, "名稱") },
            confirmButton = {
                TextButton(enabled = name.isNotBlank(), onClick = {
                    creating = false
                    scope.launch { runCatching { lib.createPlaylist(name.trim()) }; reload++ }
                }) { Text("新增") }
            },
            dismissButton = { TextButton(onClick = { creating = false }) { Text("取消") } },
        )
    }
}

@Composable
private fun PinnedCard(icon: String, title: String, meta: String, modifier: Modifier, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    Column(
        modifier.fillMaxHeight().quietClickable(onClick).clip(RoundedCornerShape(18.dp)).background(c.field).padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Box(Modifier.size(40.dp).clip(RoundedCornerShape(12.dp)).background(c.primaryFill), contentAlignment = Alignment.Center) {
            Symbol(icon, 22.dp, tint = c.onPrimary)
        }
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = VerbatimTheme.type.headline.weight(700).copy(fontSize = 16.sp), color = c.textPrimary)
            Text(meta, style = VerbatimTheme.type.caption, color = c.textSecondary)
        }
    }
}

// MARK: 搜尋（設計稿 09）

private enum class Scope(val label: String) { ALL("全部"), SONGS("歌曲"), ALBUMS("專輯"), ARTISTS("藝人"), PLAYLISTS("播放清單") }

@Composable
fun SearchScreen(lib: Library, bottomInset: Dp, onCancel: () -> Unit) {
    val c = VerbatimTheme.colors
    val nav = LocalLibraryNav.current
    val context = LocalContext.current
    var query by rememberSaveable { mutableStateOf("") }
    var scope by rememberSaveable { mutableStateOf(Scope.ALL) }
    var results by remember { mutableStateOf<SearchResults?>(null) }
    var playlists by remember { mutableStateOf<List<Playlist>>(emptyList()) }
    var message by remember { mutableStateOf<String?>(null) }
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = remember { FocusRequester() }
    val allPlaylists by produceState<List<Playlist>>(emptyList(), lib) { value = runCatching { lib.playlists() }.getOrDefault(emptyList()) }

    // 打字停 0.35 秒就搜尋
    LaunchedEffect(query, lib) {
        val q = query.trim()
        if (q.isEmpty()) { results = null; message = null; return@LaunchedEffect }
        delay(350)
        runCatching { lib.search(q) }
            .onSuccess { results = it; message = null }
            .onFailure { message = "搜尋失敗：${it.message}" }
        playlists = allPlaylists.filter { it.name.contains(q, ignoreCase = true) }
    }
    LaunchedEffect(Unit) { if (query.isEmpty()) focus.requestFocus() }
    DisposableEffect(Unit) { onDispose { focusManager.clearFocus() } }

    val r = results
    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = statusBarTop() + 8.dp, bottom = bottomInset + 16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(
                    Modifier.weight(1f).height(44.dp).glass(null, RoundedCornerShape(22.dp), shadow = 0.dp)
                        .border(1.5.dp, c.accent, RoundedCornerShape(22.dp)).padding(horizontal = 14.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Symbol(Sym.search, 20.dp, tint = c.textSecondary)
                    Box(Modifier.weight(1f)) {
                        if (query.isEmpty()) Text("歌曲、專輯、藝人", style = VerbatimTheme.type.body.copy(fontSize = 16.sp), color = c.textTertiary)
                        BasicTextField(
                            query, { query = it }, singleLine = true, textStyle = VerbatimTheme.type.body.copy(fontSize = 16.sp, color = c.textPrimary),
                            cursorBrush = SolidColor(c.accent), modifier = Modifier.fillMaxWidth().focusRequester(focus),
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                            keyboardActions = KeyboardActions(onSearch = { keyboard?.hide(); focusManager.clearFocus(force = true) }),
                        )
                    }
                    if (query.isNotEmpty()) Box(Modifier.quietClickable { query = "" }) { Symbol(Sym.cancel, 18.dp, tint = c.textTertiary, filled = true) }
                }
                Text("取消", style = VerbatimTheme.type.headline, color = c.accent, modifier = Modifier.quietClickable {
                    query = ""; keyboard?.hide(); focusManager.clearFocus(force = true); onCancel()
                })
            }
        }
        item {
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(10.dp)).background(c.field).padding(3.dp)) {
                Scope.entries.forEach { s ->
                    val on = s == scope
                    Box(
                        Modifier.weight(1f).height(30.dp).clip(RoundedCornerShape(8.dp)).background(if (on) c.surface else Color.Transparent)
                            .quietClickable { scope = s },
                        contentAlignment = Alignment.Center,
                    ) { Text(s.label, style = VerbatimTheme.type.caption.weight(if (on) 700 else 500).copy(fontSize = 13.sp), color = if (on) c.textPrimary else c.textSecondary, maxLines = 1) }
                }
            }
        }
        message?.let { item { Text(it, style = VerbatimTheme.type.caption, color = c.textSecondary) } }
        if (r != null && r.isEmpty && playlists.isEmpty()) item { Text("找不到「${query.trim()}」", style = VerbatimTheme.type.body, color = c.textSecondary) }
        if (r != null) {
            val best = r.songs.firstOrNull()
            if (scope == Scope.ALL && best != null) item {
                Row(
                    Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(c.field).padding(14.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    CoverArt(lib.coverUrl(best.coverArt, 300), Modifier.size(72.dp), corner = 12.dp)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                        Text("最佳結果 · 歌曲", style = VerbatimTheme.type.caption.weight(600).copy(fontSize = 11.sp), color = c.textTertiary)
                        Text(best.title, style = VerbatimTheme.type.title.copy(fontSize = 19.sp, letterSpacing = 0.sp), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(listOfNotNull(best.artist, best.album).joinToString(" · "), style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    Box(Modifier.size(44.dp).quietClickable { lib.play(context, r.songs, 0, source = "search:${query.trim()}") }.clip(CircleShape).background(c.primaryFill), contentAlignment = Alignment.Center) {
                        Symbol(Sym.playArrow, 24.dp, tint = c.onPrimary, weight = 400, filled = true)
                    }
                }
            }
            val songs = if (scope == Scope.ALL) r.songs.drop(1).take(5) else r.songs
            if ((scope == Scope.ALL || scope == Scope.SONGS) && songs.isNotEmpty()) item {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    SectionHeader("歌曲", size = 18)
                    songs.forEach { song ->
                        SongRow(song, lib.coverUrl(song.coverArt, 200), height = 58.dp) {
                            lib.play(context, r.songs, r.songs.indexOf(song), source = "search:${query.trim()}")
                        }
                    }
                }
            }
            if ((scope == Scope.ALL || scope == Scope.ALBUMS) && r.albums.isNotEmpty()) item {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    SectionHeader("專輯", size = 18)
                    (if (scope == Scope.ALL) r.albums.take(3) else r.albums).chunked(3).forEach { row ->
                        Row(Modifier.padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            row.forEach { a ->
                                Column(Modifier.weight(1f).quietClickable { nav.album(a.id) }, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    CoverArt(lib.coverUrl(a.coverArt, 300), Modifier.fillMaxWidth().aspectRatio(1f), corner = 10.dp)
                                    Text(a.name, style = VerbatimTheme.type.caption.weight(700).copy(fontSize = 13.sp), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    Text(a.artist.orEmpty(), style = VerbatimTheme.type.caption.copy(fontSize = 11.sp), color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                }
                            }
                            repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
                        }
                    }
                }
            }
            if ((scope == Scope.ALL || scope == Scope.ARTISTS) && r.artists.isNotEmpty()) item {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    SectionHeader("藝人", size = 18)
                    (if (scope == Scope.ALL) r.artists.take(3) else r.artists).forEach { a ->
                        Row(
                            Modifier.fillMaxWidth().height(58.dp).quietClickable { nav.artist(a.id) },
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            CoverArt(lib.coverUrl(a.coverArt, 200), Modifier.size(44.dp), corner = 22.dp)
                            Text(a.name, style = VerbatimTheme.type.headline, color = c.textPrimary, modifier = Modifier.weight(1f), maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Symbol(Sym.chevronRight, 20.dp, tint = c.textTertiary)
                        }
                    }
                }
            }
            if ((scope == Scope.ALL || scope == Scope.PLAYLISTS) && playlists.isNotEmpty()) item {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    SectionHeader("播放清單", size = 18)
                    playlists.forEach { p ->
                        Row(
                            Modifier.fillMaxWidth().height(58.dp).quietClickable { nav.playlist(p.id) },
                            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            CoverArt(lib.coverUrl(p.coverArt, 200), Modifier.size(44.dp), corner = 8.dp)
                            Column(Modifier.weight(1f)) {
                                Text(p.name, style = VerbatimTheme.type.headline, color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                p.songCount?.let { Text("$it 首", style = VerbatimTheme.type.caption, color = c.textSecondary) }
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: 共用

/**
 * 歌曲列（設計稿 Song Row）：封面 44 r8、標題 15 / 600、副標 12、右邊規格（等寬 11）＋更多。
 * [subtitle] 預設是藝人；[trailing] 關掉時不顯示「更多」。
 */
@Composable
fun SongRow(
    song: Song, cover: String?, current: Boolean = false, height: Dp = 56.dp, subtitle: String? = song.artist,
    trailing: Boolean = true, onClick: () -> Unit,
) {
    val c = VerbatimTheme.colors
    val nav = LocalLibraryNav.current
    var menu by remember { mutableStateOf(false) }
    Row(
        Modifier.fillMaxWidth().height(height).quietClickable(onClick),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        CoverArt(cover, Modifier.size(44.dp), corner = 8.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(song.title, style = VerbatimTheme.type.headline, color = if (current) c.accent else c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            subtitle?.let { Text(it, style = VerbatimTheme.type.caption, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis) }
        }
        song.formatLabel?.let { Text(it, style = VerbatimTheme.mono, color = c.textTertiary, maxLines = 1) }
        if (trailing && song.albumId != null) Box {
            Box(Modifier.quietClickable { menu = true }) { Symbol(Sym.moreHoriz, 20.dp, tint = c.textTertiary, contentDescription = "更多") }
            DropdownMenu(menu, onDismissRequest = { menu = false }) {
                DropdownMenuItem(text = { Text("前往專輯") }, leadingIcon = { Symbol(Sym.album, 20.dp) }, onClick = { menu = false; nav.album(song.albumId) })
            }
        }
    }
}

@Composable
fun Loading() {
    Box(Modifier.fillMaxWidth().padding(top = 40.dp), contentAlignment = Alignment.Center) {
        CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 2.dp, color = VerbatimTheme.colors.accent)
    }
}

@Composable
fun LoadError(message: String?, onRetry: () -> Unit) {
    Column(Modifier.padding(top = 16.dp)) {
        Text("載入失敗：$message", style = VerbatimTheme.type.caption, color = VerbatimTheme.colors.textSecondary)
        TextButton(onClick = onRetry) { Text("重試", color = VerbatimTheme.colors.accent) }
    }
}
