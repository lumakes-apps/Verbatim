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
    /// 裝置累計要求了多少 frame（不論 buffer 裡有沒有資料）：反映裝置實際的時脈，給 `OutputRateProbe` 測速。
    let framesPulled = AtomicInt()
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
    state.framesPulled.add(Int(frames))
    return noErr
}

/// 解碼執行緒：從 ExtAudioFile 讀 interleaved Float32，填進 ring buffer；
/// 讀到檔尾時若已預載下一首，就直接接著解碼（gapless）。
final class DecodeWorker: @unchecked Sendable {
    private var current: OpenedTrack
    private var next: OpenedTrack?
    private let nextLock = NSLock()
    private let state: EngineRenderState
    private let cancelled = AtomicInt()
    private let finished = DispatchSemaphore(value: 0)

    init(file: OpenedTrack, next: OpenedTrack?, state: EngineRenderState) {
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

    func setNext(_ file: OpenedTrack?) {
        nextLock.withLock { next = file }
    }

    /// 要求停止並等它真的停下來。
    func cancelAndWait() {
        requestCancel()
        waitUntilFinished()
    }

    /// 先設好取消旗標，再打斷讀取：執行緒看到讀取失敗時才知道是被取消，不會誤判成檔尾。
    func requestCancel() { cancelled.value = 1 }
    func waitUntilFinished() { finished.wait() }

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
            let status = ExtAudioFileRead(current.ext, &frames, &list)
            // 讀取被打斷（引擎要停下這條執行緒）：直接結束，不當成檔尾
            if cancelled.value != 0 { return }
            if status == noErr, frames > 0 {
                state.ring.write(buffer, count: Int(frames) * channels)
                framesWritten += Int(frames)
                continue
            }
            // 檔尾（或讀取錯誤）：有下一首就接上，否則結束
            let upcoming = nextLock.withLock { () -> OpenedTrack? in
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
    /// 固定的輸出取樣率（nil = 每首歌把裝置切到檔案的取樣率，bit-perfect）。
    /// 給處理某些取樣率有問題的裝置用：設定後解碼時以最高品質重新取樣到這個取樣率。下一次載入時生效。
    public var fixedOutputRate: Double?
    /// false = 不動裝置格式（只給反向對照測試用）。
    public var configuresDevice = true

    public private(set) var format: TrackFormat?
    public private(set) var output: OutputConfiguration?
    public private(set) var clientFormat: AudioStreamBasicDescription?
    public private(set) var isRunning = false

    private var unit: AudioUnit?
    private var file: OpenedTrack?
    private var nextFile: OpenedTrack?
    private var nextFormat: TrackFormat?
    private var state: EngineRenderState?
    private var worker: DecodeWorker?
    /// 目前曲目從檔案的哪個 frame 開始播（seek 用）。
    private var startFrame = 0
    /// 目前曲目在 framesPlayed 座標的起點（gapless 換曲後不為 0）。
    private var trackOrigin = 0
    /// 實際送給裝置的取樣率（重新取樣時與檔案不同）。時間、緩衝、裝置設定都以它為準。
    public private(set) var playbackRate: Double = 0
    /// 目前曲目是否有重新取樣。
    public var isResampling: Bool { file?.isResampling ?? false }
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
        return try start(try OpenedTrack.open(url: url, outputRate: fixedOutputRate))
    }

    /// 邊下載邊播：開啟時會等到檔頭下載好；之後解碼讀到還沒下載的部分會等待（播放端可能 underrun）。
    @discardableResult
    public func load(progressive source: ProgressiveSource, typeHint: AudioFileTypeID = 0) throws -> TrackFormat {
        stop()
        closeFiles()
        return try start(try OpenedTrack.open(progressive: source, typeHint: typeHint, outputRate: fixedOutputRate))
    }

    private func start(_ opened: OpenedTrack) throws -> TrackFormat {
        let track = opened.format
        file = opened
        format = track
        clientFormat = opened.client
        playbackRate = opened.playbackRate

        if snapshot == nil { snapshot = DeviceSnapshot(device) }
        output =
            configuresDevice
            ? OutputConfigurator.configure(device: device, sampleRate: playbackRate, hog: hogMode)
            : OutputConfigurator.readCurrent(device: device, sampleRate: playbackRate, hog: hogMode)

        let ring = FloatRingBuffer(capacity: Int(playbackRate * bufferSeconds) * track.channelCount)
        let newState = EngineRenderState(ring: ring, channels: track.channelCount)
        newState.gain = gain
        state = newState
        try configureUnit(client: opened.client, state: newState)
        if unitRateIsStale { try rebuildOutputUnit() }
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
        let opened = try OpenedTrack.open(url: url, outputRate: fixedOutputRate)
        // 以「實際送出的取樣率」判斷：都重新取樣到同一個固定取樣率時，不同取樣率的歌也能無縫接續
        guard opened.playbackRate == playbackRate, opened.format.channelCount == format.channelCount else { return false }
        clearNext()
        nextFile = opened
        nextFormat = opened.format
        state.nextGain = nextGain
        pendingNextGain = nextGain
        worker?.setNext(opened)
        return true
    }

    /// 取消預載（例如佇列被改動）。已經接上的下一首無法取消。
    public func clearNext() {
        guard let state, state.boundary.value < 0 else { return }
        worker?.setNext(nil)
        nextFile = nil
        nextFormat = nil
    }

    /// 定期呼叫：播到無縫接續的交界時，把「目前曲目」換成下一首。回傳是否剛換曲。
    public func pollTransition() -> Bool {
        guard let state, case let b = state.boundary.value, b >= 0, state.framesPlayed.value >= b,
            let nextFile, let nextFormat
        else { return false }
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
            output = OutputConfigurator.configure(device: device, sampleRate: playbackRate, hog: hogMode)
        }
        if unitRateIsStale { try rebuildOutputUnit() }
        try startUnit()
    }

