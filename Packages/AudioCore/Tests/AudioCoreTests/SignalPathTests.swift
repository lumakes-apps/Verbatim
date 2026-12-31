import CoreAudio
import XCTest

@testable import AudioCore

final class SignalPathTests: XCTestCase {
    private let flac2496 = TrackFormat(
        sampleRate: 96000, channelCount: 2, frameCount: 96000 * 200, sourceBitDepth: 24, codecName: "FLAC",
        isLossy: false)

    private func int32(_ rate: Double) -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
            mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
    }

    private func output(rate: Double, physical: AudioStreamBasicDescription? = nil, hogged: Bool = true)
        -> OutputConfiguration
    {
        OutputConfiguration(
            requestedSampleRate: 96000, nominalSampleRate: rate, requestedPhysicalFormat: nil,
            physicalFormat: physical ?? int32(rate), hogOwner: hogged ? getpid() : -1)
    }

    private func input(
        track: TrackFormat? = nil, sizeMatches: Bool? = true, gains: [SignalPathInput.Gain] = [],
        output out: OutputConfiguration? = nil, others: [String] = [],
        transport: UInt32 = kAudioDeviceTransportTypeUSB, volumes: [Float32] = []
    ) -> SignalPathInput {
        SignalPathInput(
            source: .init(title: "Good Day", track: track ?? flac2496),
            transport: .init(rawRequested: true, sizeMatches: sizeMatches, fromCache: false),
            gains: gains, output: out ?? output(rate: 96000), deviceSideFormat: nil, otherProcesses: others,
            device: .init(name: "Cayin N7", transportType: transport, volumes: volumes))
    }

    func testSummaryNamesTheLimitingStages() {
        let mp3 = TrackFormat(
            sampleRate: 44100, channelCount: 2, frameCount: 1, sourceBitDepth: nil, codecName: "MP3", isLossy: true)
        let nodes = SignalPath.build(input(track: mp3, sizeMatches: false, output: output(rate: 44100)))
        let summary = SignalPath.limitingReasons(nodes) ?? ""
        XCTAssertTrue(summary.contains("來源") && summary.contains("MP3"))
        XCTAssertTrue(summary.contains("傳輸"))
        XCTAssertFalse(summary.contains("解碼"))
        XCTAssertNil(SignalPath.limitingReasons([]))
        XCTAssertNil(SignalPath.limitingReasons(SignalPath.build(input(output: output(rate: 96000)))))
    }

    func testCleanPathIsBitPerfect() {
        let nodes = SignalPath.build(input())
        XCTAssertEqual(nodes.map(\.stage), [.source, .transport, .decoder, .dsp, .coreAudio, .device])
        XCTAssertEqual(SignalPath.overall(nodes), .bitPerfect)
        XCTAssertTrue(nodes.allSatisfy { $0.notes.isEmpty })
    }

    /// 使用者為裝置設定固定輸出取樣率：解碼節點標示重新取樣、整體 High quality；
    /// 裝置跑在固定的取樣率是預期中的，CoreAudio 節點不能再報「系統重新取樣」。
    func testFixedOutputRateIsReportedOnDecoder() {
        var i = input(output: output(rate: 48000))
        i.resampledTo = 48000
        let nodes = SignalPath.build(i)
        XCTAssertEqual(SignalPath.overall(nodes), .highQuality)
        let decoder = nodes.first { $0.stage == .decoder }!
        XCTAssertEqual(decoder.quality, .highQuality)
        XCTAssertTrue(decoder.lines.contains { $0.contains("重新取樣 96 kHz → 48 kHz") })
        XCTAssertTrue(nodes.first { $0.stage == .coreAudio }!.notes.allSatisfy { !$0.contains("重新取樣") })
    }

    func testResamplingIsHighQuality() {
        let nodes = SignalPath.build(input(output: output(rate: 48000)))
        XCTAssertEqual(SignalPath.overall(nodes), .highQuality)
        XCTAssertTrue(nodes.first { $0.stage == .coreAudio }!.notes.contains { $0.contains("重新取樣") })
    }

    func test16BitPhysicalFormatTruncates24BitSource() {
        var pf = int32(96000)
        pf.mBitsPerChannel = 16
        let nodes = SignalPath.build(input(output: output(rate: 96000, physical: pf)))
        XCTAssertEqual(nodes.first { $0.stage == .coreAudio }?.quality, .highQuality)
    }

    func testReplayGainIsEnhanced() {
        let nodes = SignalPath.build(input(gains: [.init(decibels: -6.2, reason: "ReplayGain（專輯）")]))
        XCTAssertEqual(SignalPath.overall(nodes), .enhanced)
    }

    func testZeroGainStaysBitPerfect() {
        let nodes = SignalPath.build(input(gains: [.init(decibels: 0, reason: "音量")]))
        XCTAssertEqual(SignalPath.overall(nodes), .bitPerfect)
    }

    func testTranscodedDownloadIsLowQuality() {
        XCTAssertEqual(SignalPath.overall(SignalPath.build(input(sizeMatches: false))), .lowQuality)
    }

    func testUnknownSizeIsNotVerified() {
        let node = SignalPath.build(input(sizeMatches: nil)).first { $0.stage == .transport }!
        XCTAssertFalse(node.verified)
        XCTAssertEqual(node.quality, .bitPerfect)
    }

    func testMixingWithOtherAppsWhenNotHogged() {
        let quiet = SignalPath.build(input(output: output(rate: 96000, hogged: false)))
        XCTAssertEqual(SignalPath.overall(quiet), .bitPerfect, "沒獨占但沒有人發聲：資料仍未被改動")
        let mixed = SignalPath.build(input(output: output(rate: 96000, hogged: false), others: ["Safari"]))
        XCTAssertEqual(SignalPath.overall(mixed), .highQuality)
    }

    func testLossySourceAndBluetooth() {
        let mp3 = TrackFormat(
            sampleRate: 44100, channelCount: 2, frameCount: 1, sourceBitDepth: nil, codecName: "MP3", isLossy: true)
        XCTAssertEqual(SignalPath.overall(SignalPath.build(input(track: mp3, output: output(rate: 44100)))), .lowQuality)
        let bt = SignalPath.build(input(transport: kAudioDeviceTransportTypeBluetooth))
        XCTAssertEqual(SignalPath.overall(bt), .lowQuality)
    }

    func testSystemVolumeBelowFullIsFlagged() {
        let nodes = SignalPath.build(input(volumes: [0.5]))
        XCTAssertEqual(nodes.last?.quality, .enhanced)
    }

    func test32BitIntegerSourceLosesPrecisionInFloat32() {
        let t = TrackFormat(
            sampleRate: 96000, channelCount: 2, frameCount: 1, sourceBitDepth: 32, codecName: "FLAC", isLossy: false)
        XCTAssertEqual(SignalPath.build(input(track: t)).first { $0.stage == .decoder }?.quality, .highQuality)
    }
}

