import AudioCore
import SwiftUI

/// 全畫面「正在播放」：放大模糊的封面當背景，左邊封面與控制，右邊歌詞或佇列。
struct NowPlayingView: View {
    @Environment(AppModel.self) private var model
    @Environment(UIState.self) private var ui
    @State private var showsSignalPath = false

    private var player: PlayerController { model.player }

    var body: some View {
        @Bindable var ui = ui
        GeometryReader { geo in
            // 有右欄時畫面左右各半：左欄在左半邊置中，歌詞／佇列佔右半邊。右欄都關時左欄在整個畫面置中。
            // 左欄其他元素（品質標籤、標題、進度、控制鍵與間距）約 300pt，上下各留 72pt；剩下的給封面。
            // 左欄寬度不跟著封面縮：至少 340pt，控制列才不會被擠出去；視窗矮時只縮封面，封面在欄內置中
            let showsSide = ui.nowPlayingTab != nil
            let half = geo.size.width / 2
            let cover = max(
                140, min(showsSide ? min(420, half - 64) : min(520, half), geo.size.height - 144 - 300))
            let column = max(340, cover)
            ZStack {
                Sakura.background
                BlurredArtwork(coverID: player.current?.coverArt, blur: 120, opacity: 0.95).scaleEffect(1.3)
                Rectangle().fill(Sakura.background.opacity(0.55))

                HStack(spacing: 0) {
                    left(cover: cover)
                        .frame(width: column)
                        .padding(.vertical, 72) // scale-ok：全螢幕版面
                        .frame(width: showsSide ? half : geo.size.width)
                    if let tab = ui.nowPlayingTab {
                        Group {
                            switch tab {
                            case .lyrics: LyricsView(large: true)
                            case .queue: QueuePanel()
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.vertical, 96) // scale-ok：全螢幕版面
                        .padding(.leading, 24)
                        .padding(.trailing, geo.size.width * 0.09) // scale-ok：依視窗寬度
                        .frame(width: half)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                    }
                }
            }
            // 頂端列：位置固定（不隨左欄移動），左右對稱；右邊分頁對齊歌詞欄右緣，兩者同高、同一條水平線
            .overlay(alignment: .top) {
                HStack {
                    Button {
                        ui.closeNowPlaying()
                    } label: {
                        Image(ph: .caretDown).font(.system(size: IconSize.toolbar))
                            .frame(width: 36, height: 36)  // 與右邊分頁同高
                            .contentShape(Circle())  // .plain 按鈕預設只有箭頭本身可點；整個圓都要能點
                    }
                    .buttonStyle(.plain)
                    .sakuraGlass(in: .circle)
                    .keyboardShortcut(.escape, modifiers: [])
                    .help("收合（Esc）")
                    Spacer()
                    // 兩個圖示按鈕：歌詞、佇列。點開著的那個就關掉（兩個都關 = 封面置中）
                    HStack(spacing: 8) {
                        ForEach(UIState.NowPlayingTab.allCases) { tab in
                            let on = ui.nowPlayingTab == tab
                            Button {
                                ui.toggleNowPlayingTab(tab)
                            } label: {
                                Image(ph: on ? tab.symbol.filled : tab.symbol)
                                    .font(.system(size: IconSize.toolbar))
                                    .foregroundStyle(on ? AnyShapeStyle(Sakura.background) : AnyShapeStyle(.primary))
                                    .frame(width: 36, height: 36)
                                    .background { if on { Circle().fill(.primary) } }
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .sakuraGlass(in: .circle)
                            .help(on ? "隱藏\(tab.title)" : "顯示\(tab.title)")
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
                .padding(.horizontal, geo.size.width * 0.09) // scale-ok：依視窗寬度
                .padding(.top, 24)
            }
        }
        .ignoresSafeArea()
    }

    private var qualityButton: some View {
        Button {
            showsSignalPath.toggle()
        } label: {
            // 燈的光暈（shadow radius = 11.2pt）讓視覺邊緣比圓點本身大一圈：圓點半徑 7 + 光暈約 8 ≈ 15pt。
            // 圓心放在距封面左緣 15pt，光暈的視覺外緣剛好貼齊封面左緣，不會凸出去
            QualityDot(quality: player.quality, size: Dot.large, glow: true)
                .frame(width: 30, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(player.track == nil)
        .popover(isPresented: $showsSignalPath, arrowEdge: .top) {
            SignalPathPanel().frame(width: 400)
        }
        .help("\(player.quality?.title ?? "檢查中")\(player.track.map { " · " + FormatBadge(track: $0, quality: nil).label } ?? "")\n點一下查看訊號路徑")
    }

    private var moreButton: some View {
        SongActionsMenu(song: player.current) {
            // 「⋯」的右緣貼齊封面右緣，和左邊的燈對稱
            Image(ph: .dotsThree).font(.system(size: IconSize.toolbar))
                .frame(width: 32, height: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private func left(cover: CGFloat) -> some View {
        VStack(spacing: 20) {
            CoverArtView(
                coverID: player.current?.coverArt, size: cover,
                pixels: NowPlayingArtwork.coverPixels)
                .elevation(.cover)
            // 標題靠左、愛心在右（同 Apple Music）；歌名最多兩行，歌手 — 專輯一行
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(player.current?.title ?? "").font(TypeRole.largeTitle.font).lineLimit(2)
                    Text([player.current?.artist, player.current?.album].compactMap { $0 }.joined(separator: " — "))
                        .font(TypeRole.headline.font.weight(.regular)).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let song = player.current {
                    let starred = model.isStarred(song)
                    Button {
                        model.setStarred(!starred, songs: [song])
                    } label: {
                        Image(ph: starred ? .heartFill : .heart)
                            .font(.system(size: IconSize.toolbar))
                            .foregroundStyle(starred ? AnyShapeStyle(Sakura.accent) : AnyShapeStyle(.secondary))
                    }
                    .buttonStyle(IconButtonStyle(minSize: 36))
                    .help(starred ? "移除星號" : "加星號")
                }
            }
            ScrubBar(compact: false)
            // 兩側：左邊品質燈（點開看訊號路徑與格式），右邊「更多」。隨機與重複移到佇列面板（屬於佇列管理）
            TransportControls(size: .regular, leading: AnyView(qualityButton), trailing: AnyView(moreButton))
                .padding(.top, 4)
        }
    }

}

/// 正在播放右側的佇列：目前曲目卡片、接下來（可拖曳排序、移除）。
struct QueuePanel: View {
    @State private var confirmsClear = false
    @Environment(AppModel.self) private var model

    private var player: PlayerController { model.player }

    var body: some View {
        let upcoming = Array(player.upcoming)
        VStack(alignment: .leading, spacing: 16) {
            if let song = player.current {
                VStack(alignment: .leading, spacing: 10) {
                    Text("正在播放").font(TypeRole.tag.font).foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        CoverArtView(coverID: song.coverArt, size: 52)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).font(TypeRole.headline.font).lineLimit(1)
                            Text([song.artist, song.album].compactMap { $0 }.joined(separator: " — "))
                                .font(TypeRole.callout.font).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if let track = player.track {
                            HStack(spacing: 6) {
                                QualityDot(quality: player.quality, glow: true)
                                Text(FormatBadge(track: track, quality: nil).label)
                            }
                            .font(TypeRole.mono.font.weight(.semibold))
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: Radius.card).fill(Sakura.field))
                }
            }
            HStack(alignment: .firstTextBaseline) {
                let total = upcoming.reduce(0) { $0 + ($1.duration ?? 0) }
                Text("接下來 · \(upcoming.count) 首 · \(total / 60) 分鐘")
                    .font(TypeRole.tag.font).foregroundStyle(.secondary)
                Spacer()
                Button { player.cycleRepeat() } label: {
                    Image(ph: player.repeatMode == .one ? .repeatOnceFill : player.repeatMode == .all ? .repeatFill : .repeat)
                        .foregroundStyle(player.repeatMode == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(Sakura.accent))
                }
                .help(player.repeatMode == .off ? "重複：關閉（點一下改為重複全部）"
                      : player.repeatMode == .all ? "重複：全部（點一下改為單曲）" : "重複：單曲（點一下關閉）")
                Button { player.toggleShuffle() } label: {
                    Image(ph: player.shuffle ? .shuffleFill : .shuffle)
                        .foregroundStyle(player.shuffle ? AnyShapeStyle(Sakura.accent) : AnyShapeStyle(.secondary))
                }
                .help(player.shuffle ? "隨機：開啟（點一下關閉，回到原本的順序）" : "隨機：關閉（點一下打亂接下來的歌）")
                Button { confirmsClear = true } label: { Image(ph: .trash) }
                    .disabled(upcoming.isEmpty)
                    .help("清除接下來的歌")
                    .accessibilityLabel("清除接下來的歌")
                    .confirmationDialog("清除接下來的 \(upcoming.count) 首歌？", isPresented: $confirmsClear, titleVisibility: .visible) {
                        Button("清除", role: .destructive) { player.clearUpcoming() }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("目前播放的歌曲和前面播過的歌都會保留。")
                    }
                    .onChange(of: upcoming.map(\.id)) { confirmsClear = false }
            }
            // 三個都用圖示（同播放列），文字放在滑鼠提示
            .buttonStyle(IconButtonStyle(minSize: 28))
            .font(.system(size: IconSize.row))
            .foregroundStyle(.secondary)

            if upcoming.isEmpty {
                Text("佇列裡沒有其他歌了").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                Spacer()
            } else {
                List {
                    ForEach(Array(upcoming.enumerated()), id: \.offset) { offset, song in
                        QueueRow(song: song)
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { player.playFromQueue(at: (player.currentIndex ?? 0) + 1 + offset) }
                            .contextMenu {
                                Button("播放") { player.playFromQueue(at: (player.currentIndex ?? 0) + 1 + offset) }
                                Button("從佇列移除") { player.removeUpcoming(at: [offset]) }
                            }
                    }
                    .onMove { player.moveUpcoming(from: $0, to: $1) }
                    .onDelete { player.removeUpcoming(at: $0) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .mask(LinearGradient(stops: [.init(color: .black, location: 0.85), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
            }
        }
    }
}

private struct QueueRow: View {
    let song: Song

    var body: some View {
        HStack(spacing: 12) {
            CoverArtView(coverID: song.coverArt, size: RowSize.coverStandard)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title).font(TypeRole.headline.font).lineLimit(1)
                Text(song.artist ?? "").font(TypeRole.caption.font).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(song.formatLabel).font(TypeRole.mono.font).foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
            Text(formatDuration(song.duration)).font(TypeRole.callout.font.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
        .frame(height: RowSize.standard)
    }
}
