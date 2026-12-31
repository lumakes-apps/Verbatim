import AudioCore
import SwiftUI

/// 訊號路徑 sheet：總結（大燈＋等級＋說明）→ 模式、ReplayGain → 各節點 → 圖例。
/// 只有一個高度（large）：不要停在半開，一滑就關（Android 的教訓）。
struct SignalPathSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var settings = app.settings
        let player = app.player
        NavigationStack {
            List {
                Section { summary }
                Section {
                    Picker("播放模式", selection: $settings.mode) {
                        ForEach(OutputMode.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("ReplayGain", selection: $settings.replayGain) {
                        ForEach(ReplayGainMode.allCases) { Text($0.title).tag($0) }
                    }
                    .disabled(settings.mode == .bitPerfect)
                } footer: {
                    Text(
                        settings.mode == .bitPerfect
                            ? "Bit-perfect 不做任何軟體處理，ReplayGain 不會套用；音量請用 iPhone 或 DAC 調整。"
                            : "一般模式會依 ReplayGain 調整音量，樣本值會改變（路徑標成 Enhanced）。")
                }
                if !player.signalPath.isEmpty {
                    Section("路徑") {
                        SignalPathList(nodes: player.signalPath)
                            .padding(.vertical, 4)
                    }
                }
                Section {
                    legend
                } header: {
                    Text("整條路徑取最差的一級")
                }
            }
            .navigationTitle("訊號路徑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder
    private var summary: some View {
        let player = app.player
        if let quality = player.quality {
            HStack(alignment: .top, spacing: Space.cards) {
                QualityDot(quality: quality, size: Dot.large, glow: true)
                    .padding(.top, 6)
                VStack(alignment: .leading, spacing: 4) {
                    // 實測輸出速率不符是「播放錯誤」不是音質等級：標題與說明直接講問題（同 Mac）
                    Text(player.outputRateWarning == nil ? quality.title : "播放速度異常").font(.vSection)
                    Text(player.outputRateWarning ?? SignalPath.limitingReasons(player.signalPath) ?? quality.explanation)
                        .font(.vCallout)
                        .foregroundStyle(player.outputRateWarning == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Sakura.danger))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
        } else {
            // 訊號路徑全是讀回值：暫停、停在佇列結尾時沒有輸出可以讀
            let checking = switch player.status {
            case .playing, .loading: true
            default: false
            }
            Text(checking ? "檢查中…" : "播放時顯示訊號路徑").foregroundStyle(.secondary)
        }
    }

    /// 五個等級（只用顏色表示，名稱給讀屏和這裡的說明）。
    private var legend: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: Space.inline) {
            ForEach(Array(stride(from: 0, to: SignalQuality.allCases.count, by: 3)), id: \.self) { start in
                GridRow {
                    ForEach(SignalQuality.allCases[start..<min(start + 3, SignalQuality.allCases.count)], id: \.self) {
                        quality in
                        HStack(spacing: 6) {
                            QualityDot(quality: quality)
                            Text(quality.title).font(.vCaption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// 訊號路徑：來源 → 傳輸 → 解碼 → 處理 → CoreAudio → 輸出裝置，每一步的讀回值與評等。
/// 正在播放的 sheet 和診斷頁共用；等級只用燈的顏色表示（名稱在燈的讀屏標籤裡）。
struct SignalPathList: View {
    let nodes: [SignalPathNode]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(nodes.enumerated()), id: \.element.id) { index, node in
                NodeRow(node: node, isLast: index == nodes.count - 1)
            }
        }
    }
}

private struct NodeRow: View {
    let node: SignalPathNode
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: Space.cards) {
            // 燈的圓心對齊標題第一行（subheadline 約 20pt 高）
            QualityDot(quality: node.quality, size: Dot.medium)
                .frame(width: 14)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: Space.tight) {
                HStack(spacing: 6) {
                    Text(node.title).font(.subheadline.weight(.semibold))
                    if !node.verified {
                        Text("未驗證")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .background(Capsule().fill(Sakura.field))
                    }
                }
                ForEach(Array(node.lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(node.notes.enumerated()), id: \.offset) { _, note in
                    // 字用主要文字色：黃、綠燈色當字在淺色底上看不清楚，顏色只留給圖示。
                    // 不用 Label：放在 List 列裡圖示會被拿掉
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(ph: .warningFill).foregroundStyle(node.quality.color)
                        Text(note).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.caption)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, isLast ? 0 : 14)
        }
        // 節點之間的連接線：畫在背景，才會跟著這一列的高度伸長
        .background(alignment: .topLeading) {
            if !isLast {
                Rectangle()
                    .fill(node.quality.color.opacity(0.35))
                    .frame(width: 2)
                    .padding(.top, 5 + Dot.medium + 4)
                    .padding(.bottom, 2)
                    .padding(.leading, 6)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension SignalQuality {
    /// 等級的說明（和 Mac、Android 同一套文字）。
    fileprivate var explanation: String {
        switch self {
        case .bitPerfect: "從伺服器上的檔案到 DAC，資料完全沒有被改動。"
        case .lossless: "資料表示方式有改變，但可以完整還原。"
        case .enhanced: "套用了你開啟的處理（ReplayGain、音量），樣本值會改變。"
        case .highQuality: "路徑中有不可逆的處理（重新取樣、截斷或混音）。"
        case .lowQuality: "路徑中有有損的環節。"
        }
    }
}
