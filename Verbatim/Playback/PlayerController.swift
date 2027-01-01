import AudioCore
import Foundation
import Observation

enum PlaybackStatus: Equatable {
    case idle
    /// 下載中；progress 為 nil 表示還不知道進度。
    case loading(progress: Double?)
    case playing
    case paused
    case failed(String)
    /// 輸出裝置被拔掉。
    case deviceLost(String)

    var isDeviceFailure: Bool {
        if case .deviceLost = self { return true }
        return false
    }
}

enum RepeatMode: String, CaseIterable, Sendable {
    case off, all, one
}

/// 這首歌要套用的增益（由 AppModel 依「模式／ReplayGain／音量」設定計算）。
struct GainDecision: Sendable, Equatable {
    var linear: Float
    var steps: [SignalPathInput.Gain]

    static let unity = GainDecision(linear: 1, steps: [])

    static func == (a: Self, b: Self) -> Bool {
        a.linear == b.linear && a.steps.map(\.decibels) == b.steps.map(\.decibels)
    }
}

/// 播放佇列與狀態。所有 PlaybackEngine 呼叫都在 `engineQueue` 這條序列佇列上執行
/// （引擎不是 thread-safe，而且換取樣率可能要等上一秒，不能卡住 UI）。
@MainActor @Observable
final class PlayerController {
    private(set) var queue: [Song] = []
    private(set) var currentIndex: Int?
    private(set) var status: PlaybackStatus = .idle {
        didSet {
            positionStamp = .now
            // 暫停、換曲、載入中都會中斷輸出：實際輸出速率重新量
            if status != oldValue { rateProbe = OutputRateProbe() }
        }
    }
    /// 每 0.25 秒從引擎讀回一次；需要更細的時間（例如歌詞換句）用 `livePosition(at:)`。
    private(set) var position: TimeInterval = 0 { didSet { positionStamp = .now } }
    /// `position`（或播放狀態）最後一次更新的時間，給 `livePosition(at:)` 推算用。
    @ObservationIgnored private var positionStamp = Date.now
    private(set) var duration: TimeInterval = 0
    /// 目前曲目的解碼格式（讀回值）。
    private(set) var track: TrackFormat?
    private(set) var deviceName: String = ""
    private(set) var underruns = 0
    /// 邊下載邊播時的下載進度；nil = 檔案已完整在本機。
    private(set) var streamProgress: Double?
    /// 訊號路徑（全部是讀回值），約每秒與裝置事件時更新。
    private(set) var signalPath: [SignalPathNode] = [] { didSet { if signalPath.isEmpty { outputRateWarning = nil } } }
    /// 實測輸出速率與送出的取樣率不符時的說明（播放速度／音高錯誤）；正常時為 nil。
    private(set) var outputRateWarning: String?
    @ObservationIgnored private var rateProbe = OutputRateProbe()
    /// 這首歌是否已經為了輸出速率不對重建過 AUHAL（只試一次，修不好才顯示警告）。只有 Mac 會重建。
    @ObservationIgnored private var rateRepairTried = false
    /// iOS：連續幾次量到速率超標。到 `rateMismatchConfirmations` 次才顯示警告（iOS 不重建輸出）。
    @ObservationIgnored private var rateMismatchStreak = 0
    static let rateMismatchConfirmations = 3
    /// 診斷記錄用：上次測速的結果（nil = 還沒量到、false = 正常、true = 超標），只在結果改變或超標時記。
    @ObservationIgnored private var lastRateVerdict: Bool?
    var quality: SignalQuality? { signalPath.isEmpty ? nil : SignalPath.overall(signalPath) }

    var current: Song? { currentIndex.flatMap { queue.indices.contains($0) ? queue[$0] : nil } }
    var repeatMode: RepeatMode = .off
    /// 隨機模式（docs/SHUFFLE.md）：開著時 `queue` 是打亂後的順序，`original` 記著打開那一刻的佇列（原順序），
    /// 關掉時照它繞一圈補上沒播過的歌。不另外保存：重開後從伺服器還原的佇列是關著隨機的。
    private(set) var shuffle = false
    @ObservationIgnored private var original: [Song] = []
    /// 這一輪播過的歌：歌曲 ID → 播過幾份（docs/SHUFFLE.md「修訂（2026-12-27）」）。成為正在播的那首就算，按跳過也算；
    /// 點別的清單、按「播放」「隨機」鈕、重複全部換下一輪時清空。開關隨機時用它決定哪些歌還要播。
    @ObservationIgnored private var played: [String: Int] = [:]
    /// 目前曲目之後的歌。
    var upcoming: ArraySlice<Song> {
        guard let i = currentIndex, i + 1 < queue.count else { return [] }
        return queue[(i + 1)...]
    }
    var isPlaying: Bool { status == .playing }

    /// 用「上次讀到的位置＋經過的時間」推算現在的位置，不必等下一次輪詢。
    /// 推算最多 0.5 秒（輪詢間隔的兩倍），避免緩衝卡住時歌詞自己往前跑。
    func livePosition(at date: Date) -> TimeInterval {
        guard isPlaying else { return position }
        let elapsed = min(max(date.timeIntervalSince(positionStamp), 0), 0.5)
        return duration > 0 ? min(position + elapsed, duration) : position + elapsed
    }

