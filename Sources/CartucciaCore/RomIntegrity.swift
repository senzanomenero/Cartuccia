import Foundation
import ADBKit

/// Controllo d'integrità delle ROM (sola lettura): dai primi 64 KB del file (e dalla coda per gli zip) si
/// verifica che l'intestazione del formato sia giusta e che il file non sia troncato (trasferimento interrotto, copia
/// rovinata). Niente database esterni: solo le regole dei formati.
public enum RomIntegrity {
    public enum Verdict: Equatable, Sendable {
        case ok(String)
        case broken(String)       // sicuramente rovinato o incompleto
        case unknown(String)      // formato che non sappiamo controllare
    }

    /// Byte da leggere in testa (copre anche il descrittore ISO a 0x8000).
    public static let headLength = 65_536
    /// Byte da leggere in coda (fine dell'indice degli zip).
    public static let tailLength = 66_000

    public static func needsTail(_ ext: String) -> Bool { ["zip"].contains(ext.lowercased()) }

    public static func check(ext: String, head: Data, tail: Data? = nil, fileSize: Int64) -> Verdict {
        let h = [UInt8](head)
        if fileSize == 0 { return .broken(L("file vuoto")) }
        switch ext.lowercased() {
        case "gba": return gba(h, fileSize)
        case "nds", "dsi": return nds(h, fileSize)
        case "3ds", "cci": return ncsd(h, fileSize)
        case "nsp", "nsz": return pfs0(h, fileSize)
        case "xci", "xcz": return xci(h)
        case "iso": return iso(h, fileSize)
        case "chd": return h.count >= 8 && Array(h[0..<8]) == Array("MComprHD".utf8) ? .ok(L("intestazione CHD corretta")) : .broken(L("non è un CHD valido"))
        case "zip": return zip([UInt8](tail ?? head))      // zip piccoli: la testa è già tutto il file
        case "gb", "gbc": return gb(h)
        default: return .unknown(L("formato .\(ext) non controllabile"))
        }
    }

    static func u32(_ b: [UInt8], _ o: Int) -> UInt64 {
        guard o + 4 <= b.count else { return 0 }
        return UInt64(b[o]) | UInt64(b[o + 1]) << 8 | UInt64(b[o + 2]) << 16 | UInt64(b[o + 3]) << 24
    }
    static func u64(_ b: [UInt8], _ o: Int) -> UInt64 { u32(b, o) | u32(b, o + 4) << 32 }
    static func ascii(_ b: [UInt8], _ o: Int, _ n: Int) -> String {
        guard o + n <= b.count else { return "" }
        return String(decoding: b[o..<(o + n)], as: UTF8.self)
    }

    /// GBA: byte fisso 0x96 a 0xB2 e somma di controllo dell'intestazione a 0xBD.
    static func gba(_ h: [UInt8], _ size: Int64) -> Verdict {
        guard h.count >= 0xC0 else { return .broken(L("file troppo corto")) }
        guard h[0xB2] == 0x96 else { return .broken(L("intestazione GBA non valida")) }
        var sum = 0
        for i in 0xA0...0xBC { sum -= Int(h[i]) }
        let chk = UInt8(truncatingIfNeeded: sum - 0x19)
        guard chk == h[0xBD] else { return .broken(L("somma di controllo dell'intestazione sbagliata")) }
        return size > 32 * 1_048_576 ? .broken(L("più grande di 32 MB: non è una ROM GBA")) : .ok(L("intestazione e somma di controllo corrette"))
    }

    /// Game Boy: somma di controllo dell'intestazione a 0x14D.
    static func gb(_ h: [UInt8]) -> Verdict {
        guard h.count >= 0x150 else { return .broken(L("file troppo corto")) }
        var x: UInt8 = 0
        for i in 0x134...0x14C { x = x &- h[i] &- 1 }
        return x == h[0x14D] ? .ok(L("somma di controllo dell'intestazione corretta")) : .broken(L("somma di controllo dell'intestazione sbagliata"))
    }

    /// NDS: CRC16 dell'intestazione (0x000…0x15D) a 0x15E e dimensione usata della ROM (0x80) entro il file.
    static func nds(_ h: [UInt8], _ size: Int64) -> Verdict {
        guard h.count >= 0x160 else { return .broken(L("file troppo corto")) }
        let crc = crc16(Array(h[0..<0x15E]))
        let stored = UInt16(h[0x15E]) | UInt16(h[0x15F]) << 8
        guard crc == stored else { return .broken(L("intestazione NDS rovinata (CRC sbagliato)")) }
        let used = u32(h, 0x80)
        if used > UInt64(size) { return .broken(L("file troncato: mancano \(Self.mb(Int64(used) - size))")) }
        return .ok(L("intestazione corretta, file completo"))
    }

    /// CRC-16 (polinomio 0xA001, iniziale 0xFFFF) usato dal formato NDS.
    public static func crc16(_ d: [UInt8]) -> UInt16 {
        var c: UInt16 = 0xFFFF
        for b in d {
            c ^= UInt16(b)
            for _ in 0..<8 { c = (c & 1) != 0 ? (c >> 1) ^ 0xA001 : c >> 1 }
        }
        return c
    }

