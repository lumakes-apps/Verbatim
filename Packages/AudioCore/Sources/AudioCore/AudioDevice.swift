import CoreAudio
import Foundation

// AudioDevice／AudioStream 只有 macOS：iOS 版在 iOS/AudioDevice+iOS.swift。下面的格式工具兩邊共用。
#if os(macOS)
public struct AudioDevice: Sendable {
    public let id: AudioObjectID
    public let name: String
    public let uid: String

    public static func all() throws -> [AudioDevice] {
        let ids = try getArray(
            AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDevices), zero: AudioObjectID(0))
        return ids.map { id in
            AudioDevice(
                id: id,
                name: getString(id, address(kAudioObjectPropertyName)) ?? "裝置 \(id)",
                uid: getString(id, address(kAudioDevicePropertyDeviceUID)) ?? "")
        }
    }

    public static func outputDevices() throws -> [AudioDevice] {
        try all().filter { !$0.streams(output: true).isEmpty }
    }

    /// 系統目前的預設輸出裝置。
    public static func defaultOutput() -> AudioDevice? {
        guard
            let id = try? getValue(
                AudioObjectID(kAudioObjectSystemObject), address(kAudioHardwarePropertyDefaultOutputDevice),
                initial: AudioObjectID(0)), id != 0
        else { return nil }
        return try? all().first { $0.id == id }
    }

    /// 名稱包含 `query`（不分大小寫）的第一個輸出裝置。
    public static func findOutput(_ query: String) throws -> AudioDevice? {
        try outputDevices().first { $0.name.localizedCaseInsensitiveContains(query) }
    }

    // MARK: 基本屬性

    /// 拔除後，裝置可能暫時還留在 CoreAudio 清單裡。
    public var isAlive: Bool {
        (try? getValue(id, address(kAudioDevicePropertyDeviceIsAlive), initial: UInt32(0))) == 1
    }

    public var transportType: UInt32 {
        (try? getValue(id, address(kAudioDevicePropertyTransportType), initial: UInt32(0))) ?? 0
    }

    public var transportName: String {
        switch transportType {
        case kAudioDeviceTransportTypeBuiltIn: return "內建"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "藍牙"
        case kAudioDeviceTransportTypeAirPlay: return "AirPlay"
        case kAudioDeviceTransportTypeHDMI: return "HDMI"
        case kAudioDeviceTransportTypeDisplayPort: return "DisplayPort"
        case kAudioDeviceTransportTypeVirtual: return "虛擬"
        case kAudioDeviceTransportTypeAggregate: return "聚集"
        case kAudioDeviceTransportTypeThunderbolt: return "Thunderbolt"
        default: return "其他 \(fourCC(transportType))"
        }
    }

    public func streams(output: Bool) -> [AudioStream] {
        let scope = output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput
        let ids = (try? getArray(id, address(kAudioDevicePropertyStreams, scope), zero: AudioStreamID(0))) ?? []
        return ids.map(AudioStream.init(id:))
    }

    public func channelCount(output: Bool) -> Int {
        streams(output: output).reduce(0) { $0 + Int($1.virtualFormat?.mChannelsPerFrame ?? 0) }
    }

    // MARK: 取樣率

    public func nominalSampleRate() throws -> Double {
        try getValue(id, address(kAudioDevicePropertyNominalSampleRate), initial: Float64(0))
    }

    public func availableNominalSampleRates() -> [AudioValueRange] {
        (try? getArray(id, address(kAudioDevicePropertyAvailableNominalSampleRates), zero: AudioValueRange())) ?? []
    }

    public func supportsSampleRate(_ rate: Double) -> Bool {
        availableNominalSampleRates().contains { $0.mMinimum <= rate && rate <= $0.mMaximum }
    }

    /// 設定裝置取樣率，並等到讀回的值真的變成 `rate`。回傳讀回值。
    @discardableResult
    public func setNominalSampleRate(_ rate: Double, timeout: TimeInterval = 3) throws -> Double {
        if try nominalSampleRate() == rate { return rate }
        try setValue(id, address(kAudioDevicePropertyNominalSampleRate), Float64(rate))
        waitUntil(timeout: timeout) { (try? nominalSampleRate()) == rate }
        return try nominalSampleRate()
    }

    // MARK: 獨占（hog mode）

    /// 目前獨占這個裝置的 pid；-1 表示沒人獨占。
    public func hogPID() -> pid_t {
        (try? getValue(id, address(kAudioDevicePropertyHogMode), initial: pid_t(-1))) ?? -1
    }

    /// Hog mode 這個屬性是「切換」：寫入任何值都會在「自己獨占」與「釋放」之間切換，所以先看目前狀態。
    public func setHog(_ on: Bool) throws {
        let me = getpid()
        let owner = hogPID()
        if on, owner == me { return }
        if !on, owner != me { return }
        if on, owner != -1 { throw CoreAudioError(status: -1, what: "裝置已被 pid \(owner) 獨占") }
        try setValue(id, address(kAudioDevicePropertyHogMode), on ? me : pid_t(-1))
        _ = waitUntil(timeout: 1) { (hogPID() == me) == on }
    }

    // MARK: 音量與使用狀態

    /// 輸出端每個 element（0 = main，1… = 各聲道）的音量；沒有音量控制的 element 不列出。
    public func outputVolumes() -> [(element: UInt32, scalar: Float32)] {
        (0...UInt32(max(channelCount(output: true), 2))).compactMap { el in
            let addr = address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput, el)
            guard hasProperty(id, addr), let v = try? getValue(id, addr, initial: Float32(0)) else { return nil }
            return (el, v)
        }
    }

    public var isRunningSomewhere: Bool {
        ((try? getValue(id, address(kAudioDevicePropertyDeviceIsRunningSomewhere), initial: UInt32(0))) ?? 0) != 0
    }
}

