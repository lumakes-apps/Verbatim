package com.lumakes.verbatim.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.Dns
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.SettingsRemote
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.Shuffle
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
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
import com.lumakes.verbatim.data.Album
import com.lumakes.verbatim.data.AlbumSort
import com.lumakes.verbatim.data.Artist
import com.lumakes.verbatim.data.ArtistDetail
import com.lumakes.verbatim.data.Library
import com.lumakes.verbatim.data.Playlist
import com.lumakes.verbatim.data.Song
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.weight
import kotlinx.coroutines.launch

/** 右上角的伺服器燈號：平常是伺服器圖示，遙控 Mac 時是遙控器，連不上時換成警告。 */
enum class ServerStatus { NAVIDROME, MAC, OFFLINE }

class ServerIndicator(val status: ServerStatus, val onClick: () -> Unit)

val LocalServerIndicator = compositionLocalOf { ServerIndicator(ServerStatus.NAVIDROME) {} }

@Composable
fun ServerButton() {
    val s = LocalServerIndicator.current
    when (s.status) {
        ServerStatus.NAVIDROME -> GlassIconButton(Icons.Outlined.Dns, "伺服器與設定", onClick = s.onClick)
        ServerStatus.MAC -> GlassIconButton(Icons.Outlined.SettingsRemote, "遙控 Mac 中", onClick = s.onClick)
        ServerStatus.OFFLINE -> GlassIconButton(Icons.Outlined.CloudOff, "連不上伺服器", tint = Color(0xFFE5484D), onClick = s.onClick)
    }
}

@Composable
private fun topPadding(): Dp = WindowInsets.statusBars.asPaddingValues().calculateTopPadding()

// MARK: 首頁

@Composable
fun HomeScreen(lib: Library, bottomInset: Dp, onAlbum: (String) -> Unit) {
    val c = VerbatimTheme.colors
    val shelves = if (lib.isRemote) listOf("最近加入" to AlbumSort.NEWEST, "喜愛" to AlbumSort.STARRED)
    else listOf("最近播放" to AlbumSort.RECENT, "最近加入" to AlbumSort.NEWEST, "常聽" to AlbumSort.FREQUENT, "喜愛" to AlbumSort.STARRED)
    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(top = topPadding(), bottom = bottomInset + 16.dp),
        verticalArrangement = Arrangement.spacedBy(26.dp),
    ) {
        item { LargeTitle("首頁", Modifier.padding(horizontal = 20.dp)) { ServerButton() } }
        items(shelves, key = { it.first }) { (title, sort) -> Shelf(lib, title, sort, onAlbum) }
    }
}

@Composable
private fun Shelf(lib: Library, title: String, sort: AlbumSort, onAlbum: (String) -> Unit) {
    val c = VerbatimTheme.colors
    val albums by produceState<List<Album>?>(null, lib, sort) { value = runCatching { lib.albums(sort, 15) }.getOrDefault(emptyList()) }
    val list = albums ?: return
    if (list.isEmpty()) return
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(title, style = VerbatimTheme.type.sectionTitle.weight(700), color = c.textPrimary, modifier = Modifier.padding(horizontal = 20.dp))
        LazyRow(contentPadding = PaddingValues(horizontal = 20.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
            items(list, key = { it.id }) { album -> AlbumCell(album, lib, Modifier.width(150.dp)) { onAlbum(album.id) } }
        }
    }
}

// MARK: 專輯

private const val PAGE_SIZE = 60

