import AudioCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var devices: [AudioDevice] = []
    @State private var cacheSize: Int64?
    @AppStorage("showsMenuBarPlayer") private var showsMenuBarPlayer = true

    var body: some View {
        @Bindable var output = model.output
        Form {
            Section("輸出") {
                Picker("輸出裝置", selection: $output.deviceUID) {
                    Text("系統預設").tag("")
                    ForEach(devices, id: \.uid) { device in
                        Text("\(device.name)（\(device.transportName)）").tag(device.uid)
                    }
                }
                Toggle(isOn: $output.hogMode) {
                    Text("獨占模式")
                    Text("播放時獨占輸出裝置，避免其他 APP 和系統提示音混入。開啟時其他 APP 會沒有聲音。")
                }
            }
            Section("播放模式") {
                Picker("模式", selection: $output.mode) {
                    ForEach(OutputMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(output.mode == .bitPerfect
                    ? "資料原樣送到 DAC：不套用 ReplayGain、不調整音量。請用 DAC 調音量。"
                    : "允許 ReplayGain 與軟體音量；訊號路徑會標示為 Enhanced。")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("ReplayGain", selection: $output.replayGain) {
                    ForEach(ReplayGainMode.allCases) { Text($0.title).tag($0) }
                }
                .disabled(output.mode == .bitPerfect)
                Toggle("避免削波", isOn: $output.preventClipping)
                    .disabled(output.mode == .bitPerfect || output.replayGain == .off)
            }
            Section("一般") {
                Toggle("在選單列顯示迷你播放器", isOn: $showsMenuBarPlayer)
            }
            RemoteSettingsSection(remote: model.remote)
            Section("快取") {
                LabeledContent("目前大小", value: cacheSize.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "計算中…")
                Button("清除快取") {
                    Task {
                        await model.player.cache.clear()
                        cacheSize = await model.player.cache.totalSize()
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .task {
            devices = (try? AudioDevice.outputDevices()) ?? []
            cacheSize = await model.player.cache.totalSize()
        }
    }
}