public struct AudioStream: Sendable {
    public let id: AudioStreamID

    public var physicalFormat: AudioStreamBasicDescription? {
        try? getValue(id, address(kAudioStreamPropertyPhysicalFormat), initial: AudioStreamBasicDescription())
    }

    public var virtualFormat: AudioStreamBasicDescription? {
        try? getValue(id, address(kAudioStreamPropertyVirtualFormat), initial: AudioStreamBasicDescription())
    }

    public var availablePhysicalFormats: [AudioStreamRangedDescription] {
        (try? getArray(id, address(kAudioStreamPropertyAvailablePhysicalFormats), zero: AudioStreamRangedDescription())) ?? []
    }

    public func setPhysicalFormat(_ format: AudioStreamBasicDescription) throws {
        try setValue(id, address(kAudioStreamPropertyPhysicalFormat), format)
    }

    /// 在 `rate` 下可用、聲道數相符的線性 PCM 實體格式中，挑位元深度最高的；同深度時整數優先於 float、mixable 優先於 non-mixable。
    /// 沒獨占時排除 non-mixable 格式（那種格式只能在 hog mode 下使用）。
    public func bestPhysicalFormat(sampleRate rate: Double, channels: UInt32, allowNonMixable: Bool)
        -> AudioStreamBasicDescription?
    {
        let candidates = availablePhysicalFormats.filter { r in
            let f = r.mFormat
            return f.mFormatID == kAudioFormatLinearPCM
                && f.mChannelsPerFrame == channels
                && r.mSampleRateRange.mMinimum <= rate && rate <= r.mSampleRateRange.mMaximum
                && (allowNonMixable || f.mFormatFlags & kAudioFormatFlagIsNonMixable == 0)
        }
        let best = candidates.max { a, b in
            let (fa, fb) = (a.mFormat, b.mFormat)
            if fa.mBitsPerChannel != fb.mBitsPerChannel { return fa.mBitsPerChannel < fb.mBitsPerChannel }
            if isFloat(fa) != isFloat(fb) { return isFloat(fa) }  // 同深度：整數優先
            return isNonMixable(fa) && !isNonMixable(fb)  // 同深度同型別：mixable 優先（行為最標準）
        }
        guard var format = best?.mFormat else { return nil }
        format.mSampleRate = rate
        return format
    }
}
#endif

func isFloat(_ f: AudioStreamBasicDescription) -> Bool { f.mFormatFlags & kAudioFormatFlagIsFloat != 0 }
func isNonMixable(_ f: AudioStreamBasicDescription) -> Bool { f.mFormatFlags & kAudioFormatFlagIsNonMixable != 0 }

/// 每 10ms 檢查一次條件；回傳逾時前是否成立。
@discardableResult
func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        Thread.sleep(forTimeInterval: 0.01)
    }
    return condition()
}

public func describe(_ f: AudioStreamBasicDescription) -> String {
    guard f.mFormatID == kAudioFormatLinearPCM else {
        return "\(fourCC(f.mFormatID)) \(Int(f.mSampleRate)) Hz \(f.mChannelsPerFrame)ch"
    }
    var kind = isFloat(f) ? "Float\(f.mBitsPerChannel)" : "Int\(f.mBitsPerChannel)"
    let bytesPerSample = f.mChannelsPerFrame > 0 ? f.mBytesPerFrame / f.mChannelsPerFrame : 0
    if !isFloat(f), bytesPerSample * 8 > f.mBitsPerChannel {
        kind += "（容器 \(bytesPerSample * 8)-bit）"
    }
    var flags: [String] = []
    if f.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0 { flags.append("non-interleaved") }
    if f.mFormatFlags & kAudioFormatFlagIsNonMixable != 0 { flags.append("non-mixable") }
    let rate = f.mSampleRate == 0 ? "任意取樣率" : "\(formatRate(f.mSampleRate))"
    return "\(kind) \(rate) \(f.mChannelsPerFrame)ch" + (flags.isEmpty ? "" : "（\(flags.joined(separator: ", "))）")
}

public func formatRate(_ rate: Double) -> String {
    rate.truncatingRemainder(dividingBy: 1000) == 0
        ? "\(Int(rate / 1000)) kHz" : String(format: "%.1f kHz", rate / 1000)
}
