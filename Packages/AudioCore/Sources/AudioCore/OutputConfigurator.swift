import CoreAudio
import Foundation

/// 播放前把裝置調成「跟檔案一致」：獨占、實體格式、取樣率，並把讀回的實際值記下來。
public struct OutputConfiguration: Sendable {
    public var requestedSampleRate: Double
    public var nominalSampleRate: Double?
    public var requestedPhysicalFormat: AudioStreamBasicDescription?
    public var physicalFormat: AudioStreamBasicDescription?
    public var hogOwner: pid_t
    public var problems: [String] = []

    public var hoggedByMe: Bool { hogOwner == getpid() }
}

// OutputConfigurator／DeviceSnapshot 只有 macOS：iOS 版在 iOS/OutputConfigurator+iOS.swift。
#if os(macOS)
public enum OutputConfigurator {
    public static func configure(device: AudioDevice, sampleRate rate: Double, hog: Bool) -> OutputConfiguration {
        var problems: [String] = []
        do { try device.setHog(hog) } catch { problems.append("獨占模式：\(error)") }

        let stream = device.streams(output: true).first
        var requested: AudioStreamBasicDescription?
        if !device.supportsSampleRate(rate) {
            problems.append("裝置不支援 \(formatRate(rate))，AUHAL 會重新取樣")
        } else if let stream, let channels = stream.physicalFormat?.mChannelsPerFrame {
            requested = stream.bestPhysicalFormat(
                sampleRate: rate, channels: channels, allowNonMixable: device.hogPID() == getpid())
            if let requested {
                let alreadySet = stream.physicalFormat.map { sameFormat($0, requested) } ?? false
                if !alreadySet {
                    do { try stream.setPhysicalFormat(requested) } catch { problems.append("設定實體格式：\(error)") }
                }
            } else {
                problems.append("找不到 \(formatRate(rate)) 可用的實體格式")
            }
        }
        if device.supportsSampleRate(rate) {
            do { try device.setNominalSampleRate(rate) } catch { problems.append("設定取樣率：\(error)") }
        }
        // 實體格式的變更可能是非同步的，等它跟要求的一致（最多 1 秒）
        if let requested, let stream {
            waitUntil(timeout: 1) { stream.physicalFormat.map { sameFormat($0, requested) } ?? false }
        }

        return OutputConfiguration(
            requestedSampleRate: rate,
            nominalSampleRate: try? device.nominalSampleRate(),
            requestedPhysicalFormat: requested,
            physicalFormat: stream?.physicalFormat,
            hogOwner: device.hogPID(),
            problems: problems)
    }
}

extension OutputConfigurator {
    /// 不改裝置格式，只讀回目前狀態（模擬一般播放器，給反向對照測試用）。
    public static func readCurrent(device: AudioDevice, sampleRate rate: Double, hog: Bool) -> OutputConfiguration {
        var problems: [String] = []
        do { try device.setHog(hog) } catch { problems.append("獨占模式：\(error)") }
        let format = device.streams(output: true).first?.physicalFormat
        return OutputConfiguration(
            requestedSampleRate: rate, nominalSampleRate: try? device.nominalSampleRate(),
            requestedPhysicalFormat: format, physicalFormat: format, hogOwner: device.hogPID(), problems: problems)
    }
}

/// 裝置原本的取樣率與實體格式，測完要還原。
public struct DeviceSnapshot {
    let device: AudioDevice
    let sampleRate: Double?
    let physicalFormat: AudioStreamBasicDescription?

    public init(_ device: AudioDevice) {
        self.device = device
        sampleRate = try? device.nominalSampleRate()
        physicalFormat = device.streams(output: true).first?.physicalFormat
    }

    public func restore() {
        if let physicalFormat { try? device.streams(output: true).first?.setPhysicalFormat(physicalFormat) }
        if let sampleRate { _ = try? device.setNominalSampleRate(sampleRate) }
        try? device.setHog(false)
    }
}
#endif

public func sameFormat(_ a: AudioStreamBasicDescription, _ b: AudioStreamBasicDescription) -> Bool {
    a.mSampleRate == b.mSampleRate && a.mFormatID == b.mFormatID && a.mFormatFlags == b.mFormatFlags
        && a.mBitsPerChannel == b.mBitsPerChannel && a.mChannelsPerFrame == b.mChannelsPerFrame
        && a.mBytesPerFrame == b.mBytesPerFrame
}

/// 這個實體格式最多能無損容納幾 bit 的整數 PCM（Float32 有 24-bit 尾數）。
public func losslessCapacityBits(_ f: AudioStreamBasicDescription) -> Int? {
    guard f.mFormatID == kAudioFormatLinearPCM else { return nil }
    if isFloat(f) { return f.mBitsPerChannel == 64 ? 53 : 24 }
    return Int(f.mBitsPerChannel)
}