@Composable
fun AlbumsScreen(lib: Library, bottomInset: Dp, onAlbum: (String) -> Unit, onDownloads: (() -> Unit)?) {
    val c = VerbatimTheme.colors
    val scope = rememberCoroutineScope()
    var sort by rememberSaveable { mutableStateOf(AlbumSort.ALPHABETICAL) }
    val albums = remember(lib, sort) { mutableStateListOf<Album>() }
    var hasMore by remember(lib, sort) { mutableStateOf(true) }
    var loading by remember(lib, sort) { mutableStateOf(false) }
    var error by remember(lib, sort) { mutableStateOf<String?>(null) }

    fun loadMore() {
        if (loading || !hasMore) return
        loading = true
        scope.launch {
            runCatching { lib.albums(sort, PAGE_SIZE, albums.size) }
                .onSuccess { albums += it; hasMore = sort != AlbumSort.STARRED && it.size == PAGE_SIZE; error = null }
                .onFailure { error = it.message }
            loading = false
        }
    }

    LazyVerticalGrid(
        columns = GridCells.Fixed(2),
        modifier = Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = topPadding(), bottom = bottomInset + 16.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        item(span = { GridItemSpan(maxLineSpan) }) {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                LargeTitle("專輯") { ServerButton() }
                LazyRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    item { FilterChip("全部", sort == AlbumSort.ALPHABETICAL) { sort = AlbumSort.ALPHABETICAL } }
                    item { FilterChip("最近加入", sort == AlbumSort.NEWEST) { sort = AlbumSort.NEWEST } }
                    item { FilterChip("喜愛", sort == AlbumSort.STARRED) { sort = AlbumSort.STARRED } }
                    if (onDownloads != null) item { FilterChip("已下載", false, onDownloads) }
                }
                if (albums.isNotEmpty()) {
                    val label = when (sort) {
                        AlbumSort.ALPHABETICAL -> "依名稱排序"
                        AlbumSort.STARRED -> "標了喜愛的專輯"
                        else -> "最近加入的在前面"
                    }
                    Text(label, style = VerbatimTheme.type.caption, color = c.textTertiary)
                }
            }
        }
        items(albums, key = { it.id }) { album -> AlbumCell(album, lib, Modifier.fillMaxWidth()) { onAlbum(album.id) } }
        item(span = { GridItemSpan(maxLineSpan) }) {
            Box(Modifier.fillMaxWidth().padding(vertical = 8.dp), contentAlignment = Alignment.Center) {
                when {
                    error != null -> TextButton(onClick = { error = null; loadMore() }) { Text("載入失敗，點此重試（$error）") }
                    hasMore -> {
                        // 捲到底部、這一格出現時才載入下一頁
                        LaunchedEffect(albums.size, sort) { loadMore() }
                        CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                    }
                    albums.isEmpty() -> Text("沒有專輯", style = VerbatimTheme.type.body, color = c.textSecondary)
                }
            }
        }
    }
}

