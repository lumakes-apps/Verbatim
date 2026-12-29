import SwiftUI
import UIKit

/// 封面圖：記憶體快取＋URLCache 磁碟快取。封面網址每台伺服器固定（AppModel 的 stableSalt），
/// 同一張封面不會重抓；用 returnCacheDataElseLoad，伺服器沒給快取標頭也照樣用磁碟上的。
@MainActor
final class ImageStore {
    static let shared = ImageStore()

    private let memory = NSCache<NSURL, UIImage>()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
    private let session: URLSession

    private init() {
        memory.totalCostLimit = 96 << 20
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 512 << 20, directory: Self.directory)
        config.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: config)
    }

    static var directory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "covers")
    }

    func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    func load(_ url: URL) async -> UIImage? {
        if let image = cached(url) { return image }
        if let task = inFlight[url] { return await task.value }
        let session = session
        let task = Task<UIImage?, Never> {
            let data: Data?
            if url.isFileURL {
                // 已下載的封面（AppModel.coverURL 有本機檔就給本機檔），不經過 URLCache
                data = await Task.detached { try? Data(contentsOf: url) }.value
            } else {
                guard let (body, response) = try? await session.data(from: url),
                    (response as? HTTPURLResponse)?.statusCode == 200
                else { return nil }
                data = body
            }
            guard let data else { return nil }
            return await UIImage(data: data)?.byPreparingForDisplay()
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image {
            memory.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4))
        }
        return image
    }

    /// 「重新整理封面與歌詞」：這幾個網址（同一張封面的各種尺寸）從記憶體和磁碟快取拿掉，下次重新向伺服器要。
    func evict(_ urls: [URL]) {
        for url in urls {
            memory.removeObject(forKey: url as NSURL)
            session.configuration.urlCache?.removeCachedResponse(for: URLRequest(url: url))
        }
    }

    /// 設定頁「清除封面」。
    func clear() {
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    var diskUsage: Int { session.configuration.urlCache?.currentDiskUsage ?? 0 }
}

/// 封面：載入前與沒有封面時顯示色塊＋音符。圓角 = 邊長 / 6（4–16），`circle` 用在藝人頭像、迷你播放器。
/// `size` 給 nil 時填滿寬度（正方形），用在專輯牆的格子。
struct CoverImage: View {
    @Environment(AppModel.self) private var app
    let coverArt: String?
    var size: CGFloat?
    var circle = false
    /// 指定跟伺服器要的像素（不給就依 size 選級距）。正在播放的大小封面用同一張，縮放時不用換圖。
    var pixels: Int?

    var body: some View {
        if let size {
            content(size)
        } else {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { GeometryReader { geo in content(geo.size.width) } }
        }
    }

    private func content(_ side: CGFloat) -> some View {
        Loaded(url: app.coverURL(coverArt, size: pixels ?? Self.pixels(for: side)), side: side, revision: app.coverRevision)
            .frame(width: side, height: side)
            .clipShape(circle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: Radius.cover(side))))
    }

    /// 向伺服器要的像素：分成幾個固定大小，同一張封面在不同頁面可以共用快取。
    static func pixels(for side: CGFloat) -> Int {
        let needed = side * 3
        return pixelTiers.first { CGFloat($0) >= needed } ?? 1200
    }

    /// 所有級距（鎖定畫面的 600、小工具的 300 也在裡面）。重新整理封面時每一級都要清掉。
    static let pixelTiers = [150, 300, 600, 1200]

    private struct Loaded: View {
        let url: URL?
        let side: CGFloat
        /// AppModel.coverRevision：重新整理封面後變了，網址一樣也要重新載入。
        let revision: Int
        @State private var image: UIImage?

        /// 記憶體裡有的話一出現就畫出來；等 .task 才拿的話第一格是音符，捲清單時會一直閃。
        init(url: URL?, side: CGFloat, revision: Int) {
            self.url = url
            self.side = side
            self.revision = revision
            _image = State(initialValue: url.flatMap { ImageStore.shared.cached($0) })
        }

        /// 還沒有封面時給 Image 的空圖（1×1，避免 0×0 的圖算比例時除以零）。
        private static let blank = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }

        var body: some View {
            // 音符和封面一直都在，只換透明度，不用 if／else：正在播放滑動換歌時封面正在動畫，
            // 途中才插進來的元件不會跟著滑，會直接畫在終點（原位），看起來外框在滑、圖片沒動
            ZStack {
                Rectangle().fill(Sakura.field)
                Image(ph: .musicNote)
                    .font(.system(size: max(12, side * 0.3)))
                    .foregroundStyle(Sakura.text3)
                    .opacity(image == nil ? 1 : 0)
                Image(uiImage: image ?? Self.blank).resizable().scaledToFill()
                    .opacity(image == nil ? 0 : 1)
            }
            .task(id: "\(revision) \(url?.absoluteString ?? "")") {
                guard let url else { image = nil; return }
                image = ImageStore.shared.cached(url)
                if image == nil { image = await ImageStore.shared.load(url) }
            }
        }
    }
}
