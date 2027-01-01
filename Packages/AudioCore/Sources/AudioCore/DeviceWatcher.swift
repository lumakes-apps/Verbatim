// 只有 macOS：iOS 版在 iOS/DeviceWatcher+iOS.swift。
#if os(macOS)
import CoreAudio
import Foundation

/// 監聽輸出裝置的屬性變化：取樣率、實體格式、獨占、音量被別人改掉，或裝置被拔掉、裝置清單變動。
/// 訊號路徑必須反映這些「播放中途」的變化，否則畫面上的 Bit-perfect 會是舊資訊。
public final class DeviceWatcher: @unchecked Sendable {
    public enum Event: Sendable, Equatable {
        /// 取樣率／格式／獨占／音量改變：重新讀回即可。
        case propertiesChanged
        /// 裝置已經不在（拔掉或關機）。
        case deviceDied(AudioObjectID)
        /// 系統的裝置清單或預設輸出裝置改變。
        case deviceListChanged
    }

    private struct Registration {
        let object: AudioObjectID
        var address: AudioObjectPropertyAddress
        let block: AudioObjectPropertyListenerBlock
    }

    private let queue = DispatchQueue(label: "AudioCore.deviceWatcher")
    private let onEvent: @Sendable (Event) -> Void
    private var systemRegistrations: [Registration] = []
    private var deviceRegistrations: [Registration] = []

    public init(onEvent: @escaping @Sendable (Event) -> Void) {
        self.onEvent = onEvent
        let system = AudioObjectID(kAudioObjectSystemObject)
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            if let r = register(system, address(selector), .deviceListChanged) { systemRegistrations.append(r) }
        }
    }

    deinit {
        (systemRegistrations + deviceRegistrations).forEach(unregister)
    }

    /// 改成監聽另一個裝置（先移除舊的）。
    public func watch(_ device: AudioDevice) {
        deviceRegistrations.forEach(unregister)
        deviceRegistrations = []
        var targets: [(AudioObjectID, AudioObjectPropertyAddress, Event)] = [
            (device.id, address(kAudioDevicePropertyNominalSampleRate), .propertiesChanged),
            (device.id, address(kAudioDevicePropertyHogMode), .propertiesChanged),
            (device.id, address(kAudioDevicePropertyDeviceIsAlive), .deviceDied(device.id)),
            (device.id, address(kAudioDevicePropertyVolumeScalar, kAudioObjectPropertyScopeOutput), .propertiesChanged),
        ]
        for stream in device.streams(output: true) {
            targets.append((stream.id, address(kAudioStreamPropertyPhysicalFormat), .propertiesChanged))
        }
        for (object, addr, event) in targets where hasProperty(object, addr) {
            if let r = register(object, addr, event) { deviceRegistrations.append(r) }
        }
    }

    private func register(_ object: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ event: Event)
        -> Registration?
    {
        let onEvent = onEvent
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            // DeviceIsAlive 變成 0 才算拔掉；其他事件照原樣轉發
            if case .deviceDied = event {
                var a = address(kAudioDevicePropertyDeviceIsAlive)
                var alive: UInt32 = 1
                var size = UInt32(MemoryLayout<UInt32>.size)
                if AudioObjectGetPropertyData(object, &a, 0, nil, &size, &alive) == noErr, alive != 0 {
                    onEvent(.deviceListChanged)
                    return
                }
            }
            onEvent(event)
        }
        var a = addr
        guard AudioObjectAddPropertyListenerBlock(object, &a, queue, block) == noErr else { return nil }
        return Registration(object: object, address: addr, block: block)
    }

    private func unregister(_ r: Registration) {
        var a = r.address
        AudioObjectRemovePropertyListenerBlock(r.object, &a, queue, r.block)
    }
}
#endif
