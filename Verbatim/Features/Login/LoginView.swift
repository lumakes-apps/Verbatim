import SwiftUI

struct LoginView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let canCancel: Bool

    @State private var name = ""
    @State private var serverURL = ""
    @State private var username = ""
    @State private var password = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("連線到 Navidrome").font(.title2.weight(.semibold))
            Form {
                TextField("伺服器網址", text: $serverURL, prompt: Text("https://music.example.com"))
                    .textContentType(.URL)
                TextField("帳號", text: $username)
                    .textContentType(.username)
                SecureField("密碼", text: $password)
                    .textContentType(.password)
                TextField("名稱（選填）", text: $name, prompt: Text("例如：家裡"))
            }
            .formStyle(.grouped)
            .disabled(isConnecting)

            Text("密碼存在 macOS Keychain，只用來產生每次請求的驗證 token。")
                .font(.caption).foregroundStyle(.secondary)
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red).font(.callout)
            }
            HStack {
                if isConnecting { ProgressView().controlSize(.small) }
                Spacer()
                if canCancel {
                    Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                }
                Button("連線") { connect() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(serverURL.isEmpty || username.isEmpty || password.isEmpty || isConnecting)
            }
        }
        .padding(20)
        .frame(width: 440)
        .interactiveDismissDisabled(!canCancel)
    }

    private func connect() {
        isConnecting = true
        errorMessage = nil
        Task {
            defer { isConnecting = false }
            do {
                try await model.login(name: name, serverURL: serverURL, username: username, password: password)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
