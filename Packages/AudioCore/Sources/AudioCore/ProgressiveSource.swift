import AudioToolbox
import Foundation

/// 邊下載邊播放的資料來源：下載端把資料寫進檔案並呼叫 `didAppend`，解碼端讀到還沒下載的部分時會等待。
/// 透過 `AudioFileOpenWithCallbacks` 交給 AudioToolbox，所以解碼結果與讀完整檔案完全相同。
public final class ProgressiveSource: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case downloading
        case complete
        case failed(String)
    }

    public let fileURL: URL
    private let condition = NSCondition()
    private var available: Int64 = 0
    private var expectedLength: Int64?
    private var state: State = .downloading
    /// 引擎要停下解碼執行緒時暫時打斷等待中的讀取（seek、換曲）；之後可以恢復。
    private var interrupted = false
    private let fd: Int32

    /// 建立空檔案並開啟讀取端。
    /// `expectedLength` 必須是正確的總長度：AudioToolbox 開檔時只問一次檔案大小，之後 seek 會以它為準。
    public init(fileURL: URL, expectedLength: Int64?) throws {
        self.fileURL = fileURL
        self.expectedLength = expectedLength.flatMap { $0 > 0 ? $0 : nil }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        fd = open(fileURL.path, O_RDONLY)
        guard fd >= 0 else { throw CoreAudioError(status: OSStatus(errno), what: "開啟暫存檔") }
    }

    deinit { close(fd) }

    // MARK: 下載端

    public func setExpectedLength(_ length: Int64) {
        condition.withLock { if length > 0 { expectedLength = length } }
    }

    /// 已寫入（並 flush）到檔案的總位元組數。
    public func didAppend(totalBytes: Int64) {
        condition.withLock {
            available = totalBytes
            condition.broadcast()
        }
    }

    public func finish() {
        condition.withLock {
            state = .complete
            expectedLength = available
            condition.broadcast()
        }
    }

    public func fail(_ message: String) {
        condition.withLock {
            state = .failed(message)
            condition.broadcast()
        }
    }

    public var status: State { condition.withLock { state } }
    public var downloadedBytes: Int64 { condition.withLock { available } }
    public var totalBytes: Int64? { condition.withLock { expectedLength } }

    // MARK: 引擎用

    func interrupt() {
        condition.withLock {
            interrupted = true
            condition.broadcast()
        }
    }

    func resume() {
        condition.withLock { interrupted = false }
    }

    /// 讀取 [offset, offset+count)；資料還沒到就等。回傳實際讀到的位元組數，失敗或被打斷回傳 nil。
    func read(at offset: Int64, count: Int, into buffer: UnsafeMutableRawPointer) -> Int? {
        condition.lock()
        while true {
            if interrupted { condition.unlock(); return nil }
            if case .failed = state { condition.unlock(); return nil }
            if available >= offset + Int64(count) || state == .complete { break }
            condition.wait(until: Date().addingTimeInterval(0.5))
        }
        let end = min(available, offset + Int64(count))
        condition.unlock()
        guard end > offset else { return 0 }
        let n = pread(fd, buffer, Int(end - offset), off_t(offset))
        return n >= 0 ? n : nil
    }

    /// AudioToolbox 問檔案大小時用：知道總長度就回報總長度，否則回報目前已下載的大小。
    var reportedLength: Int64 { condition.withLock { expectedLength ?? available } }

    /// 依副檔名給 AudioToolbox 格式提示（串流開頭還不完整時有助於判斷格式）。
    public static func typeHint(forSuffix suffix: String?) -> AudioFileTypeID {
        switch suffix?.lowercased() {
        case "flac": kAudioFileFLACType
        case "mp3": kAudioFileMP3Type
        case "m4a", "alac", "mp4", "aac": kAudioFileM4AType
        case "wav": kAudioFileWAVEType
        case "aif", "aiff": kAudioFileAIFFType
        case "caf": kAudioFileCAFType
        default: 0
        }
    }
}

private func progressiveRead(
    clientData: UnsafeMutableRawPointer, position: Int64, requestCount: UInt32, buffer: UnsafeMutableRawPointer,
    actualCount: UnsafeMutablePointer<UInt32>
) -> OSStatus {
    let source = Unmanaged<ProgressiveSource>.fromOpaque(clientData).takeUnretainedValue()
    guard let n = source.read(at: position, count: Int(requestCount), into: buffer) else {
        actualCount.pointee = 0
        return kAudioFileUnspecifiedError
    }
    actualCount.pointee = UInt32(n)
    return noErr
}

private func progressiveSize(clientData: UnsafeMutableRawPointer) -> Int64 {
    Unmanaged<ProgressiveSource>.fromOpaque(clientData).takeUnretainedValue().reportedLength
}

/// 一個已開啟的音檔：ExtAudioFile，加上（串流時）底下的 AudioFile 與資料來源。釋放時一起關閉。
final class OpenedTrack: @unchecked Sendable {
    let ext: ExtAudioFileRef
    let format: TrackFormat
    let client: AudioStreamBasicDescription
    private let audioFile: AudioFileID?
    let progressive: ProgressiveSource?
    let typeHint: AudioFileTypeID

    init(
        ext: ExtAudioFileRef, format: TrackFormat, client: AudioStreamBasicDescription, audioFile: AudioFileID?,
        progressive: ProgressiveSource?, typeHint: AudioFileTypeID = 0, outputRate: Double? = nil
    ) {
        self.ext = ext
        self.format = format
        self.client = client
        self.audioFile = audioFile
        self.progressive = progressive
        self.typeHint = typeHint
        self.outputRate = outputRate
    }

