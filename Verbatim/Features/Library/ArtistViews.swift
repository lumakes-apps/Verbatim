import SwiftUI

/// 藝人牆：圓形照片的卡片，依 A–Z 分段（排序優先用 ARTISTSORT 標籤，中文轉拼音），右側字母索引可快速跳轉。
struct ArtistListView: View {
    @Environment(AppModel.self) private var model
    @State private var sections: [ArtistIndexing.Section] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        LoadingContainer(isLoading: isLoading, error: error, retry: { Task { await load() } }) {
            IndexedScroll(letters: sections.map(\.letter)) {
                ForEach(sections) { section in
                    VStack(alignment: .leading, spacing: 16) {
                        SectionLetter(section.letter)
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 150, maximum: 180), spacing: 24)],
                            alignment: .leading, spacing: 24
                        ) {
                            ForEach(section.artists) { artist in
                                NavigationLink(value: artist) { ArtistCard(artist: artist) }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        if let coverID = artist.coverArt {
                                            Button("重新整理圖片", systemImage: "arrow.clockwise") {
                                                model.invalidateImages(coverIDPrefix: coverID)
                                            }
                                        }
                                    }
                            }
                        }
                    }
                    .id(section.letter)
                }
            }
        }
        .navigationTitle("藝人")
        .task(id: "\(model.servers.currentID?.uuidString ?? "")-\(model.libraryRevision)") { await load() }
    }

    /// 先顯示本機快取，伺服器重新掃描過（或按了立即同步）才重抓。
    private func load() async {
        error = nil
        do {
            try await model.cachedLibrary("artists") {
                guard let client = model.client else { throw SubsonicError.invalidResponse("尚未連線") }
                return try await client.allArtists()
            } update: { (all: [Artist]) in
                sections = ArtistIndexing.sections(all)
                isLoading = false
            }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
        isLoading = false
    }
}

/// 藝人卡片：圓形照片＋名字＋專輯數。
struct ArtistCard: View {
    let artist: Artist

    var body: some View {
        VStack(spacing: 8) {
            CoverArtView(coverID: artist.coverArt, size: 150, cornerRadius: 75)
                .shadow(color: .black.opacity(0.15), radius: 6, y: 3)
            Text(artist.name).font(.callout.weight(.semibold)).lineLimit(1)
            if let count = artist.albumCount {
                Text("\(count) 張專輯").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 150)
    }
}

/// 右側 A–Z 字母索引：點一下跳到該段；沒有藝人的字母變淡且不能點。
struct LetterIndex: View {
    let available: Set<String>
    let jump: (String) -> Void

