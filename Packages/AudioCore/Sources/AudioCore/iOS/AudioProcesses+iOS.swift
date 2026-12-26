#if os(iOS)
import AVFoundation

/// iOS 看不到其他程式的音訊；只能知道「有沒有別的 App 正在出聲」。
public enum AudioProcesses {
    public struct Info: Sendable {
        public let pid: pid_t
        public let bundleID: String
    }

    public static func othersRunningOutput(on device: AudioObjectID) -> [Info] {
        AVAudioSession.sharedInstance().isOtherAudioPlaying ? [Info(pid: 0, bundleID: "其他 App")] : []
    }
}
#endif
