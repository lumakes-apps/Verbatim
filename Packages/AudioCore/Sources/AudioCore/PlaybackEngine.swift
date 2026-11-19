import Accelerate
import AudioToolbox
import CoreAudio
import Foundation

/// 目前載入曲目的格式資訊（訊號路徑「來源」節點的資料）。
public struct TrackFormat: Sendable, Equatable {
    public let sampleRate: Double
    public let channelCount: Int
    /// 檔案總長度（frame）；MP3 這類格式可能是估計值。
    public let frameCount: Int
    public let sourceBitDepth: Int?
    public let codecName: String
    public let isLossy: Bool

    public var duration: TimeInterval { sampleRate > 0 ? Double(frameCount) / sampleRate : 0 }

    /// 兩首歌能不能無縫接續：取樣率與聲道數都相同，裝置與 AUHAL 才不用重設。
    public func canChainGaplessly(to next: TrackFormat) -> Bool {
        sampleRate == next.sampleRate && channelCount == next.channelCount
    }
}

/// render thread 讀取的狀態：ring buffer 與幾個原子值，沒有其他東西。
final class EngineRenderState: @unchecked Sendable {
    let ring: FloatRingBuffer
    let channels: Int
    let framesPlayed = AtomicInt()
    let underruns = AtomicInt()
    /// 1 = 解碼執行緒已讀到最後一首的檔尾（或出錯）。
    let decoderFinished = AtomicInt()
    /// 解碼執行緒接上下一首時，下一首第一個 frame 在「framesPlayed 座標」中的位置；-1 = 沒有。
    let boundary = AtomicInt(-1)
    /// 線性增益（Float 的位元樣式）。剛好 1.0 時 render callback 完全不做運算。
    let gainBits = AtomicInt(Int(Float(1).bitPattern))
    /// 下一首（gapless 接上後）要用的增益；播到交界那個 frame 時由 render thread 切換。
    let nextGainBits = AtomicInt(Int(Float(1).bitPattern))

    init(ring: FloatRingBuffer, channels: Int) {
        self.ring = ring
        self.channels = channels
    }

    var gain: Float {
        get { Float(bitPattern: UInt32(truncatingIfNeeded: gainBits.value)) }
        set { gainBits.value = Int(newValue.bitPattern) }
    }

    var nextGain: Float {
        get { Float(bitPattern: UInt32(truncatingIfNeeded: nextGainBits.value)) }
        set { nextGainBits.value = Int(newValue.bitPattern) }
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
    if count > 0 {
        state.ring.read(into: dst, count: count)
        var current = state.gain
        let played = state.framesPlayed.value
        let boundary = state.boundary.value
        if boundary >= played, boundary < played + count / state.channels {
            // gapless 交界落在這次的範圍內：交界前用目前增益，交界後換成下一首的增益（精確到 frame）
            let split = (boundary - played) * state.channels
            var next = state.nextGain
            if current != 1, split > 0 { vDSP_vsmul(dst, 1, &current, dst, 1, vDSP_Length(split)) }
            if next != 1 { vDSP_vsmul(dst + split, 1, &next, dst + split, 1, vDSP_Length(count - split)) }
            state.gain = next
        } else if current != 1 {
            vDSP_vsmul(dst, 1, &current, dst, 1, vDSP_Length(count))
        }
    }
    if count < needed {
        (dst + count).update(repeating: 0, count: needed - count)
        if state.decoderFinished.value == 0 { state.underruns.add(1) }
    }
    state.framesPlayed.add(count / state.channels)
    return noErr
}

/// 解碼執行緒：從 ExtAudioFile 讀 interleaved Float32，填進 ring buffer；
/// 讀到檔尾時若已預載下一首，就直接接著解碼（gapless）。
final class DecodeWorker: @unchecked Sendable {
    private var current: ExtAudioFileRef
    private var next: ExtAudioFileRef?
    private let nextLock = NSLock()
    private let state: EngineRenderState
    private let cancelled = AtomicInt()
    private let finished = DispatchSemaphore(value: 0)

    init(file: ExtAudioFileRef, next: ExtAudioFileRef?, state: EngineRenderState) {
        current = file
        self.next = next
        self.state = state
    }

