import SwiftUI

/// 設定 > 快取：串流暫存（大小、上限、清除）、封面（大小、清除）、媒體庫快取（清除，下次重新下載清單）。
struct CacheSettingsPage: View {
    @Environment(AppModel.self) private var app
    @State private var audioBytes: Int64?
    @State private var coverBytes: Int64?
    @State private var confirming: Target?
    @State private var libraryCleared = false

    private enum Target { case audio, library }

    var body: some View {
        @Bindable var settings = app.settings
        Form {
            Section {
                LabeledContent("已使用", value: size(audioBytes))
                Picker("上限", selection: $settings.audioCacheLimitGB) {
                    ForEach(PlaybackSettings.audioCacheLimitChoices, id: \.self) { Text("\($0) GB").tag($0) }
                }
                Button("清除串流暫存", role: .destructive) { confirming = .audio }
                    .disabled((audioBytes ?? 0) == 0)
            } header: {
                Text("串流暫存")
            } footer: {
                Text("聽過的歌暫存在手機上，再聽不必重新下載；超過上限時先刪最久沒聽的。暫存的是伺服器送來的原始檔案，不影響音質。")
            }

            Section {
                LabeledContent("已使用", value: size(coverBytes))
                Button("清除封面", role: .destructive) {
                    ImageStore.shared.clear()
                    coverBytes = Int64(ImageStore.shared.diskUsage)
                }
                .disabled((coverBytes ?? 0) == 0)
            } header: {
                Text("封面")
            } footer: {
                Text("清除後會在需要時重新下載。")
            }

            Section {
                Button("清除媒體庫快取", role: .destructive) { confirming = .library }
            } header: {
                Text("媒體庫")
            } footer: {
                Text(
                    libraryCleared
                        ? "已清除，各頁會重新向伺服器下載清單。"
                        : "專輯、藝人、歌曲清單和聽過的歌詞存在手機上，伺服器沒重新掃描就不重抓，離線也看得到。清除後會重新下載。")
            }
        }
        .navigationTitle("快取")
        .navigationBarTitleDisplayMode(.inline)
        .task { await measure() }
        .confirmationDialog(
            confirming == .audio ? "清除串流暫存？" : "清除媒體庫快取？",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            titleVisibility: .visible,
            presenting: confirming
        ) { target in
            switch target {
            case .audio:
                Button("清除串流暫存", role: .destructive) {
                    Task {
                        await app.player.cache.clear()
                        await measure()
                    }
                }
            case .library:
                Button("清除媒體庫快取", role: .destructive) {
                    app.clearLibraryCache()
                    libraryCleared = true
                }
            }
        } message: { target in
            switch target {
            case .audio: Text("聽過的歌下次播放時要重新下載。")
            case .library: Text("專輯、藝人、歌曲清單會從伺服器重新抓取，大型媒體庫可能要一點時間。")
            }
        }
    }

    private func measure() async {
        audioBytes = await app.player.cache.totalSize()
        coverBytes = Int64(ImageStore.shared.diskUsage)
    }

    private func size(_ bytes: Int64?) -> String {
        bytes.map(SettingsView.bytes) ?? "計算中…"
    }
}
