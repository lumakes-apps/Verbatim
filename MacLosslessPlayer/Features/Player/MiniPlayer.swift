import SwiftUI

/// 選單列的迷你播放器：目前曲目、格式／訊號路徑等級、播放控制。
struct MiniPlayerView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                CoverArtView(coverID: player.current?.coverArt, size: 56, cornerRadius: 6)
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.current?.title ?? "沒有播放中的歌曲").font(.callout.weight(.semibold)).lineLimit(1)
                    Text(player.current?.artist ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let track = player.track {
                        FormatBadge(track: track, quality: player.quality)
                    }
                }
                Spacer(minLength: 0)
            }
            ProgressView(value: min(player.position, max(player.duration, 0.01)), total: max(player.duration, 0.01))
                .controlSize(.small)
            HStack {
                Text(formatTime(player.position)).monospacedDigit()
                Spacer()
                HStack(spacing: 14) {
                    Button(action: player.previous) { Image(systemName: "backward.fill") }
                    Button(action: player.togglePlayPause) {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
                    }
                    Button(action: player.next) { Image(systemName: "forward.fill") }
                }
                .buttonStyle(.borderless)
                .disabled(player.current == nil)
                Spacer()
                Text(formatTime(player.duration)).monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if case .failed(let message) = player.status {
                Text(message).font(.caption).foregroundStyle(.red)
            } else if case .deviceLost(let message) = player.status {
                Text(message).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(14)
        .frame(width: 300)
    }
}
