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
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.red)
                .lineLimit(1).help(message)
        default:
            if let track = player.track {
                FormatBadge(track: track, quality: OutputCheck.evaluate(player)).onTapGesture(perform: showSignalPath)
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
    let quality: OutputCheck.Quality

    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(quality.color).frame(width: 6, height: 6)
            Text(label)
        }
        .font(.caption2.weight(.semibold).monospaced())
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(Capsule().fill(.quaternary))
        .help("\(quality.title)（點擊查看輸出鏈路）")
    }

    private var label: String {
        let rate = Song.kHz(Int(track.sampleRate))
        if let bits = track.sourceBitDepth, bits > 0, !track.isLossy { return "\(track.codecName) \(bits)/\(rate)" }
        return "\(track.codecName) \(rate)k"
    }
}

/// Phase 1 的簡易判定（Phase 2 會換成完整的訊號路徑評等）。
enum OutputCheck {
    enum Quality {
        case bitPerfect, altered, lossySource
        var color: Color {
            switch self {
            case .bitPerfect: .purple
            case .altered: .orange
            case .lossySource: .yellow
            }
        }
        var title: String {
            switch self {
            case .bitPerfect: "Bit-perfect"
            case .altered: "輸出有被改動"
            case .lossySource: "來源為有損格式"
            }
        }
    }

    @MainActor
    static func evaluate(_ player: PlayerController) -> Quality {
        problems(player).isEmpty ? ((player.track?.isLossy ?? false) ? .lossySource : .bitPerfect) : .altered
    }

    @MainActor
    static func problems(_ player: PlayerController) -> [String] {
        guard let track = player.track, let output = player.output else { return [] }
        var list: [String] = []
        if output.nominalSampleRate != track.sampleRate {
            list.append("裝置取樣率 \(output.nominalSampleRate.map { formatRate($0) } ?? "?") ≠ 檔案 \(formatRate(track.sampleRate))，會被重新取樣")
        }
        if let pf = output.physicalFormat, let cap = losslessCapacityBits(pf), let bits = track.sourceBitDepth,
            bits > 0, !track.isLossy, cap < bits
        {
            list.append("裝置實體格式只有 \(cap)-bit")
        }
        if !output.hoggedByMe { list.append("沒有獨占裝置，其他 APP 的聲音可能混入") }
        if player.sizeMismatch { list.append("下載大小與伺服器記錄不同，可能被轉碼") }
        list.append(contentsOf: output.problems)
        return list
    }
}
