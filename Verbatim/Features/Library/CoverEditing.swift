import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// 封面可編輯時的設定。
struct CoverEditing {
    var isBusy: Bool
    /// 目前是使用者上傳的封面（可以移除、恢復成歌曲封面拼貼）。
    var canRemove: Bool
    var pick: (URL) -> Void
    var remove: () -> Void
}

/// 疊在封面上：滑鼠移上去出現「更換封面」，點一下選檔、或把圖片拖進來；右鍵可移除自訂封面。
struct CoverEditOverlay: View {
    let editing: CoverEditing
    let cornerRadius: CGFloat
    @State private var hovering = false
    @State private var dropTargeted = false
    @State private var importing = false

    var body: some View {
        ZStack {
            // 墊一層透明底：ZStack 沒有內容時大小是 0，滑鼠移上去、右鍵都不會觸發
            Color.clear
            if editing.isBusy || hovering || dropTargeted {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(.black.opacity(0.45))
                if editing.isBusy {
                    ProgressView().controlSize(.large).tint(.white)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "photo.badge.plus").font(.system(size: 30, weight: .medium))
                        Text(dropTargeted ? "放開以更換封面" : "更換封面").font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                }
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
        .onHover { hovering = $0 }
        .onTapGesture { if !editing.isBusy { importing = true } }
        .contextMenu {
            Button("更換封面…") { importing = true }
            if editing.canRemove {
                Button("移除自訂封面") { editing.remove() }
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, !editing.isBusy else { return false }
            editing.pick(url)
            return true
        } isTargeted: { dropTargeted = $0 }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { editing.pick(url) }
        }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help("點一下或把圖片拖進來更換封面；右鍵可移除自訂封面")
    }
}

/// 編輯視窗裡暫存的封面改動，按「儲存」才送出。
enum CoverChange {
    case upload(URL)
    case remove
}

/// 編輯視窗裡的封面欄：左邊預覽（可以把圖片拖進來），右邊選擇／移除。
struct CoverField: View {
    let coverID: String?
    /// 伺服器上目前是使用者上傳的封面。
    let hasUploaded: Bool
    @Binding var change: CoverChange?
    @State private var importing = false
    @State private var dropTargeted = false

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            preview
                .frame(width: 96, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(dropTargeted ? AnyShapeStyle(Sakura.accent) : AnyShapeStyle(Sakura.line),
                                      lineWidth: dropTargeted ? 2 : 1))
                .dropDestination(for: URL.self) { urls, _ in
                    guard let url = urls.first else { return false }
                    change = .upload(url)
                    return true
                } isTargeted: { dropTargeted = $0 }
            VStack(alignment: .leading, spacing: 8) {
                Text("封面").font(.callout).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button("選擇圖片…") { importing = true }
                    switch change {
                    case .upload:
                        Button("取消更換") { change = nil }
                    case .remove:
                        Button("取消移除") { change = nil }
                    case nil:
                        if hasUploaded { Button("移除自訂封面") { change = .remove } }
                    }
                }
                Text(hint).font(.caption).foregroundStyle(.secondary)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { change = .upload(url) }
        }
    }

    @ViewBuilder private var preview: some View {
        switch change {
        case .upload(let url):
            if let image = Self.load(url) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Sakura.field
            }
        case .remove:
            ZStack {
                Sakura.field
                Text("恢復成\n歌曲封面").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        case nil:
            CoverArtView(coverID: coverID, size: 96, cornerRadius: 8)
        }
    }

    private var hint: String {
        switch change {
        case .upload: "按「儲存」後上傳"
        case .remove: "按「儲存」後移除，改用歌曲封面拼貼"
        case nil: "可以把圖片拖到左邊。JPEG、PNG、GIF、WebP；其他格式或太大的圖會自動轉檔"
        }
    }

    private static func load(_ url: URL) -> NSImage? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return NSImage(contentsOf: url)
    }
}

/// 上傳前整理圖片：Navidrome 只收 JPEG／PNG／GIF／WebP、預設上限 10 MB。
/// 其他格式（HEIC 等）或太大的圖轉成最長邊 2000px 的 JPEG。
enum CoverUpload {
    struct Prepared {
        let data: Data
        let filename: String
        let mimeType: String
    }

    struct PrepareError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let maxBytes = 9 * 1024 * 1024

    /// 把錯誤轉成使用者看得懂的說明。
    static func message(for error: Error) -> String {
        if let e = error as? NavidromeNativeClient.NativeError {
            switch e.status {
            case 403: return "伺服器不允許上傳圖片。請管理員在 Navidrome 設定開啟 EnableArtworkUpload，或用管理員帳號上傳。"
            case 400, 413: return "圖片太大或格式不支援（Navidrome 接受 JPEG、PNG、GIF、WebP，預設上限 10 MB）。"
            default: break
            }
        }
        return error.localizedDescription
    }
    static let maxPixels: CGFloat = 2000

    static func prepare(_ url: URL) throws -> Prepared {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard let image = NSImage(data: data), let rep = image.representations.first else {
            throw PrepareError(message: "讀不到這張圖片")
        }
        let ext = url.pathExtension.lowercased()
        let mime: String? =
            switch ext {
            case "jpg", "jpeg": "image/jpeg"
            case "png": "image/png"
            case "gif": "image/gif"
            case "webp": "image/webp"
            default: nil
            }
        let longest = CGFloat(max(rep.pixelsWide, rep.pixelsHigh))
        if let mime, data.count <= maxBytes, longest <= maxPixels * 2 {
            return Prepared(data: data, filename: url.lastPathComponent, mimeType: mime)
        }
        // 重新編碼成 JPEG
        let scale = min(1, maxPixels / max(longest, 1))
        let width = max(1, Int(CGFloat(rep.pixelsWide) * scale))
        let height = max(1, Int(CGFloat(rep.pixelsHigh) * scale))
        guard
            let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { throw PrepareError(message: "無法轉換圖片") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        guard let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.88]) else {
            throw PrepareError(message: "無法轉換圖片")
        }
        let name = url.deletingPathExtension().lastPathComponent + ".jpg"
        return Prepared(data: jpeg, filename: name, mimeType: "image/jpeg")
    }
}
