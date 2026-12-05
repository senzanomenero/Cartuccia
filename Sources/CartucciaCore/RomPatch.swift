import Foundation

/// Patch delle ROM (traduzioni, hack) in Swift puro: IPS, UPS e BPS. La ROM originale non si tocca mai: il risultato è
/// un file nuovo. UPS e BPS contengono le impronte CRC32 della ROM di partenza e del risultato: se la ROM non è quella
/// giusta la patch si ferma (con le ROM SNES con l'intestazione da 512 byte si riprova senza). xdelta (.xdelta/.vcdiff)
/// si applica solo con lo strumento esterno `xdelta3`, se è sul Mac.
public enum RomPatch {
    public enum Format: String, Sendable { case ips, ups, bps, xdelta }

    public enum PatchError: Error, LocalizedError, Equatable {
        case unknownFormat
        case corrupt
        case sourceMismatch(expected: UInt32, actual: UInt32)
        case targetMismatch
        case needsTool
        public var errorDescription: String? {
            switch self {
            case .unknownFormat: return L("Formato di patch non riconosciuto (servono .ips, .ups, .bps o .xdelta).")
            case .corrupt: return L("La patch è rovinata o incompleta.")
            case .sourceMismatch(let e, let a):
                return L("Questa patch è per un'altra versione della ROM (CRC32 atteso \(String(format: "%08X", e)), questa è \(String(format: "%08X", a))).")
            case .targetMismatch: return L("Il risultato non coincide con quello previsto dalla patch: niente è stato salvato.")
            case .needsTool: return L("Per le patch xdelta serve lo strumento xdelta3 (brew install xdelta).")
            }
        }
    }

    public static let extensions = ["ips", "ups", "bps", "xdelta", "vcdiff"]

    public static func format(of patch: Data, fileExtension: String = "") -> Format? {
        if patch.starts(with: Array("PATCH".utf8)) { return .ips }
        if patch.starts(with: Array("UPS1".utf8)) { return .ups }
        if patch.starts(with: Array("BPS1".utf8)) { return .bps }
        if patch.starts(with: [0xD6, 0xC3, 0xC4]) || ["xdelta", "vcdiff"].contains(fileExtension.lowercased()) { return .xdelta }
        return nil
    }

    /// Applica la patch. Per xdelta lancia `.needsTool` (vedi `xdeltaArguments`).
    public static func apply(_ patch: Data, to rom: Data, fileExtension: String = "") throws -> Data {
        switch format(of: patch, fileExtension: fileExtension) {
        case .ips?: return try applyIPS(patch, rom)
        case .ups?: return try withHeaderRetry(rom) { try applyUPS(patch, $0) }
        case .bps?: return try withHeaderRetry(rom) { try applyBPS(patch, $0) }
        case .xdelta?: throw PatchError.needsTool
        case nil: throw PatchError.unknownFormat
        }
    }

    /// ROM SNES con l'intestazione da 512 byte dei vecchi copiatori: se la CRC non torna si riprova senza.
    static func withHeaderRetry(_ rom: Data, _ f: (Data) throws -> Data) throws -> Data {
        do { return try f(rom) }
        catch PatchError.sourceMismatch(let e, let a) {
            guard rom.count % 1024 == 512 else { throw PatchError.sourceMismatch(expected: e, actual: a) }
            return try f(rom.subdata(in: 512..<rom.count))
        }
    }

    // MARK: IPS

    static func applyIPS(_ p: Data, _ rom: Data) throws -> Data {
        let b = [UInt8](p)
        var out = [UInt8](rom)
        var i = 5
        func need(_ n: Int) throws { guard i + n <= b.count else { throw PatchError.corrupt } }
        while true {
            try need(3)
            if b[i] == 0x45, b[i + 1] == 0x4F, b[i + 2] == 0x46 {      // «EOF»
                i += 3
                if i + 3 <= b.count {                                  // estensione: lunghezza finale
                    let len = Int(b[i]) << 16 | Int(b[i + 1]) << 8 | Int(b[i + 2])
                    if len < out.count { out.removeSubrange(len...) }
                }
                return Data(out)
            }
            let off = Int(b[i]) << 16 | Int(b[i + 1]) << 8 | Int(b[i + 2]); i += 3
            try need(2)
            let size = Int(b[i]) << 8 | Int(b[i + 1]); i += 2
            if size == 0 {                                             // RLE
                try need(3)
                let n = Int(b[i]) << 8 | Int(b[i + 1]), v = b[i + 2]; i += 3
                if out.count < off + n { out += [UInt8](repeating: 0, count: off + n - out.count) }
                for k in 0..<n { out[off + k] = v }
            } else {
                try need(size)
                if out.count < off + size { out += [UInt8](repeating: 0, count: off + size - out.count) }
                out.replaceSubrange(off..<off + size, with: b[i..<i + size])
                i += size
            }
        }
    }

