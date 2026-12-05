import Foundation
import AppKit
import SwiftUI
import CartucciaCore
import Compression

/// Icone degli emulatori del catalogo: PNG 128×128 nel pacchetto dell'app (`Resources/EmulatorIcons/<pacchetto>.png`),
/// subito disponibili anche senza rete. Le icone sono dei rispettivi progetti: NON stanno nel repository (cartella
/// ignorata da git) ma si generano dalle fonti ufficiali con `Cartuccia --icone-emulatori Resources/EmulatorIcons`
/// (build di sviluppo) e build.sh le copia nel pacchetto. Se manca, la scheda mostra l'iniziale.
@MainActor enum EmulatorIcons {
    private static var cache: [String: NSImage] = [:]
    private static var missing: Set<String> = []

    static func image(_ package: String) -> NSImage? {
        if let i = cache[package] { return i }
        if missing.contains(package) { return nil }
        // varianti dello stesso prodotto (RetroArch a 32/64 bit, AzaharPlus «sostituisce»): stessa icona
        let product = EmulatorUpdates.entry(package)?.product
        let candidates = [package] + EmulatorUpdates.catalog.filter { $0.product == product && $0.package != package }.map(\.package)
        for p in candidates {
            if let u = Bundle.main.resourceURL?.appendingPathComponent("EmulatorIcons/\(p).png"), let img = NSImage(contentsOf: u) {
                cache[package] = img
                return img
            }
        }
        missing.insert(package)
        return nil
    }
}

/// Icona nella scheda del catalogo: quella vera se c'è, altrimenti l'iniziale su un riquadro discreto.
struct EmulatorIconView: View {
    let entry: EmulatorUpdates.Entry
    var size: CGFloat = 36

    var body: some View {
        if let img = EmulatorIcons.image(entry.package) {
            Image(nsImage: img).resizable().interpolation(.high)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
        } else {
            Text(String(entry.name.prefix(1)).uppercased())
                .font(.system(size: size * 0.45, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.8))
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous).fill(.white.opacity(0.1)))
        }
    }
}

#if DEBUG
/// Generazione delle icone dalle fonti ufficiali (solo build di sviluppo):
/// 1. APK ufficiale della voce (letto a pezzi con richieste Range: manifest, resources.arsc e i file dell'icona);
/// 2. altrimenti l'icona pubblicata sulla pagina del Play Store dell'app.
enum EmulatorIconGenerator {
    static func runIfAsked() {
        guard let i = CommandLine.arguments.firstIndex(of: "--icone-emulatori"), i + 1 < CommandLine.arguments.count else { return }
        let dir = URL(fileURLWithPath: CommandLine.arguments[i + 1])
        Task.detached { await generate(to: dir); exit(0) }
        RunLoop.main.run()
    }

    static func generate(to dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-icone-\(UUID().uuidString)")
        let http = CachedHTTP(directory: tmp)
        var seen = Set<String>()
        for e in EmulatorUpdates.catalog where e.installable && seen.insert(e.product).inserted {
            var png: Data?
            var how = ""
            if e.hasDirectAPK, let rel = try? await EmulatorUpdates.releases(for: e.source, http: http),
               let apk = (rel.stable ?? rel.beta)?.apk {
                png = await fromAPK(apk); how = "apk"
            }
            if png == nil { png = await fromPlayStore(e.package); how = "play" }
            guard let png, let small = resize(png, to: 128) else { print("✘ \(e.name)"); continue }
            try? small.write(to: dir.appendingPathComponent("\(e.package).png"))
            print("✔ \(e.name) (\(how))")
        }
        try? FileManager.default.removeItem(at: tmp)
    }

