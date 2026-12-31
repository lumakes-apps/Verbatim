import CoreAudio
import Foundation

/// 訊號路徑的品質等級（概念參考 Roon）。數值越大越差；整條路徑的總評 = 最差的節點。
public enum SignalQuality: Int, Comparable, Sendable, CaseIterable {
    /// 資料完全沒變。
    case bitPerfect
    /// 表示法改變但可逆（例如 int24 → Float32）。
    case lossless
    /// 使用者主動開啟的處理（ReplayGain、音量）。
    case enhanced
    /// 不可逆但高品質（重新取樣、截斷位元、混音）。
    case highQuality
    /// 有損（MP3 來源、伺服器轉碼、藍牙）。
    case lowQuality

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    public var title: String {
        switch self {
        case .bitPerfect: "Bit-perfect"
        case .lossless: "Lossless"
        case .enhanced: "Enhanced"
        case .highQuality: "High quality"
        case .lowQuality: "Low quality"
        }
    }
}

public struct SignalPathNode: Identifiable, Sendable, Equatable {
    public enum Stage: String, Sendable {
        case source, transport, decoder, dsp, coreAudio, device
    }

    public var id: Stage { stage }
    public let stage: Stage
    public let title: String
    /// 這一步的描述（格式、設定）。
    public let lines: [String]
    public let quality: SignalQuality
    /// 為什麼是這個等級（等級不是 bit-perfect 時一定有）。
    public let notes: [String]
    /// true = 從系統讀回的實際值；false = 推論或無法驗證。
    public let verified: Bool
}

/// 建立訊號路徑需要的所有資料，全部是讀回值或伺服器提供的資訊。
public struct SignalPathInput: Sendable {
    public struct Source: Sendable {
        public var title: String
        public var track: TrackFormat
        public init(title: String, track: TrackFormat) {
            self.title = title
            self.track = track
        }
    }

    public struct Transport: Sendable {
        /// 是否以 `format=raw` 要求原始檔案。
        public var rawRequested: Bool
        /// 下載大小是否等於伺服器記錄；nil = 無法判斷。
        public var sizeMatches: Bool?
        public var fromCache: Bool
        public init(rawRequested: Bool, sizeMatches: Bool?, fromCache: Bool) {
            self.rawRequested = rawRequested
            self.sizeMatches = sizeMatches
            self.fromCache = fromCache
        }
    }

    public struct Gain: Sendable {
        public var decibels: Double
        /// 例如「ReplayGain（專輯）」、「音量」。
        public var reason: String
        public init(decibels: Double, reason: String) {
            self.decibels = decibels
            self.reason = reason
        }
    }

    public struct Device: Sendable {
        public var name: String
        public var transportType: UInt32
        /// 裝置輸出音量（各 element）；空 = 沒有音量控制。
        public var volumes: [Float32]
        public init(name: String, transportType: UInt32, volumes: [Float32]) {
            self.name = name
            self.transportType = transportType
            self.volumes = volumes
        }
    }

    public var source: Source
    public var transport: Transport?
    public var gains: [Gain]
    public var output: OutputConfiguration?
    /// AUHAL 送進裝置那一側的格式。
    public var deviceSideFormat: AudioStreamBasicDescription?
    /// 目前同時對這個裝置輸出的其他程式。
    public var otherProcesses: [String]
    public var device: Device
    /// 使用者設定這台裝置固定輸出取樣率時，解碼後重新取樣到的取樣率；nil = 沒有重新取樣。
    public var resampledTo: Double?
    /// 實測裝置每秒取用的 frame 數（`OutputRateProbe`）；還沒量到時為 nil。
    public var measuredOutputRate: Double?

    public init(
        source: Source, transport: Transport?, gains: [Gain], output: OutputConfiguration?,
        deviceSideFormat: AudioStreamBasicDescription?, otherProcesses: [String], device: Device,
        resampledTo: Double? = nil, measuredOutputRate: Double? = nil
    ) {
        self.resampledTo = resampledTo
        self.measuredOutputRate = measuredOutputRate
        self.source = source
        self.transport = transport
        self.gains = gains
        self.output = output
        self.deviceSideFormat = deviceSideFormat
        self.otherProcesses = otherProcesses
        self.device = device
    }
}

public enum SignalPath {
    public static func overall(_ nodes: [SignalPathNode]) -> SignalQuality {
        nodes.map(\.quality).max() ?? .bitPerfect
    }

    /// 只摘錄決定總評的節點，保留原說明的推測語氣。未驗證的節點不當作確切原因。
    public static func limitingReasons(_ nodes: [SignalPathNode]) -> String? {
        let tier = overall(nodes)
        guard tier > .lossless else { return nil }
        let reasons = nodes.compactMap { node -> String? in
            guard node.quality == tier, node.verified, !node.notes.isEmpty else { return nil }
            return "\(node.title) · \(node.notes.joined(separator: "，"))"
        }
        return reasons.isEmpty ? nil : reasons.joined(separator: "\n")
    }

