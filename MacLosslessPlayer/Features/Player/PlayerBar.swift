import AudioCore
import SwiftUI

/// 工具列中央的播放器：控制鍵、目前曲目、進度、格式徽章。
struct PlayerBar: View {
    @Environment(AppModel.self) private var model
    let showSignalPath: () -> Void
    @State private var scrubbing: Double?

    private var player: PlayerController { model.player }

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                Button(action: player.previous) { Image(systemName: "backward.fill") }
                Button(action: player.togglePlayPause) {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3)
                        .frame(width: 22)
                }
                Button(action: player.next) { Image(systemName: "forward.fill") }
            }
            .buttonStyle(.borderless)
            .disabled(player.current == nil)

            CoverArtView(coverID: player.current?.coverArt, size: 30, cornerRadius: 4)

            // 工具列高度有限：只放兩行（標題・藝人＋狀態 / 進度條）
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    titleLine
                    Spacer(minLength: 4)
                    statusView
                }
                progress
            }
            .frame(width: 380)
        }
        .frame(height: 34)
        .padding(.horizontal, 6)
    }

    private var titleLine: some View {
        Group {
            if let song = player.current {
                Text(song.title).fontWeight(.medium)
                    + Text(song.artist.map { "  ·  \($0)" } ?? "").foregroundStyle(.secondary)
            } else {
                Text("沒有播放中的歌曲").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .lineLimit(1)
        .help([player.current?.title, player.current?.artist, player.current?.album].compactMap { $0 }.joined(separator: " — "))
    }

    @ViewBuilder private var statusView: some View {
        switch player.status {
        case .loading(let p):
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text(p.map { "下載 \(Int($0 * 100))%" } ?? "下載中").font(.caption2).foregroundStyle(.secondary)
            }
        case .failed(let message), .deviceLost(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.red)
                .lineLimit(1).help(message)
        default:
            HStack(spacing: 6) {
                if let p = player.streamProgress {
                    Text("下載 \(Int(p * 100))%").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                        .help("邊下載邊播放中")
                }
                if let track = player.track {
                    FormatBadge(track: track, quality: player.quality).onTapGesture(perform: showSignalPath)
                }
            }
        }
    }

    private var progress: some View {
        HStack(spacing: 6) {
            Text(formatTime(scrubbing ?? player.position)).frame(width: 36, alignment: .leading)
            Slider(
                value: Binding(get: { scrubbing ?? player.position }, set: { scrubbing = $0 }),
                in: 0...max(player.duration, 1)
            ) { editing in
                if !editing, let target = scrubbing {
                    player.seek(to: target)
                    scrubbing = nil
                }
            }
            .controlSize(.mini)
            .disabled(player.track == nil)
            Text(formatTime(player.duration)).frame(width: 36, alignment: .trailing)
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
    }
}

struct FormatBadge: View {
    let track: TrackFormat
    let quality: SignalQuality?

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(quality?.color ?? .gray).frame(width: 6, height: 6)
            Text(label)
        }
        .font(.caption2.weight(.semibold).monospaced())
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Capsule().fill(.quaternary))
        .help("\(quality?.title ?? "檢查中")（點擊查看訊號路徑）")
    }

    private var label: String {
        let rate = Song.kHz(Int(track.sampleRate))
        if let bits = track.sourceBitDepth, bits > 0, !track.isLossy { return "\(track.codecName) \(bits)/\(rate)" }
        return "\(track.codecName) \(rate)k"
    }
}

/// 工具列右側的音量：Bit-perfect 模式鎖定（請用 DAC 調整），一般模式是軟體音量。
struct VolumeControl: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var output = model.output
        if output.mode == .bitPerfect {
            Image(systemName: "lock.fill")
                .foregroundStyle(.secondary)
                .help("Bit-perfect 模式：APP 不調整音量，請用 DAC 的旋鈕")
        } else {
            HStack(spacing: 4) {
                Image(systemName: output.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(.secondary)
                Slider(value: $output.volume, in: 0...1)
                    .controlSize(.mini)
                    .frame(width: 80)
            }
            .help("軟體音量（會改變樣本值）")
        }
    }
}
