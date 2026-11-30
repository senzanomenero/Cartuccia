import Foundation

/// Riepilogo di un salvataggio Pokémon letto dal file (nessuna immagine esiste nei salvataggi «di gioco»):
/// nome dell'allenatore, ore di gioco e, dove i dati sono affidabili, medaglie e squadra.
/// Verificato su salvataggi veri: Gen 3 (Verde Foglia, Smeraldo, Unbound/CFRU, FireRed),
/// Gen 4 HeartGold/SoulSilver, Gen 5 Bianco 2/Nero 2. Platino e Diamante/Perla NON sono verificati → non letti.
public enum PokemonSave {
    public struct Summary: Sendable, Hashable {
        public var generation: Int
        public var trainer: String
        public var hours: Int
        public var minutes: Int
        public var badges: Int?
        public var team: Int?
        public var playSeconds: Int { hours * 3600 + minutes * 60 }
        public var line: String {
            var p = ["\(trainer.isEmpty ? "?" : trainer)", "\(hours) h \(String(format: "%02d", minutes)) min"]
            if let badges { p.append("\(badges) \(badges == 1 ? L("medaglia") : L("medaglie"))") }
            if let team, team > 0 { p.append(L("squadra di \(team)")) }
            return p.joined(separator: " · ")
        }
    }

    /// Toglie la coda che DeSmuME aggiunge ai suoi .dsv («|<--Snip above here…»): resta il salvataggio grezzo.
    public static func rawSave(_ data: Data) -> Data {
        if let r = data.range(of: Data("|<--Snip above here".utf8)) { return data.subdata(in: data.startIndex..<r.lowerBound) }
        return data
    }

    /// `officialTitle`: il gioco è un titolo ufficiale (non una romhack): solo allora si leggono le medaglie Gen 3,
    /// che nelle romhack stanno altrove.
    public static func summary(_ data: Data, officialTitle: Bool = false) -> Summary? {
        let d = [UInt8](rawSave(data))
        if d.count >= 0x20000, d.count < 0x40000, let s = gen3(d, badges: officialTitle) { return s }
        if d.count >= 0x80000 {
            if let s = gen4HGSS(d) { return s }
            if let s = gen5(d) { return s }
        }
        return nil
    }

    // MARK: Gen 3

