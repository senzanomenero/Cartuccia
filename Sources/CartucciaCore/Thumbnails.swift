import Foundation

/// Immagini dei giochi online da libretro-thumbnails (GitHub, senza account):
/// `https://raw.githubusercontent.com/libretro-thumbnails/<repo>/master/<Named_Boxarts|Named_Titles|Named_Snaps>/<nome>.png`
public enum Thumbnails {
    public enum Kind: String, CaseIterable, Sendable {
        case boxart = "Named_Boxarts", title = "Named_Titles", snap = "Named_Snaps"

        public var label: String {
            switch self {
            case .boxart: return L("Copertina")
            case .title: return L("Schermata del titolo")
            case .snap: return L("Schermata di gioco")
            }
        }
    }

    /// Cartella console (id ES-DE) → repository libretro-thumbnails.
    public static let repos: [String: String] = [
        "gb": "Nintendo_-_Game_Boy", "gbc": "Nintendo_-_Game_Boy_Color", "gba": "Nintendo_-_Game_Boy_Advance",
        "nds": "Nintendo_-_Nintendo_DS", "n3ds": "Nintendo_-_Nintendo_3DS", "nes": "Nintendo_-_Nintendo_Entertainment_System",
        "famicom": "Nintendo_-_Nintendo_Entertainment_System", "fds": "Nintendo_-_Family_Computer_Disk_System",
        "snes": "Nintendo_-_Super_Nintendo_Entertainment_System", "sfc": "Nintendo_-_Super_Nintendo_Entertainment_System",
        "n64": "Nintendo_-_Nintendo_64", "gc": "Nintendo_-_GameCube", "wii": "Nintendo_-_Wii",
        "virtualboy": "Nintendo_-_Virtual_Boy", "pokemini": "Nintendo_-_Pokemon_Mini",
        "psx": "Sony_-_PlayStation", "ps2": "Sony_-_PlayStation_2", "psp": "Sony_-_PlayStation_Portable",
        "psvita": "Sony_-_PlayStation_Vita",
        "megadrive": "Sega_-_Mega_Drive_-_Genesis", "genesis": "Sega_-_Mega_Drive_-_Genesis",
        "mastersystem": "Sega_-_Master_System_-_Mark_III", "gamegear": "Sega_-_Game_Gear", "sega32x": "Sega_-_32X",
        "segacd": "Sega_-_Mega-CD_-_Sega_CD", "megacd": "Sega_-_Mega-CD_-_Sega_CD", "saturn": "Sega_-_Saturn",
        "dreamcast": "Sega_-_Dreamcast", "pcengine": "NEC_-_PC_Engine_-_TurboGrafx_16", "tg16": "NEC_-_PC_Engine_-_TurboGrafx_16",
        "pcenginecd": "NEC_-_PC_Engine_CD_-_TurboGrafx-CD", "ngp": "SNK_-_Neo_Geo_Pocket", "ngpc": "SNK_-_Neo_Geo_Pocket_Color",
        "wonderswan": "Bandai_-_WonderSwan", "wonderswancolor": "Bandai_-_WonderSwan_Color",
        "atari2600": "Atari_-_2600", "atari7800": "Atari_-_7800", "atarilynx": "Atari_-_Lynx",
        "arcade": "MAME", "mame": "MAME", "fbneo": "FBNeo_-_Arcade_Games", "neogeo": "SNK_-_Neo_Geo",
    ]

    /// libretro sostituisce questi caratteri con "_" nei nomi dei file.
    public static func fileName(for title: String) -> String {
        var s = title
        for ch in ["&", "*", "/", ":", "`", "<", ">", "?", "\\", "|", "\""] { s = s.replacingOccurrences(of: ch, with: "_") }
        return s + ".png"
    }

    public static func url(repo: String, kind: Kind, name: String) -> URL? {
        let path = "\(repo)/master/\(kind.rawValue)/\(fileName(for: name))"
        guard let enc = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "https://raw.githubusercontent.com/libretro-thumbnails/\(enc)")
    }

    // MARK: abbinamento

    static func core(_ s: String) -> String {
        // Titolo senza parentesi, minuscolo, solo lettere e cifre separate da spazi.
        var out = ""
        var depth = 0
        for ch in s {
            if ch == "(" || ch == "[" { depth += 1; continue }
            if ch == ")" || ch == "]" { depth = max(0, depth - 1); continue }
            if depth == 0 { out.append(ch) }
        }
        let folded = out.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        let spaced = String(folded.map { $0.isLetter || $0.isNumber ? $0 : " " })
        return spaced.split(separator: " ").joined(separator: " ")
    }

    static func tags(_ s: String) -> Set<String> {
        var out = Set<String>()
        var cur = "", inside = false
        for ch in s {
            if ch == "(" || ch == "[" { inside = true; cur = ""; continue }
            if ch == ")" || ch == "]" { inside = false; out.insert(cur.lowercased()); continue }
            if inside { cur.append(ch) }
        }
        return out
    }

    /// Nomi candidati per una ROM, dal più probabile. `available` = nomi (senza .png) presenti online.
    public static func candidates(for romBase: String, in available: [String], limit: Int = 4) -> [String] {
        if available.contains(romBase) { return [romBase] + candidatesFuzzy(romBase, available, limit - 1).filter { $0 != romBase } }
        return candidatesFuzzy(romBase, available, limit)
    }

    static func candidatesFuzzy(_ romBase: String, _ available: [String], _ limit: Int) -> [String] {
        // Tolgo eventuali numeri di release iniziali ("4851 - ").
        var base = romBase
        if let dash = base.range(of: " - "), base[..<dash.lowerBound].count <= 5,
           base[..<dash.lowerBound].contains(where: \.isNumber), !base[..<dash.lowerBound].contains(" ") {
            base = String(base[dash.upperBound...])
        }
        let want = core(base)
        let wantWords = Set(want.split(separator: " "))
        let wantTags = tags(base)
        guard !wantWords.isEmpty else { return [] }
        // chiave di confronto (regioni, traduzioni, abbreviazioni, numeri romani…). Le hack note (Radical Red, Unbound…)
        // si abbinano SOLO al loro nome: mai alla copertina del gioco di partenza né per parole in comune (meglio vuoto,
        // così l'utente mette la sua immagine dal Mac).
        let wantName = MatchName(base)
        let wantCompact = wantName.compact
        let isHack = wantName.isHack
        var scored: [(String, Double)] = []
        for name in available {
            let c = core(name)
            var score: Double
            if c == want { score = 100 }
            else if !wantCompact.isEmpty, MatchName.compactKey(name) == wantCompact { score = 95 }
            else if isHack { continue }
            else {
                let words = Set(c.split(separator: " "))
                let inter = Double(wantWords.intersection(words).count)
                guard inter > 0 else { continue }
                score = 60 * inter / Double(wantWords.union(words).count)
            }
            // Preferenza per stesse regioni/versioni e per le uscite europee/italiane.
            let t = tags(name)
            score += Double(wantTags.intersection(t).count) * 5
            if t.contains(where: { $0.contains("italy") || $0.contains("europe") }) { score += 2 }
            if t.contains(where: { $0.contains("demo") || $0.contains("kiosk") || $0.contains("beta") || $0.contains("proto") }) { score -= 20 }
            scored.append((name, score))
        }
        return scored.sorted { $0.1 > $1.1 }.filter { $0.1 >= 20 }.prefix(limit).map(\.0)
    }
}
