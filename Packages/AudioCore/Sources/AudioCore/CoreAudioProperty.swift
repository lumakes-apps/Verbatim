import CoreAudio
import Foundation

public struct CoreAudioError: Error, CustomStringConvertible {
    public let status: OSStatus
    public let what: String
    public var description: String { "\(what) 失敗（OSStatus \(status) \(fourCC(UInt32(bitPattern: status)))）" }
}

func check(_ status: OSStatus, _ what: @autoclosure () -> String) throws {
    if status != noErr { throw CoreAudioError(status: status, what: what()) }
}

/// 把 OSStatus / format ID 這類四字元代碼轉成可讀字串；不是可列印字元就回空字串。
public func fourCC(_ v: UInt32) -> String {
    let bytes = [24, 16, 8, 0].map { UInt8((v >> UInt32($0)) & 0xFF) }
    guard bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return "" }
    return "'" + String(decoding: bytes, as: UTF8.self) + "'"
}

// AudioObject 屬性讀寫只有 macOS（iOS 沒有 HAL）。
#if os(macOS)
func address(
    _ selector: AudioObjectPropertySelector,
    _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
    _ element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
}

func hasProperty(_ obj: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> Bool {
    var a = addr
    return AudioObjectHasProperty(obj, &a)
}

func isSettable(_ obj: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> Bool {
    var a = addr
    var settable: DarwinBoolean = false
    return AudioObjectIsPropertySettable(obj, &a, &settable) == noErr && settable.boolValue
}

func getValue<T: BitwiseCopyable>(_ obj: AudioObjectID, _ addr: AudioObjectPropertyAddress, initial: T) throws -> T {
    var a = addr
    var value = initial
    var size = UInt32(MemoryLayout<T>.size)
    try check(AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &value), "讀取 \(fourCC(addr.mSelector))")
    return value
}

func getArray<T: BitwiseCopyable>(_ obj: AudioObjectID, _ addr: AudioObjectPropertyAddress, zero: T) throws -> [T] {
    var a = addr
    var size: UInt32 = 0
    try check(AudioObjectGetPropertyDataSize(obj, &a, 0, nil, &size), "讀取大小 \(fourCC(addr.mSelector))")
    let count = Int(size) / MemoryLayout<T>.stride
    guard count > 0 else { return [] }
    var values = [T](repeating: zero, count: count)
    try check(AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &values), "讀取 \(fourCC(addr.mSelector))")
    return values
}

func setValue<T: BitwiseCopyable>(_ obj: AudioObjectID, _ addr: AudioObjectPropertyAddress, _ value: T) throws {
    var a = addr
    var v = value
    try check(
        AudioObjectSetPropertyData(obj, &a, 0, nil, UInt32(MemoryLayout<T>.size), &v),
        "設定 \(fourCC(addr.mSelector))"
    )
}

func getString(_ obj: AudioObjectID, _ addr: AudioObjectPropertyAddress) -> String? {
    var a = addr
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &value) == noErr else { return nil }
    return value?.takeRetainedValue() as String?
}
#endif
