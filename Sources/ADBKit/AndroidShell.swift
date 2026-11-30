import Foundation

/// UNICO punto in cui si preparano testi per la shell di Android. `adb shell` accetta solo una riga di testo: ogni valore
/// che non sia scritto nel codice (percorsi, nomi, pacchetti) passa da `quote`, e gli elenchi usano indici al posto dei nomi.
public enum AndroidShell {
    /// Un argomento letterale: tra apici singoli la shell non interpreta nulla (`$`, `` ` ``, `;`, `"`, `\`, a capo).
    public static func quote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Filtro per `find`: salta i nomi con un a capo. Gli elenchi sono letti riga per riga e un nome così potrebbe farsi
    /// passare per un altro file.
    public static let skipNewlines = "! -path '*\n*'"

    /// Nome di pacchetto Android valido: almeno due parti, ognuna inizia con una lettera e continua con lettere ASCII,
    /// cifre o `_`. I pacchetti letti da un APK non installato sono scritti da chiunque: si controllano sempre.
    public static func isValidPackage(_ p: String) -> Bool {
        guard p.utf8.count <= 255 else { return false }
        let parts = p.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts.allSatisfy { part in
            guard let f = part.utf8.first, isLetter(f) else { return false }
            return part.utf8.allSatisfy { isLetter($0) || (48...57).contains($0) || $0 == 95 }
        }
    }
    private static func isLetter(_ b: UInt8) -> Bool { (65...90).contains(b) || (97...122).contains(b) }

    /// Il protocollo adb scrive la lunghezza in 4 cifre esadecimali.
    public static let maxRequestBytes = 0xFFFF

    /// Unisce tanti comandi in pochi invii, ognuno ben sotto il limite. L'ordine resta quello dato.
    public static func batches(_ commands: [String], maxBytes: Int = 48_000, maxCount: Int = 100) -> [String] {
        var out: [String] = [], cur: [String] = [], bytes = 0
        func flush() { if !cur.isEmpty { out.append(cur.joined(separator: "; ") + "; exit 0"); cur = []; bytes = 0 } }
        for c in commands {
            let n = c.utf8.count + 2
            if bytes + n > maxBytes || cur.count >= maxCount { flush() }
            cur.append(c); bytes += n
        }
        flush()
        return out
    }
}
