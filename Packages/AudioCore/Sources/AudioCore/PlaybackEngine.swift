import AudioToolbox
import CoreAudio
import Foundation

/// 目前載入曲目的格式資訊（訊號路徑「來源」節點的資料）。
public struct TrackFormat: Sendable {
    public let sampleRate: Double
    public let channelCount: Int
    /// 檔案總長度（frame）；MP3 這類格式可能是估計值。
    public let frameCount: Int
    public let sourceBitDepth: Int?
    public let codecName: String
    public let isLossy: Bool

    public var duration: TimeInterval { sampleRate > 0 ? Double(frameCount) / sampleRate : 0 }
}

/// render thread 讀取的狀態：ring buffer 與幾個原子計數，沒有其他東西。
final class EngineRenderState: @unchecked Sendable {
    let ring: FloatRingBuffer
    let channels: Int
    let framesPlayed = AtomicInt()
    let underruns = AtomicInt()
    /// 1 = 解碼執行緒已讀到檔尾（或出錯）。
    let decoderFinished = AtomicInt()

    init(ring: FloatRingBuffer, channels: Int) {
        self.ring = ring
        self.channels = channels
    }
}

private func engineRenderCallback(
    refCon: UnsafeMutableRawPointer,
    flags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    timestamp: UnsafePointer<AudioTimeStamp>,
    bus: UInt32,
    frames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let state = Unmanaged<EngineRenderState>.fromOpaque(refCon).takeUnretainedValue()
    guard let ioData, let dst = ioData.pointee.mBuffers.mData?.assumingMemoryBound(to: Float.self) else {
        return noErr
    }
    let needed = Int(frames) * state.channels
    let available = state.ring.availableToRead
    let count = min(needed, available - available % state.channels)  // 只讀完整的 frame
    if count > 0 { state.ring.read(into: dst, count: count) }
    if count < needed {
        (dst + count).update(repeating: 0, count: needed - count)
        if state.decoderFinished.value == 0 { state.underruns.add(1) }
    }
    state.framesPlayed.add(count / state.channels)
    return noErr
}

/// 解碼執行緒：從 ExtAudioFile 讀 interleaved Float32，填進 ring buffer。
final class DecodeWorker: @unchecked Sendable {
    private let file: ExtAudioFileRef
    private let state: EngineRenderState
    private let cancelled = AtomicInt()
    private let finished = DispatchSemaphore(value: 0)
    private(set) var error: OSStatus = noErr

    init(file: ExtAudioFileRef, state: EngineRenderState) {
        self.file = file
        self.state = state
    }

    func start() {
        let thread = Thread { [self] in run() }
        thread.name = "AudioCore.decode"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    /// 要求停止並等它真的停下來。
    func cancelAndWait() {
        cancelled.value = 1
        finished.wait()
    }

    private func run() {
        defer { finished.signal() }
        let chunkFrames = 4096
        let channels = state.channels
        let buffer = UnsafeMutablePointer<Float>.allocate(capacity: chunkFrames * channels)
        defer { buffer.deallocate() }
        var list = AudioBufferList(
            mNumberBuffers: 1,
            mBuffers: AudioBuffer(mNumberChannels: UInt32(channels), mDataByteSize: 0, mData: buffer))
        while cancelled.value == 0 {
            if state.ring.availableToWrite < chunkFrames * channels {
                usleep(5_000)
                continue
            }
            list.mBuffers.mDataByteSize = UInt32(chunkFrames * channels * 4)
            var frames = UInt32(chunkFrames)
            let status = ExtAudioFileRead(file, &frames, &list)
            if status != noErr || frames == 0 {
                error = status
                state.decoderFinished.value = 1
                return
            }
            state.ring.write(buffer, count: Int(frames) * channels)
        }
    }
}

/// 串流解碼的播放引擎：每首歌把裝置調成檔案的取樣率（可選獨占），AUHAL 只負責從 ring buffer 複製資料。
/// 所有公開方法都必須在同一條（非 render）執行緒呼叫。
public final class PlaybackEngine: @unchecked Sendable {
    public private(set) var device: AudioDevice
    public var hogMode: Bool
    /// false = 不動裝置格式（只給反向對照測試用）。
    public var configuresDevice = true

    public private(set) var format: TrackFormat?
    public private(set) var output: OutputConfiguration?
    public private(set) var clientFormat: AudioStreamBasicDescription?
    public private(set) var isRunning = false

    private var unit: AudioUnit?
    private var file: ExtAudioFileRef?
    private var state: EngineRenderState?
    private var worker: DecodeWorker?
    private var startFrame = 0
    private var snapshot: DeviceSnapshot?

    /// ring buffer 長度（秒）。
    private let bufferSeconds = 2.0

    public init(device: AudioDevice, hogMode: Bool = true) {
        self.device = device
        self.hogMode = hogMode
    }

    deinit { shutdown() }

    // MARK: 載入與控制

