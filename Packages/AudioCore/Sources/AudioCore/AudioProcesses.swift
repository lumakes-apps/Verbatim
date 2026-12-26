// 只有 macOS：iOS 版在 iOS/AudioProcesses+iOS.swift。
#if os(macOS)
import CoreAudio
import Foundation

/// macOS 14 的 process object API：列出「現在正在對某個裝置輸出聲音」的其他程式。
/// 沒開獨占時，這些程式的聲音會跟我們混在一起，訊號路徑必須提示。
public enum AudioProcesses {
    public struct Info: Sendable {
        public let pid: pid_t
        public let bundleID: String
    }

    public static func othersRunningOutput(on device: AudioObjectID) -> [Info] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let ids = (try? getArray(system, address(kAudioHardwarePropertyProcessObjectList), zero: AudioObjectID(0))) ?? []
        let me = getpid()
        return ids.compactMap { obj in
            guard let pid = try? getValue(obj, address(kAudioProcessPropertyPID), initial: pid_t(0)), pid != me,
                (try? getValue(obj, address(kAudioProcessPropertyIsRunningOutput), initial: UInt32(0))) ?? 0 != 0
            else { return nil }
            let devices =
                (try? getArray(
                    obj, address(kAudioProcessPropertyDevices, kAudioObjectPropertyScopeOutput), zero: AudioObjectID(0)))
                ?? []
            guard devices.contains(device) else { return nil }
            let bundle = getString(obj, address(kAudioProcessPropertyBundleID)).flatMap { $0.isEmpty ? nil : $0 }
            return Info(pid: pid, bundleID: bundle ?? processName(pid))
        }
    }
}

/// 命令列程式沒有 bundle ID，改用行程名稱。
private func processName(_ pid: pid_t) -> String {
    var buf = [CChar](repeating: 0, count: 256)
    return proc_name(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : "?"
}
#endif
