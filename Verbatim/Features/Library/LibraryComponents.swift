import SwiftUI

/// 封面：圓角、沒有圖時顯示音符。
struct CoverArtView: View {
    let coverID: String?
    var size: CGFloat
    /// 不給就依大小算（Radius.cover：邊長 / 6，4–16）；圓形頭像給 size / 2。
    var cornerRadius: CGFloat? = nil
    /// 要的像素；預設是顯示大小的兩倍（Retina）。
    var pixels: Int? = nil

    var body: some View {
        CachedImage(coverID: coverID, pixels: pixels ?? Int(size * 2)) { image in
            image.resizable().aspectRatio(contentMode: .fill)
        } placeholder: {
            ZStack {
                Rectangle().fill(.quaternary)
                Image(ph: .musicNoteLight).font(.system(size: size * 0.3)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius ?? Radius.cover(size), style: .continuous))
    }
}

/// 取代 AsyncImage：記憶體裡有圖就在第一個畫面直接畫出來（不會先閃空白），
/// 只有較小的尺寸時先拿來頂著，清楚的版本到了再換上。
struct CachedImage<Content: View, Placeholder: View>: View {
    @Environment(AppModel.self) private var model
    let coverID: String?
    let pixels: Int
    @ViewBuilder var content: (Image) -> Content
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var loaded: (key: String, image: NSImage)?

    private var key: String { "\(coverID ?? "")@\(ImageCache.bucket(for: pixels))" }

    var body: some View {
        let shown: NSImage? =
            if let loaded, loaded.key == key { loaded.image } else {
                coverID.flatMap { model.cachedImage($0, pixels: pixels)?.image }
            }
        Group {
            if let shown {
                content(Image(nsImage: shown))
            } else {
                placeholder()
            }
        }
        .task(id: "\(model.servers.currentID?.uuidString ?? "")/\(key)/\(model.imageRevision)") {
            guard let coverID else { return }
            if let hit = model.cachedImage(coverID, pixels: pixels), hit.exact {
                loaded = (key, hit.image)
                return
            }
            if let image = await model.loadImage(coverID, pixels: pixels) { loaded = (key, image) }
        }
    }
}

struct AlbumCard: View {
    @Environment(AppModel.self) private var model
    let album: Album

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CoverArtView(coverID: album.coverArt, size: 170)
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                .contextMenu {
                    if let coverID = album.coverArt {
                        Button("重新整理圖片", ph: .arrowClockwise) {
                            model.invalidateImages(coverIDPrefix: coverID)
                        }
                    }
                }
            Text(album.name).font(TypeRole.body.font.weight(.medium)).lineLimit(1)
            Text(album.artist ?? "").font(TypeRole.caption.font).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 170)
    }
}

/// 載入中／錯誤的共用外框。
struct LoadingContainer<Content: View>: View {
    let isLoading: Bool
    let error: String?
    let retry: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        if let error {
            ContentUnavailableView {
                Label("載入失敗", ph: .warning)
            } description: {
                Text(error)
            } actions: {
                Button("重試", action: retry)
            }
        } else if isLoading {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            content()
        }
    }
}

/// 獨立使用的曲目列表（歌曲、喜愛、搜尋）：自己帶 ScrollView，底部留空間給浮動播放列。
struct SongTable: View {
    let songs: [Song]
    var showsAlbum = true
    var showsTrackNumber = false
    /// 喜愛、搜尋的歌來自不同專輯，用封面比流水號好認。
    var showsCover = true
    var playlistID: String?

    var body: some View {
        ScrollView {
            TrackList(
                songs: songs, showsAlbum: showsAlbum, showsTrackNumber: showsTrackNumber, showsCover: showsCover,
                playlistID: playlistID)
                .padding(.horizontal, Space.page)
                .padding(.top, 8)
                .padding(.bottom, 24)
        }
    }
}

