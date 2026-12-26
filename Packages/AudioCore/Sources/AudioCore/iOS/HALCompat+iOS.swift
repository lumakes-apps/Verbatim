#if os(iOS)
import Foundation

// iOS SDK 沒有 HAL 的型別與常數。這裡補上 PlaybackEngine、SignalPath 與 App 的 PlayerController 用到的部分，
// 數值和 macOS 的 AudioHardwareBase.h 相同（四字元代碼），兩邊的訊號路徑邏輯因此可以共用。

public typealias AudioObjectID = UInt32

public let kAudioDeviceTransportTypeUnknown: UInt32 = 0
public let kAudioDeviceTransportTypeBuiltIn: UInt32 = 0x626C_746E  // 'bltn'
public let kAudioDeviceTransportTypeUSB: UInt32 = 0x7573_6220  // 'usb '
public let kAudioDeviceTransportTypeBluetooth: UInt32 = 0x626C_7565  // 'blue'
public let kAudioDeviceTransportTypeBluetoothLE: UInt32 = 0x626C_6561  // 'blea'
public let kAudioDeviceTransportTypeAirPlay: UInt32 = 0x6169_7270  // 'airp'
public let kAudioDeviceTransportTypeHDMI: UInt32 = 0x6864_6D69  // 'hdmi'
public let kAudioDeviceTransportTypeDisplayPort: UInt32 = 0x6470_7274  // 'dprt'
public let kAudioDeviceTransportTypeVirtual: UInt32 = 0x7669_7274  // 'virt'
public let kAudioDeviceTransportTypeThunderbolt: UInt32 = 0x7468_756E  // 'thun'
#endif