    /// 要求的固定輸出取樣率（nil = 跟隨檔案）。
    let outputRate: Double?
    /// 解碼後實際送出的取樣率：沒有固定輸出取樣率時等於檔案的取樣率。
    var playbackRate: Double { client.mSampleRate }
    var isResampling: Bool { client.mSampleRate != format.sampleRate }

    /// 串流讀取被打斷過之後，AudioToolbox 內部可能記住了那次失敗；重新開啟同一個來源以取得乾淨的狀態。
    func reopened() throws -> OpenedTrack {
        guard let progressive else { return self }
        return try OpenedTrack.open(progressive: progressive, typeHint: typeHint, outputRate: outputRate)
    }

    deinit {
        ExtAudioFileDispose(ext)
        if let audioFile { AudioFileClose(audioFile) }
    }

    static func open(url: URL, outputRate: Double? = nil) throws -> OpenedTrack {
        var ref: ExtAudioFileRef?
        try check(ExtAudioFileOpenURL(url as CFURL, &ref), "開啟 \(url.lastPathComponent)")
        guard let ref else { throw CoreAudioError(status: -1, what: "開啟 \(url.lastPathComponent)") }
        do {
            let (format, client) = try configure(ref, outputRate: outputRate)
            return OpenedTrack(
                ext: ref, format: format, client: client, audioFile: nil, progressive: nil, outputRate: outputRate)
        } catch {
            ExtAudioFileDispose(ref)
            throw error
        }
    }

    /// 開啟邊下載邊播的來源。會等到檔頭下載好（在呼叫端的執行緒上阻塞）。
    static func open(progressive source: ProgressiveSource, typeHint: AudioFileTypeID, outputRate: Double? = nil) throws
        -> OpenedTrack
    {
        var fileID: AudioFileID?
        try check(
            AudioFileOpenWithCallbacks(
                Unmanaged.passUnretained(source).toOpaque(), progressiveRead, nil, progressiveSize, nil, typeHint,
                &fileID),
            "開啟串流")
        guard let fileID else { throw CoreAudioError(status: -1, what: "開啟串流") }
        var ref: ExtAudioFileRef?
        do {
            try check(ExtAudioFileWrapAudioFileID(fileID, false, &ref), "包裝串流")
            guard let ref else { throw CoreAudioError(status: -1, what: "包裝串流") }
            do {
                let (format, client) = try configure(ref, outputRate: outputRate)
                return OpenedTrack(
                    ext: ref, format: format, client: client, audioFile: fileID, progressive: source, typeHint: typeHint,
                    outputRate: outputRate)
            } catch {
                ExtAudioFileDispose(ref)
                throw error
            }
        } catch {
            AudioFileClose(fileID)
            throw error
        }
    }

    /// 讀檔案格式、設定 client format（interleaved Float32）。
    /// 平常用檔案原生的取樣率（不做任何轉換）；指定 `outputRate` 且與檔案不同時，
    /// 由 ExtAudioFile 內建的轉換器以最高品質（Mastering 複雜度、Max 品質）重新取樣。
    private static func configure(_ ref: ExtAudioFileRef, outputRate: Double?) throws
        -> (TrackFormat, AudioStreamBasicDescription)
    {
        var fileFormat = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(ExtAudioFileGetProperty(ref, kExtAudioFileProperty_FileDataFormat, &size, &fileFormat), "讀取檔案格式")
        var frames: Int64 = 0
        size = UInt32(MemoryLayout<Int64>.size)
        try check(ExtAudioFileGetProperty(ref, kExtAudioFileProperty_FileLengthFrames, &size, &frames), "讀取長度")
        let channels = Int(fileFormat.mChannelsPerFrame)
        let rate = outputRate ?? fileFormat.mSampleRate
        var client = PlaybackEngine.interleavedFloat(sampleRate: rate, channels: channels)
        try check(
            ExtAudioFileSetProperty(
                ref, kExtAudioFileProperty_ClientDataFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size),
                &client),
            "設定解碼輸出格式")
        if rate != fileFormat.mSampleRate { setHighestResamplingQuality(ref) }
        let format = TrackFormat(
            sampleRate: fileFormat.mSampleRate, channelCount: channels, frameCount: Int(frames),
            sourceBitDepth: DecodedAudio.sourceBitDepth(file: ref, format: fileFormat),
            codecName: DecodedAudio.codecName(fileFormat.mFormatID), isLossy: DecodedAudio.isLossy(fileFormat.mFormatID))
        return (format, client)
    }

    /// 把 ExtAudioFile 內部轉換器的重新取樣調到最高品質，並讓設定生效。
    private static func setHighestResamplingQuality(_ ref: ExtAudioFileRef) {
        var converter: AudioConverterRef?
        var size = UInt32(MemoryLayout<AudioConverterRef?>.size)
        guard ExtAudioFileGetProperty(ref, kExtAudioFileProperty_AudioConverter, &size, &converter) == noErr,
            let converter
        else { return }
        var complexity = kAudioConverterSampleRateConverterComplexity_Mastering
        AudioConverterSetProperty(
            converter, kAudioConverterSampleRateConverterComplexity, UInt32(MemoryLayout<UInt32>.size), &complexity)
        var quality = kAudioConverterQuality_Max
        AudioConverterSetProperty(
            converter, kAudioConverterSampleRateConverterQuality, UInt32(MemoryLayout<UInt32>.size), &quality)
        // 改了轉換器屬性之後要設一次 ConverterConfig（nil），ExtAudioFile 才會套用
        var config: CFPropertyList? = nil
        ExtAudioFileSetProperty(
            ref, kExtAudioFileProperty_ConverterConfig, UInt32(MemoryLayout<CFPropertyList?>.size), &config)
    }
}
