import AudioCore
import CoreAudio
import Foundation

setvbuf(stdout, nil, _IONBF, 0)

let usage = """
    用法：
      bitprobe devices                                   列出所有音訊裝置與支援的格式
      bitprobe play <檔案...> --device <名稱> [--no-hog] [--seconds N]
                                                         依每個檔案設定裝置後播放，印出讀回的輸出鏈路
      bitprobe progressive <檔案> [--kbps N] [--seek <frame>]   邊下載邊播（模擬下載速度）並做 null test
      bitprobe stalltest <檔案> <另一個檔案>                    下載卡住時換曲不能卡死
      bitprobe nulltest <檔案...> [--device <名稱>] [--no-hog] [--keep-device-format] [--seek <frame>]
                                                         輸出到 loopback 裝置（預設 BlackHole）並錄回，逐樣本比對
                                                         --keep-device-format：不改裝置取樣率／格式（反向對照用，預期失敗）
                                                         --seek <frame>：播一小段後跳到該 frame，驗證跳轉後的資料
                                                         --gapless：多個檔案連續播放，驗證交界處樣本完全連續
                                                         --gain-db <dB>：套用軟體增益，驗證增益是精確的乘法
    """

var args = Array(CommandLine.arguments.dropFirst())

func takeOption(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...i + 1)
    return v
}

func takeFlag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write((message + "\n").data(using: .utf8)!)
    exit(1)
}

// MARK: - devices

func listDevices() throws {
    for d in try AudioDevice.all() {
        let outs = d.streams(output: true)
        let ins = d.streams(output: false)
        print("■ \(d.name)  [\(d.transportName)]  id=\(d.id)")
        print("  UID：\(d.uid)")
        print("  輸出 \(d.channelCount(output: true))ch / 輸入 \(d.channelCount(output: false))ch")
        if let rate = try? d.nominalSampleRate() { print("  目前取樣率：\(formatRate(rate))") }
        let rates = d.availableNominalSampleRates().map {
            $0.mMinimum == $0.mMaximum ? formatRate($0.mMinimum) : "\(formatRate($0.mMinimum))–\(formatRate($0.mMaximum))"
        }
        print("  可用取樣率：\(rates.joined(separator: ", "))")
        for (i, s) in outs.enumerated() {
            print("  輸出 stream \(i)：實體 \(s.physicalFormat.map(describe) ?? "?")／虛擬 \(s.virtualFormat.map(describe) ?? "?")")
            var seen = Set<String>()
            for r in s.availablePhysicalFormats {
                var f = r.mFormat
                f.mSampleRate = 0
                let text = describe(f)
                if seen.insert(text).inserted { print("    可用實體格式：\(text)") }
            }
        }
        if !outs.isEmpty {
            let vols = d.outputVolumes()
            print(
                "  輸出音量：" + (vols.isEmpty ? "無音量控制" : vols.map { "el\($0.element)=\($0.scalar)" }.joined(separator: " ")))
            print("  獨占：\(d.hogPID() == -1 ? "無" : "pid \(d.hogPID())")　其他程式使用中：\(d.isRunningSomewhere ? "是" : "否")")
        }
        _ = ins
        print("")
    }
}

// MARK: - 輸出鏈路報告

struct PathReport {
    var lines: [String] = []
    var problems: [String] = []

    mutating func line(_ s: String) { lines.append(s) }
    mutating func problem(_ s: String) { problems.append(s) }

    func print() {
        Swift.print("── 輸出鏈路 ──")
        lines.forEach { Swift.print("  " + $0) }
        if problems.isEmpty {
            Swift.print("  總評：✅ Bit-perfect（APP → 裝置這一段沒有改動資料）")
        } else {
            Swift.print("  總評：❌ 非 bit-perfect")
            problems.forEach { Swift.print("    - " + $0) }
        }
    }
}

