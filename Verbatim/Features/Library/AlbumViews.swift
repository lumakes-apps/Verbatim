import SwiftUI

struct AlbumDetailView: View {
    @Environment(AppModel.self) private var model
    let album: Album
    @State private var detail: Album?
    @State private var error: String?

    var body: some View {
        LoadingContainer(isLoading: detail == nil, error: error, retry: { Task { await load() } }) {
            if let detail {
                let songs = detail.song ?? []
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        DetailHeader(
                            coverID: detail.coverArt, kind: "專輯", title: detail.name, meta: meta(detail),
                            formats: Array(Set(songs.map(\.formatLabel))).sorted(), songs: songs
                        ) {
                            if let artistID = detail.artistId, let name = detail.artist {
                                NavigationLink(value: Artist(id: artistID, name: name, albumCount: nil, coverArt: nil, album: nil)) {
                                    Text(name).font(.system(size: 20, weight: .semibold)).foregroundStyle(Sakura.accent)
                                }
                                .buttonStyle(.plain)
                            }
                        } actions: {
                            DownloadButton(songs: songs, collection: .album(id: detail.id, name: detail.name), coverArt: detail.coverArt)
                            let starred = model.isStarred(album: detail, serverValue: detail.starred != nil)
                            Button {
                                model.setStarred(!starred, album: detail)
                            } label: {
                                Image(systemName: starred ? "heart.fill" : "heart")
                                    .foregroundStyle(starred ? AnyShapeStyle(Sakura.accent) : AnyShapeStyle(.primary))
                            }
                            .buttonStyle(CircleIconButtonStyle())
                            .help(starred ? "移除星號" : "加星號")
                        }
                        TrackList(songs: songs, showsAlbum: false, showsTrackNumber: true, albumArtist: detail.artist)
                            .padding(.horizontal, 32)
                            .padding(.bottom, 24)
                    }
                }
                .ignoresSafeArea(edges: .top)
            }
        }
        .navigationTitle(album.name)
        .task { await load() }
    }

    private func meta(_ a: Album) -> String {
        var parts: [String] = []
        if let year = a.year, year > 0 { parts.append(String(year)) }
        if let genre = a.genre, !genre.isEmpty { parts.append(genre) }
        parts.append("\((a.song ?? []).count) 首")
        if let d = a.duration { parts.append("\(d / 60) 分鐘") }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard let client = model.client else { return }
        error = nil
        do {
            detail = try await client.album(id: album.id)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// 專輯／播放清單頁首：封面模糊背景（往下淡出）、大封面、大標題、metadata、櫻粉播放鍵。
struct DetailHeader<Subtitle: View, Actions: View>: View {
    @Environment(AppModel.self) private var model
    let coverID: String?
    let kind: String
    let title: String
    let meta: String
    var formats: [String] = []
    let songs: [Song]
    /// 可以換封面時傳入（播放清單）：滑鼠移到封面上顯示「更換封面」，也可以把圖片拖進來。
    var coverEditing: CoverEditing? = nil
    @ViewBuilder let subtitle: () -> Subtitle
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(alignment: .bottom, spacing: 36) {
            CoverArtView(coverID: coverID, size: 248, cornerRadius: 10)
                .overlay { if let coverEditing { CoverEditOverlay(editing: coverEditing, cornerRadius: 10) } }
                // 可以換封面的（播放清單）已經有自己的右鍵選單
                .contextMenu {
                    if coverEditing == nil, let coverID {
                        Button("重新整理圖片", systemImage: "arrow.clockwise") {
                            model.invalidateImages(coverIDPrefix: coverID)
                        }
                    }
                }
                .shadow(color: .black.opacity(0.3), radius: 30, y: 18)
            VStack(alignment: .leading, spacing: 10) {
                Text(kind).font(.system(size: 12, weight: .semibold)).kerning(1).foregroundStyle(.secondary)
                Text(title).font(.system(size: 48, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                subtitle()
                Text(meta).font(.system(size: 14)).foregroundStyle(.secondary)
                if !formats.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(formats.prefix(4), id: \.self) { f in
                            Text(f).font(.system(size: 12, weight: .semibold).monospaced()).foregroundStyle(.secondary)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Sakura.line))
                        }
                    }
                }
                HStack(spacing: 10) {
                    Button {
                        model.player.play(songs)
                    } label: {
                        Label("播放", systemImage: "play.fill").font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 22).frame(height: 40)
                            .background(Capsule().fill(Sakura.primaryFill))
                            .foregroundStyle(Sakura.onPrimary)
                    }
                    .buttonStyle(.plain)
                    .disabled(songs.isEmpty)
                    Button {
                        model.player.play(songs.shuffled())
                    } label: {
                        Label("隨機", systemImage: "shuffle").font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 18).frame(height: 40)
                            .overlay(Capsule().strokeBorder(Sakura.line))
                            .contentShape(Capsule())  // 只有外框的按鈕，.plain 預設只有字和框線能點
                    }
                    .buttonStyle(.plain)
                    .disabled(songs.isEmpty)
                    actions()
                }
                .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 56)
        .padding(.top, 96)
        .padding(.bottom, 30)
        .background(alignment: .top) {
            BlurredArtwork(coverID: coverID, blur: 90, opacity: 0.5)
                .frame(height: 520)
                .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
                .padding(.horizontal, -80)
        }
    }
}

