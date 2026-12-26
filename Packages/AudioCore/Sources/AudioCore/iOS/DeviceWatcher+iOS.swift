#if os(iOS)
import AVFoundation

/// 監聽 iOS 的音訊路由：插拔 DAC、切到藍牙、音量改變、媒體服務重設。
/// 事件和 macOS 版相同：拔掉目前的輸出 → `.deviceDied`（iOS 的慣例是暫停），接上新的輸出 → `.deviceListChanged`。
public final class DeviceWatcher: @unchecked Sendable {
    public enum Event: Sendable, Equatable {
        case propertiesChanged
        case deviceDied
        case deviceListChanged
    }

    private var tokens: [NSObjectProtocol] = []
    private var volumeObservation: NSKeyValueObservation?

    public init(onEvent: @escaping @Sendable (Event) -> Void) {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        tokens.append(
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: nil) { note in
                let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                switch raw.flatMap(AVAudioSession.RouteChangeReason.init(rawValue:)) {
                case .oldDeviceUnavailable: onEvent(.deviceDied)
                case .newDeviceAvailable: onEvent(.deviceListChanged)
                default: onEvent(.propertiesChanged)
                }
            })
        tokens.append(
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: nil) {
                _ in onEvent(.deviceDied)
            })
        volumeObservation = session.observe(\.outputVolume) { _, _ in onEvent(.propertiesChanged) }
    }

    deinit {
        tokens.forEach(NotificationCenter.default.removeObserver)
        volumeObservation?.invalidate()
    }

    /// iOS 只有一條路由，不用切換監聽對象。
    public func watch(_ device: AudioDevice) {}
}
#endif