func buildReport(
    device: AudioDevice, audio: DecodedAudio, engine: PlaybackEngine
) -> PathReport {
    let config = engine.output!
    var r = PathReport()
    let bits = audio.sourceBitDepth
    let bitsText = bits.map { $0 < 0 ? "Float\(-$0)" : "\($0)-bit" } ?? "?-bit"
    r.line("① 來源　\(audio.url.lastPathComponent)　\(audio.codecName) \(bitsText) \(formatRate(audio.sampleRate)) \(audio.channelCount)ch")
    if audio.isLossyCodec { r.line("　　（有損格式：只能確認解碼結果原樣送出）") }

    if let b = bits, b > 0, b <= 24, !audio.isLossyCodec {
        if let off = audio.firstOffGridSample(bits: b) {
            r.problem("解碼結果不在 \(b)-bit 格點上（聲道 \(off.channel)、frame \(off.frame)）")
        } else {
            r.line("③ 解碼　AudioToolbox → Float32，\(audio.frameCount) frames 全在 \(b)-bit 格點上 ✓")
        }
    } else {
        r.line("③ 解碼　AudioToolbox → Float32，\(audio.frameCount) frames")
        if let b = bits, b > 24 { r.problem("來源 \(b)-bit 超過 Float32 的 24-bit 精度") }
    }

    let deviceSide = engine.deviceSideFormat
    r.line("④ AUHAL　client \(engine.clientFormat.map(describe) ?? "?") → 裝置端 \(deviceSide.map(describe) ?? "?")")
    if let ds = deviceSide, ds.mSampleRate != audio.sampleRate {
        r.problem("AUHAL 會重新取樣：\(formatRate(audio.sampleRate)) → \(formatRate(ds.mSampleRate))")
    }

    let nominal = config.nominalSampleRate
    r.line("⑥ 裝置取樣率　要求 \(formatRate(config.requestedSampleRate))，讀回 \(nominal.map(formatRate) ?? "?")")
    if nominal != audio.sampleRate { r.problem("裝置取樣率不等於檔案取樣率") }

    if let pf = config.physicalFormat {
        let match = config.requestedPhysicalFormat.map { sameFormat($0, pf) } ?? false
        r.line("　 實體格式　讀回 \(describe(pf))\(match ? " ✓" : "（與要求不同：\(config.requestedPhysicalFormat.map(describe) ?? "?")）")")
        if let cap = losslessCapacityBits(pf), let b = bits, b > 0, !audio.isLossyCodec, cap < b {
            r.problem("實體格式只有 \(cap)-bit，來源 \(b)-bit 會被截斷")
        }
    } else {
        r.line("　 實體格式　讀不到")
    }

    if config.hoggedByMe {
        r.line("　 獨占　本程式 ✓")
    } else {
        let others = AudioProcesses.othersRunningOutput(on: device.id)
        r.line("　 獨占　未開啟；其他正在輸出的程式：\(others.isEmpty ? "無" : others.map { "\($0.bundleID)(\($0.pid))" }.joined(separator: ", "))")
        if !others.isEmpty { r.problem("其他程式同時對這個裝置輸出，會被混音") }
    }

    let vols = device.outputVolumes()
    if vols.isEmpty {
        r.line("　 音量　裝置沒有音量控制（固定輸出）")
    } else {
        r.line("　 音量　" + vols.map { "el\($0.element)=\(String(format: "%.3f", $0.scalar))" }.joined(separator: " "))
        if vols.contains(where: { $0.scalar < 1 }) {
            r.problem("裝置音量不是 100%（如果是軟體音量就會數位衰減，需實測確認）")
        }
    }

    r.line("⑦ 裝置　\(device.name)（\(device.transportName)）")
    if [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(device.transportType) {
        r.problem("藍牙輸出一定經過有損編碼")
    }
    if device.transportType == kAudioDeviceTransportTypeAirPlay { r.problem("AirPlay 會轉成 16/44.1") }
    config.problems.forEach { r.problem($0) }
    return r
}

// MARK: - play / nulltest

func findDevice(_ query: String) throws -> AudioDevice {
    guard let d = try AudioDevice.findOutput(query) else { fail("找不到名稱包含「\(query)」的輸出裝置") }
    return d
}

func play(files: [String], deviceName: String, hog: Bool, seconds: Double?) throws {
    let engine = PlaybackEngine(device: try findDevice(deviceName), hogMode: hog)
    defer { engine.shutdown() }
    for path in files {
        print("\n▶ \(path)")
        let url = URL(fileURLWithPath: path)
        let audio = try DecodedAudio(url: url)  // 只用來檢查解碼結果是否在整數格點上
        let track = try engine.load(url: url)
        try engine.play()
        Thread.sleep(forTimeInterval: 0.3)  // 讓 process 狀態更新後再檢查
        buildReport(device: engine.device, audio: audio, engine: engine).print()
        let limit = seconds.map { Int($0 * track.sampleRate) } ?? Int.max
        while !engine.hasFinished, engine.currentFrame < limit { Thread.sleep(forTimeInterval: 0.05) }
        engine.stop()
        print("  播放 \(engine.currentFrame) frames，underrun \(engine.underrunCount) 次")
    }
}

/// 用 PlaybackEngine 播到 loopback 裝置並錄回，逐樣本比對。
/// `seekTo`：先從頭播一小段，再跳到這個 frame，驗證 seek 之後的資料也完全正確。
func nullTest(files: [String], deviceName: String, hog: Bool, keepFormat: Bool, seekTo: Int?) throws {
    let device = try findDevice(deviceName)
    let engine = PlaybackEngine(device: device, hogMode: hog)
    engine.configuresDevice = !keepFormat
    defer { engine.shutdown() }
    var failures = 0
    for path in files {
        print("\n▶ \(path)")
        let url = URL(fileURLWithPath: path)
        let audio = try DecodedAudio(url: url)
        try engine.load(url: url)
        if let seekTo {
            // 先播 0.5 秒再跳轉；錄音只從跳轉後開始
            try engine.play()
            Thread.sleep(forTimeInterval: 0.5)
            engine.pause()
            try engine.seek(toFrame: seekTo)
        }
        let recordRate = engine.output?.nominalSampleRate ?? audio.sampleRate
        let recorder = try HALRecorder(
            device: device, sampleRate: recordRate,
            channels: min(audio.channelCount, device.channelCount(output: false)),
            seconds: Double(audio.frameCount) / audio.sampleRate + 2)
        try recorder.start()
        Thread.sleep(forTimeInterval: 0.2)
        try engine.play()
        Thread.sleep(forTimeInterval: 0.3)
        buildReport(device: device, audio: audio, engine: engine).print()
        while !engine.hasFinished { Thread.sleep(forTimeInterval: 0.05) }
        Thread.sleep(forTimeInterval: 0.5)
        engine.stop()
        recorder.stop()

        print("  錄音端：\(recorder.deviceSideFormat.map(describe) ?? "?") → client \(describe(recorder.clientFormat))")
        print("  underrun \(engine.underrunCount) 次")
        let bits = audio.sourceBitDepth.flatMap { $0 > 0 ? $0 : nil } ?? 24
        let start = seekTo ?? 0
        let result = NullTest.compare(
            reference: audio.channels.map { UnsafePointer($0 + start) }, referenceFrames: audio.frameCount - start,
            captured: recorder.channels.map { UnsafePointer($0) }, capturedFrames: recorder.capturedFrames,
            bits: bits)
        print("── Null test\(seekTo.map { "（seek 到 frame \($0)）" } ?? "") ──")
        print("  延遲 \(result.offset.map { "\($0) frames" } ?? "找不到對齊點")，比對 \(result.framesCompared) frames，缺少 \(result.framesMissing) frames")
        if recorder.overflowed { print("  ⚠️ 錄音緩衝滿了") }
        if result.isBitPerfect {
            print("  ✅ 差值全為 0（\(result.framesCompared * audio.channelCount) 個樣本）")
        } else {
            failures += 1
            let first = result.firstMismatch.map { "，第一個在聲道 \($0.channel) frame \($0.frame)" } ?? ""
            print("  ❌ 不一致樣本 \(result.mismatchedSamples) 個，最大差 \(String(format: "%.2f", result.maxDiffLSB)) LSB\(first)")
        }
    }
    print("\n共 \(files.count) 個檔案，\(failures == 0 ? "全部通過" : "\(failures) 個未通過")")
    if failures > 0 { exit(2) }
}

/// Gapless：把多個檔案當成連續曲目播放（引擎預載下一首、無縫接續），錄回後與「全部接起來」的參考資料比對。
/// `gainDB`：套用軟體增益，參考資料也乘上同一個增益（驗證增益路徑本身是精確的乘法）。
func gaplessTest(files: [String], deviceName: String, hog: Bool, gainDB: Float?, perTrackGain: Bool) throws {
    let device = try findDevice(deviceName)
    let engine = PlaybackEngine(device: device, hogMode: hog)
    defer { engine.shutdown() }
    let urls = files.map { URL(fileURLWithPath: $0) }
    let decoded = try urls.map { try DecodedAudio(url: $0) }
    let channels = decoded[0].channelCount
    let total = decoded.reduce(0) { $0 + $1.frameCount }
    let gain: Float = gainDB.map { powf(10, $0 / 20) } ?? 1

    // 參考資料：所有檔案依序接起來（再乘上增益）
    let reference = (0..<channels).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: total) }
    defer { reference.forEach { $0.deallocate() } }
    // 每首歌的增益：--gain-db 套在全部；--per-track-gain 時第 n 首額外 -n dB（驗證交界處精確換增益）
    let trackGains = decoded.indices.map { i in gain * (perTrackGain ? powf(10, -Float(i) / 20) : 1) }
    var offset = 0
    for (i, audio) in decoded.enumerated() {
        for c in 0..<channels {
            for f in 0..<audio.frameCount { reference[c][offset + f] = audio.channels[c][f] * trackGains[i] }
        }
        offset += audio.frameCount
    }

    let first = try engine.load(url: urls[0])
    engine.setGain(trackGains[0])
    var nextIndex = 1
    if nextIndex < urls.count {
        let ok = try engine.preloadNext(url: urls[nextIndex], gain: trackGains[nextIndex])
        print("預載 \(files[nextIndex])：\(ok ? "可無縫接續" : "格式不同，無法無縫")")
        if !ok { fail("gapless 測試需要相同取樣率與聲道數的檔案") }
        nextIndex += 1
    }
    let recorder = try HALRecorder(
        device: device, sampleRate: first.sampleRate, channels: min(channels, device.channelCount(output: false)),
        seconds: Double(total) / first.sampleRate + 3)
    try recorder.start()
    Thread.sleep(forTimeInterval: 0.2)
    try engine.play()
    var transitions = 0
    while !engine.hasFinished {
        if engine.pollTransition() {
            transitions += 1
            print("  換曲 → 第 \(transitions + 1) 首")
            if nextIndex < urls.count {
                _ = try engine.preloadNext(url: urls[nextIndex], gain: trackGains[nextIndex])
                nextIndex += 1
            }
        }
        Thread.sleep(forTimeInterval: 0.02)
    }
    Thread.sleep(forTimeInterval: 0.5)
    engine.stop()
    recorder.stop()

    let bits = decoded[0].sourceBitDepth.flatMap { $0 > 0 ? $0 : nil } ?? 24
    let result = NullTest.compare(
        reference: reference.map { UnsafePointer($0) }, referenceFrames: total,
        captured: recorder.channels.map { UnsafePointer($0) }, capturedFrames: recorder.capturedFrames, bits: bits)
    print("── Gapless null test（\(files.count) 首、換曲 \(transitions) 次\(gainDB.map { "、增益 \($0) dB" } ?? "")）──")
    print("  比對 \(result.framesCompared) frames，缺少 \(result.framesMissing) frames，underrun \(engine.underrunCount) 次")
    if result.isBitPerfect, transitions == files.count - 1 {
        print("  ✅ 差值全為 0：交界處沒有多出或缺少任何樣本")
    } else {
        let first = result.firstMismatch.map { "，第一個在聲道 \($0.channel) frame \($0.frame)" } ?? ""
        print("  ❌ 不一致樣本 \(result.mismatchedSamples) 個\(first)")
        exit(2)
    }
}