/// 頁首右側的圓形圖示按鈕（下載、星號、更多）。
struct CircleIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 16))
            .frame(width: 40, height: 40)
            .overlay(Circle().strokeBorder(Sakura.line))
            .contentShape(Circle())
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// 專輯（依字母）：一次載入全部專輯（每批 500），依 ALBUMSORT 標籤或名稱（中文轉拼音）分 A–Z，右側字母索引。
struct AlphabeticalAlbumsView: View {
    @Environment(AppModel.self) private var model
    @State private var sections: [(letter: String, items: [Album])] = []
    @State private var loaded = 0
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        LoadingContainer(isLoading: false, error: error, retry: { Task { await load() } }) {
            if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                    Text(loaded > 0 ? "已載入 \(loaded) 張專輯…" : "載入中…").font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                IndexedScroll(letters: sections.map(\.letter)) {
                    ForEach(sections, id: \.letter) { section in
                        VStack(alignment: .leading, spacing: 16) {
                            SectionLetter(section.letter)
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 170, maximum: 200), spacing: 20)],
                                alignment: .leading, spacing: 24
                            ) {
                                ForEach(section.items) { album in
                                    NavigationLink(value: album) { AlbumCard(album: album) }.buttonStyle(.plain)
                                }
                            }
                        }
                        .id(section.letter)
                    }
                }
            }
        }
        .navigationTitle("專輯")
        .task(id: "\(model.servers.currentID?.uuidString ?? "")-\(model.libraryRevision)") { await load() }
    }

    /// 先顯示本機快取，伺服器重新掃描過（或按了立即同步）才重抓全部專輯。
    private func load() async {
        error = nil
        loaded = 0
        do {
            try await model.cachedLibrary("albums") {
                guard let client = model.client else { throw SubsonicError.invalidResponse("尚未連線") }
                return try await client.allAlbums { count in await MainActor.run { loaded = count } }
            } update: { (all: [Album]) in
                sections = ArtistIndexing.grouped(all, name: \.name, sortName: \.sortName)
                isLoading = false
            }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}

/// 依字母分段的捲動頁：右側 A–Z 索引，點字母跳到該段。
struct IndexedScroll<Content: View>: View {
    let letters: [String]
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    content()
                }
                .padding(.leading, 32)
                .padding(.trailing, 56)  // 留給右側字母索引
                .padding(.vertical, 16)
            }
            .overlay(alignment: .trailing) {
                LetterIndex(available: Set(letters)) { letter in
                    withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(letter, anchor: .top) }
                }
                .padding(.trailing, 10)
            }
        }
    }
}

/// 分段的大字母標題。
struct SectionLetter: View {
    let letter: String
    init(_ letter: String) { self.letter = letter }

    var body: some View {
        Text(letter).font(.system(size: 28, weight: .bold)).foregroundStyle(Sakura.accent)
    }
}
