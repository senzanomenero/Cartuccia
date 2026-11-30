import SwiftUI
import AppKit
import ImageIO
import ADBKit
import CryptoKit

/// Miniature delle immagini (Thor e Mac) per elenco, colonne e icone.
/// Thor: il file si scarica una volta in `Caches/com.senzanomenero.cartuccia/miniature` (solo immagini fino a 8 MB), poi resta in memoria.
@MainActor
final class ThumbnailStore: ObservableObject {
    static let shared = ThumbnailStore()
    nonisolated static let extensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "bmp", "heic", "tif", "tiff"]
    nonisolated static let maxBytes: Int64 = 8_000_000

    @Published private(set) var images: [String: NSImage] = [:]
    private var requested = Set<String>()
    private var waiting: [FileItem] = []
    private var running = 0

    nonisolated static var cacheDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.senzanomenero.cartuccia/miniature", isDirectory: true)
    }

    nonisolated static func key(_ item: FileItem) -> String {
        "\(item.path)|\(item.size)|\(Int(item.modified.timeIntervalSince1970))"
    }

    nonisolated static func canThumbnail(_ item: FileItem) -> Bool {
        !item.isDirectory && extensions.contains(item.fileExtension) && item.size > 0 && item.size <= maxBytes
    }

    /// Miniatura pronta, oppure nil (e la richiede in sottofondo).
    func thumbnail(for item: FileItem) -> NSImage? {
        let k = Self.key(item)
        if let i = images[k] { return i }
        if !requested.contains(k) {
            requested.insert(k)
            waiting.append(item)
            pump()
        }
        return nil
    }

    private func pump() {
        while running < 3, let item = waiting.popLast() {   // prima le ultime richieste (quelle visibili)
            running += 1
            Task {
                let k = Self.key(item)
                if let img = await Self.load(item) { images[k] = img }
                running -= 1
                pump()
            }
        }
    }

    nonisolated static func load(_ item: FileItem) async -> NSImage? {
        await Task.detached(priority: .utility) { () -> NSImage? in
            let url: URL
            switch item.source {
            case .local:
                url = URL(fileURLWithPath: item.path)
            case .device(let serial):
                try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
                let name = SHA256.hash(data: Data(key(item).utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
                let local = cacheDir.appendingPathComponent("\(name).\(item.fileExtension)")
                if !FileManager.default.fileExists(atPath: local.path) {
                    do { try ADBClient(serial: serial).pull(item.path, to: local) } catch { return nil }
                }
                url = local
            }
            return downsample(url, maxPixel: 256)
        }.value
    }

    nonisolated static func downsample(_ url: URL, maxPixel: Int) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

/// Icona di un'immagine: la sua miniatura (bordo leggero), altrimenti il simbolo.
struct ThumbnailIcon<Fallback: View>: View {
    let item: FileItem
    let size: CGFloat
    @ObservedObject var store = ThumbnailStore.shared
    @ViewBuilder var fallback: Fallback

    var body: some View {
        if let img = store.thumbnail(for: item) {
            Image(nsImage: img)
                .resizable()
                .scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: max(2, size * 0.08), style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: max(2, size * 0.08), style: .continuous)
                    .stroke(Color.primary.opacity(0.15), lineWidth: 0.5))
                .frame(width: size, height: size)
        } else {
            fallback
        }
    }
}
