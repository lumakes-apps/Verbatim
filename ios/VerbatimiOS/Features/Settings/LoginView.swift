import SwiftUI

/// 連線到 Navidrome：第一次開 App（還沒有伺服器）是整個畫面；設定 > 伺服器 > 加入伺服器也用這個。
/// 網址、帳號強制英文鍵盤：注音輸入法會吃掉字母（Android 的教訓）。
struct LoginView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// 從設定加入伺服器時為 true：成功後關掉這頁。
    var dismissOnSuccess = false
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var name = ""
    @State private var connecting = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("伺服器網址", text: $address)
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("帳號", text: $username)
                    .keyboardType(.asciiCapable)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("密碼", text: $password)
                    .textContentType(.password)
                TextField("名稱（選填）", text: $name)
            } footer: {
                Text(verbatim: "區網的伺服器可以用 http://192.168.1.10:4533 這種網址；網際網路上的伺服器要用 https。")
            }
            Section {
                Button {
                    Task { await signIn() }
                } label: {
                    HStack {
                        Text("連線")
                        if connecting {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(connecting || address.isEmpty || username.isEmpty || password.isEmpty)
            } footer: {
                if let error { Text(error).foregroundStyle(.red) }
            }
        }
        // 從設定加入時標題跟著那一列的文字
        .navigationTitle(dismissOnSuccess ? "加入伺服器" : "連線到 Navidrome")
    }

    private func signIn() async {
        connecting = true
        error = nil
        defer { connecting = false }
        do {
            try await app.signIn(name: name, address: address, username: username, password: password)
            if dismissOnSuccess { dismiss() }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
