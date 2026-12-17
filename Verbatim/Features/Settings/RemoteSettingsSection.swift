import CoreImage.CIFilterBuiltins
import SwiftUI

/// 設定 › 遙控：開關、配對新裝置（六位數字）、網址、QR code、已配對的裝置。
struct RemoteSettingsSection: View {
    @Bindable var remote: RemoteControl
    @State private var confirmingRegenerate = false

    var body: some View {
        Section {
            Toggle(isOn: $remote.isEnabled) {
                Text("允許用手機遙控")
                Text("手機和這台 Mac 連同一個 Wi-Fi，用瀏覽器開啟網址、輸入配對數字即可控制播放。")
            }
            if remote.isEnabled, !isRunning { status }
        } header: {
            Text("手機遙控")
        }

        if remote.isEnabled, isRunning {
            pairingSection
            devicesSection
            qrSection
        }
    }

    private var isRunning: Bool {
        if case .running = remote.status { return true }
        return false
    }

    @ViewBuilder private var status: some View {
        switch remote.status {
        case .failed(let message):
            LabeledContent("狀態") { Text("無法啟動：\(message)").foregroundStyle(Sakura.danger) }
        default:
            LabeledContent("狀態") { ProgressView().controlSize(.small) }
        }
    }

    // MARK: 配對新裝置

    private var pairingSection: some View {
        Section {
            if remote.shortURLs.isEmpty {
                Text("找不到區網位址，請確認這台 Mac 有連上 Wi-Fi 或有線網路").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. 在手機瀏覽器輸入").font(.callout).foregroundStyle(.secondary)
                    ForEach(remote.shortURLs, id: \.self) { url in
                        HStack {
                            Text(url).font(.body.monospaced()).textSelection(.enabled)
                            Spacer()
                            Button("拷貝") { copy(url) }.controlSize(.small)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("2. 按下面的按鈕，在手機輸入六位數字").font(.callout).foregroundStyle(.secondary)
                    if let session = remote.pairing {
                        pairingCode(session)
                    } else {
                        Button("配對新裝置") { remote.startPairing() }
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("配對新裝置")
        } footer: {
            Text("數字 2 分鐘內有效、只能用一次，錯 5 次就作廢。加到 iPhone 主畫面的 App 也用這個方式配對。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func pairingCode(_ session: PairingSession) -> some View {
        HStack(alignment: .center, spacing: 16) {
            // 「482 913」：分兩組比較好念、好輸入
            Text(session.code.prefix(3) + " " + session.code.suffix(3))
                .font(.system(size: 40, weight: .bold, design: .monospaced))
                .textSelection(.enabled)
            VStack(alignment: .leading, spacing: 4) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, Int(session.expires.timeIntervalSince(context.date)))
                    Text("剩下 \(left / 60):\(String(format: "%02d", left % 60))")
                        .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text("還可以錯 \(session.attemptsLeft) 次").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("取消") { remote.cancelPairing() }
        }
    }

    // MARK: 已配對的裝置

    private var devicesSection: some View {
        Section {
            if remote.devices.isEmpty {
                Text("還沒有用數字配對的裝置").foregroundStyle(.secondary)
            } else {
                ForEach(remote.devices) { device in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.name)
                            Text(detail(device)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("移除", role: .destructive) { remote.removeDevice(device.id) }
                            .controlSize(.small)
                    }
                }
            }
        } header: {
            Text("已配對的裝置")
        } footer: {
            Text(remote.connectedClients == 0 ? "目前沒有裝置連線。移除後那台裝置會立刻斷線，需要重新配對。" : "\(remote.connectedClients) 台裝置連線中。移除後那台裝置會立刻斷線，需要重新配對。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func detail(_ device: PairedDevice) -> String {
        let created = device.created.formatted(date: .abbreviated, time: .omitted)
        guard let last = device.lastUsed else { return "\(created) 配對" }
        return "\(created) 配對 · 最後使用 \(last.formatted(.relative(presentation: .named)))"
    }

    // MARK: QR code（快速開啟）

    @ViewBuilder private var qrSection: some View {
        if let url = remote.pairingURLs.first {
            Section {
                HStack(alignment: .top, spacing: 16) {
                    if let qr = Self.qrCode(url.absoluteString) {
                        Image(nsImage: qr).interpolation(.none).resizable()
                            .frame(width: 120, height: 120)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(.white))
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("用手機相機掃描就能直接開啟，不用輸入數字。網址裡含有配對碼，請勿分享。")
                            .font(.callout).foregroundStyle(.secondary)
                        HStack {
                            Button("拷貝網址") { copy(url.absoluteString) }
                            Button("重新產生…") { confirmingRegenerate = true }
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("QR code")
            } footer: {
                Text("連線未加密：建議只在家用網路開啟，公共 Wi-Fi 請關閉手機遙控。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .confirmationDialog("重新產生 QR code？", isPresented: $confirmingRegenerate) {
                Button("重新產生") { remote.regenerateToken() }
            } message: {
                Text("用舊 QR code 開啟的手機會失效，需要重新掃描；用數字配對的裝置不受影響。")
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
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
