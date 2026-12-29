import Foundation

/// 歌詞存在手機上（一首一個 JSON 檔）：已下載的歌放在下載資料夾（不會被系統清掉，離線可用），
/// 其他聽過的歌放在 Caches（系統空間不夠時可能被清掉，清掉就重新向伺服器要）。
/// 只存有歌詞的；「沒有歌詞」只記在記憶體，伺服器之後補上歌詞，重開 App 就抓得到。
@MainActor
struct LyricsStore {
    let downloads: DownloadStore

    static var cacheDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "lyrics")
    }

    /// 先找下載資料夾，再找 Caches。
    func load(songID: String, serverID: UUID) -> StructuredLyrics? {
        for url in [downloads.lyricsURL(songID: songID, serverID: serverID), cacheURL(songID, serverID)] {
            if let data = try? Data(contentsOf: url), let lyrics = try? JSONDecoder().decode(StructuredLyrics.self, from: data) {
                return lyrics
            }
        }
        return nil
    }

    func hasDownloaded(songID: String, serverID: UUID) -> Bool {
        FileManager.default.fileExists(atPath: downloads.lyricsURL(songID: songID, serverID: serverID).path)
    }

    /// 存起來（`downloaded` 決定放哪裡，另一邊的舊檔刪掉）；nil 代表伺服器說沒有歌詞，兩邊都刪掉。
    func save(_ lyrics: StructuredLyrics?, songID: String, serverID: UUID, downloaded: Bool) {
        let target = downloaded ? downloads.lyricsURL(songID: songID, serverID: serverID) : cacheURL(songID, serverID)
        let other = downloaded ? cacheURL(songID, serverID) : downloads.lyricsURL(songID: songID, serverID: serverID)
        let fm = FileManager.default
        try? fm.removeItem(at: other)
        guard let lyrics, let data = try? JSONEncoder().encode(lyrics) else {
            try? fm.removeItem(at: target)
            return
        }
        try? fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: target, options: .atomic)
    }

    /// 「重新整理媒體庫」：Caches 裡的歌詞全部重抓；下載的留著（離線要用）。
    func clearCache() {
        try? FileManager.default.removeItem(at: Self.cacheDirectory)
    }

    private func cacheURL(_ songID: String, _ serverID: UUID) -> URL {
        Self.cacheDirectory.appending(path: serverID.uuidString).appending(path: AudioCache.safeName(songID) + ".json")
    }
}