    /// 由 AppModel 在登入／切換伺服器時設定。
    @ObservationIgnored var source: (client: SubsonicClient, serverID: UUID)?
    @ObservationIgnored let cache: AudioCache
    @ObservationIgnored var onTrackChange: (() -> Void)?
    /// 離線下載的檔案（優先於快取與網路）。
    @ObservationIgnored var localLookup: ((Song, UUID) -> AudioCache.Entry?)?
    /// 依目前設定算出某首歌的增益；Bit-perfect 模式一律回傳 unity。
    @ObservationIgnored var gainFor: (Song) -> GainDecision = { _ in .unity }
    /// 目前這首是否還在邊下載邊播（下載還沒完成）。換曲時不先清掉，等確定新的一首從哪裡來（串流、本機檔、快取）才更新，
    /// 免得中間短暫變成 false。iOS 用來讓離線下載先讓出頻寬（AppModel → `DownloadManager.playbackStreaming`）。
    @ObservationIgnored private(set) var isStreamingCurrent = false {
        didSet { if isStreamingCurrent != oldValue { onStreamingChange?(isStreamingCurrent) } }
    }
    @ObservationIgnored var onStreamingChange: ((Bool) -> Void)?
    /// 診斷記錄（測速、斷音、預載）。iOS 的 Debug 版開了 VERBATIM_DEBUG_PLAYBACK_LOG 才設定；Mac 不設定，不印。
    @ObservationIgnored var debugLog: ((String) -> Void)?

    /// 目前的輸出裝置。iOS 的名稱每次讀都向系統查（路由隨時會變），所以每個裝置事件都重新讀一次（`handle`）。
    /// 不是 private：測試換掉它來模擬 iOS 的路由改名；其他地方換裝置要用 `setDevice`。
    @ObservationIgnored var device: AudioDevice
    @ObservationIgnored private let engine: PlaybackEngine
    @ObservationIgnored private let engineQueue = DispatchQueue(label: "com.lumakes.verbatim.engine", qos: .userInitiated)
    @ObservationIgnored private var watcher: DeviceWatcher?
    @ObservationIgnored private var autoplayAfterLoad = false
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var prefetchTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// 每次（非 gapless）換曲 +1；非同步完成時用來丟掉過期結果。
    @ObservationIgnored private var generation = 0
    /// 目前曲目與已預載（gapless）下一首的下載資訊。
    @ObservationIgnored private var currentEntry: (entry: AudioCache.Entry, fromCache: Bool)?
    @ObservationIgnored private var preloaded: (index: Int, songID: String, entry: AudioCache.Entry, fromCache: Bool)?
    /// 已交給引擎無縫接續的那首歌（佇列被編輯、它被移除時用來放回去：引擎已經在播它了）。
    @ObservationIgnored private var preloadedSong: Song?
    @ObservationIgnored private var currentGain: GainDecision = .unity
    @ObservationIgnored private var streaming: StreamingDownload?
    /// 串流還沒下載完：傳輸是否被轉碼還無法判斷，也還不預載下一首（`prefetchNext`）。不是 private：測試用。
    @ObservationIgnored var transportPending = false
    @ObservationIgnored private var scrobble: ScrobbleTracker?
    /// (歌曲, submission)：false = 正在播放，true = 已聽完一首（計入播放次數）。
    @ObservationIgnored var onScrobble: ((Song, Bool) -> Void)?

