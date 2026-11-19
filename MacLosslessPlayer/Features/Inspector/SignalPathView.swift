import AudioCore
import SwiftUI

extension SignalQuality {
    var color: Color {
        switch self {
        case .bitPerfect: .purple
        case .lossless: .green
        case .enhanced: .blue
        case .highQuality: .yellow
        case .lowQuality: .red
        }
    }

    var explanation: String {
        switch self {
        case .bitPerfect: "從伺服器上的檔案到 DAC，資料完全沒有被改動。"
        case .lossless: "資料表示方式有改變，但可以完整還原。"
        case .enhanced: "套用了你開啟的處理（ReplayGain、音量），樣本值會改變。"
        case .highQuality: "路徑中有不可逆的處理（重新取樣、截斷或混音）。"
        case .lowQuality: "路徑中有有損的環節。"
        }
    }
}

/// 訊號路徑：每一步都是讀回的實際值；等級不是 Bit-perfect 時列出原因。
struct SignalPathView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let player = model.player
        VStack(spacing: 0) {
            OutputQuickControls()
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            Divider()
            content(player)
        }
    }

    @ViewBuilder private func content(_ player: PlayerController) -> some View {
        if let quality = player.quality {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header(quality)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(player.signalPath.enumerated()), id: \.element.id) { index, node in
                            NodeRow(node: node, isLast: index == player.signalPath.count - 1)
                        }
                    }
                    Divider()
                    BitPerfectChecklist()
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ContentUnavailableView(
                "訊號路徑", systemImage: "waveform.path", description: Text("開始播放後，這裡會列出從伺服器到 DAC 的每一個步驟"))
        }
    }

    private func header(_ quality: SignalQuality) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(quality.color).frame(width: 14, height: 14).padding(.top, 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(quality.title).font(.title3.weight(.semibold))
                Text(quality.explanation).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

private struct NodeRow: View {
    let node: SignalPathNode
    let isLast: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            // 時間軸：圓點＋連接線，顏色 = 這一步的等級
            VStack(spacing: 0) {
                Circle().fill(node.quality.color).frame(width: 10, height: 10).padding(.top, 4)
                if !isLast {
                    Rectangle().fill(.quaternary).frame(width: 2).frame(maxHeight: .infinity)
                }
            }
            .frame(width: 10)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(node.title).font(.callout.weight(.semibold))
                    if !node.verified {
                        Text("未驗證").font(.caption2).padding(.horizontal, 4).background(Capsule().fill(.quaternary))
                            .help("這一步無法從系統讀回實際值")
                    }
                }
                ForEach(node.lines, id: \.self) {
                    Text($0).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                }
                ForEach(node.notes, id: \.self) {
                    Label($0, systemImage: "exclamationmark.triangle.fill").font(.caption)
                        .foregroundStyle(node.quality.color)
                }
            }
            .padding(.bottom, 14)
        }
    }
}

/// 訊號路徑面板上方的快速切換：輸出裝置、獨占模式、播放模式。與設定視窗共用同一份設定。
struct OutputQuickControls: View {
    @Environment(AppModel.self) private var model
    @State private var devices: [AudioDevice] = []

    var body: some View {
        @Bindable var output = model.output
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                Text("輸出").foregroundStyle(.secondary)
                Picker("輸出裝置", selection: $output.deviceUID) {
                    Text("系統預設").tag("")
                    ForEach(devices, id: \.uid) { Text($0.name).tag($0.uid) }
                }
                .labelsHidden()
            }
            GridRow {
                Text("模式").foregroundStyle(.secondary)
                Picker("播放模式", selection: $output.mode) {
                    ForEach(OutputMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            GridRow {
                Text("獨占").foregroundStyle(.secondary)
                Toggle("獨占輸出裝置", isOn: $output.hogMode)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("播放時獨占輸出裝置，避免其他 APP 與系統提示音混入；暫停時會自動釋放")
            }
        }
        .font(.callout)
        .task { devices = (try? AudioDevice.outputDevices()) ?? [] }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            devices = (try? AudioDevice.outputDevices()) ?? []
        }
    }
}

/// 讓使用者知道還有哪些設定會影響 bit-perfect，以及 APP 管不到的部分。
struct BitPerfectChecklist: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let output = model.output
        let device = model.player.signalPath.first { $0.stage == .device }
        let core = model.player.signalPath.first { $0.stage == .coreAudio }
        VStack(alignment: .leading, spacing: 8) {
            Text("Bit-perfect 檢查清單").font(.headline)
            item(output.mode == .bitPerfect, "播放模式為 Bit-perfect", "一般模式會套用 ReplayGain／音量")
            item(output.hogMode, "獨占模式開啟", "其他 APP 與系統提示音可能混入")
            item(core.map { $0.quality == .bitPerfect } ?? false, "裝置取樣率與格式跟隨檔案", core?.notes.first)
            item(device.map { $0.quality <= .lossless } ?? false, "輸出裝置與系統音量沒有改動資料", device?.notes.first)
            Text("APP 管不到的部分：DAC 本身的處理（例如 Cayin N7 會在內部把 PCM 轉成 DSD），以及 DAC 的音量。請用 DAC 的旋鈕調整音量。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func item(_ ok: Bool, _ title: String, _ hint: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout)
                if !ok, let hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
            }
        }
    }
}
