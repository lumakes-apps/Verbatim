import AudioCore
import SwiftUI
import UIKit
import WidgetKit

/// 桌面小工具、控制中心的資料：在 App Group 寫 nowplaying.json＋cover.jpg，寫完請系統重新載入（docs/IOS-WIDGET.md）。
/// 和 NowPlayingBridge 同一個時機更新（換曲、播放／暫停、跳轉、佇列改變）；
/// 隨機、重複、音質燈不會觸發 onTrackChange，另外用 Observation 盯著。
@MainActor
final class WidgetBridge {
    private let player: PlayerController
    private let coverURL: (String?) -> URL?
    private var last: NowPlayingSnapshot?
    /// cover.jpg 目前是哪一張封面。
    private var coverInFile: String?
    private var coverTask: Task<Void, Never>?
    private var loadingCover: String?

    init(player: PlayerController, coverURL: @escaping (String?) -> URL?) {
        self.player = player
        self.coverURL = coverURL
        if var saved = NowPlayingSnapshot.load() {
            coverInFile = saved.coverArt
            // 上次 App 被關掉時還在播：改成暫停，小工具才不會一直顯示播放中（佇列還原後會再更新）
            if saved.isPlaying {
                saved.isPlaying = false
                write(saved)
            } else {
                last = saved
            }
        }
        observe()
    }

    /// PlayerController.onTrackChange。佇列還沒還原（沒有目前曲目）時保留上次那首，小工具照樣顯示。
    func update() {
        guard let song = player.current else { return }
        let now = Date.now
        let quality = player.quality
        var loading = false
        if case .loading = player.status { loading = true }
        let art = song.coverArt
        write(
            NowPlayingSnapshot(
                songID: song.id, title: song.title, artist: song.artist, album: song.album,
                isPlaying: player.isPlaying || loading, position: player.livePosition(at: now),
                duration: player.duration > 0 ? player.duration : TimeInterval(song.duration ?? 0), updatedAt: now,
                quality: quality.map { String(describing: $0) }, qualityColor: quality.map { Self.hex($0.color) },
                format: Format.song(song), shuffle: player.shuffle, repeatMode: player.repeatMode.rawValue,
                coverArt: art != nil && art == coverInFile ? art : nil))
        if let art, art != coverInFile, art != loadingCover { loadCover(art) }
    }

    /// 「重新整理封面與歌詞」之後：cover.jpg 重做（同一張封面也重新載入）。
    func reloadCover() {
        coverInFile = nil
        update()
    }

    /// 隨機、重複、音質燈改變：只改這幾個欄位（位置照舊，不然播放中每秒都會寫一次）。
    private func observe() {
        withObservationTracking {
            _ = player.quality
            _ = player.shuffle
            _ = player.repeatMode
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observe()
                self?.optionsChanged()
            }
        }
    }

    private func optionsChanged() {
        guard var s = last, s.songID == player.current?.id else { return }
        let quality = player.quality
        s.quality = quality.map { String(describing: $0) }
        s.qualityColor = quality.map { Self.hex($0.color) }
        s.shuffle = player.shuffle
        s.repeatMode = player.repeatMode.rawValue
        if s != last { write(s) }
    }

    private func write(_ snapshot: NowPlayingSnapshot) {
        guard snapshot != last else { return }
        last = snapshot
        snapshot.save()
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.nowPlayingKind)
        ControlCenter.shared.reloadControls(ofKind: WidgetShared.playPauseControlKind)
    }

    /// 封面縮成 300 px 存成 cover.jpg（已下載的歌用本機的大圖，所以一律重新縮）。
    private func loadCover(_ art: String) {
        guard let url = coverURL(art), let target = WidgetShared.coverURL else { return }
        coverTask?.cancel()
        loadingCover = art
        coverTask = Task { [weak self] in
            // 走 ImageStore 的快取（和 App 裡 300px 級距的封面同一張），離線時看過的封面也寫得出來
            let image = await ImageStore.shared.load(url)
            let jpeg = if let image { await Self.thumbnail(image, maxPixels: 300) } else { Data?.none }
            guard !Task.isCancelled, let self, self.loadingCover == art else { return }
            // 失敗（例如離線）也清掉，下次換曲、播放時再試
            self.loadingCover = nil
            guard let jpeg, (try? jpeg.write(to: target, options: .atomic)) != nil else { return }
            self.coverInFile = art
            if var s = self.last, self.player.current?.coverArt == art {
                s.coverArt = art
                self.write(s)
            }
        }
    }

    nonisolated private static func thumbnail(_ image: UIImage, maxPixels: CGFloat) async -> Data? {
        let longest = max(image.size.width * image.scale, image.size.height * image.scale)
        let ratio = min(1, maxPixels / max(longest, 1))
        let size = CGSize(
            width: (image.size.width * image.scale * ratio).rounded(),
            height: (image.size.height * image.scale * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.85)
    }

    /// 品質燈的顏色（tokens.json 的 quality）→ #RRGGBB，小工具不用知道 AudioCore 的等級。
    private static func hex(_ color: Color) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}