    /// AUHAL 記得的裝置取樣率跟裝置現在的不一樣：裝置取樣率在 AUHAL 沒察覺時變了（重複使用同一個 AUHAL 換曲、
    /// 暫停時被其他 APP 改掉），AUHAL 會照舊的比例轉換，速度與音高跟著錯（例如以為還是 44.1 kHz、實際 48 kHz → 快 8.8%）。
    var unitRateIsStale: Bool {
        guard let ds = deviceSideFormat, let rate = try? device.nominalSampleRate() else { return false }
        return ds.mSampleRate != rate
    }

    /// 丟掉 AUHAL 重建一個，讓它重新讀裝置格式。保留 ring buffer 與解碼執行緒，播放位置不變。
    /// 實測輸出速率不對時也用這個修正（AUHAL 回報的格式可能正確、內部轉換卻還是舊的）。
    public func rebuildOutputUnit() throws {
        guard let unit, let clientFormat, let state else { return }
        let wasRunning = isRunning
        stopUnit()
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
        self.unit = nil
        try configureUnit(client: clientFormat, state: state)
        if wasRunning { try startUnit() }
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
        waitForBufferIfStreaming()
        try check(AudioOutputUnitStart(unit), "開始播放")
        isRunning = true
    }

    /// 邊下載邊播時，先等緩衝區有 0.5 秒（或已讀到檔尾）再開始輸出，避免一開始就斷音。最多等 10 秒。
    private func waitForBufferIfStreaming() {
        guard let progressive = file?.progressive, progressive.status == .downloading, let state, let format else {
            return
        }
        let target = Int(playbackRate * 0.5) * format.channelCount
        let deadline = Date().addingTimeInterval(10)
        while state.ring.availableToRead < target, state.decoderFinished.value == 0, Date() < deadline {
            if case .failed = progressive.status { return }
            usleep(10_000)
        }
    }

    private func stopUnit() {
        guard let unit, isRunning else { return }
        AudioOutputUnitStop(unit)
        isRunning = false
    }

    /// 跳到檔案的第 `frame` 個 frame（以檔案的取樣率計）。
    public func seek(toFrame frame: Int) throws {
        guard var file, let state else { return }
        let wasRunning = isRunning
        stopUnit()  // 不釋放獨占
        stopWorker()
        if file.progressive != nil {
            file = try file.reopened()
            self.file = file
        }
        // 解碼執行緒可能已經接上下一首但還沒播到：把下一首倒回開頭，重新當作「預載」
        if state.boundary.value >= 0, let nextFile {
            ExtAudioFileSeek(nextFile.ext, 0)
            state.boundary.value = -1
        }
        state.gain = gain
        try check(ExtAudioFileSeek(file.ext, Int64(max(0, frame))), "跳轉")
        state.ring.reset()
        state.framesPlayed.value = 0
        state.decoderFinished.value = 0
        // `frame` 是檔案的 frame（ExtAudioFileSeek 也以檔案格式計）；播放位置則以送出的取樣率計，重新取樣時要換算
        let ratio = format.map { $0.sampleRate > 0 ? playbackRate / $0.sampleRate : 1 } ?? 1
        startFrame = Int((Double(max(0, frame)) * ratio).rounded())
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
        let fresh = OutputConfigurator.readCurrent(device: device, sampleRate: playbackRate, hog: false)
        current.nominalSampleRate = fresh.nominalSampleRate
        current.physicalFormat = fresh.physicalFormat
        current.hogOwner = fresh.hogOwner
        output = current
    }

    // MARK: 狀態

    /// 目前播放位置（以送出的取樣率計的 frame；沒有重新取樣時就是檔案的 frame）。
    public var currentFrame: Int { startFrame + (state?.framesPlayed.value ?? 0) - trackOrigin }
    public var currentTime: TimeInterval { playbackRate > 0 ? Double(currentFrame) / playbackRate : 0 }
    /// 解碼已到最後一首的檔尾、而且 buffer 也播完了。
    public var hasFinished: Bool {
        guard let state else { return false }
        return state.decoderFinished.value == 1 && state.ring.availableToRead == 0 && state.boundary.value < 0
    }
    public var underrunCount: Int { state?.underruns.value ?? 0 }
    /// 裝置累計要求的 frame 數（目前這個 render state 開始後）。換曲重建 state 時歸零。
    public var framesPulled: Int { state?.framesPulled.value ?? 0 }
    /// 輸出是否正在跑（render callback 會被呼叫）。
    public var isOutputRunning: Bool { isRunning }
    public var currentGain: Float { gain }
    public var hasPreloadedNext: Bool { nextFile != nil }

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
        #if os(macOS)
        try setUnitProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, device.id)
        #endif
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

    /// 停下解碼執行緒。它可能正卡在等串流資料，所以先打斷等待中的讀取，停好再恢復。
    private func stopWorker() {
        guard let worker else { return }
        let sources = [file?.progressive, nextFile?.progressive].compactMap { $0 }
        worker.requestCancel()
        sources.forEach { $0.interrupt() }
        worker.waitUntilFinished()
        sources.forEach { $0.resume() }
        self.worker = nil
    }

    private func closeFiles() {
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
