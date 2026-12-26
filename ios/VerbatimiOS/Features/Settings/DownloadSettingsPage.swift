import SwiftUI

/// 設定 > 下載：同時下載幾首、只在 Wi‑Fi 下載、已下載的大小、查看已下載的內容、移除全部下載（要確認）。見 docs/IOS-DOWNLOADS.md。
struct DownloadSettingsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    @State private var confirming = false

    var body: some View {
        @Bindable var downloads = app.downloads
        let store = downloads.store
        Form {
            Section {
                Picker("同時下載", selection: $downloads.parallel) {
                    ForEach(DownloadManager.parallelChoices, id: \.self) { Text("\($0) 首").tag($0) }
                }
            } footer: {
                // App 自己排隊（docs/DOWNLOADS-V2.md）：前景照設定值，背景一次交給系統一批（DownloadPolicy.backgroundBatch）
                Text(
                    "App 開著時照這個數量一首一首接著下載（http:// 和 HTTPS 伺服器都一樣）。切到背景後一次交給系統 \(DownloadPolicy.backgroundBatch) 首，由系統安排：插電、用 Wi‑Fi 時通常照常下載，用行動網路或沒插電時可能晚一點才開始。"
                )
            }

            Section {
                Toggle("只在 Wi‑Fi 下載", isOn: $downloads.wifiOnly)
            } footer: {
                Text("打開時不用行動數據下載；沒有 Wi‑Fi 時，下載會等連上 Wi‑Fi 再繼續。")
            }

            Section {
                LabeledContent("已使用", value: SettingsView.bytes(store.totalSize))
                // 「已下載」頁在分頁的導覽堆疊裡：關掉設定再推進去
                Button("查看已下載的內容") { nav.open(.downloads) }
                Button("移除全部下載", role: .destructive) { confirming = true }
                    .disabled(store.collections.isEmpty)
            } header: {
                Text("已下載")
            } footer: {
                Text("下載的歌一直存在手機上，系統不會自動清掉，也不會備份到 iCloud。移除後要播放會改用串流。")
            }
        }
        .navigationTitle("下載")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("移除全部下載？", isPresented: $confirming, titleVisibility: .visible) {
            Button("移除全部下載", role: .destructive) { downloads.removeAll() }
        } message: {
            Text("已下載的 \(store.records.count) 首歌都會刪除（所有伺服器），進行中的下載也會取消。")
        }
    }
}
