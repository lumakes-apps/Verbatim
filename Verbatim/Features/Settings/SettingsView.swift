import AudioCore
import SwiftUI

/// 設定視窗：macOS 標準的分頁式設定（上方一排圖示）。
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TabView {
            Tab("播放", image: PhosphorName.speakerHifi.asset) { PlaybackSettings() }
            Tab("一般", image: PhosphorName.gear.asset) { GeneralSettings() }
            Tab("遙控", image: PhosphorName.deviceMobile.asset) {
                Form { RemoteSettingsSection(remote: model.remote) }.formStyle(.grouped)
            }
            Tab("快取", image: PhosphorName.database.asset) { CacheSettings() }
        }
        .frame(width: 500)
        .frame(minHeight: 360)
    }
}

/// 輸出裝置、獨占、播放模式與增益。
private struct PlaybackSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var output = model.output
        Form {
            Section("輸出") {
                Picker("輸出裝置", selection: $output.deviceUID) {
                    if !output.deviceUID.isEmpty && !output.devices.contains(where: { $0.uid == output.deviceUID }) {
                        // 保留暫用狀態的 tag，使用者仍能明確改選永久跟隨系統預設。
                        Text(output.deviceLabel).tag(output.deviceUID).disabled(true)
                    }
                    Text(output.deviceUID.isEmpty ? output.deviceLabel : "系統預設").tag("")
                    ForEach(output.devices, id: \.uid) { device in
                        Text("\(device.name)（\(device.transportName)）").tag(device.uid)
                    }
                }
                OutputRatePicker()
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
        }
        .formStyle(.grouped)
    }
}

private struct GeneralSettings: View {
    @AppStorage("showsMenuBarPlayer") private var showsMenuBarPlayer = true

    var body: some View {
        Form {
            Section {
                Toggle("在選單列顯示迷你播放器", isOn: $showsMenuBarPlayer)
            }
            UpdateSettingsSection()
        }
        .formStyle(.grouped)
    }
}

/// 各類快取的大小與清除（與側欄伺服器選單的「清除快取」同一套）。
private struct CacheSettings: View {
    @Environment(AppModel.self) private var model
    @State private var confirmingLibrary = false

    var body: some View {
        @Bindable var downloads = model.downloads
        Form {
            Section {
                Picker("同時下載", selection: $downloads.parallel) {
                    ForEach(DownloadStore.parallelChoices, id: \.self) { Text("\($0) 首").tag($0) }
                }
            } header: {
                Text("下載")
            } footer: {
                Text("同時下載幾首歌，每首一條連線。伺服器或網路比較慢時可以調低。").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach([ImageKind.artist, .album, .song, .playlist], id: \.self) { kind in
                    row(kind.title, .images(kind))
                }
                row("所有圖片", .allImages)
            } header: {
                Text("圖片")
            } footer: {
                Text("封面與藝人照片，清除後會在需要時重新下載。").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                row("串流暫存音檔", .streamedAudio)
                HStack {
                    Text("媒體庫資料")
                    Spacer()
                    size(.library)
                    Button("清除並重新同步…") { confirmingLibrary = true }
                        .disabled((model.cacheUsage[.library] ?? 0) == 0)
                }
            } header: {
                Text("音樂與媒體庫")
            } footer: {
                Text("串流暫存音檔是聽過的歌，再聽時不必重新下載；「已下載」的歌不在這裡，請到「已下載」頁管理。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshCacheUsage() }
        .confirmationDialog("清除媒體庫資料？", isPresented: $confirmingLibrary) {
            Button("清除並重新同步") { model.clearCache(.library) }
        } message: {
            Text("專輯、藝人、歌曲列表會從伺服器重新抓取，大型媒體庫可能需要一點時間。")
        }
    }

    private func row(_ title: String, _ item: AppModel.CacheItem) -> some View {
        HStack {
            Text(title)
            Spacer()
            size(item)
            Button("清除") { model.clearCache(item) }
                .disabled((model.cacheUsage[item] ?? 0) == 0)
        }
    }

    private func size(_ item: AppModel.CacheItem) -> some View {
        Text(model.cacheUsage[item].map { $0.formatted(.byteCount(style: .file)) } ?? "計算中…")
            .foregroundStyle(.secondary).monospacedDigit()
    }
}
