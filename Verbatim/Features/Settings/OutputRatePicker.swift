import AudioCore
import SwiftUI

/// 目前輸出裝置的「輸出取樣率」：跟隨歌曲（bit-perfect，預設）或固定一個取樣率（重新取樣）。
/// 設定依裝置記住：例如只有某台 USB 喇叭固定 48 kHz，其他 DAC 照樣 bit-perfect。
struct OutputRatePicker: View {
    @Environment(AppModel.self) private var model
    /// 精簡版（訊號路徑面板）：不顯示說明文字。
    var compact = false
    @State private var device: AudioDevice?

    private static let commonRates: [Double] = [44100, 48000, 88200, 96000, 176400, 192000]

    var body: some View {
        let uid = device?.uid ?? ""
        let current = model.output.fixedOutputRate(for: uid)
        let rates = Self.commonRates.filter { device?.supportsSampleRate($0) ?? true }
        let binding = Binding<Double>(
            get: { current ?? 0 },
            set: { model.output.setFixedOutputRate($0 == 0 ? nil : $0, for: uid) })
        if compact {
            // 訊號路徑面板：跟「輸出」那列一樣的自繪選單，撐滿整欄（原生 Picker 不會隨欄寬伸展）
            Menu {
                rateItem(nil, title: "跟隨歌曲（Bit-perfect）", current: current, uid: uid)
                Divider()
                ForEach(rates, id: \.self) { rateItem($0, title: "固定 \(formatRate($0))", current: current, uid: uid) }
            } label: {
                HStack {
                    Text(current.map { "固定 \(formatRate($0))" } ?? "跟隨歌曲（Bit-perfect）").lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.primary.opacity(0.08)))
                .contentShape(RoundedRectangle(cornerRadius: 7))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .disabled(device == nil)
            .task(id: model.output.deviceUID) { device = model.output.resolveDevice() }
        } else {
            full(binding: binding, rates: rates, current: current)
        }
    }

    private func rateItem(_ rate: Double?, title: String, current: Double?, uid: String) -> some View {
        Button {
            model.output.setFixedOutputRate(rate, for: uid)
        } label: {
            if rate == current { Label(title, systemImage: "checkmark") } else { Text(title) }
        }
    }

    private func full(binding: Binding<Double>, rates: [Double], current: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("輸出取樣率", selection: binding) {
                Text("跟隨歌曲（Bit-perfect）").tag(0.0)
                Divider()
                ForEach(rates, id: \.self) { Text("固定 \(formatRate($0))").tag($0) }
            }
            .disabled(device == nil)
            Text(current == nil
                ? "每首歌把\(device?.name ?? "裝置")切到歌曲原本的取樣率，資料不做任何改動。"
                : "所有歌都以最高品質重新取樣到 \(formatRate(current!)) 再送給\(device?.name ?? "裝置")（不是 bit-perfect）。只建議用在處理某些取樣率有問題的裝置，例如播 44.1 kHz 會規律斷音的喇叭。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .task(id: model.output.deviceUID) { device = model.output.resolveDevice() }
    }
}
