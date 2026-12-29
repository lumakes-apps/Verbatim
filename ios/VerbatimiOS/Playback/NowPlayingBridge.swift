import MediaPlayer
import UIKit

/// 鎖定畫面、控制中心、線控按鍵。和 Mac 版同一套做法，封面改用 UIImage。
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

        if artworkSongID != song.id {
            artworkSongID = song.id
            artwork = nil
            loadArtwork(coverURL, songID: song.id)
        }
    }

    /// 「重新整理封面與歌詞」之後：同一首也重新載入封面。
    func reloadArtwork(coverURL: URL?) {
        artworkSongID = nil
        update(coverURL: coverURL)
    }

    /// MediaPlayer 會在自己的背景 queue 呼叫 requestHandler；closure 若在 MainActor 內建立，
    /// Swift 6 的執行期隔離檢查會直接終止 App。所以在 nonisolated 函式裡建立。
    nonisolated private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func loadArtwork(_ url: URL?, songID: String) {
        artworkTask?.cancel()
        guard let url else { return }
        // 和 App 裡的封面共用 ImageStore 的快取：換歌不用重抓，離線時看過的封面也有
        artworkTask = Task { [weak self] in
            guard let image = await ImageStore.shared.load(url), let self, self.artworkSongID == songID
            else { return }
            let art = Self.makeArtwork(image)
            self.artwork = art
            MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyArtwork] = art
        }
    }
}
