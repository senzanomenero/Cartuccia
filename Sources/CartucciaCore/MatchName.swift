import Foundation

/// Nome di una ROM ridotto per il CONFRONTO con un database di giochi (libretro-thumbnails, LaunchBox…).
/// Diverso da `CleanName`: non produce un nome da mostrare o da scrivere sul Thor, ma una chiave in cui spariscono tutte le
/// cose che due nomi dello stesso gioco possono avere di diverso: regioni, revisioni, opzioni GoodTools ([!], [b1]…),
/// traduzioni dei fan ([T-Ita], «Traduzione ITA»), sigle della console, articoli, numeri romani, abbreviazioni comuni.
/// Per le hack note dà anche il gioco di partenza (`baseKey`): serve a RICONOSCERE la hack (e a non abbinarla per errore
/// all'originale), mai a proporre la copertina dell'originale.
public struct MatchName: Sendable, Equatable {
    /// Chiave di confronto: parole minuscole, senza accenti, separate da uno spazio.
    public let key: String
    /// Titolo senza etichette (leggibile, per le ricerche online).
    public let title: String
    /// Traduzione dei fan riconosciuta, con la lingua se si capisce («ita», «eng»…; "" = lingua ignota).
    public let translation: String?
    /// Revisione o versione tolta («Rev 1», «v1.1»).
    public let revision: String?
    /// Regioni tolte («USA», «Europe», «Italy»…).
    public let regions: [String]
    /// Hack nota: chiave del gioco di partenza.
    public let baseKey: String?

    public var isTranslation: Bool { translation != nil }
    public var isHack: Bool { baseKey != nil }

