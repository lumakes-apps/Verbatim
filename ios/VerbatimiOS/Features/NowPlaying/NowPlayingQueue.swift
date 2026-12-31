import SwiftUI

/// 佇列面板：隨機、重複兩顆膠囊 →「接下來播放 · N 首」＋清除 → 接下來的歌（長按拖曳排序、往左滑移除、點一下跳過去播）。
/// 只列「接下來」：目前這首不能被換掉或刪掉（PlayerController 的佇列編輯也只動這部分）。
struct NowPlayingQueue: View {
    @Environment(AppModel.self) private var app
    @State private var confirmsClear = false

    var body: some View {
        let player = app.player
        let upcoming = Array(player.upcoming)
        VStack(alignment: .leading, spacing: 16) {
            modeToggles
            HStack(alignment: .firstTextBaseline, spacing: Space.inline) {
                Text("接下來播放").font(.vSection)
                Text("\(upcoming.count) 首").font(.subheadline).foregroundStyle(Sakura.text2)
                Spacer()
                if !upcoming.isEmpty {
                    Button("清除") { confirmsClear = true }
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Sakura.accent)
                        .confirmationDialog(
                            "清除接下來的 \(upcoming.count) 首歌？", isPresented: $confirmsClear, titleVisibility: .visible
                        ) {
                            Button("清除", role: .destructive) { player.clearUpcoming() }
                        } message: {
                            Text("目前播放的歌曲和前面播過的歌都會保留。")
                        }
                        .onChange(of: upcoming.map(\.id)) { confirmsClear = false }
                }
            }
            if upcoming.isEmpty {
                Text("接下來沒有歌了").foregroundStyle(Sakura.text2)
                Spacer(minLength: 0)
            } else {
                list(upcoming)
            }
        }
    }

    /// 隨機（開關：打開只打亂接下來的歌，關掉回原順序）、重複（關 → 全部 → 單曲）。開啟時是強調色的實心膠囊。
    private var modeToggles: some View {
        let player = app.player
        let mode = player.repeatMode
        return HStack(spacing: Space.cards) {
            let shuffleButton = Button {
                player.toggleShuffle()
            } label: {
                Label("隨機", ph: player.shuffle ? .shuffleFill : .shuffle)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(player.shuffle ? Sakura.onAccent : Sakura.text)
            }
            .accessibilityValue(player.shuffle ? "開啟" : "關閉")
            .accessibilityIdentifier("queue.shuffle")
            if player.shuffle {
                shuffleButton.buttonStyle(.glassProminent)
            } else {
                shuffleButton.buttonStyle(.glass)
            }

            let repeatButton = Button {
                player.cycleRepeat()
            } label: {
                Label(mode == .one ? "單曲重複" : "重複", ph: mode.repeatIcon)
                    .frame(maxWidth: .infinity)
                    // 開啟時是強調色實心底，字要用 onAccent 才看得清楚
                    .foregroundStyle(mode == .off ? Sakura.text : Sakura.onAccent)
            }
            .accessibilityValue(mode.repeatTitle)
            if mode == .off {
                repeatButton.buttonStyle(.glass)
            } else {
                repeatButton.buttonStyle(.glassProminent)
            }
        }
        .font(.vCallout.weight(.bold))
        .controlSize(.large)
    }

    private func list(_ upcoming: [Song]) -> some View {
        let player = app.player
        let base = (player.currentIndex ?? 0) + 1
        return List {
            // 同一首歌可能出現兩次：id 用位置，不用歌曲 id
            ForEach(Array(upcoming.enumerated()), id: \.offset) { offset, song in
                Button {
                    player.playFromQueue(at: base + offset)
                } label: {
                    QueueRow(song: song)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowSeparatorTint(Sakura.line)
            }
            // List 只在放手時呼叫 onMove：拖到一半佇列不會被重排（Android 的教訓）
            .onMove { player.moveUpcoming(from: $0, to: $1) }
            .onDelete { player.removeUpcoming(at: $0) }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .mask(
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: 0.03),
                    .init(color: .black, location: 0.9), .init(color: .clear, location: 1),
                ], startPoint: .top, endPoint: .bottom)
        )
    }
}

/// 佇列列（標準列 56）：封面 44、標題、藝人、右側格式。不用 SongRow：它用歌曲 id 判斷「播放中」，
/// 同一首歌排在後面時也會被標成播放中。
private struct QueueRow: View {
    let song: Song

    var body: some View {
        HStack(spacing: Space.row - 2) {
            CoverImage(coverArt: song.coverArt, size: RowSize.coverStandard)
            VStack(alignment: .leading, spacing: Space.tight) {
                Text(song.title).foregroundStyle(Sakura.text).lineLimit(1)
                Text(song.artist ?? "").font(.subheadline).foregroundStyle(Sakura.text2).lineLimit(1)
            }
            Spacer(minLength: Space.inline)
            FormatStack(song: song)
        }
        .frame(minHeight: RowSize.standard - 2 * 6)
        .contentShape(Rectangle())
    }
}