    init(device: AudioDevice, hogMode: Bool, cache: AudioCache = AudioCache()) {
        engine = PlaybackEngine(device: device, hogMode: hogMode)
        self.device = device
        deviceName = device.name
        self.cache = cache
        watcher = DeviceWatcher { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        watcher?.watch(device)
    }

    // MARK: 佇列操作

    /// 點一首歌：從這份清單的第 `index` 首開始播。隨機開著時照 Spotify 的做法，隨機保持開著：
    /// 同一份清單（歌跟原順序一樣，不看順序）就把那首移到目前這首後面立刻播，其他歌的打亂順序不變；
    /// 別的清單就換成新清單，點的那首先播，其他歌打亂接在後面。
    func play(_ songs: [Song], startAt index: Int = 0) {
        guard songs.indices.contains(index) else { return }
        guard shuffle else {
            // 點同一份清單裡的別首歌還是同一輪（播過的紀錄留著）
            if songs.map(\.id) != queue.map(\.id) { played = [:] }
            queue = songs
            currentIndex = index
            return loadCurrent(autoplay: true)
        }
        let song = songs[index]
        // 同一份清單：歌一樣就算，不看順序（關掉再打開隨機後，原順序是從某首繞一圈的，跟清單頁的順序不同）
        if let i = currentIndex, songs.map(\.id).sorted() == original.map(\.id).sorted(),
            let at = queue.indices.first(where: { $0 > i && queue[$0].id == song.id })
                ?? queue.firstIndex(where: { $0.id == song.id })
        {
            if at != i {
                queue.remove(at: at)
                queue.insert(song, at: at < i ? i : i + 1)
                currentIndex = at < i ? i : i + 1
            }
        } else {
            played = [:]
            original = songs
            var rest = songs
            rest.remove(at: index)
            queue = [song] + SmartShuffle.shuffle(rest, previous: song)
            currentIndex = 0
        }
        loadCurrent(autoplay: true)
    }

    /// 「播放」鈕：關掉隨機，照順序從第一首播。
    func playInOrder(_ songs: [Song]) {
        shuffle = false
        original = []
        played = [:]
        play(songs)
    }

    /// 「隨機」鈕：打開隨機，整份打亂後從第一首播。
    func playShuffled(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        shuffle = true
        original = songs
        played = [:]
        queue = SmartShuffle.shuffle(songs, previous: nil)
        currentIndex = 0
        loadCurrent(autoplay: true)
    }

    /// 佇列排成「播過的＋目前這首＋還沒播過的」（docs/SHUFFLE.md「修訂（2026-12-27）」），接下來的歌只會因為真的播過才變少：
    /// - 打開：還沒播過的歌全部打亂（不只目前這首之後的）。
    /// - 關掉：原順序從目前這首的下一首開始繞一圈，挑還沒播過的。
    /// 播過的歌照它們在佇列裡的順序排在目前這首前面（上一首回得去）。佇列裡的歌一首都不會少，只是換位置。
    func setShuffle(_ on: Bool) {
        guard on != shuffle else { return }
        shuffle = on
        guard let i = currentIndex, queue.indices.contains(i) else {
            original = on ? queue : []
            return
        }
        let song = queue[i]
        var others = queue
        others.remove(at: i)
        // 目前這首自己佔掉一份「播過」
        var budget = played
        budget[song.id] = max(0, (budget[song.id] ?? 0) - 1)
        let history = Self.split(others, played: budget).played
        if on {
            original = queue
            queue = history + [song] + SmartShuffle.shuffle(Self.split(others, played: budget).unplayed, previous: song)
        } else {
            // 原順序裡找不到目前這首（預載時被移除又插回來的歌）就照現在的佇列繞
            let rotated: [Song]
            if let k = original.firstIndex(where: { $0.id == song.id }) {
                rotated = Array(original[(k + 1)...]) + Array(original[..<k])
            } else {
                rotated = others
            }
            queue = history + [song] + Self.split(rotated, played: budget).unplayed
            original = []
        }
        currentIndex = history.count
        queueEdited()
    }

    /// 把 `songs` 照原本的先後分成播過的和沒播過的。同一首有好幾份時，前面的先算播過，份數用 `played`。
    private static func split(_ songs: [Song], played: [String: Int]) -> (played: [Song], unplayed: [Song]) {
        var budget = played
        var result: (played: [Song], unplayed: [Song]) = ([], [])
        for song in songs {
            if let n = budget[song.id], n > 0 {
                budget[song.id] = n - 1
                result.played.append(song)
            } else {
                result.unplayed.append(song)
            }
        }
        return result
    }

    /// `song`（預設是目前這首）算這一輪播過。同一首在佇列出現幾份，最多就算幾份（按上一首回去再播不會多算）。
    private func markPlayed(_ song: Song? = nil) {
        guard let song = song ?? current else { return }
        let copies = queue.reduce(0) { $0 + ($1.id == song.id ? 1 : 0) }
        played[song.id] = min((played[song.id] ?? 0) + 1, max(copies, 1))
    }

    func toggleShuffle() { setShuffle(!shuffle) }

    /// 還原伺服器上保存的佇列：只設定佇列與位置，不自動播放（按播放才下載、從該位置開始）。
    /// 伺服器只存實際播放的順序，所以還原後隨機是關的。
    func restore(_ songs: [Song], currentID: String?, position: TimeInterval) {
        guard !songs.isEmpty, queue.isEmpty else { return }
        shuffle = false
        original = []
        queue = songs
        currentIndex = songs.firstIndex { $0.id == currentID } ?? 0
        // 佇列存的是實際播放的順序：目前這首和它前面的都算播過
        played = [:]
        for song in songs[...(currentIndex ?? 0)] { played[song.id, default: 0] += 1 }
        self.position = position
        duration = TimeInterval(current?.duration ?? 0)
        status = .idle
        onTrackChange?()
    }

    /// 加到佇列最後（隨機開著時原順序也加在最後）。
    func enqueue(_ songs: [Song]) {
        let wasLast = currentIndex.map { $0 == queue.count - 1 } ?? false
        queue.append(contentsOf: songs)
        if shuffle { original.append(contentsOf: songs) }
        if currentIndex == nil, !queue.isEmpty {
            currentIndex = 0
            loadCurrent(autoplay: true)
        } else if wasLast, track != nil {
            prefetchNext()
        }
    }

    func jump(to index: Int) {
        guard queue.indices.contains(index) else { return }
        currentIndex = index
        loadCurrent(autoplay: true)
    }

    /// 在「接下來」清單點一首歌：直接跳過去，中間滑過的歌算播過（跳過也算），留在前面、上一首回得去；
    /// 之後開關隨機都不會再排進接下來。佇列和原順序都不動（docs/SHUFFLE.md「修訂（2026-12-30）」）。
    func playFromQueue(at index: Int) {
        guard queue.indices.contains(index) else { return }
        if let i = currentIndex, index > i + 1 {
            for song in queue[(i + 1)..<index] { markPlayed(song) }
        }
        jump(to: index)
    }

    /// 引擎播完自動換曲也走這裡（startPolling），重複全部＋隨機的換輪只有這一個入口。
    func next() {
        guard let i = currentIndex else { return }
        if i + 1 < queue.count {
            jump(to: i + 1)
        } else if repeatMode == .all, !queue.isEmpty {
            // 重複全部＋隨機：每一輪重新打亂，新一輪的第一首也避開上一輪最後一首（不跨輪預載，換輪時才算）
            if shuffle, !original.isEmpty { queue = SmartShuffle.shuffle(original, previous: queue[i]) }
            played = [:]  // 新一輪
            jump(to: 0)
        } else {
            // 佇列播完：停在最後一首的結尾
            withEngine { $0.stop() }
            status = .paused
            position = duration
            onTrackChange?()
        }
    }

    func previous() {
        guard let i = currentIndex else { return }
        if position > 3 || i == 0 {
            seek(to: 0)
        } else {
            jump(to: i - 1)
        }
    }

    // MARK: 佇列編輯（只動「接下來」的部分，目前曲目不受影響）

    /// 把接下來的第 `from` 首移到第 `to` 個位置（以 upcoming 的索引計，與 SwiftUI onMove 相同語意）。
    /// 隨機開著時只改佇列，原順序不動。
    func moveUpcoming(from offsets: IndexSet, to destination: Int) {
        guard let i = currentIndex else { return }
        var rest = Array(queue[(i + 1)...])
        rest.move(fromOffsets: offsets, toOffset: destination)
        queue = Array(queue[...i]) + rest
        queueEdited()
    }

    /// 隨機開著時原順序也移除那幾首。
    func removeUpcoming(at offsets: IndexSet) {
        guard let i = currentIndex else { return }
        var rest = Array(queue[(i + 1)...])
        if shuffle {
            // 同一首歌可能出現兩次：從原順序的後面找，比較不會刪到目前這首或聽過的那一份
            for song in offsets.compactMap({ rest.indices.contains($0) ? rest[$0] : nil }) {
                if let k = original.lastIndex(where: { $0.id == song.id }) { original.remove(at: k) }
            }
        }
        rest.remove(atOffsets: offsets)
        queue = Array(queue[...i]) + rest
        queueEdited()
    }

    /// 插在目前這首之後（「下一首播放」，隨機開著也一定是下一首；原順序裡也插在目前這首後面）；佇列是空的就直接開始播。
    func insertNext(_ songs: [Song]) {
        guard !songs.isEmpty else { return }
        guard let i = currentIndex else {
            play(songs)
            return
        }
        queue.insert(contentsOf: songs, at: i + 1)
        if shuffle {
            let k = original.firstIndex { $0.id == queue[i].id }
            original.insert(contentsOf: songs, at: k.map { $0 + 1 } ?? original.count)
        }
        queueEdited()
    }

    /// 清除接下來的歌；隨機開著時原順序也換成目前的佇列（關掉隨機時不會再冒出來）。
    func clearUpcoming() {
        guard let i = currentIndex else { return }
        queue = Array(queue[...i])
        if shuffle { original = queue }
        queueEdited()
    }

    func cycleRepeat() {
        repeatMode = switch repeatMode {
        case .off: .all
        case .all: .one
        case .one: .off
        }
        // 單曲重複時不能讓引擎無縫接到下一首（否則播完會直接進下一首，重複等於沒作用）
        if repeatMode == .one, preloaded != nil {
            preloaded = nil
            withEngine { $0.clearNext() }
        } else if repeatMode == .off, preloaded == nil, track != nil {
            prefetchNext()
        }
    }

    /// 接下來那首換了：取消引擎的無縫預載，重新準備。
    private func queueEdited() {
        if let p = preloaded, let i = currentIndex, queue.indices.contains(i + 1), queue[i + 1].id == p.songID {
            preloaded = (i + 1, p.songID, p.entry, p.fromCache)  // 同一首，只是位置變了
        } else if preloaded != nil {
            preloaded = nil
            withEngine { $0.clearNext() }
            if track != nil { prefetchNext() }
        } else if track != nil {
            prefetchNext()
        }
        onTrackChange?()
    }

    // MARK: 播放控制

    func togglePlayPause() {
        switch status {
        case .playing:
            withEngine { $0.pause() }
            status = .paused
            onTrackChange?()
            refreshSignalPath()
        case .paused:
            if currentIndex != nil, track == nil {
                loadCurrent(autoplay: true, startAt: position)
            } else if currentIndex != nil {
                withEngine { try? $0.play() }
                status = .playing
                onTrackChange?()
                refreshSignalPath()
            }
        case .idle, .failed, .deviceLost:
            if currentIndex != nil { loadCurrent(autoplay: true, startAt: position) }
        case .loading:
            break
        }
    }

    func seek(to seconds: TimeInterval) {
        guard let track else { return }
        let frame = Int(max(0, min(seconds, track.duration)) * track.sampleRate)
        position = Double(frame) / track.sampleRate
        scrobble?.resetPosition(position)
        rateProbe = OutputRateProbe()  // 跳轉時輸出會停一下，重新量
        withEngine { try? $0.seek(toFrame: frame) }
        onTrackChange?()
    }

    /// 換輸出裝置；正在播的歌會在新裝置上從原位置接著播。
    func setDevice(_ device: AudioDevice) {
        let resumeAt = position
        let wasPlaying = isPlaying
        self.device = device
        deviceName = device.name
        watcher?.watch(device)
        withEngine { $0.setDevice(device) }
        #if os(macOS)
        // 斷線後等使用者按播放才載入，避免暫停時就獨占系統喇叭或更動取樣率。
        if status.isDeviceFailure {
            status = current == nil ? .idle : .paused
            onTrackChange?()
            return
        }
        if case .loading = status {
            // 接回指定裝置時，上一個載入工作可能已經在舊引擎上開檔。
            loadCurrent(autoplay: autoplayAfterLoad, startAt: resumeAt)
            return
        }
        #endif
        if currentIndex != nil, track != nil || status.isDeviceFailure {
            loadCurrent(autoplay: wasPlaying, startAt: resumeAt)
        }
    }

    /// 固定輸出取樣率（nil = 跟隨歌曲）。`reload` 時重新載入目前的歌、從原位置接著播。
    func setFixedOutputRate(_ rate: Double?, reload: Bool) {
        withEngine { $0.fixedOutputRate = rate }
        guard reload, currentIndex != nil, track != nil else { return }
        // 已預載的下一首是用舊的取樣率開的：取消重來
        preloaded = nil
        withEngine { $0.clearNext() }
        loadCurrent(autoplay: isPlaying, startAt: position)
    }

    func setHogMode(_ on: Bool) {
        withEngine { $0.setHogMode(on) }
        refreshSignalPath()
    }

    /// 設定改變（模式、ReplayGain、音量）後重新套用增益；已預載的下一首也重新預載。
    func reapplyGain() {
        guard let song = current else { return }
        let decision = gainFor(song)
        currentGain = decision
        withEngine { $0.setGain(decision.linear) }
        if let p = preloaded, queue.indices.contains(p.index) {
            let nextGain = gainFor(queue[p.index]).linear
            let url = p.entry.url
            withEngine { engine in
                engine.clearNext()
                _ = try? engine.preloadNext(url: url, gain: nextGain)
            }
        }
        refreshSignalPath()
    }

    /// APP 結束前呼叫：還原裝置格式、釋放獨占。
    func shutdown() {
        engineQueue.sync { engine.shutdown() }
    }

    // MARK: 載入

    private func cancelCurrentLoad() {
        generation += 1
        rateRepairTried = false
        loadTask?.cancel()
        prefetchTask?.cancel()
        pollTask?.cancel()
        preloaded = nil
        currentEntry = nil
        streaming?.cancel()
        streaming = nil
        streamProgress = nil
        transportPending = false
    }

    private func loadCurrent(autoplay: Bool, startAt: TimeInterval = 0) {
        #if os(macOS)
        if status.isDeviceFailure {
            onDeviceListChange?()
            guard !status.isDeviceFailure else { return }
        }
        #endif
        markPlayed()
        guard let song = current, let source else { return }
        cancelCurrentLoad()
        autoplayAfterLoad = autoplay
        let gen = generation
        status = .loading(progress: nil)
        position = startAt
        duration = TimeInterval(song.duration ?? 0)
        track = nil
        signalPath = []
        withEngine { $0.stop() }
        onTrackChange?()

        let gain = gainFor(song)
        let local = localLookup?(song, source.serverID)
        loadTask = Task { [weak self, cache] in
            do {
                // 本機沒有、而且知道檔案大小 → 邊下載邊播
                let cachedEntry: AudioCache.Entry? = if let local { local } else { await cache.cached(song, serverID: source.serverID) }
                guard !Task.isCancelled, self?.generation == gen else { return }
                if cachedEntry == nil, let size = song.size, size > 0 {
                    try await self?.stream(song, source: source, autoplay: autoplay, startAt: startAt, gain: gain, gen: gen)
                    return
                }
                if let self, self.generation == gen { self.isStreamingCurrent = false }
                let (entry, fromCache) = try await Self.fetch(song, source: source, cache: cache, local: cachedEntry) { p in
                    Task { @MainActor in
                        if let self, self.generation == gen { self.status = .loading(progress: p) }
                    }
                }
                guard let self, self.generation == gen, !Task.isCancelled else { return }
                let engine = self.engine
                let track = try await self.onEngine { () throws -> TrackFormat in
                    let track = try engine.load(url: entry.url)
                    engine.setGain(gain.linear)
                    if startAt > 0 { try engine.seek(toFrame: Int(startAt * track.sampleRate)) }
                    if autoplay { try engine.play() }
                    return track
                }
                guard self.generation == gen else { return }
                self.track = track
                self.duration = track.duration
                self.currentEntry = (entry, fromCache)
                self.currentGain = gain
                self.status = autoplay ? .playing : .paused
                self.startScrobble(song, at: startAt)
                self.onTrackChange?()
                self.refreshSignalPath()
                self.startPolling(gen)
                self.prefetchNext()
            } catch is CancellationError {
            } catch {
                guard let self, self.generation == gen else { return }
                self.isStreamingCurrent = false
                self.status = .failed(error.localizedDescription)
                self.onTrackChange?()
            }
        }
    }

    /// 邊下載邊播：等回應標頭 → 開檔（只需檔頭）→ 開始播放；下載完成後改存成快取並預載下一首。
    private func stream(
        _ song: Song, source: (client: SubsonicClient, serverID: UUID), autoplay: Bool, startAt: TimeInterval,
        gain: GainDecision, gen: Int
    ) async throws {
        let download = StreamingDownload(
            url: source.client.streamURL(songID: song.id), partURL: cache.partialURL(for: song, serverID: source.serverID),
            fallbackLength: song.size
        ) { p in
            Task { @MainActor [weak self] in
                if let self, self.generation == gen { self.streamProgress = p }
            }
        }
        streaming = download
        if generation == gen { isStreamingCurrent = true }
        let progressive = try await download.start()
        guard generation == gen else { return download.cancel() }
        let engine = engine
        let hint = ProgressiveSource.typeHint(forSuffix: song.suffix)
        let track = try await onEngine { () throws -> TrackFormat in
            let track = try engine.load(progressive: progressive, typeHint: hint)
            engine.setGain(gain.linear)
            if startAt > 0 { try engine.seek(toFrame: Int(startAt * track.sampleRate)) }
            if autoplay { try engine.play() }
            return track
        }
        guard generation == gen else { return }
        self.track = track
        duration = track.duration
        currentEntry = (AudioCache.Entry(url: download.partURL, sizeMismatch: false), false)
        transportPending = true
        streamProgress = streamProgress ?? 0
        currentGain = gain
        status = autoplay ? .playing : .paused
        startScrobble(song, at: startAt)
        onTrackChange?()
        refreshSignalPath()
        startPolling(gen)

        // 下載完成：存進快取、確認大小，再開始準備下一首（避免兩個下載搶頻寬）
        Task { [weak self, cache] in
            do {
                let size = try await download.completion()
                let entry = await cache.commitPartial(song, serverID: source.serverID, size: size)
                guard let self, self.generation == gen else { return }
                self.streamProgress = nil
                self.transportPending = false
                self.isStreamingCurrent = false
                if let entry { self.currentEntry = (entry, false) }
                self.refreshSignalPath()
                self.prefetchNext()
            } catch {
                guard let self, self.generation == gen else { return }
                self.streamProgress = nil
                self.isStreamingCurrent = false
                self.withEngine { $0.stop() }
                self.status = .failed("下載中斷：\(error.localizedDescription)")
                self.onTrackChange?()
            }
        }
    }

    private static func fetch(
        _ song: Song, source: (client: SubsonicClient, serverID: UUID), cache: AudioCache, local: AudioCache.Entry?,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> (AudioCache.Entry, fromCache: Bool) {
        if let local { return (local, true) }
        if let hit = await cache.cached(song, serverID: source.serverID) { return (hit, true) }
        let entry = try await cache.download(
            song, serverID: source.serverID, from: source.client.streamURL(songID: song.id), progress: progress)
        return (entry, false)
    }

    /// 預先下載下一首，下載好就交給引擎預載（格式相同時可無縫接續）。
    /// 目前這首還在邊下載邊播時不開始（兩個下載搶頻寬，播放會斷音）：下載完成時 `stream` 會再呼叫一次。
    /// 不是 private：測試用。
    func prefetchNext() {
        guard let i = currentIndex, i + 1 < queue.count, let source, let current else { return }
        let nextIndex = i + 1
        let next = queue[nextIndex]
        guard !transportPending else {
            debugLog?("預載略過：目前這首還在下載，下載完才預載「\(next.title)」")
            return
        }
        let keepURL = cache.fileURL(for: current, serverID: source.serverID)
        let gen = generation
        prefetchTask?.cancel()
        let local = localLookup?(next, source.serverID)
        debugLog?("預載開始：「\(next.title)」")
        prefetchTask = Task { [weak self, cache] in
            var fromCache = true
            var entry = local
            if entry == nil { entry = await cache.cached(next, serverID: source.serverID) }
            if entry == nil {
                fromCache = false
                entry = try? await cache.download(
                    next, serverID: source.serverID, from: source.client.streamURL(songID: next.id),
                    keeping: [keepURL], progress: { _ in })
            }
            let origin = local != nil ? "本機檔" : fromCache ? "快取" : "下載"
            guard let self, let entry, self.generation == gen, !Task.isCancelled,
                self.currentIndex == i, self.queue.indices.contains(nextIndex), self.queue[nextIndex].id == next.id
            else {
                self?.debugLog?("預載結束：「\(next.title)」沒有完成（取消、換曲或下載失敗）")
                return
            }
            // 單曲重複：檔案先下載好，但不交給引擎無縫接續
            guard self.repeatMode != .one else {
                self.debugLog?("預載結束：「\(next.title)」（\(origin)），單曲重複不接續")
                return
            }
            let engine = self.engine
            let gain = self.gainFor(next).linear
            let chained = (try? await self.onEngine { try engine.preloadNext(url: entry.url, gain: gain) }) ?? false
            self.debugLog?("預載結束：「\(next.title)」（\(origin)），\(chained ? "可以無縫接續" : "格式不同，播完再換曲")")
            guard self.generation == gen, chained else { return }
            self.preloaded = (nextIndex, next.id, entry, fromCache)
            self.preloadedSong = next
        }
    }

    /// 每 0.25 秒讀一次播放位置；處理 gapless 換曲與播完自動換下一首；約每秒更新訊號路徑。
    private func startPolling(_ gen: Int) {
        pollTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.generation == gen else { return }
                let engine = self.engine
                guard
                    let snapshot = try? await self.onEngine({
                        let transitioned = engine.pollTransition()
                        // 計數與時間在同一個執行緒上一起讀，避免切回主執行緒的延遲混進測速
                        let pulled = (engine.isOutputRunning, engine.framesPulled, ProcessInfo.processInfo.systemUptime)
                        return (
                            transitioned, engine.currentTime, engine.hasFinished, engine.underrunCount, engine.format,
                            pulled
                        )
                    }), self.generation == gen
                else { return }
                let (transitioned, time, finished, underruns, format, pulled) = snapshot
                if self.status == .playing, pulled.0 {
                    self.rateProbe.add(time: pulled.2, frames: pulled.1)
                } else {
                    self.rateProbe = OutputRateProbe()
                }
                if transitioned { self.didChainToNext(format: format) }
                if self.status == .playing { self.position = time }
                if let log = self.debugLog, underruns > self.underruns {
                    let download = self.streamProgress.map {
                        "下載 \(Int($0 * 100))%（約到 \(String(format: "%.1f", $0 * self.duration)) 秒）"
                    } ?? "檔案已完整在本機"
                    log("斷音 +\(underruns - self.underruns)（共 \(underruns)）：位置 \(String(format: "%.1f", time)) 秒，\(download)")
                }
                self.underruns = underruns
                if var tracker = self.scrobble, let song = self.current, tracker.songID == song.id {
                    if tracker.update(position: time, isPlaying: self.status == .playing) { self.onScrobble?(song, true) }
                    self.scrobble = tracker
                }
                if finished, self.status == .playing {
                    if self.repeatMode == .one {
                        self.seek(to: 0)
                        continue
                    }
                    self.next()
                    return
                }
                tick += 1
                if transitioned || tick % 4 == 0 { self.refreshSignalPath() }
            }
        }
    }

