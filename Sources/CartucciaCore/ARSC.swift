import Foundation

/// Lettore minimo di `resources.arsc` (tabella delle risorse di un APK): dato l'id di una risorsa
/// (es. l'icona dell'app, 0x7f0d0001) dice quanto vale in ogni configurazione (densità, lingua): un percorso di file
/// («res/mipmap-xxxhdpi-v4/ic_launcher.png»), un colore, una stringa o un altro riferimento.
/// Così Cartuccia mostra l'icona e il nome VERI delle app senza aapt.
public struct ARSC: Sendable {
    public enum Value: Sendable, Equatable {
        case string(String)
        case reference(UInt32)
        case color(UInt32)        // ARGB
        case other(UInt8, UInt32)
    }
    public struct Entry: Sendable {
        public let density: Int     // 0 = predefinita, 0xFFFE = anydpi, 0xFFFF = nessuna
        public let language: String // "" = predefinita
        public let value: Value
    }

    var table: [UInt32: [Entry]] = [:]

    public init?(_ d: Data) {
        let b = [UInt8](d)
        func u8(_ o: Int) -> Int { o < b.count ? Int(b[o]) : 0 }
        func u16(_ o: Int) -> Int { o + 1 < b.count ? Int(b[o]) | Int(b[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> UInt32 {
            o + 3 < b.count ? UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24 : 0
        }
        guard b.count > 12, u16(0) == 0x0002 else { return nil }
        var global: [String] = []
        func pool(_ o: Int) -> [String] {
            let hsize = u16(o + 2), count = Int(u32(o + 8)), flags = u32(o + 16), start = Int(u32(o + 20))
            return (0..<count).map { AXML.readString(b, at: o + start + Int(u32(o + hsize + $0 * 4)), utf8: flags & 0x100 != 0) }
        }
        var o = u16(2)
        while o + 8 <= b.count {
            let type = u16(o), hsize = u16(o + 2), size = Int(u32(o + 4))
            guard size >= 8, o + size <= b.count else { break }
            if type == 0x0001 { global = pool(o) }
            else if type == 0x0200 {
                let pkgID = u32(o + 8)
                var p = o + hsize
                let end = o + size
                while p + 8 <= end {
                    let t = u16(p), th = u16(p + 2), ts = Int(u32(p + 4))
                    guard ts >= 8, p + ts <= end else { break }
                    if t == 0x0201 {
                        let typeID = UInt32(u8(p + 8)), flags = u8(p + 9)
                        let count = Int(u32(p + 12)), entriesStart = Int(u32(p + 16))
                        let cfg = p + 20
                        let lang = u16(cfg + 8) == 0 ? "" : String(bytes: [UInt8(u8(cfg + 8)), UInt8(u8(cfg + 9))], encoding: .ascii) ?? ""
                        let density = u16(cfg + 14)
                        var pairs: [(Int, Int)] = []        // (indice della voce, scostamento)
                        if flags & 0x01 != 0 {               // sparsa: coppie u16 indice + u16 scostamento/4
                            for i in 0..<count { pairs.append((u16(p + th + i * 4), u16(p + th + i * 4 + 2) * 4)) }
                        } else if flags & 0x02 != 0 {        // scostamenti a 16 bit
                            for i in 0..<count { let v = u16(p + th + i * 2); if v != 0xFFFF { pairs.append((i, v * 4)) } }
                        } else {
                            for i in 0..<count { let v = u32(p + th + i * 4); if v != 0xFFFF_FFFF { pairs.append((i, Int(v))) } }
                        }
                        for (idx, off) in pairs {
                            let e = p + entriesStart + off
                            let eflags = u16(e + 2)
                            var dt = 0, data: UInt32 = 0
                            if eflags & 0x0008 != 0 {        // voce compatta (Android 14+)
                                dt = eflags >> 8; data = u32(e + 4)
                            } else if eflags & 0x0001 != 0 {
                                continue                      // voce complessa (stili, array): non serve
                            } else {
                                dt = u8(e + 8 + 3); data = u32(e + 8 + 4)
                            }
                            let value: Value
                            switch dt {
                            case 0x03: value = Int(data) < global.count ? .string(global[Int(data)]) : .other(UInt8(dt), data)
                            case 0x01: value = .reference(data)
                            case 0x1C...0x1F: value = .color(dt == 0x1D || dt == 0x1F ? data | 0xFF00_0000 : data)
                            default: value = .other(UInt8(dt), data)
                            }
                            let id = pkgID << 24 | typeID << 16 | UInt32(idx)
                            table[id, default: []].append(Entry(density: density, language: lang, value: value))
                        }
                    }
                    p += ts
                }
            }
            o += size
        }
        if table.isEmpty { return nil }
    }

    public func entries(_ id: UInt32) -> [Entry] { table[id] ?? [] }

    /// Unisce la tabella di un APK «split» (es. split_config.xxhdpi.apk): stesse risorse, altre densità/lingue.
    public mutating func merge(_ other: ARSC) {
        for (k, v) in other.table { table[k, default: []] += v }
    }

    /// Valori finali (riferimenti seguiti, max 6 passi) con la loro configurazione.
    func flatten(_ id: UInt32, depth: Int = 0) -> [Entry] {
        guard depth < 6 else { return [] }
        return entries(id).flatMap { e -> [Entry] in
            if case .reference(let next) = e.value, next != 0, next != id {
                // il riferimento eredita la densità della voce di partenza se la destinazione è «predefinita»
                return flatten(next, depth: depth + 1).map { $0.density == 0 && e.density != 0 ? Entry(density: e.density, language: $0.language, value: $0.value) : $0 }
            }
            return [e]
        }
    }

    /// Il valore più adatto: per le immagini la densità più alta (bitmap prima dell'XML adattivo se `preferBitmap`),
    /// per i testi la lingua chiesta, poi quella predefinita.
    public func resolve(_ id: UInt32, language: String = "it", preferBitmap: Bool = false) -> Value? {
        func rank(_ e: Entry) -> Int {
            var r = 0
            if e.language == language { r += 1_000_000 } else if e.language.isEmpty { r += 500_000 }
            let d = e.density == 0xFFFF ? 0 : (e.density == 0 ? 160 : e.density)
            if preferBitmap, case .string(let s) = e.value, ApkResources.isBitmap(s) { r += 100_000 + (e.density == 0xFFFE ? 0 : d) }
            else { r += e.density == 0xFFFE ? 70_000 : d }
            return r
        }
        return flatten(id).max { rank($0) < rank($1) }?.value
    }
}
