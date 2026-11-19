import AudioToolbox
import CoreAudio
import Foundation

/// render thread 讀取的播放狀態。只放原始指標與整數，render callback 不配置記憶體、不上鎖。
final class PlaybackState {
    let channels: [UnsafeMutablePointer<Float>]
    let frameCount: Int
    var position = 0
    init(_ audio: DecodedAudio) {
        channels = audio.channels
        frameCount = audio.frameCount
    }
}

private func renderCallback(
    refCon: UnsafeMutableRawPointer,
    flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    timestamp: UnsafePointer<AudioTimeStamp>,
    bus: UInt32,
    frames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let state = Unmanaged<PlaybackState>.fromOpaque(refCon).takeUnretainedValue()
    guard let ioData else { return noErr }
    let buffers = UnsafeMutableAudioBufferListPointer(ioData)
    let n = Int(frames)
    let pos = state.position
    let count = max(0, min(n, state.frameCount - pos))
    for (i, buffer) in buffers.enumerated() {
        guard let dst = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
        if i < state.channels.count, count > 0 {
            dst.update(from: state.channels[i] + pos, count: count)
        }
        let silentFrom = i < state.channels.count ? count : 0
        if silentFrom < n { (dst + silentFrom).update(repeating: 0, count: n - silentFrom) }
    }
    state.position = pos + count
    return noErr
}

func makeHALUnit() throws -> AudioUnit {
    var desc = AudioComponentDescription(
        componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_HALOutput,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
    guard let comp = AudioComponentFindNext(nil, &desc) else {
        throw CoreAudioError(status: -1, what: "找不到 AUHAL")
    }
    var unit: AudioUnit?
    try check(AudioComponentInstanceNew(comp, &unit), "建立 AUHAL")
    return unit!
}

func setUnitProperty<T: BitwiseCopyable>(
    _ unit: AudioUnit, _ id: AudioUnitPropertyID, _ scope: AudioUnitScope, _ element: UInt32, _ value: T
) throws {
    var v = value
    try check(AudioUnitSetProperty(unit, id, scope, element, &v, UInt32(MemoryLayout<T>.size)), "AU 屬性 \(id)")
}

func getUnitFormat(_ unit: AudioUnit, _ scope: AudioUnitScope, _ element: UInt32) -> AudioStreamBasicDescription? {
    var f = AudioStreamBasicDescription()
    var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
    return AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, scope, element, &f, &size) == noErr ? f : nil
}

/// AUHAL 輸出：client format = 檔案原生取樣率的 Float32；裝置取樣率必須事先設好，
/// 否則 AUHAL 內建的轉換器會「默默」重新取樣。
public final class HALPlayer {
    private let unit: AudioUnit
    private let state: PlaybackState
    public let clientFormat: AudioStreamBasicDescription

    public init(device: AudioDevice, audio: DecodedAudio) throws {
        unit = try makeHALUnit()
        state = PlaybackState(audio)
        clientFormat = DecodedAudio.clientFormat(sampleRate: audio.sampleRate, channels: audio.channelCount)
        try setUnitProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, device.id)
        try setUnitProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, clientFormat)
        let callback = AURenderCallbackStruct(
            inputProc: renderCallback, inputProcRefCon: Unmanaged.passUnretained(state).toOpaque())
        try setUnitProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, callback)
        try check(AudioUnitInitialize(unit), "初始化 AUHAL")
    }

    deinit {
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }

    /// AUHAL 送進裝置那一側的格式（= 裝置的 virtual format）。
    public var deviceSideFormat: AudioStreamBasicDescription? { getUnitFormat(unit, kAudioUnitScope_Output, 0) }

    public var isFinished: Bool { state.position >= state.frameCount }
    public var position: Int { state.position }

    public func start() throws { try check(AudioOutputUnitStart(unit), "開始播放") }
    public func stop() { AudioOutputUnitStop(unit) }

    /// 播放到結束（或 `maxSeconds`），再多等一點讓裝置緩衝送完。
    public func playToEnd(maxSeconds: Double? = nil) throws {
        try start()
        let limit = maxSeconds.map { Int($0 * clientFormat.mSampleRate) } ?? Int.max
        while !isFinished, state.position < limit { Thread.sleep(forTimeInterval: 0.05) }
        Thread.sleep(forTimeInterval: 0.3)
        stop()
    }
}

/// 錄音狀態：預先配置好的緩衝，input callback 只負責 AudioUnitRender 進去。
final class CaptureState {
    let unit: AudioUnit
    let channels: [UnsafeMutablePointer<Float>]
    let capacity: Int
    var position = 0
    var overflow = false
    let abl: UnsafeMutableAudioBufferListPointer

    init(unit: AudioUnit, channelCount: Int, capacity: Int) {
        self.unit = unit
        self.capacity = capacity
        channels = (0..<channelCount).map { _ in
            let p = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
            p.initialize(repeating: 0, count: capacity)
            return p
        }
        abl = AudioBufferList.allocate(maximumBuffers: channelCount)
    }

    deinit {
        channels.forEach { $0.deallocate() }
        free(abl.unsafeMutablePointer)
    }
}

private func inputCallback(
    refCon: UnsafeMutableRawPointer,
    flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    timestamp: UnsafePointer<AudioTimeStamp>,
    bus: UInt32,
    frames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let s = Unmanaged<CaptureState>.fromOpaque(refCon).takeUnretainedValue()
    let n = Int(frames)
    guard s.position + n <= s.capacity else {
        s.overflow = true
        return noErr
    }
    for c in 0..<s.channels.count {
        s.abl[c] = AudioBuffer(
            mNumberChannels: 1, mDataByteSize: UInt32(n * 4), mData: UnsafeMutableRawPointer(s.channels[c] + s.position))
    }
    let status = AudioUnitRender(s.unit, flags, timestamp, 1, frames, s.abl.unsafeMutablePointer)
    if status == noErr { s.position += n }
    return status
}

/// AUHAL 錄音（用在 BlackHole 這類 loopback 裝置）：client format = 裝置取樣率的 Float32，不做任何轉換。
public final class HALRecorder {
    private let unit: AudioUnit
    private let state: CaptureState
    public let clientFormat: AudioStreamBasicDescription

    public init(device: AudioDevice, sampleRate: Double, channels: Int, seconds: Double) throws {
        unit = try makeHALUnit()
        try setUnitProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, UInt32(1))
        try setUnitProperty(unit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, UInt32(0))
        try setUnitProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, device.id)
        clientFormat = DecodedAudio.clientFormat(sampleRate: sampleRate, channels: channels)
        try setUnitProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, clientFormat)
        state = CaptureState(unit: unit, channelCount: channels, capacity: Int(seconds * sampleRate))
        let callback = AURenderCallbackStruct(
            inputProc: inputCallback, inputProcRefCon: Unmanaged.passUnretained(state).toOpaque())
        try setUnitProperty(unit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 0, callback)
        try check(AudioUnitInitialize(unit), "初始化錄音 AUHAL")
    }

    deinit {
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
    }

    /// 裝置那一側送進 AUHAL 的格式。
    public var deviceSideFormat: AudioStreamBasicDescription? { getUnitFormat(unit, kAudioUnitScope_Input, 1) }

    public func start() throws { try check(AudioOutputUnitStart(unit), "開始錄音") }
    public func stop() { AudioOutputUnitStop(unit) }

    public var capturedFrames: Int { state.position }
    public var overflowed: Bool { state.overflow }
    public var channels: [UnsafeMutablePointer<Float>] { state.channels }
}