/// 扁平曲目列表（嵌在頁面的 ScrollView 裡）：點一下選取（⌘ 加選、⇧ 範圍）、雙擊播放、右鍵對選取的歌操作。
/// 列以索引識別，所以同一首歌重複出現（播放清單）也沒問題。
struct TrackList: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    let songs: [Song]
    var showsAlbum = true
    var showsTrackNumber = false
    /// 最前面放小封面取代序號（歌曲頁已經用 A–Z 分段，流水號沒有意義）。
    var showsCover = false
    /// 專輯頁：和專輯藝人相同的就不重複顯示藝人。
    var albumArtist: String?
    /// 設定時右鍵選單多一個「從播放清單移除」。
    var playlistID: String?
    /// 雙擊播放時要放進佇列的完整清單（例如依字母分段的歌曲：只顯示一段，但要從整份清單接著播）。
    var queue: [Song]? = nil
    /// 這一段在 `queue` 裡的起始位置。
    var queueOffset = 0

    @State private var selection = Set<Int>()
    @State private var anchor: Int?
    @State private var hovered: Int?
    @State private var newPlaylistSongs: [Song]?
    @State private var newPlaylistName = ""

    var body: some View {
        LazyVStack(spacing: 2) {
            ForEach(songs.indices, id: \.self) { index in
                row(index)
            }
        }
        .alert("新增播放清單", isPresented: Binding(get: { newPlaylistSongs != nil }, set: { if !$0 { newPlaylistSongs = nil } })) {
            TextField("名稱", text: $newPlaylistName)
            Button("建立") {
                if let songs = newPlaylistSongs, !newPlaylistName.isEmpty {
                    model.createPlaylist(name: newPlaylistName, songs: songs)
                }
                newPlaylistSongs = nil
            }
            Button("取消", role: .cancel) { newPlaylistSongs = nil }
        }
    }

    private func row(_ index: Int) -> some View {
        let song = songs[index]
        let playing = model.player.current?.id == song.id
        let starred = model.isStarred(song)
        return HStack(spacing: 12) {
            if showsCover {
                CoverArtView(coverID: song.coverArt, size: RowSize.coverStandard)
                    .overlay {
                        // 正在播放：封面蓋一層暗色＋波形，跟序號模式的指示一致
                        if playing {
                            RoundedRectangle(cornerRadius: Radius.cover(RowSize.coverStandard), style: .continuous).fill(.black.opacity(0.45))
                            Image(ph: model.player.isPlaying ? .waveform : .speakerNoneFill)
                                .symbolEffect(.variableColor.iterative, isActive: model.player.isPlaying)
                                .font(.system(size: IconSize.inline))
                                .foregroundStyle(.white)
                        }
                    }
            } else {
                Group {
                    if playing {
                        Image(ph: model.player.isPlaying ? .waveform : .speakerNoneFill)
                            .symbolEffect(.variableColor.iterative, isActive: model.player.isPlaying)
                            .foregroundStyle(Sakura.accent)
                    } else {
                        Text(showsTrackNumber ? (song.track.map(String.init) ?? "") : "\(index + 1)")
                            .foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .font(TypeRole.body.font.monospacedDigit())
                .frame(width: 28, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(song.title)
                    .font(TypeRole.headline.font)
                    .foregroundStyle(playing ? AnyShapeStyle(Sakura.accent) : AnyShapeStyle(.primary))
                    .lineLimit(1)
                if let subtitle = subtitle(song) {
                    Text(subtitle).font(TypeRole.caption.font).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                model.setStarred(!starred, songs: [song])
            } label: {
                Image(ph: starred ? .heartFill : .heart)
                    .foregroundStyle(starred ? AnyShapeStyle(Sakura.accent) : AnyShapeStyle(.tertiary))
                    .opacity(starred || hovered == index ? 1 : 0)
            }
            .buttonStyle(IconButtonStyle(minSize: 24))
            .frame(width: 24)
            .help(starred ? "移除星號" : "加星號")

            let rating = model.rating(song)
            Text(rating > 0 ? String(repeating: "★", count: rating) : "")
                .font(.system(size: 10)).foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            Text(song.formatLabel)
                .font(TypeRole.mono.font).foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)
            Text(formatDuration(song.duration))
                .font(TypeRole.body.font.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: subtitle(song) == nil ? RowSize.compact : RowSize.standard)
        .background(
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .fill(background(index: index, playing: playing))
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 ? index : (hovered == index ? nil : hovered) }
        .onTapGesture(count: 2) { play(from: index) }
        .onTapGesture { select(index) }
        .contextMenu { menu(for: selection.contains(index) ? selection : [index]) }
    }

    private func play(from index: Int) {
        if let queue {
            model.player.play(queue, startAt: queueOffset + index)
        } else {
            model.player.play(songs, startAt: index)
        }
    }

    private func subtitle(_ song: Song) -> String? {
        if showsAlbum {
            let parts = [song.artist, song.album].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
        if let artist = song.artist, artist != albumArtist { return artist }
        return nil
    }

    private func background(index: Int, playing: Bool) -> Color {
        if selection.contains(index) { return Sakura.rowSelected }
        if playing { return Sakura.rowActive }
        if hovered == index { return Sakura.rowHover }
        return .clear
    }

    private func select(_ index: Int) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selection.contains(index) { selection.remove(index) } else { selection.insert(index) }
            anchor = index
        } else if flags.contains(.shift), let anchor {
            selection = Set(min(anchor, index)...max(anchor, index))
        } else {
            selection = [index]
            anchor = index
        }
    }

    @ViewBuilder private func menu(for indexes: Set<Int>) -> some View {
        let picked = indexes.sorted().compactMap { songs.indices.contains($0) ? songs[$0] : nil }
        if !picked.isEmpty {
            Button("播放") { if let first = indexes.min() { play(from: first) } }
            Button("加到佇列") { model.player.enqueue(picked) }
            Divider()
            Menu("加入播放清單") {
                Button("新增播放清單…") {
                    newPlaylistName = ""
                    newPlaylistSongs = picked
                }
                Divider()
                ForEach(model.playlists.filter { $0.readonly != true && $0.id != playlistID }) { list in
                    Button(list.name) { model.addToPlaylist(list.id, songs: picked) }
                }
            }
            if let playlistID {
                Button("從播放清單移除") {
                    model.removeFromPlaylist(playlistID, indexes: indexes.sorted())
                    selection.removeAll()
                }
            }
            // 只選一首時才能「前往」；專輯頁（不顯示專輯名稱）不需要前往專輯
            if picked.count == 1, let song = picked.first {
                Divider()
                if showsAlbum, let id = song.albumId, let name = song.album {
                    Button("前往專輯") { ui.go(to: .album(id: id, name: name)) }
                }
                let artists = song.artistLinks
                if artists.count > 1 {
                    Menu("前往藝人") {
                        ForEach(artists, id: \.id) { artist in
                            Button(artist.name) { ui.go(to: .artist(id: artist.id, name: artist.name)) }
                        }
                    }
                } else if let artist = artists.first {
                    Button("前往藝人") { ui.go(to: .artist(id: artist.id, name: artist.name)) }
                }
            }
            Divider()
            let allStarred = picked.allSatisfy { model.isStarred($0) }
            Button(allStarred ? "移除星號" : "加星號") { model.setStarred(!allStarred, songs: picked) }
            Menu("評分") {
                ForEach((0...5).reversed(), id: \.self) { stars in
                    Button(stars == 0 ? "清除評分" : String(repeating: "★", count: stars)) {
                        model.setRating(stars, songs: picked)
                    }
                }
            }
        }
    }
}

func formatDuration(_ seconds: Int?) -> String {
    guard let seconds else { return "" }
    return formatTime(TimeInterval(seconds))
}

func formatTime(_ t: TimeInterval) -> String {
    guard t.isFinite, t >= 0 else { return "0:00" }
    let s = Int(t)
    return s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}
