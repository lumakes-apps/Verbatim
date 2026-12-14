package com.lumakes.verbatim.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.lumakes.verbatim.data.Playlist
import com.lumakes.verbatim.data.SubsonicClient
import com.lumakes.verbatim.data.SubsonicUrls
import com.lumakes.verbatim.ui.theme.VerbatimTheme

@Composable
fun PlaylistsScreen(client: SubsonicClient, urls: SubsonicUrls, bottomInset: Dp, onPlaylist: (String) -> Unit) {
    val c = VerbatimTheme.colors
    var reload by remember { mutableIntStateOf(0) }
    val result by produceState<Result<List<Playlist>>?>(null, client, reload) { value = runCatching { client.playlists() } }

    LazyColumn(
        Modifier.fillMaxSize().background(c.bg).statusBarsPadding(),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 6.dp, bottom = bottomInset + 16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item { Text("播放清單", style = VerbatimTheme.type.largeTitle, color = c.textPrimary) }
        val playlists = result?.getOrNull()
        when {
            result == null -> item { Box(Modifier.fillMaxWidth().padding(top = 32.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() } }
            playlists == null -> item {
                Column {
                    Text("無法載入播放清單：${result?.exceptionOrNull()?.message}", style = VerbatimTheme.type.caption, color = c.textSecondary)
                    TextButton(onClick = { reload++ }) { Text("重試") }
                }
            }
            playlists.isEmpty() -> item { Text("伺服器上還沒有播放清單。", style = VerbatimTheme.type.body, color = c.textSecondary) }
            else -> items(playlists, key = { it.id }) { p ->
                Row(
                    Modifier.fillMaxWidth().quietClickable { onPlaylist(p.id) },
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    CoverArt(p.coverArt?.let { urls.coverArt(it, 200) }, Modifier.size(64.dp), corner = 8.dp)
                    Column(Modifier.weight(1f)) {
                        Text(p.name, style = VerbatimTheme.type.headline, color = c.textPrimary, maxLines = 2, overflow = TextOverflow.Ellipsis)
                        Text(
                            listOfNotNull(p.songCount?.let { "$it 首" }, p.durationSec?.let { formatLongDuration(it) }).joinToString(" · "),
                            style = VerbatimTheme.type.caption, color = c.textSecondary,
                        )
                    }
                }
            }
        }
    }
}
