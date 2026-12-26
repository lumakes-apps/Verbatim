#if os(iOS)
import AVFoundation
import AudioToolbox

/// iOS 的輸出單元：RemoteIO。和 macOS 的 AUHAL 是同一套 AudioUnit API，PlaybackEngine 的 render callback 不用改。
/// RemoteIO 永遠輸出到系統目前的路由；client format 的取樣率和硬體不同時，它會自己重新取樣（訊號路徑會標出來）。
func makeHALUnit() throws -> AudioUnit {
    var desc = AudioComponentDescription(
        componentType: kAudioUnitType_Output, componentSubType: kAudioUnitSubType_RemoteIO,
        componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0)
    guard let comp = AudioComponentFindNext(nil, &desc) else {
        throw CoreAudioError(status: -1, what: "找不到 RemoteIO")
    }
    var unit: AudioUnit?
    try check(AudioComponentInstanceNew(comp, &unit), "建立 RemoteIO")
    return unit!
}

/// 播放前請系統把路由切到檔案的取樣率。iOS 只接受「要求」（preferred sample rate），
/// 實際有沒有切要讀回 `AVAudioSession.sampleRate`；USB DAC 預期會照做，內建喇叭、藍牙不會。
public enum OutputConfigurator {
    /// 切換取樣率的方式。第 0 階段要在實機上比較哪一種可靠，所以做成可選。
    public enum RateSwitch: String, Sendable, CaseIterable {
        /// 先在啟用中的 session 直接要求；沒切成功再停用、重新啟用（在背景時不重新啟用）。
        case auto
        /// 只在啟用中的 session 直接要求。
        case inPlace
        /// 每次都先停用 session 再要求、再啟用（Apple 文件建議的順序）。
        case reactivate
    }

    nonisolated(unsafe) public static var rateSwitch: RateSwitch = .auto
    /// App 進入背景時設為 true：背景中停用 session 後可能無法再啟用（其他 App 會搶走音訊），`auto` 就不重新啟用。
    nonisolated(unsafe) public static var isInBackground = false
    /// 最近幾次設定的經過（新的在後），給診斷頁顯示。換曲時 start 和 play 各會設定一次。
    nonisolated(unsafe) public private(set) static var lastLog: [String] = []

    public static func configure(device: AudioDevice, sampleRate rate: Double, hog: Bool) -> OutputConfiguration {
        let session = AVAudioSession.sharedInstance()
        var problems: [String] = []
        var log: [String] = []
        let before = session.sampleRate
        do { try session.setCategory(.playback, mode: .default, options: []) } catch {
            problems.append("設定音訊類別：\(error.localizedDescription)")
        }

        func request(reactivate: Bool) {
            if reactivate {
                do { try session.setActive(false) } catch { log.append("停用 session 失敗：\(error.localizedDescription)") }
            }
            do { try session.setPreferredSampleRate(rate) } catch {
                problems.append("要求取樣率 \(formatRate(rate))：\(error.localizedDescription)")
            }
            do { try session.setActive(true) } catch { problems.append("啟用音訊：\(error.localizedDescription)") }
        }

        let strategy = rateSwitch
        request(reactivate: strategy == .reactivate)
        var matched = waitUntil(timeout: 1) { session.sampleRate == rate }
        let stamp = Date.now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
        log.append(
            "\(stamp) \(device.name) 要求 \(formatRate(rate))："
                + (before == rate
                    ? "原本就是"
                    : "原本 \(formatRate(before))，\(strategy == .reactivate ? "重新啟用" : "直接要求")後 \(formatRate(session.sampleRate))"))
        if !matched, strategy == .auto, !isInBackground {
            request(reactivate: true)
            matched = waitUntil(timeout: 1) { session.sampleRate == rate }
            log.append("\(stamp) 　重新啟用後 \(formatRate(session.sampleRate))")
        }
        lastLog = Array((lastLog + log).suffix(10))

        return OutputConfiguration(
            requestedSampleRate: rate, nominalSampleRate: session.sampleRate, requestedPhysicalFormat: nil,
            physicalFormat: nil, hogOwner: device.hogPID(), problems: problems)
    }

    /// 不改設定，只讀回目前狀態。
    public static func readCurrent(device: AudioDevice, sampleRate rate: Double, hog: Bool) -> OutputConfiguration {
        OutputConfiguration(
            requestedSampleRate: rate, nominalSampleRate: AVAudioSession.sharedInstance().sampleRate,
            requestedPhysicalFormat: nil, physicalFormat: nil, hogOwner: device.hogPID(), problems: [])
    }
}

/// macOS 版會記住裝置原本的取樣率，結束時還原。iOS 由系統管理路由，結束時只要停用 session、讓其他 App 繼續出聲。
public struct DeviceSnapshot {
    public init(_ device: AudioDevice) {}

    public func restore() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
#endif