    /// 實測速率與送出的取樣率相差超過這個比例，就視為播放速度錯誤（44.1k／48k 搞錯是 8.8%）。
    public static let rateTolerance = 0.01

    /// 實測速率與預期不符時的說明；相符或還沒量到時為 nil。
    public static func rateMismatch(measured: Double?, expected: Double) -> String? {
        guard let measured, expected > 0, abs(measured / expected - 1) > rateTolerance else { return nil }
        let percent = (measured / expected - 1) * 100
        return "裝置實際以每秒 \(formatFrames(measured)) 取用資料，送出的是 \(formatRate(expected))（\(String(format: "%+.1f%%", percent))）："
            + "播放速度與音高會跟著偏\(percent > 0 ? "快、偏高" : "慢、偏低")。可能是裝置時脈沒有跟著切換取樣率，"
            + "試試暫停後重新播放，或為這台裝置固定輸出取樣率。"
    }

    static func formatFrames(_ rate: Double) -> String { String(format: "%.2fk frames", rate / 1000) }

    public static func build(_ input: SignalPathInput) -> [SignalPathNode] {
        var nodes: [SignalPathNode] = []
        let track = input.source.track
        let bitsText = track.sourceBitDepth.map { $0 < 0 ? "Float\(-$0)" : "\($0)-bit" }
        let formatText = [track.codecName, bitsText, formatRate(track.sampleRate), "\(track.channelCount)ch"]
            .compactMap { $0 }.joined(separator: " ")

        // ① 來源
        nodes.append(
            SignalPathNode(
                stage: .source, title: "來源", lines: [input.source.title, formatText],
                quality: track.isLossy ? .lowQuality : .bitPerfect,
                notes: track.isLossy ? ["\(track.codecName) 是有損格式"] : [], verified: true))

        // ② 傳輸
        if let t = input.transport {
            var lines = [t.rawRequested ? "format=raw（要求原始檔案）" : "未指定格式"]
            lines.append(t.fromCache ? "來自本機快取" : "從伺服器下載")
            var notes: [String] = []
            var quality = SignalQuality.bitPerfect
            switch t.sizeMatches {
            case .some(true): lines.append("檔案大小與伺服器記錄一致")
            case .some(false):
                quality = .lowQuality
                notes.append("檔案大小與伺服器記錄不同，伺服器很可能轉碼了")
            case .none: lines.append("伺服器沒有提供檔案大小，無法驗證")
            }
            if !t.rawRequested {
                quality = max(quality, .lowQuality)
                notes.append("沒有要求原始格式，伺服器可能轉碼")
            }
            nodes.append(
                SignalPathNode(
                    stage: .transport, title: "傳輸", lines: lines, quality: quality, notes: notes,
                    verified: t.sizeMatches != nil))
        }

        // ③ 解碼：整數 ≤ 24-bit 轉 Float32 是精確的
        var decoderNotes: [String] = []
        var decoderQuality = SignalQuality.bitPerfect
        if let bits = track.sourceBitDepth, bits > 24 {
            decoderQuality = .highQuality
            decoderNotes.append("\(bits)-bit 超過 Float32 的 24-bit 精度，最低位元會被捨去")
        } else if let bits = track.sourceBitDepth, bits < -32 {
            decoderQuality = .highQuality
            decoderNotes.append("Float\(-bits) 轉成 Float32 會損失精度")
        }
        var decoderLines = ["AudioToolbox \(track.codecName) → Float32 \(formatRate(track.sampleRate))"]
        let resampled = input.resampledTo.flatMap { $0 != track.sampleRate ? $0 : nil }
        if let resampled {
            // 使用者為這台裝置設定了固定輸出取樣率：重新取樣是刻意的，照實標示
            decoderLines.append("重新取樣 \(formatRate(track.sampleRate)) → \(formatRate(resampled))（Mastering 品質）")
            decoderQuality = max(decoderQuality, .highQuality)
            decoderNotes.append("這台裝置設定為固定 \(formatRate(resampled)) 輸出，樣本值會改變（不是 bit-perfect）")
        }
        nodes.append(
            SignalPathNode(
                stage: .decoder, title: "解碼", lines: decoderLines,
                quality: decoderQuality, notes: decoderNotes, verified: true))

        // ④ DSP（增益）
        let active = input.gains.filter { abs($0.decibels) > 0.001 }
        if active.isEmpty {
            nodes.append(
                SignalPathNode(
                    stage: .dsp, title: "處理", lines: ["無（音量 0 dB，資料原樣送出）"], quality: .bitPerfect, notes: [],
                    verified: true))
        } else {
            nodes.append(
                SignalPathNode(
                    stage: .dsp, title: "處理",
                    lines: active.map { "\($0.reason) \(String(format: "%+.1f dB", $0.decibels))" },
                    quality: .enhanced, notes: ["軟體增益會改變樣本值（Bit-perfect 模式下會關閉）"], verified: true))
        }

        // ⑤ CoreAudio
        var lines: [String] = []
        var notes: [String] = []
        var quality = SignalQuality.bitPerfect
        if let o = input.output {
            let rate = o.nominalSampleRate
            lines.append("裝置取樣率 \(rate.map(formatRate) ?? "?")（讀回）")
            // 裝置應該跑在「送出的取樣率」：有固定輸出取樣率時是它，否則是檔案的取樣率
            let expected = resampled ?? track.sampleRate
            if rate != expected {
                quality = max(quality, .highQuality)
                notes.append("系統重新取樣：\(formatRate(expected)) → \(rate.map(formatRate) ?? "?")")
            }
            if let pf = o.physicalFormat {
                lines.append("實體格式 \(describe(pf))（讀回）")
                if let cap = losslessCapacityBits(pf), let bits = track.sourceBitDepth, bits > 0, !track.isLossy,
                    cap < bits
                {
                    quality = max(quality, .highQuality)
                    notes.append("實體格式只有 \(cap)-bit，\(bits)-bit 來源會被截斷")
                }
            }
            #if os(iOS)
            // iOS 一定經過系統混音器（Float32），也看不到中間的處理：還沒用 DoP 這類方法證明資料沒變之前，最高只標 Lossless
            lines.append("iOS 系統混音器（不能獨占）")
            quality = max(quality, .lossless)
            notes.append("iOS 一定經過系統混音器，目前無法證明資料完全沒變")
            if !input.otherProcesses.isEmpty {
                quality = max(quality, .highQuality)
                notes.append("與其他 App 混音")
            }
            #else
            if o.hoggedByMe {
                lines.append("獨占：本 APP")
            } else if input.otherProcesses.isEmpty {
                lines.append("未獨占（目前沒有其他 APP 發聲）")
            } else {
                lines.append("未獨占")
                quality = max(quality, .highQuality)
                notes.append("與其他 APP 混音：\(input.otherProcesses.joined(separator: "、"))")
            }
            #endif
            if !o.problems.isEmpty {
                quality = max(quality, .highQuality)
                notes.append(contentsOf: o.problems)
            }
        } else {
            lines.append("無法讀取輸出設定")
        }
        if let measured = input.measuredOutputRate {
            let expected = resampled ?? track.sampleRate
            lines.append("實際輸出速率 每秒 \(formatFrames(measured))（實測）")
            if let mismatch = rateMismatch(measured: measured, expected: expected) {
                quality = .lowQuality
                notes.append(mismatch)
            }
        }
        if let ds = input.deviceSideFormat, Int(ds.mChannelsPerFrame) < track.channelCount {
            quality = max(quality, .highQuality)
            notes.append("裝置只有 \(ds.mChannelsPerFrame) 聲道，\(track.channelCount) 聲道來源無法完整輸出")
        }
        nodes.append(
            SignalPathNode(
                stage: .coreAudio, title: "CoreAudio", lines: lines, quality: quality, notes: notes,
                verified: input.output != nil))

        // ⑥ 裝置
        let d = input.device
        var deviceLines = ["\(d.name)（\(transportName(d.transportType))）"]
        var deviceNotes: [String] = []
        var deviceQuality = SignalQuality.bitPerfect
        switch d.transportType {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            deviceQuality = .lowQuality
            deviceNotes.append("藍牙傳輸一定經過有損編碼")
        case kAudioDeviceTransportTypeAirPlay:
            deviceQuality = .highQuality
            deviceNotes.append("AirPlay 以 16-bit／44.1 kHz 傳送，高解析來源會被轉換")
        case kAudioDeviceTransportTypeBuiltIn:
            deviceQuality = .highQuality
            #if os(iOS)
            deviceNotes.append("iPhone 內建喇叭會經過系統的喇叭處理")
            #else
            deviceNotes.append("Mac 內建輸出會經過系統的喇叭處理")
            #endif
        default: break
        }
        if d.volumes.isEmpty {
            deviceLines.append("沒有系統音量控制（固定輸出）")
        } else if let lowest = d.volumes.min(), lowest < 1 {
            deviceLines.append("系統音量 \(Int((lowest * 100).rounded()))%")
            deviceQuality = max(deviceQuality, .enhanced)
            deviceNotes.append("系統音量不是 100%，若裝置使用軟體音量就會數位衰減")
        } else {
            deviceLines.append("系統音量 100%")
        }
        nodes.append(
            SignalPathNode(
                stage: .device, title: "輸出裝置", lines: deviceLines, quality: deviceQuality, notes: deviceNotes,
                verified: true))
        return nodes
    }

    static func transportName(_ type: UInt32) -> String {
        switch type {
        case kAudioDeviceTransportTypeBuiltIn: "內建"
        case kAudioDeviceTransportTypeUSB: "USB"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: "藍牙"
        case kAudioDeviceTransportTypeAirPlay: "AirPlay"
        case kAudioDeviceTransportTypeHDMI: "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: "DisplayPort"
        case kAudioDeviceTransportTypeVirtual: "虛擬"
        case kAudioDeviceTransportTypeThunderbolt: "Thunderbolt"
        default: "其他"
        }
    }
}
