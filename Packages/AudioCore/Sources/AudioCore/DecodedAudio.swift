import AudioToolbox
import Foundation

/// 用 AudioToolbox 把整個檔案解碼成 Float32 non-interleaved。只用在驗證（null test 的參考資料），播放走 PlaybackEngine。
/// client format 的取樣率、聲道數與檔案相同，ExtAudioFile 只做「整數 → float」，不重新取樣。
public final class DecodedAudio {
    public let url: URL
    public let fileFormat: AudioStreamBasicDescription
    /// 來源位元深度（AudioFile 的 SourceBitDepth；負值代表 float 來源）；未知為 nil。
    public let sourceBitDepth: Int?
    public let sampleRate: Double
    public let channelCount: Int
    public let frameCount: Int
    /// 每個聲道一塊連續記憶體，播放時 render callback 直接從這裡複製。
    public let channels: [UnsafeMutablePointer<Float>]

    public init(url: URL) throws {
        self.url = url
        var file: ExtAudioFileRef?
        try check(ExtAudioFileOpenURL(url as CFURL, &file), "開啟 \(url.lastPathComponent)")
        guard let file else { throw CoreAudioError(status: -1, what: "開啟 \(url.lastPathComponent)") }
        defer { ExtAudioFileDispose(file) }

        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        try check(ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileDataFormat, &size, &format), "讀取檔案格式")
        fileFormat = format
        sourceBitDepth = Self.sourceBitDepth(file: file, format: format)

        var frames: Int64 = 0
        size = UInt32(MemoryLayout<Int64>.size)
        try check(ExtAudioFileGetProperty(file, kExtAudioFileProperty_FileLengthFrames, &size, &frames), "讀取長度")

        sampleRate = format.mSampleRate
        channelCount = Int(format.mChannelsPerFrame)
        var client = Self.clientFormat(sampleRate: sampleRate, channels: channelCount)
        try check(
            ExtAudioFileSetProperty(
                file, kExtAudioFileProperty_ClientDataFormat,
                UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client),
            "設定解碼輸出格式")

        // 檔案長度可能是估計值（例如 MP3），多留一點空間，最後以實際讀到的為準。
        let capacity = Int(frames) + 8192
        channels = (0..<channelCount).map { _ in
            let p = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
            p.initialize(repeating: 0, count: capacity)
            return p
        }

        let chunk = 8192
        let abl = AudioBufferList.allocate(maximumBuffers: channelCount)
        defer { free(abl.unsafeMutablePointer) }
        var read = 0
        while read < capacity {
            let want = min(chunk, capacity - read)
            for c in 0..<channelCount {
                abl[c] = AudioBuffer(
                    mNumberChannels: 1, mDataByteSize: UInt32(want * 4), mData: UnsafeMutableRawPointer(channels[c] + read))
            }
            var n = UInt32(want)
            try check(ExtAudioFileRead(file, &n, abl.unsafeMutablePointer), "解碼")
            if n == 0 { break }
            read += Int(n)
        }
        frameCount = read
    }

    deinit { channels.forEach { $0.deallocate() } }

    public static func clientFormat(sampleRate: Double, channels: Int) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: UInt32(channels), mBitsPerChannel: 32, mReserved: 0)
    }

    public var isLossyCodec: Bool { Self.isLossy(fileFormat.mFormatID) }
    public var codecName: String { Self.codecName(fileFormat.mFormatID) }

    static func isLossy(_ formatID: AudioFormatID) -> Bool {
        ![kAudioFormatLinearPCM, kAudioFormatFLAC, kAudioFormatAppleLossless].contains(formatID)
    }

    static func codecName(_ formatID: AudioFormatID) -> String {
        switch formatID {
        case kAudioFormatLinearPCM: return "PCM"
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatAppleLossless: return "ALAC"
        case kAudioFormatMPEGLayer3: return "MP3"
        case kAudioFormatMPEG4AAC: return "AAC"
        default: return fourCC(formatID)
        }
    }

    /// 檢查解碼結果是否全是 `bits`-bit 整數格點上的值（int → float 精確轉換的必要條件）。
    /// 回傳第一個不在格點上的位置；全部符合回傳 nil。
    public func firstOffGridSample(bits: Int) -> (channel: Int, frame: Int)? {
        let scale = Float(1 << (bits - 1))
        for c in 0..<channelCount {
            let p = channels[c]
            for f in 0..<frameCount {
                let v = p[f] * scale
                if v != v.rounded() { return (c, f) }
            }
        }
        return nil
    }

    static func sourceBitDepth(file: ExtAudioFileRef, format: AudioStreamBasicDescription) -> Int? {
        var audioFile: AudioFileID?
        var size = UInt32(MemoryLayout<AudioFileID?>.size)
        if ExtAudioFileGetProperty(file, kExtAudioFileProperty_AudioFile, &size, &audioFile) == noErr, let audioFile {
            var depth: Int32 = 0
            size = UInt32(MemoryLayout<Int32>.size)
            if AudioFileGetProperty(audioFile, kAudioFilePropertySourceBitDepth, &size, &depth) == noErr, depth != 0 {
                return Int(depth)
            }
        }
        if format.mFormatID == kAudioFormatLinearPCM, format.mBitsPerChannel > 0 {
            return Int(format.mBitsPerChannel)
        }
        // FLAC / ALAC 把來源位元深度放在 format flags
        if format.mFormatID == kAudioFormatFLAC || format.mFormatID == kAudioFormatAppleLossless {
            switch format.mFormatFlags {
            case kAppleLosslessFormatFlag_16BitSourceData: return 16
            case kAppleLosslessFormatFlag_20BitSourceData: return 20
            case kAppleLosslessFormatFlag_24BitSourceData: return 24
            case kAppleLosslessFormatFlag_32BitSourceData: return 32
            default: return nil
            }
        }
        return nil
    }
}