    /// 引擎已無縫接到下一首：同步佇列狀態，再預先準備下下首。
    private func didChainToNext(format: TrackFormat?) {
        guard let p = preloaded, let format, let i = currentIndex else { return }
        // 預載之後佇列可能被改過：以歌曲 ID 找它的位置；找不到（被移除了）就插回下一首
        if let found = queue.indices.first(where: { $0 > i && queue[$0].id == p.songID }) {
            currentIndex = found
        } else if let song = preloadedSong, song.id == p.songID {
            queue.insert(song, at: i + 1)
            currentIndex = i + 1
        } else {
            currentIndex = min(i + 1, queue.count - 1)
        }
        markPlayed()
        preloadedSong = nil
        currentEntry = (p.entry, p.fromCache)
        preloaded = nil
        track = format
        duration = format.duration
        if let song = current {
            currentGain = gainFor(song)
            startScrobble(song, at: 0)
        }
        onTrackChange?()
        prefetchNext()
    }

    private func startScrobble(_ song: Song, at position: TimeInterval) {
        var tracker = ScrobbleTracker(songID: song.id, duration: duration)
        tracker.resetPosition(position)
        scrobble = tracker
        onScrobble?(song, false)
    }

    // MARK: 訊號路徑與裝置事件

    func refreshSignalPath() {
        guard let song = current, track != nil else {
            signalPath = []
            return
        }
        let pending = transportPending
        let transport = currentEntry.map {
            SignalPathInput.Transport(
                rawRequested: true, sizeMatches: song.size == nil || pending ? nil : !$0.entry.sizeMismatch,
                fromCache: $0.fromCache)
        }
        let gains = currentGain.steps
        let title = [song.title, song.artist].compactMap { $0 }.joined(separator: " — ")
        let measuredRate = rateProbe.measuredRate
        let engine = engine
        let gen = generation
        Task {
            guard
                let (input, playbackRate) = try? await onEngine({ () -> (SignalPathInput, Double)? in
                    engine.refreshOutput()
                    guard let track = engine.format else { return nil }
                    let device = engine.device
                    let resampledTo = engine.isResampling ? engine.playbackRate : nil
                    let input = SignalPathInput(
                        source: .init(title: title, track: track), transport: transport, gains: gains,
                        output: engine.output, deviceSideFormat: engine.deviceSideFormat,
                        otherProcesses: AudioProcesses.othersRunningOutput(on: device.id).map(\.bundleID),
                        device: .init(
                            name: device.name, transportType: device.transportType,
                            volumes: device.outputVolumes().map(\.scalar)),
                        resampledTo: resampledTo, measuredOutputRate: measuredRate)
                    return (input, engine.playbackRate)
                })
            else { return }
            guard self.generation == gen else { return }
            let warning = SignalPath.rateMismatch(measured: measuredRate, expected: playbackRate)
            #if os(macOS)
            // 第一次測到速率不對：多半是 AUHAL 沒察覺裝置取樣率變了，重建 AUHAL 後重新量，還是不對才警告
            if warning != nil, !self.rateRepairTried, self.generation == gen {
                self.rateRepairTried = true
                self.rateProbe = OutputRateProbe()
                self.withEngine { try? $0.rebuildOutputUnit() }
                return
            }
            self.signalPath = SignalPath.build(input)
            self.outputRateWarning = warning
            #else
            // iOS 不依測速結果重建輸出（重建會讓聲音斷一下）：RemoteIO 本來就跟著系統的硬體取樣率走。
            // 鎖定、在背景時 IO buffer 約 4096 frames，5 秒內的量測誤差可達約 ±1.8%，會誤判超過 1% 的門檻，
            // 所以連續量到 `rateMismatchConfirmations` 次超標才顯示警告；還沒確認前訊號路徑也不標低品質。
            self.rateMismatchStreak = warning == nil ? 0 : self.rateMismatchStreak + 1
            let confirmed = self.rateMismatchStreak >= Self.rateMismatchConfirmations
            self.logRate(
                measuredRate, expected: playbackRate, warning: warning,
                action: "iOS 略過重建，第 \(self.rateMismatchStreak) 次"
                    + (confirmed ? "，顯示警告" : "，連續 \(Self.rateMismatchConfirmations) 次才警告"))
            var shown = input
            if warning != nil, !confirmed { shown.measuredOutputRate = nil }
            self.signalPath = SignalPath.build(shown)
            self.outputRateWarning = confirmed ? warning : nil
            #endif
        }
    }

