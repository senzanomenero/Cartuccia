import Foundation

/// Gioco base, aggiornamento o contenuto aggiuntivo.
public enum ContentKind: String, Sendable, CaseIterable {
    case game, update, dlc

    public var label: String {
        switch self {
        case .game: return L("Gioco")
        case .update: return L("Aggiornamento")
        case .dlc: return "DLC"
        }
    }
}

public enum GameNames {
    /// ID del titolo Switch/3DS tra parentesi quadre, es. [0100152000022800].
    public static func titleID(in name: String) -> String? {
        var i = name.startIndex
        while let open = name[i...].firstIndex(of: "[") {
            let start = name.index(after: open)
            if let close = name[start...].firstIndex(of: "]") {
                let s = String(name[start..<close])
                if s.count == 16, s.allSatisfy(\.isHexDigit) { return s.uppercased() }
                // Alcuni file perdono lo zero iniziale: "[100ABF008968800]" = 0100ABF008968800.
                if s.count == 15, s.hasPrefix("1"), s.allSatisfy(\.isHexDigit) { return "0" + s.uppercased() }
                i = close
            } else { break }
        }
        return nil
    }

    /// Tipo di contenuto: dall'ID del titolo (Switch: …000 gioco, …800 update, altro DLC), altrimenti dalle parole del nome.
    public static func kind(of fileName: String) -> ContentKind {
        if let tid = titleID(in: fileName) {
            let low = tid.suffix(3)
            if low == "000" { return .game }
            if low == "800" { return .update }
            return .dlc
        }
        let n = " " + fileName.lowercased()
            .replacingOccurrences(of: "[", with: " ").replacingOccurrences(of: "]", with: " ")
            .replacingOccurrences(of: "(", with: " ").replacingOccurrences(of: ")", with: " ")
            .replacingOccurrences(of: "_", with: " ") + " "
        if n.contains(" dlc") || n.contains("add-on") || n.contains(" addon ") { return .dlc }
        if n.contains(" update ") || n.contains(" upd ") || n.contains(" patch ") { return .update }
        // Switch senza ID titolo: la versione «v786432» (multipli di 65536, il gioco base è v0) indica un update.
        if switchVersion(in: fileName).map({ $0 >= 65536 }) == true { return .update }
        return .game
    }

    /// Numero di versione Switch nel nome («v786432», «[v131072]»), solo per i file Switch e solo cifre.
    public static func switchVersion(in fileName: String) -> Int? {
        let ext = (fileName as NSString).pathExtension.lowercased()
        guard ["nsp", "nsz", "xci", "xcz"].contains(ext) else { return nil }
        let base = (fileName as NSString).deletingPathExtension
        guard let r = base.range(of: #"(?:^|[\s\[\(_-])[vV](\d{1,10})(?=$|[\s\]\)_-])"#, options: .regularExpression) else { return nil }
        let digits = base[r].drop { !$0.isNumber }
        return Int(digits)
    }

    /// ID del gioco base a cui appartiene un update/DLC Switch (per raggrupparli).
    public static func baseTitleID(of tid: String) -> String? {
        guard let v = UInt64(tid, radix: 16) else { return nil }
        let low = v & 0xFFF
        var base = v & ~UInt64(0xFFF)
        if low != 0 && low != 0x800 { base ^= 0x1000 }   // DLC: bit 12 invertito rispetto al gioco
        return String(format: "%016llX", base)
    }

    // MARK: nome pulito

    /// Nome semplice (regole in `CleanName`). Update e DLC ricevono " (Update)" / " (DLC …)". L'estensione resta quella originale.
    public static func cleanName(_ fileName: String) -> String {
        cleanLock.lock()
        defer { cleanLock.unlock() }
        if let c = cleanCache[fileName] { return c }
        let n = CleanName(fileName).fileName
        if cleanCache.count > 20_000 { cleanCache = [:] }
        cleanCache[fileName] = n
        return n
    }
    /// I nomi si mostrano a ogni ridisegno: ognuno si calcola una volta.
    nonisolated(unsafe) private static var cleanCache: [String: String] = [:]
    private static let cleanLock = NSLock()

    /// Versione tra parentesi quadre, es. [v1507328] → "v1507328" (per distinguere nomi uguali).
    public static func version(in name: String) -> String? {
        guard let r = name.range(of: #"\[v\d+\]"#, options: .regularExpression) else { return nil }
        return String(name[r].dropFirst().dropLast())
    }
}
