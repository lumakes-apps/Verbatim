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
}

/// 播放佇列與狀態。所有 PlaybackEngine 呼叫都在 `engineQueue` 這條序列佇列上執行
/// （引擎不是 thread-safe，而且換取樣率可能要等上一秒，不能卡住 UI）。
@MainActor @Observable
final class PlayerController {
    private(set) var queue: [Song] = []
    private(set) var currentIndex: Int?
    private(set) var status: PlaybackStatus = .idle
    private(set) var position: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    /// 目前曲目的解碼格式與輸出設定（讀回值）。
    private(set) var track: TrackFormat?
    private(set) var output: OutputConfiguration?
    private(set) var deviceName: String = ""
    private(set) var sizeMismatch = false
    private(set) var underruns = 0

    var current: Song? { currentIndex.flatMap { queue.indices.contains($0) ? queue[$0] : nil } }
    var isPlaying: Bool { status == .playing }

    /// 由 AppModel 在登入／切換伺服器時設定。
    @ObservationIgnored var source: (client: SubsonicClient, serverID: UUID)?
    @ObservationIgnored let cache: AudioCache
    @ObservationIgnored var onTrackChange: (() -> Void)?

    @ObservationIgnored private let engine: PlaybackEngine
    @ObservationIgnored private let engineQueue = DispatchQueue(label: "app.losslessplayer.engine", qos: .userInitiated)
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var prefetchTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    /// 每次換曲 +1；非同步完成時用來丟掉過期結果。
    @ObservationIgnored private var generation = 0

    init(device: AudioDevice, hogMode: Bool, cache: AudioCache = AudioCache()) {
        engine = PlaybackEngine(device: device, hogMode: hogMode)
        deviceName = device.name
        self.cache = cache
    }

    // MARK: 佇列操作

    func play(_ songs: [Song], startAt index: Int = 0) {
        guard songs.indices.contains(index) else { return }
        queue = songs
        currentIndex = index
        loadCurrent(autoplay: true)
    }

    func enqueue(_ songs: [Song]) {
        queue.append(contentsOf: songs)
        if currentIndex == nil, !queue.isEmpty {
            currentIndex = 0
            loadCurrent(autoplay: true)
        }
    }

    func jump(to index: Int) {
        guard queue.indices.contains(index) else { return }
        currentIndex = index
        loadCurrent(autoplay: true)
    }

    func next() {
        guard let i = currentIndex else { return }
        if i + 1 < queue.count {
            jump(to: i + 1)
        } else {
            // 佇列播完：停在最後一首的結尾
            withEngine { $0.stop() }
            status = .paused
            position = duration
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

    // MARK: 播放控制

    func togglePlayPause() {
        switch status {
        case .playing:
            withEngine { $0.pause() }
            status = .paused
            onTrackChange?()
        case .paused:
            if currentIndex != nil, track != nil {
                withEngine { try? $0.play() }
                status = .playing
                onTrackChange?()
            }
        case .idle, .failed:
            if currentIndex != nil { loadCurrent(autoplay: true) }
        case .loading:
            break
        }
    }

    func seek(to seconds: TimeInterval) {
        guard let track else { return }
        let frame = Int(max(0, min(seconds, track.duration)) * track.sampleRate)
        position = Double(frame) / track.sampleRate
        withEngine { try? $0.seek(toFrame: frame) }
        onTrackChange?()
    }

    /// 換輸出裝置；正在播的歌會在新裝置上從原位置接著播。
    func setDevice(_ device: AudioDevice) {
        let resumeAt = position
        let wasPlaying = isPlaying
        deviceName = device.name
        withEngine { $0.setDevice(device) }
        if currentIndex != nil, track != nil { loadCurrent(autoplay: wasPlaying, startAt: resumeAt) }
    }

    func setHogMode(_ on: Bool) {
        withEngine { $0.setHogMode(on) }
        refreshOutput()
    }

    /// APP 結束前呼叫：還原裝置格式、釋放獨占。
    func shutdown() {
        engineQueue.sync { engine.shutdown() }
    }

    // MARK: 載入

    private func loadCurrent(autoplay: Bool, startAt: TimeInterval = 0) {
        guard let song = current, let source else { return }
        generation += 1
        let gen = generation
        loadTask?.cancel()
        prefetchTask?.cancel()
        pollTask?.cancel()
        status = .loading(progress: nil)
        position = startAt
        duration = TimeInterval(song.duration ?? 0)
        track = nil
        sizeMismatch = false
        withEngine { $0.stop() }
        onTrackChange?()

        loadTask = Task { [weak self, cache] in
            do {
                let entry = try await Self.fetch(song, source: source, cache: cache) { p in
                    Task { @MainActor in
                        if let self, self.generation == gen { self.status = .loading(progress: p) }
                    }
                }
                guard let self, self.generation == gen, !Task.isCancelled else { return }
                let engine = self.engine
                let result = try await self.onEngine { () throws -> (TrackFormat, OutputConfiguration?) in
                    let track = try engine.load(url: entry.url)
                    if startAt > 0 { try engine.seek(toFrame: Int(startAt * track.sampleRate)) }
                    if autoplay { try engine.play() }
                    return (track, engine.output)
                }
                guard self.generation == gen else { return }
                self.track = result.0
                self.output = result.1
                self.duration = result.0.duration
                self.sizeMismatch = entry.sizeMismatch
                self.status = autoplay ? .playing : .paused
                self.onTrackChange?()
                self.startPolling(gen)
                self.prefetchNext()
            } catch is CancellationError {
            } catch {
                guard let self, self.generation == gen else { return }
                self.status = .failed(error.localizedDescription)
                self.onTrackChange?()
            }
        }
    }

    private static func fetch(
        _ song: Song, source: (client: SubsonicClient, serverID: UUID), cache: AudioCache,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws -> AudioCache.Entry {
        if let hit = await cache.cached(song, serverID: source.serverID) { return hit }
        return try await cache.download(
            song, serverID: source.serverID, from: source.client.streamURL(songID: song.id), progress: progress)
    }

    /// 預先下載下一首，換曲時不用等。
    private func prefetchNext() {
        guard let i = currentIndex, i + 1 < queue.count, let source, let current else { return }
        let next = queue[i + 1]
        let keepURL = cache.fileURL(for: current, serverID: source.serverID)
        prefetchTask = Task { [cache] in
            if await cache.cached(next, serverID: source.serverID) != nil { return }
            _ = try? await cache.download(
                next, serverID: source.serverID, from: source.client.streamURL(songID: next.id), keeping: [keepURL],
                progress: { _ in })
        }
    }

    /// 每 0.25 秒讀一次播放位置；播完自動換下一首。
    private func startPolling(_ gen: Int) {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.generation == gen else { return }
                let engine = self.engine
                guard
                    let (time, finished, underruns) = try? await self.onEngine({
                        (engine.currentTime, engine.hasFinished, engine.underrunCount)
                    }), self.generation == gen
                else { return }
                if self.status == .playing { self.position = time }
                self.underruns = underruns
                if finished, self.status == .playing {
                    self.next()
                    return
                }
            }
        }
    }

    private func refreshOutput() {
        let engine = engine
        Task {
            let output = try? await onEngine { engine.output }
            self.output = output ?? nil
        }
    }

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