    func start() {
        let thread = Thread { [self] in run() }
        thread.name = "AudioCore.decode"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    func setNext(_ file: ExtAudioFileRef?) {
        nextLock.withLock { next = file }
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
        var framesWritten = 0
        while cancelled.value == 0 {
            if state.ring.availableToWrite < chunkFrames * channels {
                usleep(5_000)
                continue
            }
            list.mBuffers.mDataByteSize = UInt32(chunkFrames * channels * 4)
            var frames = UInt32(chunkFrames)
            let status = ExtAudioFileRead(current, &frames, &list)
            if status == noErr, frames > 0 {
                state.ring.write(buffer, count: Int(frames) * channels)
                framesWritten += Int(frames)
                continue
            }
            // 檔尾（或讀取錯誤）：有下一首就接上，否則結束
            let upcoming = nextLock.withLock { () -> ExtAudioFileRef? in
                defer { next = nil }
                return next
            }
            guard status == noErr, let upcoming else {
                state.decoderFinished.value = 1
                return
            }
            current = upcoming
            state.boundary.value = framesWritten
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
    private var nextFile: ExtAudioFileRef?
    private var nextFormat: TrackFormat?
    private var state: EngineRenderState?
    private var worker: DecodeWorker?
    /// 目前曲目從檔案的哪個 frame 開始播（seek 用）。
    private var startFrame = 0
    /// 目前曲目在 framesPlayed 座標的起點（gapless 換曲後不為 0）。
    private var trackOrigin = 0
    private var gain: Float = 1
    private var pendingNextGain: Float = 1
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
        closeFiles()

        let (ref, track, client) = try Self.open(url)
        file = ref
        format = track
        clientFormat = client

        if snapshot == nil { snapshot = DeviceSnapshot(device) }
        output =
            configuresDevice
            ? OutputConfigurator.configure(device: device, sampleRate: track.sampleRate, hog: hogMode)
            : OutputConfigurator.readCurrent(device: device, sampleRate: track.sampleRate, hog: hogMode)

        let ring = FloatRingBuffer(capacity: Int(track.sampleRate * bufferSeconds) * track.channelCount)
        let newState = EngineRenderState(ring: ring, channels: track.channelCount)
        newState.gain = gain
        state = newState
        try configureUnit(client: client, state: newState)
        startFrame = 0
        trackOrigin = 0
        startWorker()
        return track
    }

    /// 預載下一首以便無縫接續。格式不相容（取樣率或聲道數不同）回傳 false，呼叫端照一般方式換曲。
    /// 已經有一首接上但還沒播到交界時也回傳 false，等 `pollTransition()` 之後再呼叫。
    @discardableResult
    public func preloadNext(url: URL, gain nextGain: Float = 1) throws -> Bool {
        guard let format, let state, state.boundary.value < 0 else { return false }
        let (ref, track, _) = try Self.open(url)
        guard format.canChainGaplessly(to: track) else {
            ExtAudioFileDispose(ref)
            return false
        }
        clearNext()
        nextFile = ref
        nextFormat = track
        state.nextGain = nextGain
        pendingNextGain = nextGain
        worker?.setNext(ref)
        return true
    }

    /// 取消預載（例如佇列被改動）。已經接上的下一首無法取消。
    public func clearNext() {
        guard let state, state.boundary.value < 0 else { return }
        worker?.setNext(nil)
        if let nextFile { ExtAudioFileDispose(nextFile) }
        nextFile = nil
        nextFormat = nil
    }

    /// 定期呼叫：播到無縫接續的交界時，把「目前曲目」換成下一首。回傳是否剛換曲。
    public func pollTransition() -> Bool {
        guard let state, case let b = state.boundary.value, b >= 0, state.framesPlayed.value >= b,
            let nextFile, let nextFormat
        else { return false }
        if let file { ExtAudioFileDispose(file) }
        file = nextFile
        format = nextFormat
        self.nextFile = nil
        self.nextFormat = nil
        trackOrigin = b
        startFrame = 0
        gain = pendingNextGain  // render thread 已在交界切換，這裡同步記錄
        state.boundary.value = -1
        return true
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
        // 解碼執行緒可能已經接上下一首但還沒播到：把下一首倒回開頭，重新當作「預載」
        if state.boundary.value >= 0, let nextFile {
            ExtAudioFileSeek(nextFile, 0)
            state.boundary.value = -1
        }
        state.gain = gain
        try check(ExtAudioFileSeek(file, Int64(max(0, frame))), "跳轉")
        state.ring.reset()
        state.framesPlayed.value = 0
        state.decoderFinished.value = 0
        startFrame = max(0, frame)
        trackOrigin = 0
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
        closeFiles()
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

    /// 線性增益（ReplayGain／軟體音量）。1.0 = 不處理，資料原樣輸出。
    public func setGain(_ linear: Float) {
        gain = linear
        state?.gain = linear
    }

    /// 重新讀回裝置狀態（裝置屬性變更通知後呼叫），不做任何設定。
    public func refreshOutput() {
        guard let format, var current = output else { return }
        let fresh = OutputConfigurator.readCurrent(device: device, sampleRate: format.sampleRate, hog: false)
        current.nominalSampleRate = fresh.nominalSampleRate
        current.physicalFormat = fresh.physicalFormat
        current.hogOwner = fresh.hogOwner
        output = current
    }

    // MARK: 狀態

    public var currentFrame: Int { startFrame + (state?.framesPlayed.value ?? 0) - trackOrigin }
    public var currentTime: TimeInterval { format.map { Double(currentFrame) / $0.sampleRate } ?? 0 }
    /// 解碼已到最後一首的檔尾、而且 buffer 也播完了。
    public var hasFinished: Bool {
        guard let state else { return false }
        return state.decoderFinished.value == 1 && state.ring.availableToRead == 0 && state.boundary.value < 0
    }
    public var underrunCount: Int { state?.underruns.value ?? 0 }
    public var currentGain: Float { gain }
    public var hasPreloadedNext: Bool { nextFile != nil }

    /// AUHAL 送進裝置那一側的格式。
    public var deviceSideFormat: AudioStreamBasicDescription? {
        unit.flatMap { getUnitFormat($0, kAudioUnitScope_Output, 0) }
    }

    // MARK: 內部

    private static func open(_ url: URL) throws -> (ExtAudioFileRef, TrackFormat, AudioStreamBasicDescription) {
        var ref: ExtAudioFileRef?
        try check(ExtAudioFileOpenURL(url as CFURL, &ref), "開啟 \(url.lastPathComponent)")
        guard let ref else { throw CoreAudioError(status: -1, what: "開啟 \(url.lastPathComponent)") }
        do {
            var fileFormat = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            try check(
                ExtAudioFileGetProperty(ref, kExtAudioFileProperty_FileDataFormat, &size, &fileFormat), "讀取檔案格式")
            var frames: Int64 = 0
            size = UInt32(MemoryLayout<Int64>.size)
            try check(ExtAudioFileGetProperty(ref, kExtAudioFileProperty_FileLengthFrames, &size, &frames), "讀取長度")

            let channels = Int(fileFormat.mChannelsPerFrame)
            var client = interleavedFloat(sampleRate: fileFormat.mSampleRate, channels: channels)
            try check(
                ExtAudioFileSetProperty(
                    ref, kExtAudioFileProperty_ClientDataFormat,
                    UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client),
                "設定解碼輸出格式")
            let track = TrackFormat(
                sampleRate: fileFormat.mSampleRate, channelCount: channels, frameCount: Int(frames),
                sourceBitDepth: DecodedAudio.sourceBitDepth(file: ref, format: fileFormat),
                codecName: DecodedAudio.codecName(fileFormat.mFormatID),
                isLossy: DecodedAudio.isLossy(fileFormat.mFormatID))
            return (ref, track, client)
        } catch {
            ExtAudioFileDispose(ref)
            throw error
        }
    }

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
        let w = DecodeWorker(file: file, next: nextFile, state: state)
        worker = w
        w.start()
    }

    private func stopWorker() {
        worker?.cancelAndWait()
        worker = nil
    }

    private func closeFiles() {
        if let file { ExtAudioFileDispose(file) }
        if let nextFile { ExtAudioFileDispose(nextFile) }
        file = nil
        nextFile = nil
        nextFormat = nil
    }

    static func interleavedFloat(sampleRate: Double, channels: Int) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagsNativeFloatPacked,
            mBytesPerPacket: UInt32(4 * channels), mFramesPerPacket: 1, mBytesPerFrame: UInt32(4 * channels),
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
    }
}