@Composable
fun AlbumCell(album: Album, lib: Library, modifier: Modifier, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    Column(modifier.quietClickable(onClick), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        CoverArt(lib.coverUrl(album.coverArt, 400), Modifier.fillMaxWidth().aspectRatio(1f), corner = 16.dp)
        Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(album.name, style = VerbatimTheme.type.headline.weight(700), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(album.artist.orEmpty(), style = VerbatimTheme.type.caption.copy(fontSize = 13.sp), color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

// MARK: 藝人

@Composable
fun ArtistsScreen(lib: Library, bottomInset: Dp, onArtist: (String) -> Unit) {
    val c = VerbatimTheme.colors
    var reload by remember { mutableIntStateOf(0) }
    val result by produceState<Result<List<Artist>>?>(null, lib, reload) { value = runCatching { lib.artists() } }
    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = topPadding(), bottom = bottomInset + 16.dp),
    ) {
        item { LargeTitle("藝人") { ServerButton() } }
        val artists = result?.getOrNull()
        when {
            result == null -> item { Loading() }
            artists == null -> item { LoadError(result?.exceptionOrNull()?.message) { reload++ } }
            else -> itemsIndexed(artists, key = { _, a -> a.id }) { i, a ->
                Row(
                    Modifier.fillMaxWidth().height(68.dp).quietClickable { onArtist(a.id) },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    CoverArt(lib.coverUrl(a.coverArt, 200), Modifier.size(52.dp), corner = 26.dp)
                    Column(Modifier.weight(1f)) {
                        Text(a.name, style = VerbatimTheme.type.headline.weight(600), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        a.albumCount?.let { Text("$it 張專輯", style = VerbatimTheme.type.caption, color = c.textSecondary) }
                    }
                    Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = c.textTertiary)
                }
                if (i < artists.lastIndex) HorizontalDivider(color = c.separator, modifier = Modifier.padding(start = 66.dp))
            }
        }
    }
}

@Composable
fun ArtistScreen(artistId: String, lib: Library, bottomInset: Dp, onAlbum: (String) -> Unit, onBack: () -> Unit) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var reload by remember { mutableIntStateOf(0) }
    val result by produceState<Result<ArtistDetail>?>(null, artistId, reload) { value = runCatching { lib.artist(artistId) } }
    val detail = result?.getOrNull()
    LazyVerticalGrid(
        columns = GridCells.Fixed(2),
        modifier = Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = topPadding(), bottom = bottomInset + 16.dp),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        item(span = { GridItemSpan(maxLineSpan) }) { SubpageBar(onBack = onBack) }
        when {
            result == null -> item(span = { GridItemSpan(maxLineSpan) }) { Loading() }
            detail == null -> item(span = { GridItemSpan(maxLineSpan) }) { LoadError(result?.exceptionOrNull()?.message) { reload++ } }
            else -> {
                item(span = { GridItemSpan(maxLineSpan) }) {
                    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        CoverArt(lib.coverUrl(detail.artist.coverArt ?: detail.albums.firstOrNull()?.coverArt, 600), Modifier.size(180.dp), corner = 90.dp, elevation = 16.dp)
                        Text(detail.artist.name, style = VerbatimTheme.type.title, color = c.textPrimary)
                        Text("${detail.albums.size} 張專輯", style = VerbatimTheme.type.caption, color = c.textSecondary)
                        Row(Modifier.fillMaxWidth().padding(top = 6.dp), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            fun playAll(shuffle: Boolean) = scope.launch {
                                val songs = detail.albums.flatMap { runCatching { lib.album(it.id).songs }.getOrDefault(emptyList()) }
                                if (songs.isNotEmpty()) lib.play(context, songs, if (shuffle) songs.indices.random() else 0, shuffle, "artist:$artistId")
                            }
                            PlayButton("播放", Icons.Rounded.PlayArrow, Modifier.weight(1f), primary = true) { playAll(false) }
                            PlayButton("隨機播放", Icons.Rounded.Shuffle, Modifier.weight(1f)) { playAll(true) }
                        }
                    }
                }
                items(detail.albums, key = { it.id }) { album -> AlbumCell(album, lib, Modifier.fillMaxWidth()) { onAlbum(album.id) } }
            }
        }
    }
}

// MARK: 播放清單

@Composable
fun PlaylistsScreen(lib: Library, bottomInset: Dp, onPlaylist: (String) -> Unit) {
    val c = VerbatimTheme.colors
    var reload by remember { mutableIntStateOf(0) }
    val result by produceState<Result<List<Playlist>>?>(null, lib, reload) { value = runCatching { lib.playlists() } }
    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = topPadding(), bottom = bottomInset + 16.dp),
    ) {
        item { LargeTitle("播放清單") { ServerButton() } }
        val playlists = result?.getOrNull()
        when {
            result == null -> item { Loading() }
            playlists == null -> item { LoadError(result?.exceptionOrNull()?.message) { reload++ } }
            playlists.isEmpty() -> item { Text("伺服器上還沒有播放清單。", style = VerbatimTheme.type.body, color = c.textSecondary) }
            else -> itemsIndexed(playlists, key = { _, p -> p.id }) { i, p ->
                Row(
                    Modifier.fillMaxWidth().height(80.dp).quietClickable { onPlaylist(p.id) },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    CoverArt(lib.coverUrl(p.coverArt, 200), Modifier.size(62.dp), corner = 12.dp)
                    Column(Modifier.weight(1f)) {
                        Text(p.name, style = VerbatimTheme.type.headline.weight(600), color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(
                            listOfNotNull(p.songCount?.let { "$it 首" }, p.durationSec?.let { formatLongDuration(it) }).joinToString(" · "),
                            style = VerbatimTheme.type.caption, color = c.textSecondary,
                        )
                    }
                    Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = c.textTertiary)
                }
                if (i < playlists.lastIndex) HorizontalDivider(color = c.separator, modifier = Modifier.padding(start = 76.dp))
            }
        }
    }
}

