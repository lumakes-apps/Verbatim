import AVFoundation
import AudioCore
import Foundation

/// 只給 Debug 版的自動化測試用（模擬器不能點按）：用環境變數指定開在哪一頁、自動登入、自動播放。
/// `xcrun simctl launch` 時加上 SIMCTL_CHILD_ 前綴傳入，`devicectl` 用 `-e '{"…":"…"}'`。Release 版一律沒有作用。
enum DebugLaunch {
    /// VERBATIM_DEBUG_TAB=home｜albums｜artists｜playlists｜search｜diagnostics（diagnostics 會打開設定 > 診斷工具）
    static var tab: String? { value("VERBATIM_DEBUG_TAB") }
    /// VERBATIM_DEBUG_PUSH=album｜artist｜playlist｜starred｜small-album｜downloads：在目前分頁推進第一張專輯／第一位藝人／
    /// 第一個播放清單／喜愛的歌曲／最近加入裡最短的一張專輯（下載測試用）／已下載
    static var push: String? { value("VERBATIM_DEBUG_PUSH") }
    /// VERBATIM_DEBUG_DOWNLOAD=1：推進專輯後馬上下載它（截下載中、已下載的畫面用）
    static var download: Bool { value("VERBATIM_DEBUG_DOWNLOAD") != nil }
    /// VERBATIM_DEBUG_DOWNLOAD_STATES=list｜detail｜album：放兩組假的下載（失敗、下載中、重試中、等待網路、排隊、已完成、熔斷暫停），
    /// 不會真的下載；打開「已下載」頁／第一組的下載詳情頁／第一組的專輯頁。下次不帶這個參數啟動時自動清掉
    static var downloadStates: String? { value("VERBATIM_DEBUG_DOWNLOAD_STATES") }
    /// VERBATIM_DEBUG_DOWNLOAD_LOG=1：每秒記一次下載任務數、真的在收資料的任務數（os_log，category downloads）
    static var downloadLog: Bool { value("VERBATIM_DEBUG_DOWNLOAD_LOG") != nil }
    /// VERBATIM_DEBUG_OFFLINE=1：模擬連不上伺服器（所有請求打到不會回應的位址）
    static var offline: Bool { value("VERBATIM_DEBUG_OFFLINE") != nil }
    /// VERBATIM_DEBUG_NOWPLAYING=cover｜lyrics｜queue｜signal：開始播放後打開正在播放，並切到指定面板
    static var nowPlaying: String? { value("VERBATIM_DEBUG_NOWPLAYING") }
    /// VERBATIM_DEBUG_SETTINGS=1｜servers｜playback｜cache｜downloads：打開設定（可指定子頁）
    static var settings: String? { value("VERBATIM_DEBUG_SETTINGS") }
    /// VERBATIM_DEBUG_SEARCH=關鍵字：搜尋分頁預先填入
    static var search: String? { value("VERBATIM_DEBUG_SEARCH") }
    /// VERBATIM_DEBUG_PLAY=測試音檔名（例如 rate-24-96000.flac）；登入伺服器時 first-album 播最新一張專輯
    static var playTone: String? { value("VERBATIM_DEBUG_PLAY") }
    /// VERBATIM_DEBUG_SERVER=https://demo.navidrome.org|demo|demo：還沒登入時自動登入
    static var server: (address: String, username: String, password: String)? {
        guard let parts = value("VERBATIM_DEBUG_SERVER")?.split(separator: "|", omittingEmptySubsequences: false),
            parts.count == 3
        else { return nil }
        return (String(parts[0]), String(parts[1]), String(parts[2]))
    }
    /// VERBATIM_DEBUG_WIDGETS=card｜cover｜tinted：整個畫面換成小工具截圖頁（WidgetGallery），
    /// 畫出小、中兩種尺寸的播放中／暫停／沒在播放。搭配 VERBATIM_DEBUG_PLAY=first-album 才有真的歌和封面
    static var widgets: String? { value("VERBATIM_DEBUG_WIDGETS") }
    /// VERBATIM_DEBUG_DUMP=1：每 3 秒把路由、取樣率切換經過、訊號路徑印到 stdout
    static var dump: Bool { value("VERBATIM_DEBUG_DUMP") != nil }

    private static func value(_ key: String) -> String? {
        #if DEBUG
        ProcessInfo.processInfo.environment[key].flatMap { $0.isEmpty ? nil : $0 }
        #else
        nil
        #endif
    }

    /// AppModel 建立後呼叫：自動登入、自動播放、狀態輸出。
    @MainActor
    static func start(_ app: AppModel) {
        #if DEBUG
        if let file = playTone,
            let group = app.testTones.groups.first(where: { $0.tones.contains { $0.file == file } }),
            let index = group.tones.firstIndex(where: { $0.file == file })
        {
            app.playTestTones(group.tones, startAt: index)
        }
        if dump { startDump(app) }
        guard server != nil || playTone == "first-album" else { return }
        Task {
            do {
                if app.client == nil, let server {
                    try await app.signIn(
                        name: "", address: server.address, username: server.username, password: server.password)
                }
                guard playTone == "first-album", let client = app.client,
                    let album = try await client.albumList(.newest, size: 1).first
                else { return }
                app.play(try await client.album(id: album.id).song ?? [])
            } catch {
                print("Debug 登入或播放失敗：\(error)")
            }
        }
        #endif
    }

    @MainActor
    private static func startDump(_ app: AppModel) {
        Task { @MainActor [weak app] in
            while let app {
                let session = AVAudioSession.sharedInstance()
                let player = app.player
                var out = [
                    "--- \(session.currentRoute.outputs.first?.portName ?? "沒有輸出")"
                        + " 系統 \(formatRate(session.sampleRate))"
                        + " 要求 \(session.preferredSampleRate > 0 ? formatRate(session.preferredSampleRate) : "—")"
                        + " 狀態 \(player.status) 斷音 \(player.underruns)"
                ]
                out += OutputConfigurator.lastLog.map { "  切換：\($0)" }
                for node in player.signalPath {
                    out.append("  [\(node.quality.title)] \(node.title)")
                    out += (node.lines + node.notes).map { "      \($0)" }
                }
                if let warning = player.outputRateWarning { out.append("  警告：\(warning)") }
                print(out.joined(separator: "\n"))
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }
}