    /// 診斷記錄：測速結果。正常的只在剛量到（或從超標恢復）時記一次，超標每次都記。
    private func logRate(_ measured: Double?, expected: Double, warning: String?, action: String) {
        guard let debugLog else { return }
        let verdict = measured.map { _ in warning != nil }
        defer { lastRateVerdict = verdict }
        guard let measured, verdict == true || lastRateVerdict != false else { return }
        let percent = expected > 0 ? String(format: "%+.2f%%", (measured / expected - 1) * 100) : "—"
        debugLog(
            "測速：每秒 \(String(format: "%.1f", measured)) frames，送出 \(formatRate(expected))（\(percent)）"
                + (warning == nil ? "，正常" : "，超標（門檻 ±\(Int(SignalPath.rateTolerance * 100))%）→ \(action)"))
    }

    /// 不是 private：測試用。
    func handle(_ event: DeviceWatcher.Event) {
        // iOS 的裝置名稱是目前的路由，拔掉 DAC、切到藍牙都會變，每個事件都重新讀（Mac 的名稱固定，不會變）。
        // 有變才指定，免得多餘的重畫；「已中斷連線」要用變之前的名稱。
        let previousName = deviceName
        let name = device.name
        if name != deviceName { deviceName = name }
        switch event {
        case .propertiesChanged:
            refreshSignalPath()
        #if os(macOS)
        case .deviceDied(let id):
            // 清單通知可能先到，舊裝置的事件不能中斷新裝置。
            guard id == device.id else { return }
            outputDisconnected(named: previousName)
            onDeviceListChange?()
        #else
        case .deviceDied:
            withEngine { $0.stop() }
            status = .deviceLost("輸出裝置「\(previousName)」已中斷連線")
            signalPath = []
            onTrackChange?()
        #endif
        case .deviceListChanged:
            onDeviceListChange?()
        }
    }

    #if os(macOS)
    func outputDisconnected(named name: String) {
        cancelCurrentLoad()
        isStreamingCurrent = false
        track = nil
        signalPath = []
        withEngine { $0.shutdown() }
        status = .deviceLost("輸出裝置「\(name)」已中斷連線")
        onTrackChange?()
    }
    #endif

    /// 裝置清單改變時通知 AppModel（例如 DAC 重新接上，要切回設定的裝置）。
    @ObservationIgnored var onDeviceListChange: (() -> Void)?

    // MARK: 引擎佇列

    private func withEngine(_ body: @escaping @Sendable (PlaybackEngine) -> Void) {
        let engine = engine
        engineQueue.async { body(engine) }
    }

    private func onEngine<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            engineQueue.async {
                continuation.resume(with: Result { try body() })
            }
        }
    }
}