    var body: some View {
        VStack(spacing: 1) {
            ForEach(ArtistIndexing.letters, id: \.self) { letter in
                let enabled = available.contains(letter)
                Button {
                    jump(letter)
                } label: {
                    Text(letter)
                        .font(.system(size: 10, weight: .semibold))
                        .frame(width: 18, height: 15)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(enabled ? AnyShapeStyle(Sakura.accent) : AnyShapeStyle(.quaternary))
                .disabled(!enabled)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 2)
        .sakuraGlass(in: .capsule)
    }
}

/// 藝人頁：頁首右側是放大的藝人照片（左邊漸層融進底色），左側是名字、數量與櫻粉播放鍵；下面是專輯牆。
struct ArtistDetailView: View {
    @Environment(AppModel.self) private var model
    let artist: Artist
    @State private var detail: Artist?
    @State private var error: String?
    @State private var isPreparing = false
    /// 這位藝人參與、但不在他自己專輯裡的歌（客串、合輯、feat.）。
    @State private var appearances: [Song] = []

    private var albums: [Album] { detail?.album ?? [] }

    var body: some View {
        LoadingContainer(isLoading: detail == nil, error: error, retry: { Task { await load() } }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero
                    if !albums.isEmpty {
                        sectionTitle("專輯")
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 200), spacing: 20)], spacing: 24) {
                            ForEach(albums) { album in
                                NavigationLink(value: album) { AlbumCard(album: album) }.buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 48)
                        .padding(.bottom, 24)
                    }
                    // 同 Apple Music 的「出現於」：沒有自己專輯的創作人（例如只在別人的歌裡 feat.）也看得到作品
                    if !appearances.isEmpty {
                        sectionTitle(albums.isEmpty ? "歌曲" : "參與的歌曲")
                        TrackList(songs: appearances, showsAlbum: true, showsCover: true)
                            .padding(.horizontal, 44)
                            .padding(.bottom, 24)
                    }
                    if albums.isEmpty, appearances.isEmpty, detail != nil {
                        Text("媒體庫裡沒有這位藝人的專輯或歌曲").foregroundStyle(.secondary)
                            .padding(.horizontal, 56).padding(.vertical, 24)
                    }
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .navigationTitle(artist.name)
        .task { await load() }
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            // 背景：同一張照片放大模糊鋪滿整個頁首，再蓋一層底色讓文字清楚；下緣淡出接到專輯區
            let coverID = detail?.coverArt ?? artist.coverArt
            ZStack {
                BlurredArtwork(coverID: coverID, blur: 70, opacity: 0.85).scaleEffect(1.2)
                Rectangle().fill(Sakura.background.opacity(0.45))
            }
            .mask(
                LinearGradient(
                    stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                    startPoint: .top, endPoint: .bottom))

            // 右側：1:1 的照片完整顯示、不裁切；左緣漸層淡出融進模糊背景
            CachedImage(coverID: coverID, pixels: 800) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                Color.clear
            }
            .frame(width: 400, height: 400)
            .contextMenu {
                if let coverID {
                    Button("重新整理圖片", systemImage: "arrow.clockwise") {
                        model.invalidateImages(coverIDPrefix: coverID)
                    }
                }
            }
            .mask(
                LinearGradient(
                    stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.35)],
                    startPoint: .leading, endPoint: .trailing)
            )
            .mask(
                LinearGradient(
                    stops: [.init(color: .black, location: 0.75), .init(color: .clear, location: 1)],
                    startPoint: .top, endPoint: .bottom)
            )
            .frame(maxWidth: .infinity, alignment: .trailing)

            VStack(alignment: .leading, spacing: 10) {
                Text("藝人").font(.system(size: 12, weight: .semibold)).kerning(1).foregroundStyle(.secondary)
                Text(artist.name).font(.system(size: 52, weight: .bold)).lineLimit(2).minimumScaleFactor(0.6)
                Text(summary).font(.system(size: 14)).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    Button {
                        Task { await playAll(shuffled: false) }
                    } label: {
                        Label("播放", systemImage: "play.fill").font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 22).frame(height: 40)
                            .background(Capsule().fill(Sakura.primaryFill))
                            .foregroundStyle(Sakura.onPrimary)
                    }
                    .buttonStyle(.plain)
                    Button {
                        Task { await playAll(shuffled: true) }
                    } label: {
                        Label("隨機播放", systemImage: "shuffle").font(.system(size: 15, weight: .semibold))
                            .padding(.horizontal, 18).frame(height: 40)
                            .overlay(Capsule().strokeBorder(Sakura.line))
                            .contentShape(Capsule())  // 只有外框的按鈕，.plain 預設只有字和框線能點
                    }
                    .buttonStyle(.plain)
                    if isPreparing { ProgressView().controlSize(.small) }
                }
                .disabled((albums.isEmpty && appearances.isEmpty) || isPreparing)
                .padding(.top, 8)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 56)
            .padding(.bottom, 36)
        }
        .frame(height: 400)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.system(size: 22, weight: .bold))
            .padding(.horizontal, 56).padding(.top, 8).padding(.bottom, 16)
    }

    private var summary: String {
        let songs = albums.reduce(0) { $0 + ($1.songCount ?? 0) }
        return [
            albums.isEmpty ? nil : "\(albums.count) 張專輯",
            songs > 0 ? "\(songs) 首歌" : nil,
            appearances.isEmpty ? nil : "參與 \(appearances.count) 首",
        ].compactMap { $0 }.joined(separator: " · ")
    }

    /// 播放這位藝人的全部歌曲：平行取各專輯曲目，依專輯順序排好（或全部打亂）。
    private func playAll(shuffled: Bool) async {
        guard let client = model.client, !(albums.isEmpty && appearances.isEmpty) else { return }
        isPreparing = true
        defer { isPreparing = false }
        let ordered = albums
        let songs: [Song] = (try? await withThrowingTaskGroup(of: (Int, [Song]).self) { group -> [Song] in
            for (i, album) in ordered.enumerated() {
                group.addTask { (i, try await client.album(id: album.id).song ?? []) }
            }
            var result: [(Int, [Song])] = []
            for try await item in group { result.append(item) }
            return result.sorted { $0.0 < $1.0 }.flatMap { $0.1 }
        }) ?? []
        let all = songs + appearances  // 先播自己的專輯，再播參與的歌
        guard !all.isEmpty else { return }
        model.player.play(shuffled ? all.shuffled() : all)
    }

    private func load() async {
        guard let client = model.client else { return }
        error = nil
        do {
            let loaded = try await client.artist(id: artist.id)
            detail = loaded
            appearances = await client.appearances(
                ofArtist: artist.id, name: loaded.name, excluding: Set((loaded.album ?? []).map(\.id)))
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}

extension SubsonicClient {
    /// 找出這位藝人參與的歌：Subsonic 沒有「依藝人列出歌曲」，所以用名字搜尋，
    /// 再只留下 `artists` 裡真的有這個藝人 ID 的歌（名字相近的其他人不會混進來），並排除他自己專輯裡的歌。
    func appearances(ofArtist id: String, name: String, excluding albumIDs: Set<String>) async -> [Song] {
        var matched: [Song] = []
        var offset = 0
        // 最多看 2000 首搜尋結果，避免很常見的名字一直翻頁
        while offset < 2000 {
            guard
                let page = try? await search(
                    name, artistCount: 0, albumCount: 0, songCount: 500, songOffset: offset
                ).song
            else { break }
            matched += page.filter { song in
                song.artistLinks.contains { $0.id == id } && !albumIDs.contains(song.albumId ?? "")
            }
            if page.count < 500 { break }
            offset += 500
        }
        return matched
    }

}