// MARK: 搜尋

@Composable
fun SearchScreen(lib: Library, bottomInset: Dp) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var query by rememberSaveable { mutableStateOf("") }
    var songs by remember { mutableStateOf<List<Song>>(emptyList()) }
    var message by remember { mutableStateOf<String?>(null) }
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current

    fun search() {
        if (query.isBlank()) return
        // 送出後收起鍵盤並清掉焦點，否則回到 APP 時焦點被恢復、鍵盤會自己跳出來蓋住迷你播放器
        keyboard?.hide()
        focusManager.clearFocus(force = true)
        scope.launch {
            message = "搜尋中…"
            runCatching { lib.searchSongs(query) }
                .onSuccess { songs = it; message = if (it.isEmpty()) "找不到符合的歌曲" else null }
                .onFailure { message = "搜尋失敗：${it.message}" }
        }
    }

    DisposableEffect(Unit) { onDispose { focusManager.clearFocus() } }

    LazyColumn(
        Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = topPadding(), bottom = bottomInset + 16.dp),
    ) {
        item { LargeTitle("搜尋") { ServerButton() } }
        item {
            Row(
                Modifier.fillMaxWidth().height(48.dp).clip(RoundedCornerShape(24.dp)).background(c.field).padding(horizontal = 16.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Icon(Icons.Outlined.Search, null, tint = c.textTertiary, modifier = Modifier.size(20.dp))
                Box(Modifier.weight(1f)) {
                    if (query.isEmpty()) Text("歌曲、藝人、專輯", style = VerbatimTheme.type.body, color = c.textTertiary)
                    BasicTextField(
                        query, { query = it }, singleLine = true, textStyle = VerbatimTheme.type.body.copy(color = c.textPrimary),
                        cursorBrush = SolidColor(c.accent), modifier = Modifier.fillMaxWidth(),
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { search() }),
                    )
                }
            }
        }
        message?.let { item { Text(it, style = VerbatimTheme.type.caption, color = c.textSecondary, modifier = Modifier.padding(top = 12.dp)) } }
        item { Spacer(Modifier.height(8.dp)) }
        itemsIndexed(songs, key = { _, s -> s.id }) { index, song ->
            SongRow(song, lib.coverUrl(song.coverArt, 200)) { lib.play(context, songs, index, source = "search:$query") }
        }
    }
}

@Composable
fun SongRow(song: Song, cover: String?, current: Boolean = false, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    Row(
        Modifier.fillMaxWidth().height(62.dp).quietClickable(onClick),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        CoverArt(cover, Modifier.size(46.dp), corner = 8.dp)
        Column(Modifier.weight(1f)) {
            Text(song.title, style = VerbatimTheme.type.body.weight(if (current) 700 else 500), color = if (current) c.accent else c.textPrimary,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(song.artist.orEmpty(), style = VerbatimTheme.type.caption, color = c.textSecondary, maxLines = 1,
                    overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
                song.formatLabel?.let { Text(it, style = VerbatimTheme.mono, color = c.textTertiary, maxLines = 1) }
            }
        }
        song.durationSec?.let { Text(formatDuration(it.toLong()), style = VerbatimTheme.mono, color = c.textTertiary) }
    }
}

@Composable
fun Loading() {
    Box(Modifier.fillMaxWidth().padding(top = 40.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 2.dp) }
}

@Composable
fun LoadError(message: String?, onRetry: () -> Unit) {
    Column(Modifier.padding(top = 16.dp)) {
        Text("載入失敗：$message", style = VerbatimTheme.type.caption, color = VerbatimTheme.colors.textSecondary)
        TextButton(onClick = onRetry) { Text("重試") }
    }
}