    static func u16(_ d: [UInt8], _ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
    static func u32(_ d: [UInt8], _ o: Int) -> UInt32 {
        UInt32(d[o]) | UInt32(d[o + 1]) << 8 | UInt32(d[o + 2]) << 16 | UInt32(d[o + 3]) << 24
    }

    static func text3(_ b: ArraySlice<UInt8>) -> String {
        var s = ""
        for c in b {
            if c == 0xFF { break }
            switch c {
            case 0xBB...0xD4: s.append(Character(UnicodeScalar(65 + Int(c) - 0xBB)!))
            case 0xD5...0xEE: s.append(Character(UnicodeScalar(97 + Int(c) - 0xD5)!))
            case 0xA1...0xAA: s.append(Character(UnicodeScalar(48 + Int(c) - 0xA1)!))
            case 0x00: s.append(" ")
            default: s.append("·")
            }
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    static func gen3(_ d: [UInt8], badges readBadges: Bool) -> Summary? {
        let signatures: Set<UInt32> = [0x0801_2025, 0x0112_1999]   // vanilla, CFRU (Unbound e altre romhack)
        var best: (index: UInt32, sections: [Int: Int])?
        for slot in [0, 0xE000] {
            var secs: [Int: Int] = [:]
            for i in 0..<14 {
                let o = slot + i * 0x1000
                guard o + 0x1000 <= d.count, signatures.contains(u32(d, o + 0xFF8)) else { continue }
                secs[u16(d, o + 0xFF4)] = o
            }
            guard let s0 = secs[0] else { continue }
            let idx = u32(d, s0 + 0xFFC)
            if best == nil || idx > best!.index { best = (idx, secs) }
        }
        guard let b = best, let s0 = b.sections[0] else { return nil }
        let name = text3(d[s0..<(s0 + 7)])
        let hours = u16(d, s0 + 0x0E), minutes = Int(d[s0 + 0x10]), seconds = Int(d[s0 + 0x11])
        guard !name.isEmpty, minutes < 60, seconds < 60, hours < 1000 else { return nil }
        let code = u32(d, s0 + 0xAC)
        let game = code == 0 ? "RS" : code == 1 ? "FRLG" : "E"
        var team: Int?
        if let s1 = b.sections[1] {
            let t = Int(u32(d, s1 + (game == "FRLG" ? 0x34 : 0x234)))
            if t <= 6 { team = t }
        }
        var badges: Int?
        if readBadges {
            let (flags, first) = game == "RS" ? (0x1220, 0x807) : game == "E" ? (0x1270, 0x867) : (0x0EE0, 0x820)
            var n = 0, ok = true
            for i in 0..<8 {
                let flag = first + i, off = flags + flag / 8
                guard let sec = b.sections[1 + off / 0xF80] else { ok = false; break }
                if d[sec + off % 0xF80] >> (flag % 8) & 1 == 1 { n += 1 }
            }
            if ok { badges = n }
        }
        return Summary(generation: 3, trainer: name, hours: hours, minutes: minutes, badges: badges, team: team)
    }

    // MARK: Gen 4 (solo HeartGold/SoulSilver, verificato)

    static func text4(_ d: [UInt8], _ o: Int, max n: Int = 8) -> String {
        var s = ""
        for i in 0..<n {
            let c = u16(d, o + 2 * i)
            if c == 0xFFFF { break }
            switch c {
            case 0x121...0x12A: s.append(Character(UnicodeScalar(48 + c - 0x121)!))
            case 0x12B...0x144: s.append(Character(UnicodeScalar(65 + c - 0x12B)!))
            case 0x145...0x15E: s.append(Character(UnicodeScalar(97 + c - 0x145)!))
            case 0x1DE: s.append(" ")
            default: return ""
            }
        }
        return s
    }

    static func gen4HGSS(_ d: [UInt8]) -> Summary? {
        let size = 0xF628
        var best: (count: UInt32, base: Int)?
        for base in [0, 0x40000] where base + size <= d.count {
            // piè di blocco: contatore dei salvataggi, dimensione, firma 0x20060623
            guard Int(u32(d, base + size - 0xC)) == size, u32(d, base + size - 0x8) == 0x2006_0623 else { continue }
            let count = u32(d, base + size - 0x10)
            if best == nil || count > best!.count { best = (count, base) }
        }
        guard let b = best else { return nil }
        let name = text4(d, b.base + 0x64)
        let hours = u16(d, b.base + 0x86), minutes = Int(d[b.base + 0x88])
        guard !name.isEmpty, minutes < 60 else { return nil }
        let badges = (d[b.base + 0x7E].nonzeroBitCount) + (d[b.base + 0x83].nonzeroBitCount)
        return Summary(generation: 4, trainer: name, hours: hours, minutes: minutes, badges: badges, team: nil)
    }

    // MARK: Gen 5 (Nero/Bianco, Nero 2/Bianco 2)

    static func gen5(_ d: [UInt8]) -> Summary? {
        let o = 0x19400
        guard o + 0x40 <= d.count else { return nil }
        var units: [UInt16] = []
        for i in 0..<8 {
            let c = UInt16(u16(d, o + 4 + 2 * i))
            if c == 0xFFFF { break }
            guard c >= 0x20, c < 0xD800 else { return nil }   // testo normale (in Gen 5 è Unicode)
            units.append(c)
        }
        let name = String(decoding: units, as: UTF16.self)
        let hours = u16(d, o + 0x24), minutes = Int(d[o + 0x26]), seconds = Int(d[o + 0x27])
        guard !name.isEmpty, minutes < 60, seconds < 60, hours < 1000 else { return nil }
        return Summary(generation: 5, trainer: name, hours: hours, minutes: minutes, badges: nil, team: nil)
    }
}