final class OutputRateProbeTests: XCTestCase {
    /// 以固定速率模擬每 0.25 秒一次的輪詢；開頭多一批「填 buffer」的 frame。
    private func feed(_ probe: inout OutputRateProbe, rate: Double, seconds: Double, burst: Int = 4096, from t0: Double = 100) {
        var t = 0.0
        while t <= seconds {
            probe.add(time: t0 + t, frames: burst + Int(rate * t))
            t += 0.25
        }
    }

    func testNoResultUntilEnoughTime() {
        var probe = OutputRateProbe()
        feed(&probe, rate: 48000, seconds: 5)  // 丟掉前 1 秒，只累積 4 秒
        XCTAssertNil(probe.measuredRate)
    }

    func testMeasuresRateIgnoringStartupBurst() throws {
        var probe = OutputRateProbe()
        feed(&probe, rate: 44100, seconds: 8, burst: 8192)
        let measured = try XCTUnwrap(probe.measuredRate)
        XCTAssertEqual(measured, 44100, accuracy: 44100 * 0.001)
    }

    func testCounterResetStartsOver() throws {
        var probe = OutputRateProbe()
        feed(&probe, rate: 48000, seconds: 8)
        XCTAssertNotNil(probe.measuredRate)
        probe.add(time: 200, frames: 10)  // 新的 render state：計數器變小
        XCTAssertNil(probe.measuredRate)
    }

    func testMismatchDetection() {
        XCTAssertNil(SignalPath.rateMismatch(measured: nil, expected: 48000))
        XCTAssertNil(SignalPath.rateMismatch(measured: 48200, expected: 48000))  // 0.4%：量測誤差範圍內
        let fast = SignalPath.rateMismatch(measured: 48000, expected: 44100)
        XCTAssertNotNil(fast)
        XCTAssertTrue(fast?.contains("偏快") == true)
    }

    func testMismatchMarksCoreAudioLowQuality() throws {
        let track = TrackFormat(
            sampleRate: 44100, channelCount: 2, frameCount: 44100 * 200, sourceBitDepth: 16, codecName: "FLAC",
            isLossy: false)
        func path(measured: Double) -> [SignalPathNode] {
            SignalPath.build(
                SignalPathInput(
                    source: .init(title: "x", track: track), transport: nil, gains: [],
                    output: OutputConfiguration(
                        requestedSampleRate: 44100, nominalSampleRate: 44100, requestedPhysicalFormat: nil,
                        physicalFormat: nil, hogOwner: getpid()),
                    deviceSideFormat: nil, otherProcesses: [],
                    device: .init(name: "DAC", transportType: kAudioDeviceTransportTypeUSB, volumes: []),
                    measuredOutputRate: measured))
        }
        XCTAssertEqual(SignalPath.overall(path(measured: 44130)), .bitPerfect)
        let bad = try XCTUnwrap(path(measured: 48000).first { $0.stage == .coreAudio })
        XCTAssertEqual(bad.quality, .lowQuality)
    }
}
