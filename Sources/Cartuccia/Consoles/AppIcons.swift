import SwiftUI
import AppKit
import ADBKit
import CartucciaCore

/// Icone e nomi VERI delle app del Thor: letti dagli APK installati (manifest + resources.arsc, anche
/// degli APK «split» con le densità alte), solo lettura. Icone composte a 192 px (le adattive: sfondo + primo piano,
/// visibili i 72 dp centrali di 108) e tenute in `Caches/com.senzanomenero.cartuccia/app-icone/<pacchetto>-<versione>.png`.
@MainActor final class AppIconStore: ObservableObject {
    static let shared = AppIconStore()

    @Published private(set) var images: [String: NSImage] = [:]
    @Published private(set) var labels: [String: String] = [:]
    private var working = false

    nonisolated static var dir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("com.senzanomenero.cartuccia/app-icone", isDirectory: true)
    }
    static var labelsFile: URL { dir.appendingPathComponent("nomi.json") }

    init() {
        if let d = try? Data(contentsOf: Self.labelsFile), let l = try? JSONDecoder().decode([String: String].self, from: d) { labels = l }
    }

    nonisolated static func file(_ pkg: String, _ stamp: String) -> URL { dir.appendingPathComponent("\(pkg)-\(stamp).png") }

    /// Carica dalla cache quelle già pronte, poi legge dal Thor le mancanti (una alla volta, in sottofondo).
    func load(client c: ADBClient, apps: [(pkg: String, stamp: String)]) async {
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        var missing: [(String, String)] = []
        for a in apps where images[a.pkg] == nil {
            if let img = NSImage(contentsOf: Self.file(a.pkg, a.stamp)) { images[a.pkg] = img } else { missing.append(a) }
        }
        guard !working, !missing.isEmpty else { return }
        working = true
        defer { working = false }
        for (pkg, stamp) in missing {
            let r = await Task.detached { Self.read(c, pkg: pkg) }.value
            if let l = r.label { labels[pkg] = l }
            if let png = r.png {
                try? png.write(to: Self.file(pkg, stamp))
                // le versioni vecchie della stessa app non servono più
                if let old = try? FileManager.default.contentsOfDirectory(atPath: Self.dir.path) {
                    for f in old where f.hasPrefix(pkg + "-") && f != "\(pkg)-\(stamp).png" {
                        try? FileManager.default.removeItem(at: Self.dir.appendingPathComponent(f))
                    }
                }
                images[pkg] = NSImage(data: png)
            }
        }
        if let d = try? JSONEncoder().encode(labels) { try? d.write(to: Self.labelsFile) }
    }


    /// Legge nome e icona di un pacchetto dal Thor. Solo lettura (`pm path`, `unzip -p`).
    nonisolated static func read(_ c: ADBClient, pkg: String) -> (label: String?, png: Data?) {
        let paths = ((try? c.run("pm path \(AndroidShell.quote(pkg)) ; true")) ?? "").split(separator: "\n")
            .compactMap { $0.hasPrefix("package:") ? String($0.dropFirst(8)).trimmingCharacters(in: .whitespacesAndNewlines) : nil }
        guard let base = paths.first(where: { $0.hasSuffix("/base.apk") }) ?? paths.first else { return (nil, nil) }
        func unzip(_ apk: String, _ entry: String) -> Data? {
            let out = (try? c.run("unzip -p \(AndroidShell.quote(apk)) \(AndroidShell.quote(entry)) 2>/dev/null | base64 ; true")) ?? ""
            let d = Data(base64Encoded: out.components(separatedBy: .whitespacesAndNewlines).joined())
            return (d?.isEmpty ?? true) ? nil : d
        }
        guard let manifest = unzip(base, "AndroidManifest.xml") else { return (nil, nil) }
        // tabelle: base + split delle densità e dell'italiano (quelli dell'architettura non hanno immagini utili)
        let splits = paths.filter { $0 != base && ($0.contains("dpi") || $0.hasSuffix("split_config.it.apk")) }
        var table = unzip(base, "resources.arsc").flatMap { ARSC($0) }
        for s in splits { if let d = unzip(s, "resources.arsc"), let t = ARSC(d) { if table == nil { table = t } else { table?.merge(t) } } }
        func fetch(_ entry: String) -> Data? {
            for a in [base] + splits.reversed() { if let d = unzip(a, entry) { return d } }
            return nil
        }
        let info = ApkResources.read(manifest: manifest, arsc: table, fetch: fetch)
        guard let icon = info.icon else { return (info.label, nil) }
        let colors: (UInt32) -> UInt32? = { id in if case .color(let c)? = table?.resolve(id) { return c }; return nil }
        return (info.label, compose(icon, fetch: fetch, color: colors))
    }

    nonisolated static func compose(_ icon: ApkResources.Icon, fetch: (String) -> Data?, color: (UInt32) -> UInt32?) -> Data? {
        let S: CGFloat = 192
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        defer { NSGraphicsContext.restoreGraphicsState() }
        let full = NSRect(x: 0, y: 0, width: S, height: S)
        switch icon {
        case .bitmap(let p):
            guard let d = fetch(p), let img = NSImage(data: d) else { return nil }
            img.draw(in: full)
        case .adaptive(let bg, let fg):
            NSBezierPath(roundedRect: full, xRadius: S * 0.23, yRadius: S * 0.23).addClip()
            let big = full.insetBy(dx: -S * 0.25, dy: -S * 0.25)      // 108 dp disegnati, 72 visibili
            func draw(_ l: ApkResources.Layer) -> Bool {
                switch l {
                case .color(let c):
                    NSColor(srgbRed: CGFloat((c >> 16) & 0xFF) / 255, green: CGFloat((c >> 8) & 0xFF) / 255,
                            blue: CGFloat(c & 0xFF) / 255, alpha: CGFloat((c >> 24) & 0xFF) / 255).setFill()
                    full.fill(); return true
                case .file(let p):
                    guard let d = fetch(p), let img = NSImage(data: d) else { return false }
                    img.draw(in: big); return true
                case .vector(let xml):
                    VectorDrawable.draw(xml, in: big, color: color); return true
                case .none: return false
                }
            }
            if !draw(bg) { NSColor.white.setFill(); full.fill() }
            guard draw(fg) else { return nil }
        }
        ctx.flushGraphics()
        return rep.representation(using: .png, properties: [:])
    }
}

/// Icona di un'app nell'elenco: quella vera se letta, altrimenti l'iniziale su un riquadro.
struct AppIconView: View {
    let pkg: String
    let name: String
    let tint: Color
    @ObservedObject var store = AppIconStore.shared

    var body: some View {
        if let img = store.images[pkg] {
            Image(nsImage: img).resizable().interpolation(.high).frame(width: 38, height: 38)
        } else {
            Text(String(name.prefix(1)).uppercased())
                .font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.gradient))
                .frame(width: 38, height: 38)
        }
    }
}
