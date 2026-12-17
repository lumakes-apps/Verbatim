import SwiftUI

/// 一般播放清單的編輯視窗：名稱與封面。
struct PlaylistEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var name: String
    /// nil = 伺服器不支援換封面（不是 Navidrome），不顯示封面欄。
    var cover: (id: String?, hasUploaded: Bool)?
    /// 回傳錯誤訊息；nil 代表成功。
    let save: (String, CoverChange?) async -> String?
    /// 有傳入時左下角顯示「刪除播放清單…」；回傳錯誤訊息，nil 代表成功。
    var delete: (() async -> String?)? = nil
    @State private var coverChange: CoverChange?
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("編輯播放清單").font(.headline)
            TextField("名稱", text: $name, prompt: Text("播放清單名稱")).textFieldStyle(.roundedBorder).font(.title3)
            if let cover {
                CoverField(coverID: cover.id, hasUploaded: cover.hasUploaded, change: $coverChange)
            }
            HStack {
                if let delete {
                    DeletePlaylistButton(name: name, delete: delete, error: $error, disabled: saving)
                }
                if let error { Text(error).foregroundStyle(Sakura.danger).font(.callout).lineLimit(3) }
                Spacer()
                Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(saving ? "儲存中…" : "儲存") {
                    saving = true
                    error = nil
                    Task {
                        error = await save(name.trimmingCharacters(in: .whitespaces), coverChange)
                        saving = false
                        if error == nil { dismiss() }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.top, 6)
        }
        .padding(24)
        .frame(width: 520)
    }
}

/// 編輯視窗左下角的刪除鈕（macOS 慣例：危險操作放左下，跟取消／儲存分開）。按下先確認。
struct DeletePlaylistButton: View {
    @Environment(\.dismiss) private var dismiss
    let name: String
    let delete: () async -> String?
    @Binding var error: String?
    var disabled = false
    @State private var confirming = false
    @State private var deleting = false

    var body: some View {
        Button(deleting ? "刪除中…" : "刪除播放清單…", role: .destructive) { confirming = true }
            .foregroundStyle(Sakura.danger)
            .disabled(disabled || deleting)
            .confirmationDialog("刪除「\(name)」？", isPresented: $confirming) {
                Button("刪除播放清單", role: .destructive) {
                    deleting = true
                    Task {
                        error = await delete()
                        deleting = false
                        if error == nil { dismiss() }
                    }
                }
            } message: {
                Text("伺服器上的播放清單會被刪除，歌曲本身不受影響。")
            }
    }
}
