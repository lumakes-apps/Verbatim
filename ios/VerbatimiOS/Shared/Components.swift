import AudioCore
import SwiftUI

// 各畫面共用的元件。規格見 docs/IOS-UI.md 與 Design/System/tokens.json（手機值）。

/// 品質燈。小燈一律不發光（光暈會糊到旁邊的字）；中、大燈只有代表「正在播放這首」時才發光（glow）。
/// 只用顏色表示等級，名稱留給讀屏。
struct QualityDot: View {
    let quality: SignalQuality
    var size: CGFloat = Dot.small
    var glow = false

    var body: some View {
        Circle()
            .fill(quality.color)
            .frame(width: size, height: size)
            .shadow(color: glow ? quality.color.opacity(0.8) : .clear, radius: glow ? size * 0.8 : 0)
            .accessibilityLabel(quality.title)
    }
}

/// 歌曲列右側的格式：等寬兩行靠右（FLAC／24/192）。格式是檔案本身的事實，不是播放狀態。
struct FormatStack: View {
    let song: Song

    var body: some View {
        let format = Format.stack(song)
        VStack(alignment: .trailing, spacing: 0) {
            Text(format.codec)
            if let spec = format.spec { Text(spec) }
        }
        .font(.vMono)
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// 歌曲列（標準列 56）：封面 44、標題、副標、右側格式（已下載的歌前面加記號）。播放中的歌標題用強調色並在封面上疊波形。
/// 點擊、長按選單由外面決定：`Button { app.play(songs, startAt: i) } label: { SongRow(song: song) }.songMenu(song)`。
struct SongRow: View {
    @Environment(AppModel.self) private var app
    let song: Song
    enum Subtitle { case artist, album, artistAndAlbum }
    var subtitle: Subtitle = .artist
    var showsCover = true
    var showsFormat = true

    var body: some View {
        let isCurrent = app.player.current?.id == song.id
        HStack(spacing: Space.row - 2) {
            if showsCover {
                CoverImage(coverArt: song.coverArt, size: RowSize.coverStandard)
                    .overlay {
                        if isCurrent {
                            RoundedRectangle(cornerRadius: Radius.cover(RowSize.coverStandard)).fill(.black.opacity(0.35))
                            Image(ph: .waveform).foregroundStyle(.white)
                                .symbolEffect(.variableColor.iterative, isActive: app.player.isPlaying)
                        }
                    }
            }
            VStack(alignment: .leading, spacing: Space.tight) {
                Text(song.title)
                    .foregroundStyle(isCurrent ? Sakura.accent : .primary)
                    .lineLimit(1)
                if let text = subtitleText {
                    Text(text).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: Space.inline)
            if app.isDownloaded(song) { DownloadedMark() }
            if showsFormat { FormatStack(song: song) }
        }
        .frame(minHeight: RowSize.standard - 2 * 6)
        .contentShape(Rectangle())
    }

    private var subtitleText: String? {
        switch subtitle {
        case .artist: song.artist
        case .album: song.album
        case .artistAndAlbum: [song.artist, song.album].compactMap { $0 }.joined(separator: " — ")
        }
    }
}

extension View {
    /// 每首歌的長按選單＋滑動動作：往右滑下一首播放、往左滑加到最後。
    func songMenu(_ song: Song) -> some View {
        modifier(SongMenu(song: song))
    }
}

private struct SongMenu: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    let song: Song

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button { app.playNext([song]) } label: { Label("下一首播放", ph: .arrowBendDownRight) }
                Button { app.addToQueue([song]) } label: { Label("加到佇列最後", ph: .listPlus) }
                Divider()
                let starred = app.isStarred(song)
                Button { app.toggleStar(song) } label: {
                    Label(starred ? "從喜愛移除" : "加入喜愛", ph: starred ? .heartFill : .heart)
                }
                if !app.playlists.isEmpty {
                    Menu {
                        ForEach(app.playlists.filter { $0.readonly != true }) { list in
                            Button(list.name) { app.addToPlaylist(list.id, songs: [song]) }
                        }
                    } label: {
                        Label("加入播放清單", ph: .plus)
                    }
                }
                Divider()
                if let albumID = song.albumId {
                    Button {
                        Task { await nav.openAlbum(id: albumID, using: app.client) }
                    } label: {
                        Label("前往專輯", ph: .disc)
                    }
                }
                ForEach(song.artistLinks, id: \.id) { artist in
                    Button { nav.open(.artist(id: artist.id, name: artist.name)) } label: {
                        Label(song.artistLinks.count > 1 ? "前往 \(artist.name)" : "前往藝人", ph: .microphoneStage)
                    }
                }
            }
            .swipeActions(edge: .leading) {
                Button { app.playNext([song]) } label: { Label("下一首播放", ph: .arrowBendDownRight) }
                    .tint(Sakura.accent)
            }
            .swipeActions(edge: .trailing) {
                Button { app.addToQueue([song]) } label: { Label("加到最後", ph: .listPlus) }
                    .tint(.indigo)
            }
    }
}

