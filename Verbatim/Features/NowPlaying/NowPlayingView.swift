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
            // 左欄其他元素（品質標籤、標題、進度、控制鍵與間距）約 300pt，上下各留 72pt；剩下的給封面。
            // 右側都關時封面置中，可以再大一點
            let showsSide = ui.nowPlayingTab != nil
            let cover = max(
                140, min(showsSide ? 420 : 520, geo.size.height - 144 - 300, geo.size.width * (showsSide ? 0.32 : 0.5)))
            ZStack {
                Sakura.background
                BlurredArtwork(coverID: player.current?.coverArt, blur: 120, opacity: 0.95).scaleEffect(1.3)
                Rectangle().fill(Sakura.background.opacity(0.55))

                HStack(alignment: .center, spacing: geo.size.width * 0.06) {
                    left(cover: cover)
                        .frame(width: cover)
                        .padding(.vertical, 72)
                    if let tab = ui.nowPlayingTab {
                        Group {
                            switch tab {
                            case .lyrics: LyricsView(large: true)
                            case .queue: QueuePanel()
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.vertical, 96)
                        .transition(.opacity.combined(with: .move(edge: .trailing)))
                    }
                }
                .frame(maxWidth: .infinity)  // 右側都關時左欄自然置中
                .padding(.horizontal, geo.size.width * 0.09)
            }
            // 頂端列：左邊收合鍵對齊封面左緣，右邊分頁對齊歌詞欄右緣，兩者同高、同一條水平線
            .overlay(alignment: .top) {
                HStack {
                    Button {
                        ui.closeNowPlaying()
                    } label: {
                        Image(systemName: "chevron.down").font(.system(size: 13, weight: .semibold))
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
                                Image(systemName: tab.symbol)
                                    .font(.system(size: 14, weight: .semibold))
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
                .padding(.horizontal, geo.size.width * 0.09)
                .padding(.top, 22)
            }
        }
        .ignoresSafeArea()
    }

    private func left(cover: CGFloat) -> some View {
        VStack(spacing: 20) {
            CoverArtView(
                coverID: player.current?.coverArt, size: cover, cornerRadius: 14,
                pixels: NowPlayingArtwork.coverPixels)
                .shadow(color: .black.opacity(0.35), radius: 40, y: 24)
            // 置中：跟封面、動作列、播放鍵共用同一條中軸。歌名最多兩行，歌手 — 專輯維持一行
            VStack(alignment: .center, spacing: 4) {
                Text(player.current?.title ?? "").font(.system(size: 28, weight: .bold)).lineLimit(2)
                    .multilineTextAlignment(.center)
                Text([player.current?.artist, player.current?.album].compactMap { $0 }.joined(separator: " — "))
                    .font(.title3).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            // 動作列：品質標籤（點開訊號路徑）＋星號。屬於內容，用平面樣式（玻璃只給浮動的操作層）
            HStack(spacing: 10) {
                if let track = player.track {
                    Button {
                        showsSignalPath.toggle()
                    } label: {
                        HStack(spacing: 10) {
                            QualityDot(quality: player.quality, size: 9)
                            Text(player.quality?.title ?? "檢查中").font(.system(size: 13, weight: .semibold))
                            Text(FormatBadge(track: track, quality: nil).label)
                                .font(.system(size: 12).monospaced()).foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 34)
                        .background(Capsule().fill(Sakura.field))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("輸出到 \(player.deviceName)，點開查看訊號路徑")
                    .popover(isPresented: $showsSignalPath, arrowEdge: .bottom) {
                        SignalPathPanel().frame(width: 400)
                    }
                }
                if let song = player.current {
                    let starred = model.isStarred(song)
                    Button {
                        model.setStarred(!starred, songs: [song])
                    } label: {
                        Image(systemName: starred ? "heart.fill" : "heart")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(starred ? AnyShapeStyle(Sakura.accent) : AnyShapeStyle(.secondary))
                            .frame(width: 34, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(starred ? "移除星號" : "加星號")
                }
                SongActionsMenu(song: player.current) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
            }
            ScrubBar(compact: false)
            TransportControls(size: .regular).padding(.top, 4)
        }
    }

}

/// 正在播放右側的佇列：目前曲目卡片、接下來（可拖曳排序、移除）。
struct QueuePanel: View {
    @Environment(AppModel.self) private var model

    private var player: PlayerController { model.player }

    var body: some View {
        let upcoming = Array(player.upcoming)
        VStack(alignment: .leading, spacing: 18) {
            if let song = player.current {
                VStack(alignment: .leading, spacing: 10) {
                    Text("正在播放").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        CoverArtView(coverID: song.coverArt, size: 52, cornerRadius: 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).font(.system(size: 16, weight: .bold)).lineLimit(1)
                            Text([song.artist, song.album].compactMap { $0 }.joined(separator: " — "))
                                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if let track = player.track {
                            HStack(spacing: 6) {
                                QualityDot(quality: player.quality, size: 7)
                                Text(FormatBadge(track: track, quality: nil).label)
                            }
                            .font(.system(size: 11, weight: .semibold).monospaced())
                            .foregroundStyle(.secondary)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Sakura.field))
                }
            }
            HStack(alignment: .firstTextBaseline) {
                let total = upcoming.reduce(0) { $0 + ($1.duration ?? 0) }
                Text("接下來 · \(upcoming.count) 首 · \(total / 60) 分鐘")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("隨機排序") { player.shuffleUpcoming() }.disabled(upcoming.count < 2)
                Button("清除") { player.clearUpcoming() }.disabled(upcoming.isEmpty)
            }
            .buttonStyle(.plain)
            .font(.system(size: 13, weight: .semibold))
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
                            .onTapGesture(count: 2) { player.jump(to: (player.currentIndex ?? 0) + 1 + offset) }
                            .contextMenu {
                                Button("播放") { player.jump(to: (player.currentIndex ?? 0) + 1 + offset) }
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
            CoverArtView(coverID: song.coverArt, size: 40, cornerRadius: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(song.artist ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(song.formatLabel).font(.system(size: 11).monospaced()).foregroundStyle(.secondary)
                .frame(width: 84, alignment: .leading)
            Text(formatDuration(song.duration)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
        .frame(height: 50)
    }
}