/// 模擬下載：把檔案以 `bytesPerSecond` 的速度寫進 ProgressiveSource；`stopAfter` 位元組後停住（模擬斷線卡住）。
@discardableResult
func feed(_ src: URL, into source: ProgressiveSource, bytesPerSecond: Int, stopAfter: Int? = nil) -> Thread {
    let thread = Thread {
        guard let data = try? Data(contentsOf: src), let handle = try? FileHandle(forWritingTo: source.fileURL) else {
            source.fail("無法讀取測試檔")
            return
        }
        let chunk = 64 * 1024
        var offset = 0
        while offset < data.count {
            if let stopAfter, offset >= stopAfter { return }
            let end = min(offset + chunk, data.count)
            handle.write(data[offset..<end])
            offset = end
            source.didAppend(totalBytes: Int64(offset))
            Thread.sleep(forTimeInterval: Double(chunk) / Double(bytesPerSecond))
        }
        try? handle.close()
        source.finish()
    }
    thread.start()
    return thread
}

/// 邊下載邊播：以指定速度餵資料，錄回後逐樣本比對（下載速度要比播放快，否則會 underrun 插入靜音）。
func progressiveTest(file: String, deviceName: String, bytesPerSecond: Int, seekTo: Int?) throws {
    let device = try findDevice(deviceName)
    let engine = PlaybackEngine(device: device, hogMode: true)
    defer { engine.shutdown() }
    let url = URL(fileURLWithPath: file)
    let audio = try DecodedAudio(url: url)
    let temp = FileManager.default.temporaryDirectory.appending(path: "bitprobe-\(UUID().uuidString).part")
    defer { try? FileManager.default.removeItem(at: temp) }
    // 總長度一定要在開檔前就知道（App 用 HTTP Content-Length 或伺服器的 size）：AudioToolbox 開檔時只問一次大小
    let size = Int64((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)??.int64Value ?? 0)
    let source = try ProgressiveSource(fileURL: temp, expectedLength: size)
    feed(url, into: source, bytesPerSecond: bytesPerSecond)

    let started = Date()
    let track = try engine.load(progressive: source, typeHint: ProgressiveSource.typeHint(forSuffix: url.pathExtension))
    print("開檔等待 \(String(format: "%.2f", Date().timeIntervalSince(started))) 秒（已下載 \(source.downloadedBytes) bytes）")
    if let seekTo {
        let t = Date()
        try engine.seek(toFrame: seekTo)
        print("seek 到 frame \(seekTo)：等待 \(String(format: "%.2f", Date().timeIntervalSince(t))) 秒（已下載 \(source.downloadedBytes) bytes）")
    }
    let start = seekTo ?? 0
    let recorder = try HALRecorder(
        device: device, sampleRate: track.sampleRate, channels: min(audio.channelCount, device.channelCount(output: false)),
        seconds: Double(audio.frameCount - start) / audio.sampleRate + 3)
    try recorder.start()
    Thread.sleep(forTimeInterval: 0.2)
    let t0 = Date()
    try engine.play()
    print("play() 等待緩衝 \(String(format: "%.2f", Date().timeIntervalSince(t0))) 秒，currentFrame=\(engine.currentFrame)")
    while !engine.hasFinished { Thread.sleep(forTimeInterval: 0.05) }
    print("播放結束 currentFrame=\(engine.currentFrame)，錄到 \(recorder.capturedFrames) frames")
    Thread.sleep(forTimeInterval: 0.5)
    engine.stop()
    recorder.stop()
    let bits = audio.sourceBitDepth.flatMap { $0 > 0 ? $0 : nil } ?? 24
    let result = NullTest.compare(
        reference: audio.channels.map { UnsafePointer($0 + start) }, referenceFrames: audio.frameCount - start,
        captured: recorder.channels.map { UnsafePointer($0) }, capturedFrames: recorder.capturedFrames, bits: bits)
    print("── Progressive null test（\(bytesPerSecond / 1024) KB/s\(seekTo.map { "、seek \($0)" } ?? "")）──")
    print("  比對 \(result.framesCompared) frames，缺少 \(result.framesMissing)，underrun \(engine.underrunCount) 次")
    if result.isBitPerfect {
        print("  ✅ 差值全為 0")
    } else {
        print("  ❌ 不一致樣本 \(result.mismatchedSamples) 個")
        exit(2)
    }
}

