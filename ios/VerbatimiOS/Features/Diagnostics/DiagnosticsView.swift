import AVFoundation
import AudioCore
import SwiftUI

/// 第 0 階段的實機驗證頁：看 iOS 的音訊路由、取樣率切換的經過，並用內附的測試音跑驗證矩陣（docs/IOS-PLAN.md 第五節）。
/// 從設定 > 進階推進來，用設定 sheet 的導覽堆疊（自己不再包 NavigationStack，免得堆疊套堆疊）。
struct DiagnosticsView: View {
    @Environment(AppModel.self) private var app
    @State private var rateSwitch = OutputConfigurator.rateSwitch

    var body: some View {
        List {
            Section("目前輸出") {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    RouteInfo(tick: context.date)
                }
            }

            if app.player.current != nil {
                Section {
                    LabeledContent("歌曲", value: app.player.current?.title ?? "")
                    LabeledContent("狀態", value: statusTitle)
                    if app.player.underruns > 0 {
                        LabeledContent("斷音次數", value: "\(app.player.underruns)")
                    }
                    if let warning = app.player.outputRateWarning {
                        Text(warning).font(.caption).foregroundStyle(.orange)
                    }
                    SignalPathList(nodes: app.player.signalPath)
                } header: {
                    Text("播放中")
                } footer: {
                    Text("播放 6 秒以上，CoreAudio 那一步才會出現「實際輸出速率」。")
                }
            }

            Section {
                Picker("切換方式", selection: $rateSwitch) {
                    Text("自動").tag(OutputConfigurator.RateSwitch.auto)
                    Text("直接要求").tag(OutputConfigurator.RateSwitch.inPlace)
                    Text("停用再啟用").tag(OutputConfigurator.RateSwitch.reactivate)
                }
                .onChange(of: rateSwitch) { _, value in OutputConfigurator.rateSwitch = value }
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    ForEach(Array(OutputConfigurator.lastLog.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("取樣率切換")
            } footer: {
                Text("自動：先在使用中的音訊工作階段直接要求，沒切成功再停用、重新啟用（在背景時不重新啟用）。下一首歌開始時生效。")
            }

            if app.testTones.groups.isEmpty {
                Section("測試音") {
                    Text("這個版本沒有附測試音。在 Mac 上執行 ios/dev/make-test-tones.sh 再重新建置。")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(app.testTones.groups) { group in
                Section {
                    if group.tones.count > 1 {
                        Button("依序播放全部") { app.playTestTones(group.tones) }
                    }
                    ForEach(Array(group.tones.enumerated()), id: \.element.id) { index, tone in
                        Button {
                            app.playTestTones(group.tones, startAt: index)
                        } label: {
                            HStack {
                                Text(tone.title).foregroundStyle(.primary)
                                Spacer()
                                if app.player.current?.id == tone.song.id {
                                    Image("ph.waveform").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                } header: {
                    Text(group.title)
                } footer: {
                    Text(group.hint)
                }
            }

            Section("驗證步驟") {
                Text("1. 接上 USB DAC，先把 DAC 的音量轉小。")
                Text("2. 「取樣率」依序播放全部：每首都看 DAC 面板與上方「系統取樣率」是否等於檔案的取樣率，並確認「實際輸出速率」相符。")
                Text("3. 「無縫播放」三段要聽起來是一個不間斷的長音。")
                Text("4. 「換取樣率」兩首音高要相同；鎖定螢幕再播一次。")
                Text("5. 「DoP 驗位元」：iPhone 音量調到最大，DAC 顯示 DSD 並聽到 1 kHz 才算通過。")
                Text("6. 播放中拔掉 DAC 應該暫停；接回後按播放，從原位置接著播。")
                Text("7. 播放中來電或叫出 Siri，結束後應該接著播。")
            }
            .font(.callout)
        }
        .navigationTitle("診斷工具")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var statusTitle: String {
        switch app.player.status {
        case .playing: "播放中"
        case .paused: "已暫停"
        case .idle: "待命"
        case .loading, .failed, .deviceLost: PlayerStatusText.subtitle(app.player)
        }
    }
}

/// AVAudioSession 的讀回值，每秒更新。
private struct RouteInfo: View {
    /// 讀回值不是 SwiftUI 會觀察的狀態；傳入時間讓 TimelineView 每秒都重算這個 view。
    let tick: Date

    var body: some View {
        let session = AVAudioSession.sharedInstance()
        let output = session.currentRoute.outputs.first
        let device = AudioDevice.current
        Group {
            LabeledContent("路由", value: output.map { "\($0.portName)" } ?? "沒有輸出")
            LabeledContent("類型", value: output?.portType.rawValue ?? "—")
            LabeledContent("系統取樣率", value: formatRate(session.sampleRate))
            LabeledContent("要求的取樣率", value: session.preferredSampleRate > 0 ? formatRate(session.preferredSampleRate) : "—")
            LabeledContent("輸出聲道", value: "\(session.outputNumberOfChannels)")
            LabeledContent("IO buffer", value: String(format: "%.1f ms", session.ioBufferDuration * 1000))
            LabeledContent("輸出延遲", value: String(format: "%.1f ms", session.outputLatency * 1000))
            LabeledContent("系統音量", value: "\(Int((session.outputVolume * 100).rounded()))%")
            LabeledContent("其他 App 正在出聲", value: session.isOtherAudioPlaying ? "是" : "否")
            if device.transportType == kAudioDeviceTransportTypeUSB, session.outputVolume < 1 {
                Text("系統音量不是 100%：DAC 沒有硬體音量時，iOS 會用軟體縮放樣本值（不是 bit-perfect）。")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .font(.callout)
    }
}
