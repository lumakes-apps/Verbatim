import SwiftUI

/// 設定 > 播放：模式（Bit-perfect／一般）、ReplayGain、防止破音。設定存在 `PlaybackSettings`，改了立刻重新套用到目前這首。
struct PlaybackSettingsPage: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var settings = app.settings
        let bitPerfect = settings.mode == .bitPerfect
        Form {
            Section {
                Picker("模式", selection: $settings.mode) {
                    ForEach(OutputMode.allCases) { mode in
                        VStack(alignment: .leading, spacing: Space.tight) {
                            Text(mode.title)
                            Text(mode == .bitPerfect ? "App 不改動任何樣本" : "可以套用 ReplayGain")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .tag(mode)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("模式")
            } footer: {
                // 誠實寫出 iOS 的限制：系統混音器一定在路徑上，訊號路徑也照這個標示
                Text(
                    bitPerfect
                        ? "不套用 ReplayGain、不調整音量，檔案的樣本原樣交給 iOS。iOS 一定會經過系統混音器：系統音量不是最大時會縮放樣本；還沒實機證明資料完全沒變之前，訊號路徑最高只標 Lossless。"
                        : "依 ReplayGain 標籤調整每首歌的音量，訊號路徑會標示為 Enhanced。")
            }

            Section {
                Picker("ReplayGain", selection: $settings.replayGain) {
                    ForEach(ReplayGainMode.allCases) { Text($0.title).tag($0) }
                }
                Toggle("防止破音", isOn: $settings.preventClipping)
                    .disabled(settings.replayGain == .off)
            } footer: {
                Text(
                    bitPerfect
                        ? "Bit-perfect 模式不套用 ReplayGain。要用請把模式切到「一般」。"
                        : "專輯：整張專輯用同一個增益，保留歌曲之間的大小聲差異。防止破音：依標籤裡的峰值限制增益，套用後不超過 0 dBFS。")
            }
            .disabled(bitPerfect)
        }
        .navigationTitle("播放")
        .navigationBarTitleDisplayMode(.inline)
    }
}
