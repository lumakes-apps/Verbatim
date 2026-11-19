import AudioCore
import SwiftUI

struct QueueView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        if player.queue.isEmpty {
            ContentUnavailableView("佇列是空的", systemImage: "list.bullet", description: Text("雙擊歌曲開始播放"))
        } else {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { index, song in
                        HStack(spacing: 10) {
                            CoverArtView(coverID: song.coverArt, size: 34, cornerRadius: 4)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(song.title).lineLimit(1)
                                    .fontWeight(index == player.currentIndex ? .semibold : .regular)
                                Text(song.artist ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            if index == player.currentIndex {
                                Image(systemName: "speaker.wave.2.fill").foregroundStyle(Color.accentColor)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { player.jump(to: index) }
                        .opacity(index < (player.currentIndex ?? 0) ? 0.5 : 1)
                        .id(index)
                    }
                }
                .onChange(of: player.currentIndex) { _, new in
                    if let new { withAnimation { proxy.scrollTo(new, anchor: .top) } }
                }
            }
        }
    }
}

/// Phase 1 的輸出鏈路摘要（全部是讀回值）。Phase 2 會換成完整的訊號路徑面板。
struct SignalPathSummaryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        if let song = player.current, let track = player.track {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    let quality = OutputCheck.evaluate(player)
                    HStack {
                        Circle().fill(quality.color).frame(width: 10, height: 10)
                        Text(quality.title).font(.headline)
                    }
                    node("來源", [
                        song.title,
                        "\(track.codecName) \(bitsText(track)) \(formatRate(track.sampleRate)) \(track.channelCount)ch",
                        "伺服器記錄：\(song.formatLabel)",
                    ])
                    node("傳輸", [
                        "format=raw（不轉碼）",
                        player.sizeMismatch ? "⚠️ 大小與伺服器記錄不符" : "大小與伺服器記錄一致",
                    ])
                    node("解碼", ["AudioToolbox → Float32 \(formatRate(track.sampleRate))"])
                    if let output = player.output {
                        node("CoreAudio", [
                            "裝置取樣率：\(output.nominalSampleRate.map { formatRate($0) } ?? "?")（讀回）",
                            "實體格式：\(output.physicalFormat.map(describe) ?? "?")（讀回）",
                            "獨占：\(output.hoggedByMe ? "本 APP" : "未開啟")",
                        ])
                    }
                    node("裝置", [player.deviceName, "Underrun：\(player.underruns) 次"])
                    let problems = OutputCheck.problems(player)
                    if !problems.isEmpty {
                        node("問題", problems)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView("訊號路徑", systemImage: "waveform.path", description: Text("開始播放後顯示輸出鏈路"))
        }
    }

    private func bitsText(_ t: TrackFormat) -> String {
        guard let b = t.sourceBitDepth, b != 0 else { return "" }
        return b < 0 ? "Float\(-b)" : "\(b)-bit"
    }

    private func node(_ title: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(lines, id: \.self) { Text($0).font(.callout).textSelection(.enabled) }
        }
    }
}
