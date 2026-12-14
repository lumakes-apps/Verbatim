package com.lumakes.verbatim.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBars
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.lumakes.verbatim.data.Album
import com.lumakes.verbatim.data.SubsonicClient
import com.lumakes.verbatim.data.SubsonicUrls
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import com.lumakes.verbatim.ui.theme.weight
import kotlinx.coroutines.launch

private const val PAGE_SIZE = 60

@Composable
fun LibraryScreen(
    client: SubsonicClient,
    urls: SubsonicUrls,
    user: String,
    folderIds: List<String>,
    bottomInset: Dp,
    onAlbum: (String) -> Unit,
    onSettings: () -> Unit,
) {
    val c = VerbatimTheme.colors
    val scope = rememberCoroutineScope()
    val albums = remember { mutableStateListOf<Album>() }
    var recent by remember { mutableStateOf<List<Album>>(emptyList()) }
    var hasMore by remember { mutableStateOf(true) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun loadMore() {
        if (loading || !hasMore) return
        loading = true
        scope.launch {
            runCatching { client.albumList("alphabeticalByName", PAGE_SIZE, albums.size, folderIds) }
                .onSuccess { albums += it; hasMore = it.size == PAGE_SIZE; error = null }
                .onFailure { error = it.message }
            loading = false
        }
    }

    LaunchedEffect(client) {
        runCatching { client.albumList("recent", 12, musicFolderIds = folderIds) }.onSuccess { recent = it }
    }

    LazyVerticalGrid(
        columns = GridCells.Fixed(2),
        modifier = Modifier.fillMaxSize().background(c.bg),
        contentPadding = PaddingValues(
            start = 16.dp, end = 16.dp,
            top = WindowInsets.statusBars.asPaddingValues().calculateTopPadding() + 6.dp,
            bottom = bottomInset + 16.dp,
        ),
        horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp),
    ) {
        item(span = { GridItemSpan(maxLineSpan) }) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("媒體庫", style = VerbatimTheme.type.largeTitle, color = c.textPrimary, modifier = Modifier.weight(1f))
                Box(
                    Modifier.size(34.dp).quietClickable(onSettings).clip(CircleShape).background(c.accentSoft),
                    contentAlignment = Alignment.Center,
                ) { Text(user.take(1).uppercase(), style = VerbatimTheme.type.headline, color = c.accent) }
            }
        }
        if (recent.isNotEmpty()) {
            item(span = { GridItemSpan(maxLineSpan) }) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text("最近播放", style = VerbatimTheme.type.sectionTitle, color = c.textPrimary)
                    LazyRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        items(recent, key = { it.id }) { album ->
                            AlbumCell(album, urls, Modifier.width(138.dp)) { onAlbum(album.id) }
                        }
                    }
                }
            }
        }
        item(span = { GridItemSpan(maxLineSpan) }) {
            Text("全部專輯", style = VerbatimTheme.type.sectionTitle, color = c.textPrimary)
        }
        items(albums, key = { it.id }) { album ->
            AlbumCell(album, urls, Modifier.fillMaxWidth()) { onAlbum(album.id) }
        }
        item(span = { GridItemSpan(maxLineSpan) }) {
            Box(Modifier.fillMaxWidth().padding(vertical = 8.dp), contentAlignment = Alignment.Center) {
                when {
                    error != null -> TextButton(onClick = { error = null; loadMore() }) { Text("載入失敗，點此重試（$error）") }
                    hasMore -> {
                        // 捲到底部、這一格出現時才載入下一頁
                        LaunchedEffect(albums.size) { loadMore() }
                        CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
                    }
                }
            }
        }
    }
}

@Composable
private fun AlbumCell(album: Album, urls: SubsonicUrls, modifier: Modifier, onClick: () -> Unit) {
    val c = VerbatimTheme.colors
    Column(modifier.quietClickable(onClick), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        CoverArt(album.coverArt?.let { urls.coverArt(it, 400) }, Modifier.fillMaxWidth().aspectRatio(1f))
        Column {
            Text(album.name, style = VerbatimTheme.type.caption.weight(600).copy(fontSize = 13.sp), color = c.textPrimary,
                maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(album.artist.orEmpty(), style = VerbatimTheme.type.caption, color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}