    // MARK: numeri a lunghezza variabile (UPS/BPS)

    static func varint(_ b: [UInt8], _ i: inout Int) throws -> Int {
        var data = 0, shift = 1
        while true {
            guard i < b.count else { throw PatchError.corrupt }
            let x = Int(b[i]); i += 1
            data += (x & 0x7F) * shift
            if x & 0x80 != 0 { break }
            shift <<= 7
            data += shift
            guard shift < 1 << 56 else { throw PatchError.corrupt }
        }
        return data
    }

    static func footer(_ b: [UInt8]) throws -> (source: UInt32, target: UInt32, patch: UInt32) {
        guard b.count >= 12 + 4 else { throw PatchError.corrupt }
        func u32(_ at: Int) -> UInt32 { UInt32(b[at]) | UInt32(b[at + 1]) << 8 | UInt32(b[at + 2]) << 16 | UInt32(b[at + 3]) << 24 }
        let n = b.count
        guard CRC32.checksum(b[0..<(n - 4)]) == u32(n - 4) else { throw PatchError.corrupt }
        return (u32(n - 12), u32(n - 8), u32(n - 4))
    }

    // MARK: UPS

    static func applyUPS(_ p: Data, _ rom: Data) throws -> Data {
        let b = [UInt8](p)
        let f = try footer(b)
        let src = [UInt8](rom)
        let crc = CRC32.checksum(src[...])
        guard crc == f.source else { throw PatchError.sourceMismatch(expected: f.source, actual: crc) }
        var i = 4
        let inSize = try varint(b, &i), outSize = try varint(b, &i)
        guard inSize == src.count, outSize < 1 << 31 else { throw PatchError.sourceMismatch(expected: f.source, actual: crc) }
        var out = [UInt8](repeating: 0, count: outSize)
        for k in 0..<min(src.count, outSize) { out[k] = src[k] }
        var pos = 0
        let end = b.count - 12
        while i < end {
            pos += try varint(b, &i)
            while true {
                guard i < end else { throw PatchError.corrupt }
                let x = b[i]; i += 1
                if x == 0 { pos += 1; break }
                if pos < outSize { out[pos] = (pos < src.count ? src[pos] : 0) ^ x }
                pos += 1
            }
        }
        guard CRC32.checksum(out[...]) == f.target else { throw PatchError.targetMismatch }
        return Data(out)
    }

    // MARK: BPS

    static func applyBPS(_ p: Data, _ rom: Data) throws -> Data {
        let b = [UInt8](p)
        let f = try footer(b)
        let src = [UInt8](rom)
        let crc = CRC32.checksum(src[...])
        guard crc == f.source else { throw PatchError.sourceMismatch(expected: f.source, actual: crc) }
        var i = 4
        let srcSize = try varint(b, &i), outSize = try varint(b, &i), meta = try varint(b, &i)
        guard srcSize == src.count, outSize < 1 << 31, i + meta <= b.count - 12 else { throw PatchError.corrupt }
        i += meta
        var out = [UInt8](repeating: 0, count: outSize)
        var outPos = 0, srcRel = 0, outRel = 0
        let end = b.count - 12
        while i < end {
            let data = try varint(b, &i)
            let cmd = data & 3, len = (data >> 2) + 1
            guard outPos + len <= outSize else { throw PatchError.corrupt }
            switch cmd {
            case 0:     // SourceRead
                guard outPos + len <= src.count else { throw PatchError.corrupt }
                for k in 0..<len { out[outPos + k] = src[outPos + k] }
                outPos += len
            case 1:     // TargetRead
                guard i + len <= end else { throw PatchError.corrupt }
                for k in 0..<len { out[outPos + k] = b[i + k] }
                i += len; outPos += len
            case 2:     // SourceCopy
                let d = try varint(b, &i)
                srcRel += (d & 1 != 0 ? -1 : 1) * (d >> 1)
                guard srcRel >= 0, srcRel + len <= src.count else { throw PatchError.corrupt }
                for k in 0..<len { out[outPos + k] = src[srcRel + k] }
                srcRel += len; outPos += len
            default:    // TargetCopy (può sovrapporsi: byte per byte)
                let d = try varint(b, &i)
                outRel += (d & 1 != 0 ? -1 : 1) * (d >> 1)
                guard outRel >= 0, outRel < outPos else { throw PatchError.corrupt }
                for _ in 0..<len { out[outPos] = out[outRel]; outPos += 1; outRel += 1 }
            }
        }
        guard outPos == outSize, CRC32.checksum(out[...]) == f.target else { throw PatchError.targetMismatch }
        return Data(out)
    }