    /// Indice zip remoto: nome → (metodo, dimensione compressa, dimensione, offset dell'intestazione locale).
    static func fromAPK(_ url: URL) async -> Data? {
        let r = ApkInspect.HTTPReader(url)
        guard let total = try? await r.size() else { return nil }
        let tailLen = Int(min(total, 70_000))
        guard let tail = try? await r.read(total - Int64(tailLen), tailLen) else { return nil }
        let t = [UInt8](tail)
        guard let eocd = stride(from: t.count - 22, through: 0, by: -1).first(where: { t[$0] == 0x50 && t[$0 + 1] == 0x4B && t[$0 + 2] == 0x05 && t[$0 + 3] == 0x06 })
        else { return nil }
        func u16(_ b: [UInt8], _ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        func u32(_ b: [UInt8], _ o: Int) -> Int { u16(b, o) | u16(b, o + 2) << 16 }
        let cdSize = u32(t, eocd + 12), cdOffset = Int64(u32(t, eocd + 16))
        guard let cdData = try? await r.read(cdOffset, cdSize) else { return nil }
        let cd = [UInt8](cdData)
        var index: [String: (method: Int, csize: Int, usize: Int, lho: Int64)] = [:]
        var p = 0
        while p + 46 <= cd.count, u32(cd, p) == 0x0201_4B50 {
            let nl = u16(cd, p + 28), el = u16(cd, p + 30), cl = u16(cd, p + 32)
            let name = String(decoding: cd[(p + 46)..<min(cd.count, p + 46 + nl)], as: UTF8.self)
            index[name] = (u16(cd, p + 10), u32(cd, p + 20), u32(cd, p + 24), Int64(u32(cd, p + 42)))
            p += 46 + nl + el + cl
        }
        func entry(_ name: String) async -> Data? {
            guard let e = index[name], let lh = try? await r.read(e.lho, 30), lh.count == 30 else { return nil }
            let h = [UInt8](lh)
            let start = e.lho + 30 + Int64(u16(h, 26)) + Int64(u16(h, 28))
            guard let body = try? await r.read(start, e.csize) else { return nil }
            if e.method == 0 { return body }
            return inflate(body, expected: e.usize)
        }
        guard let manifest = await entry("AndroidManifest.xml") else { return nil }
        let table = await entry("resources.arsc").flatMap { ARSC($0) }
        // ApkResources chiede i file in modo sincrono: si raccolgono i nomi chiesti e si scaricano, finché ne servono altri
        var files: [String: Data] = [:]
        var info: (label: String?, icon: ApkResources.Icon?) = (nil, nil)
        for _ in 0..<4 {
            var asked: Set<String> = []
            info = ApkResources.read(manifest: manifest, arsc: table) { n in
                if let d = files[n] { return d }
                asked.insert(n); return nil
            }
            if let icon = info.icon {
                _ = AppIconStore.compose(icon, fetch: { n in
                    if let d = files[n] { return d }
                    asked.insert(n); return nil
                }, color: { id in if case .color(let c)? = table?.resolve(id) { return c }; return nil })
            }
            let new = asked.filter { files[$0] == nil && index[$0] != nil }
            if new.isEmpty { break }
            for n in new { if let d = await entry(n) { files[n] = d } }
        }
        guard let icon = info.icon else { return nil }
        let colors: (UInt32) -> UInt32? = { id in if case .color(let c)? = table?.resolve(id) { return c }; return nil }
        return await MainActor.run { AppIconStore.compose(icon, fetch: { files[$0] }, color: colors) }
    }

    static func fromPlayStore(_ package: String) async -> Data? {
        guard let page = URL(string: "https://play.google.com/store/apps/details?id=\(package)&hl=en") else { return nil }
        var req = URLRequest(url: page, timeoutInterval: 20)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let html = String(decoding: d, as: UTF8.self)
        guard let m = html.firstMatch(of: /<meta property="og:image" content="([^"]+)"/) else { return nil }
        var s = String(m.1).replacingOccurrences(of: "&amp;", with: "&")
        if let eq = s.range(of: "=", options: .backwards), s[eq.upperBound...].hasPrefix("w") || s[eq.upperBound...].hasPrefix("s") {
            s = String(s[..<eq.lowerBound])
        }
        guard let img = URL(string: s + "=s256"), let (data, _) = try? await URLSession.shared.data(from: img) else { return nil }
        return data
    }

    static func resize(_ data: Data, to side: Int) -> Data? {
        guard let src = NSImage(data: data),
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        src.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        ctx.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    static func inflate(_ d: Data, expected: Int) -> Data? {
        let cap = max(expected, 1) + 64
        var out = Data(count: cap)
        let n = out.withUnsafeMutableBytes { dst in
            d.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, cap,
                                          src.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
            }
        }
        return n > 0 ? out.prefix(n) : nil
    }
}
#endif
