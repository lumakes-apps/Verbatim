#if os(iOS)
import AVFoundation

/// iOS 的「輸出裝置」＝系統目前的音訊路由。App 不能選裝置，也不能直接設定裝置，
/// 所以名稱、類型、取樣率、音量都在讀取時向 AVAudioSession 查最新的值（使用者隨時會插拔 DAC、切到藍牙）。
/// 介面和 macOS 版相同，PlaybackEngine 與 PlayerController 不用分平台。
public struct AudioDevice: Sendable {
    /// iOS 沒有裝置 ID；固定 0，`PlaybackEngine.setDevice` 因此不會重設引擎（路由由系統決定）。
    public let id: AudioObjectID = 0

    public init() {}

    /// 目前的路由。
    public static var current: AudioDevice { AudioDevice() }
    public static func defaultOutput() -> AudioDevice? { AudioDevice() }

    private var port: AVAudioSessionPortDescription? { AVAudioSession.sharedInstance().currentRoute.outputs.first }

    public var name: String { port?.portName ?? "沒有輸出" }
    public var uid: String { port?.uid ?? "" }
    public var portType: AVAudioSession.Port? { port?.portType }
    public var transportType: UInt32 { Self.transportType(for: port?.portType) }

    /// 路由類型對應到 macOS 的 transport type。iPhone 沒有耳機孔，`.headphones` 一定是 USB-C／Lightning 轉接器（本身就是 USB DAC）。
    public static func transportType(for port: AVAudioSession.Port?) -> UInt32 {
        switch port {
        case .usbAudio?, .headphones?, .lineOut?: kAudioDeviceTransportTypeUSB
        case .bluetoothA2DP?, .bluetoothHFP?: kAudioDeviceTransportTypeBluetooth
        case .bluetoothLE?: kAudioDeviceTransportTypeBluetoothLE
        case .airPlay?: kAudioDeviceTransportTypeAirPlay
        case .builtInSpeaker?, .builtInReceiver?: kAudioDeviceTransportTypeBuiltIn
        case .HDMI?: kAudioDeviceTransportTypeHDMI
        default: kAudioDeviceTransportTypeUnknown
        }
    }

    /// 系統實際使用的取樣率（不是 App 要求的）。
    public func nominalSampleRate() throws -> Double { AVAudioSession.sharedInstance().sampleRate }

    /// iOS 不公開路由支援哪些取樣率；一律先要求，再讀回實際值判斷。
    public func supportsSampleRate(_ rate: Double) -> Bool { true }

    /// iOS 不能獨占裝置。-1 = 沒有人獨占（和 macOS 的回傳值相同）。
    public func hogPID() -> pid_t { -1 }
    public func setHog(_ on: Bool) throws {}

    /// 系統音量（0–1）。DAC 有沒有硬體音量，公開 API 查不到。
    public func outputVolumes() -> [(element: UInt32, scalar: Float32)] {
        [(0, AVAudioSession.sharedInstance().outputVolume)]
    }

    public func channelCount(output: Bool) -> Int {
        output ? AVAudioSession.sharedInstance().outputNumberOfChannels : AVAudioSession.sharedInstance().inputNumberOfChannels
    }
}
#endif