/// 專輯卡片：方形封面＋名稱（headline）＋藝人（次要色）。`size` 給 nil 時填滿格子寬度。不顯示年份。
/// 外面包 `NavigationLink(value: Route.album(album)) { AlbumCard(album: album) }.buttonStyle(.pressable)`。
struct AlbumCard: View {
    let album: Album
    var size: CGFloat?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            CoverImage(coverArt: album.coverArt, size: size)
                .padding(.bottom, Space.tight * 3)
            Text(album.name).font(.vHeadline).foregroundStyle(.primary).lineLimit(1)
            Text(album.artist ?? " ").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: size, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// 藝人列（大列 72）：圓形頭像 56、名稱、「N 張專輯」。
struct ArtistRow: View {
    let artist: Artist

    var body: some View {
        HStack(spacing: Space.row - 2) {
            CoverImage(coverArt: artist.coverArt, size: RowSize.coverLarge, circle: true)
            VStack(alignment: .leading, spacing: Space.tight) {
                Text(artist.name).lineLimit(1)
                if let count = artist.albumCount {
                    Text("\(count) 張專輯").font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
        .frame(minHeight: RowSize.large - 2 * 8)
    }
}

/// 播放清單列（大列 72）：封面 56、名稱、「N 首 · X 小時 Y 分」。
struct PlaylistRow: View {
    let playlist: Playlist

    var body: some View {
        HStack(spacing: Space.row - 2) {
            CoverImage(coverArt: playlist.coverArt, size: RowSize.coverLarge)
            VStack(alignment: .leading, spacing: Space.tight) {
                Text(playlist.name).lineLimit(1)
                Text(playlist.summary).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: RowSize.large - 2 * 8)
    }
}

extension Playlist {
    /// 「12 首 · 48 分鐘」
    var summary: String {
        [songCount.map { "\($0) 首" }, duration.map(Format.duration)].compactMap { $0 }.joined(separator: " · ")
    }
}

/// 喜愛的歌曲的封面：field 底＋強調色愛心。
struct StarredCover: View {
    var size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: Radius.cover(size))
            .fill(Sakura.field)
            .frame(width: size, height: size)
            .overlay { Image(ph: .heartFill).font(.system(size: size * 0.4)).foregroundStyle(Sakura.accent) }
    }
}

/// 「已下載的歌曲」的封面：和喜愛的愛心圖塊同一個做法（field 底＋強調色的已下載圖示，已下載用 Fill）。
struct DownloadedCover: View {
    var size: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: Radius.cover(size))
            .fill(Sakura.field)
            .frame(width: size, height: size)
            .overlay { Image(ph: .arrowCircleDownFill).font(.system(size: size * 0.4)).foregroundStyle(Sakura.accent) }
    }
}

/// 區塊標題（section 20/800）＋右邊的數量；有 action 時整列可點、帶 › 箭頭。
struct SectionHeader: View {
    let title: String
    var meta: String?
    var action: (() -> Void)?

    var body: some View {
        let label = HStack(alignment: .firstTextBaseline, spacing: Space.inline / 2) {
            Text(title).font(.vSection).foregroundStyle(.primary)
            if action != nil {
                Image(ph: .caretRight).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            }
            Spacer()
            if let meta { Text(meta).font(.subheadline).foregroundStyle(.secondary) }
        }
        if let action {
            Button(action: action) { label }.buttonStyle(.plain)
        } else {
            label
        }
    }
}

/// 「播放」「隨機」兩顆膠囊按鈕並排（專輯、藝人、播放清單頁）。播放是主要按鈕，隨機是次要按鈕。
struct PlayShuffleButtons: View {
    let play: () -> Void
    let shuffle: () -> Void

    var body: some View {
        HStack(spacing: Space.cards) {
            // glass 按鈕不會幫 Label 的圖示上和文字一樣的顏色（自訂符號會變透明或變 tint 色），要明講
            Button(action: play) {
                Label("播放", ph: .playFill).frame(maxWidth: .infinity).foregroundStyle(.white)
            }
            .buttonStyle(.glassProminent)
            Button(action: shuffle) {
                Label("隨機", ph: .shuffle).frame(maxWidth: .infinity).foregroundStyle(Sakura.text)
            }
            .buttonStyle(.glass)
        }
        .controlSize(.large)
        .font(.body.weight(.semibold))
        // 放在 List 的列裡時 Label 預設只顯示文字
        .labelStyle(.titleAndIcon)
    }
}

/// 載入中、失敗、空白三種狀態的共用寫法。
struct LoadState: View {
    let loading: Bool
    let error: String?
    var emptyTitle: String
    var emptyIcon: Ph = .musicNote
    var retry: (() -> Void)?

    var body: some View {
        if let error {
            ContentUnavailableView {
                Label("載入失敗", ph: .warning)
            } description: {
                Text(error)
            } actions: {
                if let retry { Button("重試", action: retry) }
            }
        } else if loading {
            ProgressView()
        } else {
            ContentUnavailableView(emptyTitle, image: emptyIcon.assetName)
        }
    }
}