    /// 3DS (NCSD): «NCSD» a 0x100; le partizioni devono finire dentro il file (le ROM «trimmed» restano valide).
    static func ncsd(_ h: [UInt8], _ size: Int64) -> Verdict {
        guard ascii(h, 0x100, 4) == "NCSD" else { return .broken(L("intestazione 3DS (NCSD) mancante")) }
        var end: UInt64 = 0
        for i in 0..<8 {
            let off = u32(h, 0x120 + i * 8), len = u32(h, 0x124 + i * 8)
            if len > 0 { end = max(end, (off + len) * 0x200) }
        }
        if end > UInt64(size) { return .broken(L("file troncato: mancano \(Self.mb(Int64(end) - size))")) }
        return .ok(L("intestazione corretta, partizioni complete"))
    }

    /// NSP/NSZ (PFS0): la fine dell'ultimo file interno deve stare dentro il file.
    static func pfs0(_ h: [UInt8], _ size: Int64) -> Verdict {
        guard ascii(h, 0, 4) == "PFS0" else { return .broken(L("intestazione NSP (PFS0) mancante")) }
        let n = Int(u32(h, 4)), strtab = Int(u32(h, 8))
        guard n > 0, n < 1000 else { return .broken(L("indice dell'NSP non valido")) }
        let entries = 0x10, dataStart = UInt64(entries + n * 24 + strtab)
        guard entries + n * 24 <= h.count else { return .unknown(L("indice troppo lungo da leggere")) }
        var end: UInt64 = 0
        for i in 0..<n {
            let off = u64(h, entries + i * 24), len = u64(h, entries + i * 24 + 8)
            end = max(end, dataStart + off + len)
        }
        if end > UInt64(size) { return .broken(L("file troncato: mancano \(Self.mb(Int64(end) - size))")) }
        return .ok(L("indice corretto, file completo"))
    }

    /// XCI: «HEAD» a 0x100 (le cartucce «trimmed» sono più corte: non si giudica la dimensione).
    static func xci(_ h: [UInt8]) -> Verdict {
        ascii(h, 0x100, 4) == "HEAD" ? .ok(L("intestazione XCI corretta")) : .broken(L("intestazione XCI mancante"))
    }

    /// ISO (PS2/PSP/GameCube…): descrittore ISO 9660 a 0x8000 («CD001») e dimensione del volume entro il file.
    static func iso(_ h: [UInt8], _ size: Int64) -> Verdict {
        guard ascii(h, 0x8001, 5) == "CD001" else {
            // GameCube/Wii non sono ISO 9660: magia del disco Nintendo
            if u32(h, 0x1C) == 0x3D9F33C2 || u32(h, 0x18) == 0xA39E1C5D { return .ok(L("immagine Nintendo (GameCube/Wii)")) }
            return .unknown(L("non è un'immagine ISO 9660"))
        }
        let blocks = u32(h, 0x8050)
        let need = blocks * 2048
        if need > UInt64(size) { return .broken(L("file troncato: mancano \(Self.mb(Int64(need) - size))")) }
        return .ok(L("descrittore del disco corretto, immagine completa"))
    }

    /// ZIP: la fine dell'indice centrale («PK\u{5}\u{6}») deve esserci nella coda del file.
    static func zip(_ t: [UInt8]) -> Verdict {
        guard t.count >= 22 else { return .unknown(L("coda dello zip non letta")) }
        for i in stride(from: t.count - 22, through: 0, by: -1) where t[i] == 0x50 && t[i + 1] == 0x4B && t[i + 2] == 5 && t[i + 3] == 6 {
            return .ok(L("indice dello zip presente"))
        }
        return .broken(L("zip incompleto: manca la fine dell'indice"))
    }

    /// Comando per il Thor: testa (e coda per gli zip) in base64, separate da una riga «--CODA--». Solo lettura.
    public static func readCommand(path: String, size: Int64, ext: String) -> String {
        let q = AndroidShell.quote(path)
        var cmd = "dd if=\(q) bs=\(headLength) count=1 2>/dev/null | base64"
        if needsTail(ext), size > Int64(tailLength) {
            let skip = (size - Int64(tailLength))
            cmd += "; echo --CODA--; dd if=\(q) bs=1000 skip=\(skip / 1000) 2>/dev/null | base64"
        }
        return "{ " + cmd + "; } ; true"
    }

    /// Divide l'uscita di `readCommand` in testa e coda.
    public static func parseRead(_ out: String) -> (head: Data, tail: Data?) {
        let parts = out.components(separatedBy: "--CODA--")
        func dec(_ s: String) -> Data { Data(base64Encoded: s.components(separatedBy: .whitespacesAndNewlines).joined()) ?? Data() }
        return (dec(parts[0]), parts.count > 1 ? dec(parts[1]) : nil)
    }

    static func mb(_ bytes: Int64) -> String {
        let m = Double(bytes) / 1_048_576
        return m >= 1024 ? String(format: "%.2f GB", m / 1024) : String(format: "%.1f MB", m)
    }
}
