package com.lumakes.verbatim.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.lumakes.verbatim.data.Song
import com.lumakes.verbatim.data.SubsonicClient
import com.lumakes.verbatim.data.SubsonicUrls
import com.lumakes.verbatim.playback.Queue
import com.lumakes.verbatim.ui.theme.VerbatimTheme
import kotlinx.coroutines.launch

@Composable
fun SearchScreen(client: SubsonicClient, urls: SubsonicUrls, folderIds: List<String>, bottomInset: Dp) {
    val c = VerbatimTheme.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var query by rememberSaveable { mutableStateOf("") }
    var songs by androidx.compose.runtime.remember { mutableStateOf<List<Song>>(emptyList()) }
    var message by androidx.compose.runtime.remember { mutableStateOf<String?>(null) }
    val focusManager = LocalFocusManager.current
    val keyboard = LocalSoftwareKeyboardController.current

    fun search() {
        if (query.isBlank()) return
        // 送出後收起鍵盤並清掉焦點，否則回到 APP 時焦點被恢復、鍵盤會自己跳出來蓋住迷你播放器
        keyboard?.hide()
        focusManager.clearFocus(force = true)
        scope.launch {
            message = "搜尋中…"
            runCatching { client.searchSongs(query, folderIds) }
                .onSuccess { songs = it; message = if (it.isEmpty()) "找不到符合的歌曲" else null }
                .onFailure { message = "搜尋失敗：${it.message}" }
        }
    }

    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { focusManager.clearFocus() } }

    Column(Modifier.fillMaxSize().background(c.bg).statusBarsPadding().padding(horizontal = 16.dp)) {
        Text("搜尋", style = VerbatimTheme.type.largeTitle, color = c.textPrimary, modifier = Modifier.padding(top = 6.dp, bottom = 12.dp))
        OutlinedTextField(
            query, { query = it }, singleLine = true, placeholder = { Text("歌曲、藝人、專輯") },
            leadingIcon = { Icon(Icons.Rounded.Search, null) }, shape = RoundedCornerShape(12.dp),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { search() }),
            modifier = Modifier.fillMaxWidth(),
        )
        message?.let { Text(it, style = VerbatimTheme.type.caption, color = c.textSecondary, modifier = Modifier.padding(top = 12.dp)) }
        LazyColumn(contentPadding = PaddingValues(top = 8.dp, bottom = bottomInset + 16.dp)) {
            itemsIndexed(songs, key = { _, s -> s.id }) { index, song ->
                Row(
                    Modifier.fillMaxWidth().quietClickable { Queue.play(context, urls, songs, index) }.padding(vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    CoverArt(song.coverArt?.let { urls.coverArt(it, 200) }, Modifier.size(44.dp), corner = 6.dp)
                    Column(Modifier.weight(1f)) {
                        Text(song.title, style = VerbatimTheme.type.body, color = c.textPrimary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(listOfNotNull(song.artist, song.formatLabel).joinToString(" · "), style = VerbatimTheme.type.caption,
                            color = c.textSecondary, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}
