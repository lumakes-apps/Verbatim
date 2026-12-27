import Foundation
import Observation

/// 專輯分頁的篩選。
enum AlbumFilter: String, CaseIterable, Identifiable {
    case all, starred, downloaded
    var id: Self { self }
    var title: String {
        switch self {
        case .all: "全部"
        case .starred: "喜愛"
        case .downloaded: "已下載"
        }
    }
}

/// 專輯、播放清單分頁的篩選：離線時自動改看「已下載」，恢復連線後回到使用者原本選的；
/// 離線時使用者自己改了篩選，就以使用者的選擇為準（恢復連線後也照這個）。
struct OfflineAwareFilter<Filter: Equatable> {
    /// 使用者選的
    private var chosen: Filter
    let offlineValue: Filter
    private var auto = false
    private var offline = false

    init(_ chosen: Filter, offline offlineValue: Filter) {
        self.chosen = chosen
        self.offlineValue = offlineValue
    }

    var current: Filter { auto ? offlineValue : chosen }

    mutating func choose(_ filter: Filter) {
        chosen = filter
        auto = false
    }

    /// 只在連線狀態真的變了才動（畫面重新出現時又收到同一個值，不要蓋掉使用者離線時的選擇）。
    mutating func connectionChanged(offline: Bool) {
        guard offline != self.offline else { return }
        self.offline = offline
        auto = offline
    }
}

/// 專輯分頁的資料：整份專輯（媒體庫快取）、最近加入（分頁抓）、喜愛的專輯，以及依目前排序分好的 A–Z 段。
@MainActor @Observable
final class AlbumsModel {
    /// 一個字母的段落（依名稱、依藝人時）。
    struct LetterGroup: Identifiable, Sendable {
        let letter: String
        let albums: [Album]
        var id: String { letter }
    }

    /// 整份專輯（依名稱）。nil = 還沒載入。
    private(set) var all: [Album]?
    /// 第一次下載整份清單時的進度（「已載入 N 張」）。
    private(set) var loadedCount = 0
    private(set) var allError: String?

    /// 最近加入：專輯沒有加入時間欄位，不能從整份清單自己排，只能向伺服器一頁一頁要。
    private(set) var newest: [Album] = []
    private(set) var newestHasMore = true
    private(set) var newestError: String?
    @ObservationIgnored private var newestLoading = false

    private(set) var starred: [Album]?
    private(set) var starredError: String?

    /// 依目前排序、篩選分好的段落；最近加入時是空的（不分段）。
    private(set) var groups: [LetterGroup] = []
    /// all、starred 換了就 +1，畫面用來觸發重新分段。
    private(set) var version = 0
    /// 正在背景分段：清單已經到了但段落還沒好，這時不能顯示「沒有專輯」。
    private(set) var isGrouping = false

    static let pageSize = 60

    // MARK: 整份清單

    /// 先顯示本機快取，伺服器重新掃描過（或按了重新整理媒體庫）才重抓全部專輯（和 Mac 同一套）。
    func loadAll(_ app: AppModel) async {
        allError = nil
        loadedCount = 0
        do {
            try await app.cachedLibrary("albums") {
                guard let client = app.client else { throw SubsonicError.invalidResponse("尚未連線") }
                return try await client.allAlbums { count in await MainActor.run { self.loadedCount = count } }
            } update: { (albums: [Album]) in
                all = albums
                version += 1
            }
        } catch is CancellationError {
        } catch {
            if all == nil { allError = error.localizedDescription }
        }
    }

    // MARK: 最近加入

    func resetNewest() {
        newest = []
        newestHasMore = true
        newestError = nil
    }

    /// 下一頁（捲到底部時呼叫）。
    func loadNewestPage(_ client: SubsonicClient?) async {
        guard let client, newestHasMore, !newestLoading else { return }
        newestLoading = true
        defer { newestLoading = false }
        newestError = nil
        let offset = newest.count
        do {
            let page = try await client.albumList(.newest, size: Self.pageSize, offset: offset)
            // 等待期間重新整理過（清單被清空）：這一頁已經不對了
            guard newest.count == offset else { return }
            // 伺服器在兩次之間新增專輯時可能重複出現，用 id 去掉（格子的 ForEach 要求 id 唯一）
            let seen = Set(newest.map(\.id))
            newest += page.filter { !seen.contains($0.id) }
            newestHasMore = page.count == Self.pageSize
        } catch is CancellationError {
        } catch {
            newestError = error.localizedDescription
        }
    }

    // MARK: 喜愛

    /// 每次打開篩選都重抓：別台裝置加的喜愛也要看得到（整份清單的快取不會因為喜愛而更新）。
    func loadStarred(_ client: SubsonicClient?) async {
        guard let client else { return }
        starredError = nil
        do {
            starred = try await client.starred().album ?? []
            version += 1
        } catch is CancellationError {
        } catch {
            if starred == nil { starredError = error.localizedDescription }
        }
    }

    // MARK: 分段

    /// 依名稱或藝人分 A–Z（中文轉拼音）。轉拼音在幾千張專輯時要一點時間，放到背景做。
    /// `downloaded`：「已下載」篩選的專輯（畫面從 DownloadManager 算好傳進來）。
    func regroup(sort: AlbumSort, filter: AlbumFilter, downloaded: [Album]) async {
        let source: [Album] =
            switch filter {
            case .all: all ?? []
            case .starred: starred ?? []
            case .downloaded: downloaded
            }
        guard sort != .newest else { groups = []; isGrouping = false; return }
        isGrouping = true
        let result = await Task.detached(priority: .userInitiated) { Self.group(source, by: sort) }.value
        // 被取消代表有更新的一次在跑，由它收尾
        guard !Task.isCancelled else { return }
        groups = result
        isGrouping = false
    }

    nonisolated static func group(_ albums: [Album], by sort: AlbumSort) -> [LetterGroup] {
        let grouped: [(letter: String, items: [Album])] =
            switch sort {
            case .artist:
                // 同一位藝人的專輯接著排、再依專輯名稱：排序字串用「藝人 專輯」
                ArtistIndexing.grouped(albums, name: { ($0.artist ?? "") + " " + $0.name }, sortName: { _ in nil })
            default:
                ArtistIndexing.grouped(albums, name: \.name, sortName: \.sortName)
            }
        return grouped.map { LetterGroup(letter: $0.letter, albums: $0.items) }
    }
}
