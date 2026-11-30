import Foundation

/// Giochi a più dischi: riconosce "(Disc 1)", "(Disk 2 of 3)", "(CD1)", "(Disco 2)" e prepara le playlist .m3u.
public enum MultiDisc {
    public struct Playlist: Sendable, Hashable, Identifiable {
        public let name: String          // "Final Fantasy VII (Europe).m3u"
        public let discs: [String]       // nomi dei file dei dischi, in ordine
        public var id: String { name }
        /// Contenuto del file .m3u (una riga per disco; `prefix` = sottocartella, es. "Gioco/").
        public func text(prefix: String = "") -> String { discs.map { prefix + $0 }.joined(separator: "\n") + "\n" }
    }

    /// Estensioni che rappresentano un disco intero (le tracce .bin dei .cue no).
    static let discExtensions = ["chd", "cue", "gdi", "ccd", "pbp", "iso", "cso", "rvz", "mds", "img", "bin"]

    static let pattern = try! NSRegularExpression(
        pattern: #"\s*[\(\[](?:disc|disk|disco|cd)\s*([0-9]{1,2}|[a-d])(?:\s*(?:of|di)\s*[0-9]{1,2})?[\)\]]"#,
        options: [.caseInsensitive])

    /// (nome base senza tag del disco e senza estensione, numero del disco)
    public static func disc(of fileName: String) -> (base: String, number: Int)? {
        let stem = (fileName as NSString).deletingPathExtension
        let ns = stem as NSString
        guard let m = pattern.firstMatch(in: stem, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let token = ns.substring(with: m.range(at: 1)).lowercased()
        let n = Int(token) ?? (Int(token.unicodeScalars.first!.value) - 96)
        var base = ns.replacingCharacters(in: m.range, with: "")
        while base.contains("  ") { base = base.replacingOccurrences(of: "  ", with: " ") }
        return (base.trimmingCharacters(in: .whitespaces), n)
    }

    /// Playlist da creare per i file di una cartella (salta quelle che esistono già).
    public static func plan(files: [String]) -> [Playlist] {
        let existing = Set(files.filter { ($0 as NSString).pathExtension.lowercased() == "m3u" }.map { $0.lowercased() })
        var groups: [String: [(Int, String, Int)]] = [:]   // base → (disco, file, priorità estensione)
        for f in files {
            let ext = (f as NSString).pathExtension.lowercased()
            guard let rank = discExtensions.firstIndex(of: ext), let d = disc(of: f) else { continue }
            groups[d.base, default: []].append((d.number, f, rank))
        }
        var out: [Playlist] = []
        for (base, entries) in groups {
            // Per ogni disco il file migliore (es. il .cue invece del .bin).
            var best: [Int: (String, Int)] = [:]
            for (n, f, r) in entries where best[n] == nil || r < best[n]!.1 { best[n] = (f, r) }
            guard best.count >= 2 else { continue }
            let name = base + ".m3u"
            guard !existing.contains(name.lowercased()) else { continue }
            out.append(Playlist(name: name, discs: best.keys.sorted().map { best[$0]!.0 }))
        }
        return out.sorted { $0.name < $1.name }
    }
}