    // MARK: verifica prima di applicare

    /// Esito della verifica istantanea ROM + patch (nessun file scritto).
    public enum Check: Equatable, Sendable {
        /// Compatibile. `detail` spiega come è stato verificato (CRC32, struttura…).
        case compatible(format: Format, detail: String)
        case incompatible(String)
        case needsTool
    }

    public static let patchExtensions: Set<String> = ["ips", "ups", "bps", "xdelta", "vcdiff"]
    public static func isPatchFile(_ name: String) -> Bool {
        patchExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// Verifica la compatibilità: UPS/BPS confrontano il CRC32 della ROM con quello scritto nella patch (anche senza
    /// l'intestazione SNES da 512 byte), IPS controlla intestazione e record (e che la ROM non sia vuota), xdelta solo
    /// che lo strumento ci sia (il confronto lo fa xdelta3 applicandola).
    public static func check(_ patch: Data, rom: Data, fileExtension: String = "", hasXdelta: Bool) -> Check {
        switch format(of: patch, fileExtension: fileExtension) {
        case nil:
            return .incompatible(PatchError.unknownFormat.errorDescription ?? "")
        case .xdelta?:
            return hasXdelta ? .compatible(format: .xdelta, detail: L("xdelta3 verificherà la ROM applicando la patch"))
                             : .needsTool
        case .ips?:
            guard !rom.isEmpty else { return .incompatible(L("La ROM è vuota.")) }
            do { _ = try applyIPS(patch, rom) }
            catch { return .incompatible((error as? PatchError)?.errorDescription ?? "") }
            return .compatible(format: .ips, detail: L("Intestazione IPS valida (le IPS non contengono CRC32: verifica che la ROM sia la versione giusta)"))
        case .ups?, .bps?:
            let b = [UInt8](patch)
            let f: (source: UInt32, target: UInt32, patch: UInt32)
            do { f = try footer(b) } catch { return .incompatible(PatchError.corrupt.errorDescription ?? "") }
            let fmt = format(of: patch, fileExtension: fileExtension)!
            let crc = CRC32.checksum(rom)
            if crc == f.source {
                return .compatible(format: fmt, detail: L("CRC32 della ROM corretto (\(hex(crc)))"))
            }
            if rom.count % 1024 == 512, CRC32.checksum([UInt8](rom)[512...]) == f.source {
                return .compatible(format: fmt, detail: L("CRC32 corretto senza l'intestazione da 512 byte (\(hex(f.source)))"))
            }
            return .incompatible(PatchError.sourceMismatch(expected: f.source, actual: crc).errorDescription ?? "")
        }
    }

    static func hex(_ v: UInt32) -> String { String(format: "%08X", v) }

    // MARK: xdelta e nomi

    /// Argomenti di `xdelta3` per decodificare (`-d`), con la ROM originale come sorgente (`-s`).
    public static func xdeltaArguments(patch: String, rom: String, output: String) -> [String] {
        ["-d", "-f", "-s", rom, patch, output]
    }
    public static let xdeltaNames = ["xdelta3", "xdelta"]

    /// Nome del file patchato: quello della patch con l'estensione della ROM («Radical Red.ups» + «.gba»).
    public static func outputName(rom: String, patch: String) -> String {
        let ext = (rom as NSString).pathExtension
        var base = (patch as NSString).deletingPathExtension
        if base == (rom as NSString).deletingPathExtension { base += " (patched)" }
        return ext.isEmpty ? base : base + "." + ext
    }
}

/// CRC32 (IEEE, quello di zip/UPS/BPS).
public enum CRC32 {
    static let table: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    public static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in bytes { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }

    public static func checksum(_ data: Data) -> UInt32 { checksum([UInt8](data)[...]) }
}