    @discardableResult
    public func load(url: URL) throws -> TrackFormat {
        stop()
        closeFile()

        var ref: ExtAudioFileRef?
        try check(ExtAudioFileOpenURL(url as CFURL, &ref), "開啟 \(url.lastPathComponent)")
        guard let ref else { throw CoreAudioError(status: -1, what: "開啟 \(url.lastPathComponent)") }
        file = ref

        var fileFormat = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(ExtAudioFileGetProperty(ref, kExtAudioFileProperty_FileDataFormat, &size, &fileFormat), "讀取檔案格式")
        var frames: Int64 = 0
        size = UInt32(MemoryLayout<Int64>.size)
        try check(ExtAudioFileGetProperty(ref, kExtAudioFileProperty_FileLengthFrames, &size, &frames), "讀取長度")

        let channels = Int(fileFormat.mChannelsPerFrame)
        var client = Self.interleavedFloat(sampleRate: fileFormat.mSampleRate, channels: channels)
        try check(
            ExtAudioFileSetProperty(
                ref, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
                &client),
            "設定解碼輸出格式")
        clientFormat = client

        let track = TrackFormat(
            sampleRate: fileFormat.mSampleRate, channelCount: channels, frameCount: Int(frames),
            sourceBitDepth: DecodedAudio.sourceBitDepth(file: ref, format: fileFormat),
            codecName: DecodedAudio.codecName(fileFormat.mFormatID),
            isLossy: DecodedAudio.isLossy(fileFormat.mFormatID))
        format = track

        if snapshot == nil { snapshot = DeviceSnapshot(device) }
        output =
            configuresDevice
            ? OutputConfigurator.configure(device: device, sampleRate: track.sampleRate, hog: hogMode)
            : OutputConfigurator.readCurrent(device: device, sampleRate: track.sampleRate, hog: hogMode)

        let ring = FloatRingBuffer(capacity: Int(track.sampleRate * bufferSeconds) * channels)
        let newState = EngineRenderState(ring: ring, channels: channels)
        state = newState
        try configureUnit(client: client, state: newState)
        startFrame = 0
        startWorker()
        return track
    }

    /// 開始（或繼續）播放。暫停期間其他 APP 可能改了裝置取樣率，所以每次都重新確認裝置格式、重新取得獨占。
    public func play() throws {
        guard unit != nil, !isRunning, let format else { return }
        if configuresDevice {
            output = OutputConfigurator.configure(device: device, sampleRate: format.sampleRate, hog: hogMode)
        }
        try startUnit()
    }

    /// 暫停並釋放獨占，讓其他 APP 在暫停期間可以出聲。
    public func pause() {
        stopUnit()
        if hogMode, configuresDevice {
            try? device.setHog(false)
            output?.hogOwner = device.hogPID()
        }
    }

    private func startUnit() throws {
        guard let unit, !isRunning else { return }
        try check(AudioOutputUnitStart(unit), "開始播放")
        isRunning = true
    }

    private func stopUnit() {
        guard let unit, isRunning else { return }
        AudioOutputUnitStop(unit)
        isRunning = false
    }

    public func seek(toFrame frame: Int) throws {
        guard let file, let state else { return }
        let wasRunning = isRunning
        stopUnit()  // 不釋放獨占
        stopWorker()
        try check(ExtAudioFileSeek(file, Int64(max(0, frame))), "跳轉")
        state.ring.reset()
        state.framesPlayed.value = 0
        state.decoderFinished.value = 0
        startFrame = max(0, frame)
        startWorker()
        if wasRunning { try startUnit() }
    }

    /// 停止播放與解碼；保留裝置設定與獨占（換曲時用，避免其他 APP 趁空檔插進來）。
    public func stop() {
        stopUnit()
        stopWorker()
    }

    /// 釋放所有資源，並把裝置還原成原本的取樣率／格式、釋放獨占。
    public func shutdown() {
        stop()
        closeFile()
        if let unit {
            AudioUnitUninitialize(unit)
            AudioComponentInstanceDispose(unit)
            self.unit = nil
        }
        state = nil
        snapshot?.restore()
        snapshot = nil
    }

    /// 換輸出裝置：先完整釋放目前裝置（還原格式、釋放獨占）。
    public func setDevice(_ newDevice: AudioDevice) {
        guard newDevice.id != device.id else { return }
        shutdown()
        format = nil
        output = nil
        device = newDevice
    }

    /// 開關獨占；播放中立即生效。
    public func setHogMode(_ on: Bool) {
        hogMode = on
        // 關閉立即釋放；開啟只在播放中才取得（暫停時本來就不獨占）
        if !on || isRunning { try? device.setHog(on) }
        output?.hogOwner = device.hogPID()
    }

    // MARK: 狀態

    public var currentFrame: Int { startFrame + (state?.framesPlayed.value ?? 0) }
    public var currentTime: TimeInterval { format.map { Double(currentFrame) / $0.sampleRate } ?? 0 }
    /// 解碼已到檔尾、而且 buffer 也播完了。
    public var hasFinished: Bool {
        guard let state else { return false }
        return state.decoderFinished.value == 1 && state.ring.availableToRead == 0
    }
    public var underrunCount: Int { state?.underruns.value ?? 0 }

    /// AUHAL 送進裝置那一側的格式。
    public var deviceSideFormat: AudioStreamBasicDescription? {
        unit.flatMap { getUnitFormat($0, kAudioUnitScope_Output, 0) }
    }

    // MARK: 內部

    private func configureUnit(client: AudioStreamBasicDescription, state: EngineRenderState) throws {
        let unit: AudioUnit
        if let existing = self.unit {
            AudioUnitUninitialize(existing)
            unit = existing
        } else {
            unit = try makeHALUnit()
            self.unit = unit
        }
        try setUnitProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, device.id)
        try setUnitProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, client)
        let callback = AURenderCallbackStruct(
            inputProc: engineRenderCallback, inputProcRefCon: Unmanaged.passUnretained(state).toOpaque())
        try setUnitProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, callback)
        try check(AudioUnitInitialize(unit), "初始化 AUHAL")
    }

    private func startWorker() {
        guard let file, let state else { return }
        let w = DecodeWorker(file: file, state: state)
        worker = w
        w.start()
    }

    private func stopWorker() {
        worker?.cancelAndWait()
        worker = nil
    }

    private func closeFile() {
        if let file { ExtAudioFileDispose(file) }
        file = nil
    }

    static func interleavedFloat(sampleRate: Double, channels: Int) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagsNativeFloatPacked,
            mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(4 * channels),
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
    }
}