    public init(_ name: String) {
        var s = name.precomposedStringWithCanonicalMapping
        if let dot = s.lastIndex(of: "."), s.distance(from: dot, to: s.endIndex) <= 6,
           !s[s.index(after: dot)...].contains(" "), !s[s.index(after: dot)...].allSatisfy(\.isNumber) {
            s = String(s[..<dot])
        }
        if s.contains("%20") { s = s.removingPercentEncoding ?? s }

        var regions: [String] = [], revision: String?, translation: String?
        // 1. contenuto delle parentesi: tutto è etichetta, si legge e si toglie
        var outside = "", buffer = "", depth = 0
        func readTag(_ raw: String) {
            let t = raw.trimmingCharacters(in: .whitespaces)
            let l = t.lowercased()
            if let lang = Self.translationLanguage(inTag: l) { translation = lang; return }
            if let r = Self.revision(l) { revision = r; return }
            let parts = l.split { $0 == "," || $0 == "+" }.map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.contains(where: { Self.regionNames[$0] != nil }) {
                regions += parts.compactMap { Self.regionNames[$0] }
            }
        }
        for ch in s {
            if ch == "(" || ch == "[" || ch == "{" { if depth == 0 { buffer = "" } else { buffer.append(ch) }; depth += 1; continue }
            if ch == ")" || ch == "]" || ch == "}" {
                depth = max(0, depth - 1)
                if depth == 0 { readTag(buffer) } else { buffer.append(ch) }
                continue
            }
            if depth > 0 { buffer.append(ch) } else { outside.append(ch) }
        }
        s = outside

        // 2. separatori dei nomi «da scena»
        if !s.contains(" ") { s = s.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: ".", with: " ") }
        s = s.replacingOccurrences(of: "_", with: " ")
        // numero di release in testa («1636 - »)
        if let m = s.range(of: #"^\s*(\d{4}|[xz]\d{3,4})\s+-\s+"#, options: .regularExpression) { s.removeSubrange(m) }

        // 3. parole: traduzioni, revisioni, regioni e sigle della console in coda
        var words = s.split(whereSeparator: { $0 == " " }).map(String.init)
        var changed = true
        while changed, words.count > 1 {
            changed = false
            let l = words[words.count - 1].lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "-–~"))
            let prev = words[words.count - 2].lowercased()
            if l.isEmpty { words.removeLast(); changed = true; continue }
            if ["patch", "patched", "translated", "translation", "traduzione", "tradotto", "fantrad", "ita-patch"].contains(l) {
                words.removeLast(); changed = true
                if translation == nil { translation = "" }
                if let lang = Self.languages[prev], words.count > 1 { words.removeLast(); translation = lang }
                continue
            }
            if ["traduzione", "translation", "patch"].contains(prev), let lang = Self.languages[l], words.count > 2 {
                words.removeLast(2); translation = lang; changed = true; continue
            }
            if let r = Self.revision(l) { revision = r; words.removeLast(); changed = true; continue }
            // «Rev 1», «Rev A», «Version 1.1», «Ver v2» (non «Version 2»: Pokémon Nero 2 è un altro gioco)
            if ["rev", "ver", "version", "versione"].contains(prev), words.count > 2,
               l.range(of: prev == "rev" ? #"^\d{1,2}$|^[a-d]$"# : #"^v\d+(\.\d+)*[a-z]?$|^\d+\.\d+(\.\d+)*[a-z]?$"#,
                       options: .regularExpression) != nil {
                revision = "\(prev) \(l)"; words.removeLast(2); changed = true; continue
            }
            if let reg = Self.sceneRegions[l] { regions.append(reg); words.removeLast(); changed = true; continue }
            if Self.languages[l] != nil, l.count == 3 { // «… ITA», «… ENG» in coda = lingua del file (non per forza una traduzione)
                words.removeLast(); changed = true; continue
            }
            if Self.consoleTags.contains(l) { words.removeLast(); changed = true; continue }
        }
        let cleaned = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -–_."))
        title = cleaned.isEmpty ? name : cleaned
        self.regions = regions
        self.revision = revision
        self.translation = translation
        let k = Self.normalize(title)
        key = k
        // la hack più lunga che compare vince («blaze black 2» prima di «blaze black»)
        baseKey = Self.hackBases.keys.sorted { $0.count > $1.count }.first { Self.containsPhrase(k, $0) }
            .map { Self.normalize(Self.hackBases[$0]!) }
    }

    /// Chiave senza spazi: «Fire Red» = «FireRed».
    public var compact: String { key.replacingOccurrences(of: " ", with: "") }

    /// Stesso gioco? (chiavi uguali, spazi a parte; le hack NON valgono come il gioco di partenza)
    public func sameGame(as other: MatchName) -> Bool { !compact.isEmpty && compact == other.compact }

    /// La hack parte da questo gioco?
    public func isHack(of other: MatchName) -> Bool {
        guard let b = baseKey else { return false }
        return b.replacingOccurrences(of: " ", with: "") == other.compact
    }

    /// Chiave compatta con memoria: i database hanno decine di migliaia di nomi e si confrontano a ogni gioco.
    public static func compactKey(_ name: String) -> String {
        cacheLock.lock()
        if let k = cache[name] { cacheLock.unlock(); return k }
        cacheLock.unlock()
        let k = MatchName(name).compact
        cacheLock.lock()
        if cache.count > 200_000 { cache.removeAll() }
        cache[name] = k
        cacheLock.unlock()
        return k
    }
    private static let cacheLock = NSLock()
    nonisolated(unsafe) private static var cache: [String: String] = [:]

    // MARK: chiave

    /// Chiave di confronto di un titolo già senza parentesi.
    public static func normalize(_ title: String) -> String {
        // «Legend of Zelda, The - The Minish Cap» = «The Legend of Zelda - The Minish Cap»
        let moved = title.replacingOccurrences(of: #"^(.+?), (The|A|An)(?= - |$)"#, with: "$2 $1", options: .regularExpression)
        var s = moved.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        s = s.replacingOccurrences(of: "&", with: " and ").replacingOccurrences(of: "+", with: " plus ")
        // apostrofi dentro le parole: «Assassin's» = «assassins»
        s = s.replacingOccurrences(of: #"(?<=\p{L})['’`](?=\p{L})"#, with: "", options: .regularExpression)
        var words = String(s.map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").map(String.init)
        // abbreviazioni (solo parole intere; quelle ambigue come «mk» o «re» restano come sono)
        words = words.flatMap { w -> [String] in
            if let full = abbreviations[w] { return full.split(separator: " ").map(String.init) }
            // con il numero attaccato: «FF7», «DKC2», «KH2»
            if let m = w.range(of: #"^[a-z]+(?=\d+$)"#, options: .regularExpression), let full = abbreviations[String(w[m])] {
                return full.split(separator: " ").map(String.init) + [String(w[m.upperBound...])]
            }
            return [w]
        }
        // numeri romani → cifre (non «i», «v», «x»: sono anche lettere e titoli, «Mega Man X»)
        words = words.enumerated().map { i, w in
            if let n = romanNumerals[w], i > 0 { return String(n) }
            // «V» solo come ultima parola dopo un titolo («Final Fantasy V»); «X» resta lettera («Mega Man X»)
            if w == "v", i > 0, i == words.count - 1 { return "5" }
            return w
        }
        // articoli in testa e in coda («Legend of Zelda, The»), parole che non distinguono nulla
        while let f = words.first, ["the", "a", "an"].contains(f), words.count > 1 { words.removeFirst() }
        if let l = words.last, ["the"].contains(l), words.count > 1 { words.removeLast() }
        if words.count > 2 { words.removeAll { ["version", "versione", "edition"].contains($0) } }
        return words.joined(separator: " ")
    }

    static func containsPhrase(_ key: String, _ phrase: String) -> Bool {
        (" " + key + " ").contains(" " + phrase + " ")
    }

    // MARK: etichette

    /// Lingua di una traduzione dei fan scritta come etichetta: «T-Ita», «T+Eng v1.0 by X», «Traduzione ITA», «ITA patch».
    static func translationLanguage(inTag l: String) -> String? {
        if let m = l.range(of: #"^t[+\-]\s?([a-z]{2,3})"#, options: .regularExpression) {
            let code = String(l[m].dropFirst(2)).trimmingCharacters(in: .whitespaces)
            return languages[code] ?? ""
        }
        let words = l.split { !$0.isLetter }.map(String.init)
        let marker = words.contains { ["traduzione", "tradotto", "translation", "translated", "patch", "patched", "fantrad", "trad"].contains($0) }
        guard marker else { return nil }
        if words.contains("patched"), words.count == 1 { return nil }       // «(patched)» da solo = patch qualsiasi
        return words.lazy.compactMap { languages[$0] }.first ?? ""
    }

    static func revision(_ l: String) -> String? {
        if l.range(of: #"^rev\s?([0-9]{1,2}|[a-d])$"#, options: .regularExpression) != nil { return l }
        if l.range(of: #"^v\d+(\.\d+)*[a-z]?$"#, options: .regularExpression) != nil { return l }
        // opzioni GoodTools e simili: [!] [b1] [h1C] [o2] [a1] [f1] [p1] [t1] [hack]
        if l == "!" || l.range(of: #"^[abfhopt]\d{1,2}[a-z]?$"#, options: .regularExpression) != nil && l.count <= 4 { return l }
        return nil
    }

    static let regionNames: [String: String] = [
        "usa": "USA", "u": "USA", "us": "USA", "america": "USA", "europe": "Europe", "e": "Europe", "eur": "Europe", "pal": "Europe",
        "japan": "Japan", "j": "Japan", "jpn": "Japan", "jap": "Japan", "ntsc-j": "Japan", "ntsc-u": "USA", "ntsc": "USA",
        "italy": "Italy", "i": "Italy", "ita": "Italy", "germany": "Germany", "g": "Germany", "ger": "Germany",
        "france": "France", "f": "France", "fra": "France", "spain": "Spain", "s": "Spain", "spa": "Spain", "esp": "Spain",
        "world": "World", "w": "World", "uk": "UK", "korea": "Korea", "k": "Korea", "china": "China", "asia": "Asia",
        "australia": "Australia", "brazil": "Brazil", "en": "English", "it": "Italian", "fr": "French", "de": "German", "es": "Spanish",
        "ue": "USA", "eu": "Europe", "ju": "Japan",
    ]
    static let sceneRegions: [String: String] = [
        "usa": "USA", "eur": "Europe", "europe": "Europe", "pal": "Europe", "ntsc": "USA", "jpn": "Japan", "jap": "Japan",
        "japan": "Japan", "multi": "Multi", "multi5": "Multi",
    ]
    static let languages: [String: String] = [
        "ita": "ita", "it": "ita", "italian": "ita", "italiano": "ita", "italiana": "ita",
        "eng": "eng", "en": "eng", "english": "eng", "inglese": "eng",
        "spa": "spa", "esp": "spa", "es": "spa", "spanish": "spa", "fre": "fra", "fra": "fra", "fr": "fra", "french": "fra",
        "ger": "deu", "deu": "deu", "de": "deu", "german": "deu", "por": "por", "pt": "por", "br": "por", "portuguese": "por",
    ]
    /// Sigle della console scritte nel nome («Golden Sun GBA», «[NDS]»): nessun titolo finisce davvero così.
    static let consoleTags: Set<String> = [
        "gba", "gbc", "nds", "3ds", "n64", "snes", "sfc", "nes", "psx", "ps1", "ps2", "psp", "ngc", "nsp", "xci", "rom", "iso",
    ]
    /// Abbreviazioni NON ambigue nei nomi dei file.
    static let abbreviations: [String: String] = [
        "pkmn": "pokemon", "ff": "final fantasy", "loz": "legend of zelda", "tloz": "legend of zelda",
        "smb": "super mario bros", "smb2": "super mario bros 2", "smb3": "super mario bros 3", "sm64": "super mario 64",
        "smw": "super mario world", "dkc": "donkey kong country", "oot": "ocarina of time", "kh": "kingdom hearts",
        "dq": "dragon quest", "gta": "grand theft auto", "mgs": "metal gear solid", "tmnt": "teenage mutant ninja turtles",
        "dbz": "dragon ball z", "versus": "vs", "yugioh": "yu gi oh",
    ]
    static let romanNumerals: [String: Int] = [
        "ii": 2, "iii": 3, "iv": 4, "vi": 6, "vii": 7, "viii": 8, "ix": 9, "xi": 11, "xii": 12, "xiii": 13, "xiv": 14,
        "xv": 15, "xvi": 16,
    ]
    /// Hack famose (chiave normalizzata) → gioco di partenza (titolo come nei database No-Intro).
    static let hackBases: [String: String] = [
        "pokemon radical red": "Pokemon - FireRed Version", "pokemon unbound": "Pokemon - FireRed Version",
        "pokemon gaia": "Pokemon - FireRed Version", "pokemon dark rising": "Pokemon - FireRed Version",
        "pokemon ash gray": "Pokemon - FireRed Version", "pokemon clover": "Pokemon - FireRed Version",
        "pokemon emerald kaizo": "Pokemon - Emerald Version", "pokemon glazed": "Pokemon - Emerald Version",
        "pokemon inclement emerald": "Pokemon - Emerald Version", "pokemon emerald seaglass": "Pokemon - Emerald Version",
        "pokemon light platinum": "Pokemon - Ruby Version", "pokemon ruby destiny": "Pokemon - Ruby Version",
        "pokemon crystal clear": "Pokemon - Crystal Version", "pokemon polished crystal": "Pokemon - Crystal Version",
        "pokemon prism": "Pokemon - Crystal Version",
        "pokemon renegade platinum": "Pokemon - Platinum Version", "pokemon sacred gold": "Pokemon - HeartGold Version",
        "pokemon storm silver": "Pokemon - SoulSilver Version", "pokemon blaze black 2": "Pokemon - Black Version 2",
        "pokemon volt white 2": "Pokemon - White Version 2", "pokemon blaze black": "Pokemon - Black Version",
        "pokemon volt white": "Pokemon - White Version",
    ]
}