/// 下載卡住時：播放中途換曲／停止不能卡死。
func stallTest(file: String, other: String, deviceName: String) throws {
    let engine = PlaybackEngine(device: try findDevice(deviceName), hogMode: true)
    defer { engine.shutdown() }
    let url = URL(fileURLWithPath: file)
    let temp = FileManager.default.temporaryDirectory.appending(path: "bitprobe-\(UUID().uuidString).part")
    defer { try? FileManager.default.removeItem(at: temp) }
    let size = Int64((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)??.int64Value ?? 0)
    let source = try ProgressiveSource(fileURL: temp, expectedLength: size)
    feed(url, into: source, bytesPerSecond: 8 * 1024 * 1024, stopAfter: 300 * 1024)  // 只下載 300 KB 就卡住
    try engine.load(progressive: source, typeHint: ProgressiveSource.typeHint(forSuffix: url.pathExtension))
    try engine.play()
    Thread.sleep(forTimeInterval: 3)  // 播完已下載的部分，解碼執行緒卡在等資料
    print("卡住時 underrun \(engine.underrunCount) 次（預期 > 0）")
    let t = Date()
    try engine.load(url: URL(fileURLWithPath: other))
    let waited = Date().timeIntervalSince(t)
    print("換曲花了 \(String(format: "%.2f", waited)) 秒")
    try engine.play()
    Thread.sleep(forTimeInterval: 1)
    let ok = waited < 2 && engine.currentFrame > 0
    print(ok ? "  ✅ 卡住的串流可以被中斷，換曲後正常播放" : "  ❌ 換曲卡住或沒有播放")
    if !ok { exit(2) }
}

