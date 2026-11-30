import Foundation

/// Lettura dell'inizio delle immagini disco per capire la console.
enum DiscImage {
    static func read(_ h: FileHandle, _ offset: UInt64, _ count: Int) -> [UInt8] {
        do {
            try h.seek(toOffset: offset)
            return [UInt8](try h.read(upToCount: count) ?? Data())
        } catch {
            return []
        }
    }

    static func be32(_ b: [UInt8], _ o: Int) -> UInt32 {
        guard o >= 0, o + 4 <= b.count else { return 0 }
        var v: UInt32 = 0
        for i in 0..<4 { v = (v << 8) | UInt32(b[o + i]) }
        return v
    }

    static func le32(_ b: [UInt8], _ o: Int) -> UInt32 {
        guard o >= 0, o + 4 <= b.count else { return 0 }
        var v: UInt32 = 0
        for i in (0..<4).reversed() { v = (v << 8) | UInt32(b[o + i]) }
        return v
    }

    static func be64(_ b: [UInt8], _ o: Int) -> UInt64 {
        guard o >= 0, o + 8 <= b.count else { return 0 }
        var v: UInt64 = 0
        for i in 0..<8 { v = (v << 8) | UInt64(b[o + i]) }
        return v
    }

    static func contains(_ b: [UInt8], _ s: [UInt8]) -> Bool {
        guard !s.isEmpty, s.count <= b.count else { return false }
        let limit = b.count - s.count
        var i = 0
        while i <= limit {
            if b[i] == s[0] {
                var ok = true
                var j = 1
                while j < s.count {
                    if b[i + j] != s[j] { ok = false; break }
                    j += 1
                }
                if ok { return true }
            }
            i += 1
        }
        return false
    }

    /// Prova a capire la console leggendo l'inizio del file (iso, bin, rvz…). Restituisce l'id della console.
    static func detect(_ url: URL, size: Int64) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let head = read(h, 0, 0x10000)
        if head.isEmpty { return nil }
        let start = Array(head.prefix(0x1000))

        // Magic GameCube/Wii: nei primi 4 KB (così vale anche per RVZ/WIA che conservano l'header).
        if contains(start, [0x5D, 0x1C, 0x9E, 0xA3]) { return "wii" }
        if contains(start, [0xC2, 0x33, 0x9F, 0x3D]) { return "gc" }

        func text(_ s: String) -> Bool { contains(head, Array(s.utf8)) }
        if text("SEGA 32X") { return "sega32x" }
        if text("SEGAKATANA") { return "dreamcast" }
        if text("SEGASATURN") { return "saturn" }
        if text("SEGADISCSYSTEM") { return "segacd" }
        if head.count > 0x110 {
            let t = String(decoding: head[0x100..<0x110], as: UTF8.self)
            if t.hasPrefix("SEGA") { return "megadrive" }
        }
        if contains(Array(head.prefix(64)), [0x01, 0x5A, 0x5A, 0x5A, 0x5A, 0x5A, 0x01]) { return "3do" }

        if let iso = ISO9660(h) {
            if let cnf = iso.file("SYSTEM.CNF") {
                let t = String(decoding: cnf, as: UTF8.self).uppercased()
                if t.contains("BOOT2") { return "ps2" }
                if t.contains("BOOT") { return "psx" }
            }
            if iso.has("PSP_GAME") || iso.has("UMD_DATA.BIN") { return "psp" }
        }
        if text("PSP GAME") { return "psp" }
        if text("PLAYSTATION") { return size > 1_000_000_000 ? "ps2" : "psx" }
        return nil
    }
}

/// Lettore minimale ISO9660 (iso da 2048 byte/settore e bin raw da 2352 con offset 24 o 16).
public struct ISO9660 {
    let readAt: (UInt64, Int) -> [UInt8]
    let sectorSize: UInt64
    let offset: UInt64
    var root: [UInt8] = []

    init?(_ h: FileHandle) {
        self.init(reader: { DiscImage.read(h, $0, $1) })
    }

    /// Lettore generico (offset, byte) → dati: anche per immagini sul Thor lette a pezzi.
    public init?(reader: @escaping (UInt64, Int) -> [UInt8]) {
        self.readAt = reader
        let h = reader
        let formats: [(UInt64, UInt64)] = [(2048, 0), (2352, 24), (2352, 16)]
        var found: (UInt64, UInt64)? = nil
        for f in formats {
            let b = h(16 * f.0 + f.1, 6)
            if b.count == 6, b[1] == 0x43, b[2] == 0x44, b[3] == 0x30, b[4] == 0x30, b[5] == 0x31 { // "CD001"
                found = f
                break
            }
        }
        guard let t = found else { return nil }
        sectorSize = t.0
        offset = t.1
        let pvd = sector(16)
        guard pvd.count >= 190 else { return nil }
        let lba = DiscImage.le32(pvd, 158)
        let len = DiscImage.le32(pvd, 166)
        root = extent(lba: UInt64(lba), length: Int(min(len, 65536)))
    }

    func sector(_ lba: UInt64) -> [UInt8] {
        readAt(lba * sectorSize + offset, 2048)
    }

    func extent(lba: UInt64, length: Int) -> [UInt8] {
        var out: [UInt8] = []
        var i: UInt64 = 0
        while out.count < length {
            let s = sector(lba + i)
            if s.isEmpty { break }
            out += s
            i += 1
        }
        return Array(out.prefix(length))
    }

    func entry(_ name: String) -> (lba: UInt32, len: UInt32)? {
        let r = root
        var i = 0
        while i < r.count {
            let l = Int(r[i])
            if l == 0 {
                i = (i / 2048 + 1) * 2048
                continue
            }
            guard i + 33 <= r.count else { break }
            let nl = Int(r[i + 32])
            guard i + 33 + nl <= r.count else { break }
            var n = String(decoding: r[(i + 33)..<(i + 33 + nl)], as: UTF8.self).uppercased()
            if let sc = n.firstIndex(of: ";") { n = String(n[..<sc]) }
            if n == name { return (DiscImage.le32(r, i + 2), DiscImage.le32(r, i + 10)) }
            i += l
        }
        return nil
    }

    public func file(_ name: String) -> [UInt8]? {
        guard let v = entry(name) else { return nil }
        return extent(lba: UInt64(v.lba), length: Int(min(v.len, 4096)))
    }

    func has(_ name: String) -> Bool { entry(name) != nil }
}


/// Seriale dei giochi PlayStation dal SYSTEM.CNF ("BOOT2 = cdrom0:\\SLES_525.41;1" → "SLES-52541").
public enum PlayStationSerial {
    public static func from(systemCnf: String) -> String? {
        for line in systemCnf.split(whereSeparator: \.isNewline) where line.uppercased().contains("BOOT") {
            guard let r = line.range(of: #"[A-Z]{4}_[0-9]{3}\.[0-9]{2}"#, options: .regularExpression) else { continue }
            let raw = line[r].replacingOccurrences(of: ".", with: "")
            return raw.replacingOccurrences(of: "_", with: "-")
        }
        return nil
    }
}
