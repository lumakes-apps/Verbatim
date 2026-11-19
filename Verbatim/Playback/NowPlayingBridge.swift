import AppKit
import MediaPlayer

/// 媒體鍵、控制中心「正在播放」。
@MainActor
final class NowPlayingBridge {
    private let player: PlayerController
    private var artworkTask: Task<Void, Never>?
    private var artworkSongID: String?
    private var artwork: MPMediaItemArtwork?

    init(player: PlayerController) {
        self.player = player
        Self.registerCommands(player: player)
    }

    /// handler 由 MediaPlayer 在任意執行緒呼叫，所以在 nonisolated 環境建立，再切回主執行緒。
    nonisolated private static func registerCommands(player: PlayerController) {
        let center = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ action: @escaping @MainActor @Sendable (PlayerController) -> Void) {
            command.isEnabled = true
            command.addTarget { [weak player] _ in
                guard let player else { return .commandFailed }
                Task { @MainActor in action(player) }
                return .success
            }
        }
        on(center.togglePlayPauseCommand) { $0.togglePlayPause() }
        on(center.playCommand) { if !$0.isPlaying { $0.togglePlayPause() } }
        on(center.pauseCommand) { if $0.isPlaying { $0.togglePlayPause() } }
        on(center.nextTrackCommand) { $0.next() }
        on(center.previousTrackCommand) { $0.previous() }
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackPositionCommand.addTarget { [weak player] event in
            guard let player, let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = e.positionTime
            Task { @MainActor in player.seek(to: time) }
            return .success
        }
    }

    func update(coverURL: URL?) {
        let center = MPNowPlayingInfoCenter.default()
        guard let song = player.current else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: song.title,
            MPMediaItemPropertyPlaybackDuration: player.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: player.position,
            MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying ? 1.0 : 0.0,
        ]
        if let artist = song.artist { info[MPMediaItemPropertyArtist] = artist }
        if let album = song.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if artworkSongID == song.id, let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
        center.playbackState = player.isPlaying ? .playing : .paused

        if artworkSongID != song.id {
            artworkSongID = song.id
            artwork = nil
            loadArtwork(coverURL, songID: song.id)
        }
    }

    /// MediaPlayer 會在自己的背景 queue 呼叫 requestHandler；closure 若在 MainActor 內建立，
    /// Swift 6 的執行期隔離檢查會直接終止 APP。所以在 nonisolated 函式裡建立。
    nonisolated private static func makeArtwork(_ image: NSImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func loadArtwork(_ url: URL?, songID: String) {
        artworkTask?.cancel()
        guard let url else { return }
        artworkTask = Task { [weak self] in
            guard let (data, _) = try? await URLSession.shared.data(from: url), let image = NSImage(data: data),
                let self, self.artworkSongID == songID
            else { return }
            let art = Self.makeArtwork(image)
            self.artwork = art
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] = art
        }
    }
}
