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
                return try await client.artistIndex().flatMap { $0.artist ?? [] }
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

    private var albums: [Album] { detail?.album ?? [] }

    var body: some View {
        LoadingContainer(isLoading: detail == nil, error: error, retry: { Task { await load() } }) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    hero
                    Text("專輯").font(.system(size: 22, weight: .bold))
                        .padding(.horizontal, 56).padding(.top, 8).padding(.bottom, 16)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 200), spacing: 20)], spacing: 24) {
                        ForEach(albums) { album in
                            NavigationLink(value: album) { AlbumCard(album: album) }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 48)
                    .padding(.bottom, 24)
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
            AsyncImage(url: coverID.flatMap { model.coverURL(id: $0, size: 1000) }) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else {
                    Color.clear
                }
            }
            .frame(width: 400, height: 400)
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
                    }
                    .buttonStyle(.plain)
                    if isPreparing { ProgressView().controlSize(.small) }
                }
                .disabled(albums.isEmpty || isPreparing)
                .padding(.top, 8)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(.horizontal, 56)
            .padding(.bottom, 36)
        }
        .frame(height: 400)
    }

    private var summary: String {
        let songs = albums.reduce(0) { $0 + ($1.songCount ?? 0) }
        return ["\(albums.count) 張專輯", songs > 0 ? "\(songs) 首歌" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    /// 播放這位藝人的全部歌曲：平行取各專輯曲目，依專輯順序排好（或全部打亂）。
    private func playAll(shuffled: Bool) async {
        guard let client = model.client, !albums.isEmpty else { return }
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
        guard !songs.isEmpty else { return }
        model.player.play(shuffled ? songs.shuffled() : songs)
    }

    private func load() async {
        guard let client = model.client else { return }
        error = nil
        do {
            detail = try await client.artist(id: artist.id)
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
        }
    }
}