// MARK: - main

do {
    guard let command = args.first else { fail(usage) }
    args.removeFirst()
    let hog = !takeFlag("--no-hog")
    switch command {
    case "devices":
        try listDevices()
    case "play":
        guard let device = takeOption("--device") else { fail("play 需要 --device") }
        let seconds = takeOption("--seconds").flatMap(Double.init)
        guard !args.isEmpty else { fail(usage) }
        try play(files: args, deviceName: device, hog: hog, seconds: seconds)
    case "progressive":
        let device = takeOption("--device") ?? "BlackHole"
        let kbps = takeOption("--kbps").flatMap(Int.init) ?? 4096
        let seekTo = takeOption("--seek").flatMap(Int.init)
        guard let file = args.first else { fail(usage) }
        try progressiveTest(file: file, deviceName: device, bytesPerSecond: kbps * 1024, seekTo: seekTo)
    case "stalltest":
        let device = takeOption("--device") ?? "BlackHole"
        guard args.count == 2 else { fail(usage) }
        try stallTest(file: args[0], other: args[1], deviceName: device)
    case "nulltest":
        let device = takeOption("--device") ?? "BlackHole"
        let keepFormat = takeFlag("--keep-device-format")
        let seekTo = takeOption("--seek").flatMap(Int.init)
        let gapless = takeFlag("--gapless")
        let gainDB = takeOption("--gain-db").flatMap(Float.init)
        let perTrackGain = takeFlag("--per-track-gain")
        guard !args.isEmpty else { fail(usage) }
        if gapless || gainDB != nil || perTrackGain {
            try gaplessTest(files: args, deviceName: device, hog: hog, gainDB: gainDB, perTrackGain: perTrackGain)
        } else {
            try nullTest(files: args, deviceName: device, hog: hog, keepFormat: keepFormat, seekTo: seekTo)
        }
    default:
        fail(usage)
    }
} catch {
    fail("錯誤：\(error)")
}
