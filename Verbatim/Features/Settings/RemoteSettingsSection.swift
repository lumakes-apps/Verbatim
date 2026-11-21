import CoreImage.CIFilterBuiltins
import SwiftUI

/// 設定 › 手機遙控：開關、QR code、網址、配對碼、連線中的手機數。
struct RemoteSettingsSection: View {
    @Bindable var remote: RemoteControl
    @State private var confirmingRegenerate = false

    var body: some View {
        Section {
            Toggle(isOn: $remote.isEnabled) {
                Text("允許用手機遙控")
                Text("手機和這台 Mac 連同一個 Wi-Fi，用瀏覽器開啟網址或掃描 QR code 即可控制播放。")
            }
            if remote.isEnabled { details }
        } header: {
            Text("手機遙控")
        } footer: {
            if remote.isEnabled {
                Text("網址裡含有配對碼，只接受區網連線。連線未加密：建議只在家用網路開啟，公共 Wi-Fi 請關閉。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("重新產生配對碼？", isPresented: $confirmingRegenerate) {
            Button("重新產生") { remote.regenerateToken() }
        } message: {
            Text("已經開著遙控頁的手機會失效，需要重新掃描 QR code。")
        }
    }

    @ViewBuilder private var details: some View {
        switch remote.status {
        case .off, .starting:
            LabeledContent("狀態") { ProgressView().controlSize(.small) }
        case .failed(let message):
            LabeledContent("狀態") { Text("無法啟動：\(message)").foregroundStyle(.red) }
        case .running:
            if let url = remote.pairingURLs.first {
                HStack(alignment: .top, spacing: 16) {
                    if let qr = Self.qrCode(url.absoluteString) {
                        Image(nsImage: qr).interpolation(.none).resizable()
                            .frame(width: 132, height: 132)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(.white))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("用手機相機掃描，或在手機瀏覽器輸入：").font(.callout).foregroundStyle(.secondary)
                        Text(url.absoluteString).font(.callout.monospaced()).textSelection(.enabled)
                        HStack {
                            Button("拷貝網址") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(url.absoluteString, forType: .string)
                            }
                            Button("重新產生配對碼…") { confirmingRegenerate = true }
                        }
                        Text(remote.connectedClients == 0 ? "目前沒有手機連線" : "\(remote.connectedClients) 台手機連線中")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            } else {
                LabeledContent("狀態") { Text("找不到區網位址，請確認這台 Mac 有連上 Wi-Fi 或有線網路").foregroundStyle(.secondary) }
            }
        }
    }

    static func qrCode(_ text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }
}
