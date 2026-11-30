import Foundation

/// Cartelle ROM NON nella struttura di ES-DE: una cartella senza `systeminfo.txt` (es. «Game Boy Advance»,
/// «PS1», «Giochi DS») viene LETTA come console senza spostare né rinominare nulla sul Thor (i frontend e i permessi
/// degli emulatori conoscono le cartelle per percorso). Ordine: nome = id di ES-DE → nome completo di ES-DE (anche senza
/// la marca) → alias delle regole e alias comuni → voto delle estensioni dei file (solo estensioni di UNA console).
public enum FolderSystems {

    /// Una console del catalogo di ES-DE (`es_systems.xml`).
    public struct Info: Sendable, Equatable {
        public var id: String
        public var fullName: String
        public var extensions: [String]     // minuscole, senza punto, senza doppioni
        public init(id: String, fullName: String, extensions: [String]) {
            self.id = id; self.fullName = fullName
            var seen = Set<String>()
            self.extensions = extensions.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
        }
    }

    /// Marche tolte dal nome completo («Nintendo Game Boy Advance» → «Game Boy Advance»).
    static let makers = ["nintendo", "sony", "sega", "microsoft", "nec", "snk", "atari", "bandai", "commodore", "philips",
                         "panasonic", "coleco", "mattel", "magnavox", "sharp", "fujitsu", "msx", "amstrad", "sinclair"]

    /// Nomi comuni che non stanno nelle regole (normalizzati → id di ES-DE).
    static let common: [String: String] = [
        "ps1": "psx", "psone": "psx", "playstation": "psx", "playstation1": "psx", "ps2": "ps2", "playstation2": "ps2",
        "ps3": "ps3", "playstation3": "ps3", "psp": "psp", "playstationportable": "psp", "vita": "psvita",
        "psvita": "psvita", "playstationvita": "psvita", "ds": "nds", "nintendods": "nds", "3ds": "n3ds",
        "nintendo3ds": "n3ds", "gamecube": "gc", "ngc": "gc", "wiiu": "wiiu", "switch": "switch", "nintendoswitch": "switch",
        "supernintendo": "snes", "supernes": "snes", "superfamicom": "snes", "famicom": "nes",
        "nintendoentertainmentsystem": "nes", "nintendo64": "n64", "dreamcast": "dreamcast", "dc": "dreamcast",
        "saturn": "saturn", "segasaturn": "saturn", "segacd": "segacd", "megacd": "megacd", "mastersystem": "mastersystem",
        "sms": "mastersystem", "gamegear": "gamegear", "gg": "gamegear", "genesis": "genesis", "megadrive": "megadrive",
        "md": "megadrive", "pce": "pcengine", "pcengine": "pcengine", "turbografx16": "tg16", "turbografx": "tg16",
        "neogeo": "neogeo", "neogeopocket": "ngp", "neogeopocketcolor": "ngpc", "wonderswan": "wonderswan",
        "wonderswancolor": "wonderswancolor", "lynx": "atarilynx", "atarilynx": "atarilynx", "2600": "atari2600",
        "atari2600": "atari2600", "xbox": "xbox", "arcade": "arcade", "mame": "mame", "fbneo": "fbneo",
        "gameboy": "gb", "gameboycolor": "gbc", "gameboyadvance": "gba", "virtualboy": "virtualboy", "n64dd": "n64dd",
    ]

    /// Estensioni troppo generiche per indicare una console.
    static let generic: Set<String> = ["zip", "7z", "rar", "bin", "iso", "cue", "chd", "img", "m3u", "txt", "jpg", "png",
                                       "xml", "dat", "sav", "srm", "state", "cfg", "ini", "pdf", "nfo", "rom", "raw"]

    public static func resolve(folder: String, fileExtensions: [String], systems: [Info],
                               aliases: [String: String] = [:]) -> Info? {
        let byID = Dictionary(systems.map { ($0.id.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let n = normalizeName(folder)
        guard !n.isEmpty else { return nil }
        if let s = byID[n] { return s }
        for s in systems {
            let full = normalizeName(s.fullName)
            if full == n { return s }
            for m in makers where full.hasPrefix(m) && String(full.dropFirst(m.count)) == n { return s }
        }
        if let id = aliases[n] ?? common[n], let s = byID[id] { return s }
        // voto delle estensioni: conta solo chi appartiene a UNA console
        var owners: [String: [String]] = [:]
        for s in systems { for e in s.extensions where !generic.contains(e) { owners[e, default: []].append(s.id) } }
        var votes: [String: Int] = [:], total = 0
        for e in fileExtensions.map({ $0.lowercased() }) where !generic.contains(e) {
            guard let o = owners[e] else { continue }
            total += 1
            if o.count == 1 { votes[o[0], default: 0] += 1 }
        }
        guard let best = votes.max(by: { $0.value < $1.value }), total > 0,
              Double(best.value) / Double(total) >= 0.6 else { return nil }
        return byID[best.key.lowercased()]
    }

    /// Alias delle regole di Cartuccia (normalizzati → id).
    public static func ruleAliases(_ rules: RuleSet) -> [String: String] {
        var out: [String: String] = [:]
        for s in rules.systems { for a in s.normalizedAliases { out[a] = s.id } }
        return out
    }
}
