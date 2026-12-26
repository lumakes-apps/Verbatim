import SwiftUI

/// 專輯內頁：置中大封面、專輯名、藝人（可點）、資訊行（首數 · 長度 · 規格）、播放／隨機、曲目（多碟時分段）。不顯示年份。
/// 用 List：曲目的左右滑動動作（`.songMenu`）只有 List 的列才有。見 docs/IOS-UI.md「專輯內頁」。
/// 工具列有下載鈕；離線（連不上伺服器）時只顯示已下載的曲目（照 Android，見 docs/IOS-DOWNLOADS.md）。
struct AlbumDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    let album: Album
    @State private var detail: Album?
    @State private var error: String?
    /// 大標題捲出畫面後，導覽列中間才顯示專輯名（一開始和頁面上的大標題重複）。
    @State private var showsTitle = false

    /// 從清單進來的 Album 沒有曲目，載入完整資料前先用它顯示封面和名稱。
    private var info: Album { detail ?? album }
    /// 離線時只有已下載的曲目（離線前載入過的就從裡面挑，否則用下載紀錄）。
    private var songs: [Song] {
        guard isOffline else { return info.song ?? [] }
        if let detail { return (detail.song ?? []).filter(app.isDownloaded) }
        return app.downloads.downloadedSongs(albumID: album.id, serverID: app.servers.currentID)
    }
    /// 連不上伺服器，或這頁載入失敗。
    private var isOffline: Bool { app.connection.isOffline || (detail == nil && error != nil) }

    var body: some View {
        List {
            header
                .listRowInsets(EdgeInsets(top: 0, leading: Space.page, bottom: Space.cards, trailing: Space.page))
                .listRowSeparator(.hidden)
            // 按鈕自成一列：List 的列裡有好幾個按鈕時，點整列會誤觸
            PlayShuffleButtons(play: { app.playInOrder(songs) }, shuffle: { app.shufflePlay(songs) })
                .disabled(songs.isEmpty)
                .listRowInsets(EdgeInsets(top: 0, leading: Space.page, bottom: Space.section, trailing: Space.page))
                .listRowSeparator(.hidden)
            if songs.isEmpty {
                LoadState(loading: error == nil, error: error, emptyTitle: "這張專輯沒有歌曲") {
                    Task { await load() }
                }
                .frame(maxWidth: .infinity)
                .listRowSeparator(.hidden)
            } else {
                tracks
            }
        }
        .listStyle(.plain)
        .navigationTitle(info.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(info.name).font(.headline).lineLimit(1).opacity(showsTitle ? 1 : 0)
            }
            ToolbarItem(placement: .topBarTrailing) {
                DownloadToolbarButton(
                    songs: songs, collection: .album(id: album.id, name: info.name), coverArt: info.coverArt)
            }
            ToolbarItem(placement: .topBarTrailing) { moreMenu }
        }
        .onScrollGeometryChange(for: Bool.self) { geo in
            geo.contentOffset.y + geo.contentInsets.top > Self.titleScrollThreshold
        } action: { _, passed in
            withAnimation(.easeInOut(duration: 0.2)) { showsTitle = passed }
        }
        .task(id: album.id) { await load() }
    }

    // MARK: 頁首

    private var header: some View {
        VStack(spacing: Space.tight * 3) {
            CoverImage(coverArt: info.coverArt)
                .containerRelativeFrame(.horizontal) { width, _ in min(width - 2 * Self.coverMargin, Self.coverMax) }
                .elevation(.cover)
                .padding(.bottom, Space.section - Space.tight * 3)
            Text(info.name)
                .font(.vTitle)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .accessibilityIdentifier("album.title")
            artistLink
            infoLine
            if isOffline, !songs.isEmpty {
                Text("離線：只顯示已下載的曲目").font(.vCallout).foregroundStyle(Sakura.accent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Space.cards)
    }

    @ViewBuilder private var artistLink: some View {
        if let name = info.artist {
            Group {
                if let id = info.artistId {
                    // .plain：只有字本身可以點，不會變成點整列
                    Button(name) { nav.open(.artist(id: id, name: name)) }.buttonStyle(.plain)
                } else {
                    Text(name)
                }
            }
            .font(.headline)
            .foregroundStyle(Sakura.accent)
            .multilineTextAlignment(.center)
            .lineLimit(2)
        }
    }

    /// 「12 首 · 48 分鐘 · FLAC 24/96」：規格是檔案本身的事實，用等寬字。
    private var infoLine: some View {
        let total = info.duration ?? songs.reduce(0) { $0 + ($1.duration ?? 0) }
        let count = songs.isEmpty ? info.songCount : songs.count
        let base = [count.map { "\($0) 首" }, total > 0 ? Format.duration(total) : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return Group {
            if let format = Format.dominant(songs) {
                Text("\(base) · \(Text(format).font(.vMono))")
            } else {
                Text(base)
            }
        }
        .font(.vCallout)
        .foregroundStyle(.secondary)
    }

    // MARK: 曲目

    @ViewBuilder private var tracks: some View {
        let dominant = Format.dominant(songs)
        let discs = Dictionary(grouping: songs.indices) { songs[$0].discNumber ?? 1 }
        if discs.count > 1 {
            ForEach(discs.keys.sorted(), id: \.self) { disc in
                Section("Disc \(disc)") {
                    ForEach(discs[disc] ?? [], id: \.self) { trackRow(at: $0, dominant: dominant) }
                }
            }
        } else {
            ForEach(songs.indices, id: \.self) { trackRow(at: $0, dominant: dominant) }
        }
    }

    private func trackRow(at index: Int, dominant: String?) -> some View {
        let song = songs[index]
        return Button { app.play(songs, startAt: index) } label: {
            AlbumTrackRow(song: song, number: song.track ?? index + 1, albumArtist: info.artist, albumFormat: dominant)
        }
        .songMenu(song)
        .listRowInsets(EdgeInsets(top: 6, leading: Space.page, bottom: 6, trailing: Space.page))
    }

    // MARK: 工具列

    private var moreMenu: some View {
        Menu {
            if let id = info.artistId, let name = info.artist {
                Button { nav.open(.artist(id: id, name: name)) } label: { Label("前往藝人", ph: .microphoneStage) }
            }
            Button { app.shufflePlay(songs) } label: { Label("隨機播放", ph: .shuffle) }
                .disabled(songs.isEmpty)
            let starred = app.isStarred(info)
            Button { app.setStarred(!starred, album: info) } label: {
                Label(starred ? "從喜愛移除" : "加入喜愛", ph: starred ? .heartFill : .heart)
            }
        } label: {
            Image.toolbar(.dotsThree)
        }
        .accessibilityLabel("更多")
    }

    // MARK: 資料

    private func load() async {
        guard let client = app.client else { return }
        error = nil
        do {
            detail = try await client.album(id: album.id)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }

    /// 封面：寬 − 2×48，最大 280。
    private static let coverMargin: CGFloat = 48
    private static let coverMax: CGFloat = 280
    /// 捲過封面和專輯名之後才在導覽列顯示標題。
    private static let titleScrollThreshold: CGFloat = coverMax + 60
}

/// 專輯的曲目列（精簡列 52；有客串藝人 56）：曲序（播放中改波形）、標題、
/// 客串藝人（跟專輯藝人不同才顯示）、已下載記號、格式（跟專輯主要格式不同才顯示）、長度。
private struct AlbumTrackRow: View {
    @Environment(AppModel.self) private var app
    let song: Song
    let number: Int
    let albumArtist: String?
    let albumFormat: String?

    var body: some View {
        let isCurrent = app.player.current?.id == song.id
        let guest = song.artist.flatMap { $0 == albumArtist ? nil : $0 }
        HStack(spacing: Space.row) {
            Group {
                if isCurrent {
                    Image(ph: .waveform)
                        .foregroundStyle(Sakura.accent)
                        .symbolEffect(.variableColor.iterative, isActive: app.player.isPlaying)
                } else {
                    Text("\(number)").monospacedDigit().foregroundStyle(.secondary)
                }
            }
            .font(.vCallout)
            .frame(width: Space.section, alignment: .leading)
            VStack(alignment: .leading, spacing: Space.tight) {
                Text(song.title)
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .foregroundStyle(isCurrent ? Sakura.accent : .primary)
                    .lineLimit(1)
                if let guest {
                    Text(guest).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            // 分隔線從標題開始，不從曲序開始
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: Space.inline)
            if app.isDownloaded(song) { DownloadedMark() }
            if Format.song(song) != albumFormat { FormatStack(song: song) }
            if let duration = song.duration {
                Text(Format.time(TimeInterval(duration)))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        // 列高扣掉 List 上下各 6 的內距
        .frame(minHeight: (guest == nil ? RowSize.compact : RowSize.standard) - 12)
        .contentShape(Rectangle())
    }
}
