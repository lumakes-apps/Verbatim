import SwiftUI

/// 設定 > 伺服器：已加入的伺服器（點一下切換、往左滑移除）、加入伺服器、目前伺服器的資訊、重新整理媒體庫、登出。
struct ServerSettingsPage: View {
    @Environment(AppModel.self) private var app
    @Environment(Navigator.self) private var nav
    /// 等使用者確認要移除的伺服器（左滑移除與「登出並移除」共用）。
    @State private var removing: ServerProfile?
    @State private var refreshed = false

    var body: some View {
        Form {
            Section {
                ForEach(app.servers.profiles) { profile in
                    Button {
                        app.switchServer(profile.id)
                    } label: {
                        ServerProfileRow(profile: profile, isCurrent: profile.id == app.servers.currentID)
                    }
                    .swipeActions {
                        // 不用 destructive role：那會先把列刪掉，使用者在確認時按取消列就不見了
                        Button { removing = profile } label: { Label("移除", ph: .trash) }
                            .tint(Sakura.danger)
                    }
                }
                NavigationLink(value: SettingsPage.addServer) { SettingsLabel("加入伺服器", icon: .plus) }
            } header: {
                Text("已加入的伺服器")
            } footer: {
                Text("點一下切換伺服器，往左滑可以移除。")
            }

            if let profile = app.servers.current {
                Section(profile.name) {
                    LabeledContent("網址") {
                        Text(profile.baseURL.absoluteString).textSelection(.enabled)
                    }
                    LabeledContent("帳號", value: profile.username)
                    switch app.connection {
                    case .connected(let info, let latency):
                        LabeledContent("版本", value: Self.version(info))
                        LabeledContent("API", value: info.openSubsonic ? "OpenSubsonic" : "Subsonic")
                        LabeledContent("延遲", value: "\(latency) ms")
                    case .connecting:
                        LabeledContent("狀態", value: "連線中…")
                    case .failed(let message):
                        LabeledContent("狀態") { Text(message).foregroundStyle(Sakura.danger) }
                    case .noServer:
                        EmptyView()
                    }
                }

                Section {
                    Button {
                        app.refreshLibrary()
                        refreshed = true
                    } label: {
                        SettingsLabel("重新整理媒體庫", icon: .arrowClockwise)
                    }
                } footer: {
                    Text(
                        refreshed
                            ? "已重新整理，各頁會向伺服器重新抓取。"
                            : "伺服器加了新歌、App 裡還看不到時使用：不等伺服器重新掃描，各頁直接向伺服器重新抓取。")
                }

                Section {
                    Button(role: .destructive) {
                        removing = profile
                    } label: {
                        HStack(spacing: Space.row) {
                            SettingsIcon(.signOut, tint: Sakura.danger)
                            Text("登出並移除這台伺服器")
                        }
                    }
                }
            }
        }
        .navigationTitle("伺服器")
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.ping() }
        .refreshable { await app.ping() }
        .confirmationDialog(
            removing.map { "登出並移除「\($0.name)」？" } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { profile in
            Button("登出並移除", role: .destructive) { remove(profile) }
        } message: { _ in
            Text("這台伺服器的密碼與媒體庫清單會從手機刪除。已暫存的歌和封面會留著，可以到「快取」清除。")
        }
    }

    private func remove(_ profile: ServerProfile) {
        // 移除最後一台：整個 App 回到登入畫面，先關掉設定，免得之後重新登入時 sheet 又自己跳出來
        if app.servers.profiles.count == 1 { nav.showsSettings = false }
        app.removeServer(profile.id)
    }

    /// 「Navidrome 0.58.0」：type 是小寫的伺服器名稱（OpenSubsonic 才有）。
    static func version(_ info: ServerInfo) -> String {
        let name = info.type.map { $0.prefix(1).uppercased() + $0.dropFirst() }
        let text = [name, info.serverVersion].compactMap { $0 }.joined(separator: " ")
        return text.isEmpty ? "—" : text
    }
}

/// 已加入的伺服器列：名稱、帳號＠主機；目前使用中的打勾。
private struct ServerProfileRow: View {
    let profile: ServerProfile
    let isCurrent: Bool

    var body: some View {
        HStack(spacing: Space.row - 2) {
            SettingsIcon(.hardDrives)
            VStack(alignment: .leading, spacing: Space.tight) {
                // 用 Color.primary：在 Form 的按鈕裡 .primary 是相對於強調色的層級，會整列變粉紅
                Text(profile.name).foregroundStyle(Color.primary).lineLimit(1)
                Text("\(profile.username) · \(profile.baseURL.host() ?? profile.baseURL.absoluteString)")
                    .font(.subheadline).foregroundStyle(Color.secondary).lineLimit(1)
            }
            Spacer()
            if isCurrent {
                Image(ph: .check).font(.body.weight(.semibold)).foregroundStyle(Sakura.accent)
                    .accessibilityLabel("使用中")
            }
        }
    }
}
