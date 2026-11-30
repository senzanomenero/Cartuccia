import Foundation

/// Nome pulito di un gioco. Si toglie solo ciò che è sicuramente un'etichetta (regione, versione, gruppo, sito, ID…); nel
/// dubbio si lascia. Quello che si toglie resta in `details`, per distinguere due file che avrebbero lo stesso nome.
public struct CleanName: Sendable, Equatable {
    public var title: String
    /// Etichette tolte, nell'ordine (versioni, regioni, gruppi).
    public var details: [String] = []
    /// Nome «da scena» (underscore, punti, tutto minuscolo): maiuscole e punteggiatura sono state ricostruite.
    public var rebuilt = false
    public let fileExtension: String

    public init(_ fileName: String) {
        fileExtension = (fileName as NSString).pathExtension
        let original = (fileName as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping
        var base = original.contains("%20") ? (original.removingPercentEncoding ?? original) : original
        let kind = GameNames.kind(of: fileName)
        let isSwitch = ["nsp", "nsz", "xci", "xcz"].contains(fileExtension.lowercased())

        // 1. Parentesi: via tutte, tranne il disco. La descrizione del DLC si tiene per la fine.
        var dlc: String?, disc: String?
        (base, details, dlc, disc) = Self.brackets(base)
        base = base.trimmingCharacters(in: .whitespaces)
        // Hack: il titolo o la dicitura tra parentesi È l'identità del gioco («Pokemon Platinum (Renegade Platinum v1.3)»).
        var hack: String?
        if kind == .game, let i = details.firstIndex(where: { Self.hackTitle($0, base: base) != nil }) {
            hack = Self.hackTitle(details[i], base: base)
            let version = details[i].dropFirst(0).description.replacingOccurrences(of: hack!, with: "").trimmingCharacters(in: .whitespaces)
            if version.isEmpty { details.remove(at: i) } else { details[i] = version }
        }

        // 2. Separatori. «Da scena» = nessuno spazio e almeno due separatori.
        let scene = Self.isScene(base)
        var dotted = false
        if scene {
            dotted = !base.contains("_") && base.contains(".")
            if let m = Self.firstMatch(#"^(\d{4})[_-](?=\D)"#, base), !Self.titleNumbers.contains(String(base[m].prefix(4))) { base.removeSubrange(m) }
            // gruppo di chi ha pubblicato il file: «…_PAL_PS2DVD-GRUPPO»
            if let m = Self.firstMatch(#"-[A-Za-z0-9]{2,12}$"#, base),
               dotted || Self.sceneWords.contains(Self.lastWord(String(base[..<m.lowerBound]))) {
                details.append(String(base[m].dropFirst()))
                base.removeSubrange(m)
            }
            base = base.replacingOccurrences(of: "_-_", with: " - ").replacingOccurrences(of: "_", with: " ")
            if !base.contains(" ") && base.filter({ $0 == "+" }).count >= 2 { base = base.replacingOccurrences(of: "+", with: " ") }
            if dotted || !base.contains(" ") {
                base = base.replacingOccurrences(of: #"\.(?!\d)|(?<!\d)\."#, with: " ", options: .regularExpression)
            }
            if !base.contains(" ") { base = base.replacingOccurrences(of: "-", with: " ") }
        } else {
            // «_» al posto dei caratteri vietati nei nomi (collezioni): «Tom _ Jerry», «Titolo_ Sottotitolo».
            base = base.replacingOccurrences(of: " _ ", with: " & ").replacingOccurrences(of: "_ ", with: " - ")
            if base.contains(" ") { base = base.replacingOccurrences(of: "_", with: " ") }
        }
        // numero di release in testa («1636 - », «z019 - »)
        if let m = Self.firstMatch(#"^(\d{4}|[xz]\d{3,4}) - (?=\S)"#, base) {
            let n = base[m].prefix { $0 != " " }
            if !Self.titleNumbers.contains(String(n)) { base.removeSubrange(m) }
        }
        // caratteri che la memoria del Thor non accetta
        base = base.replacingOccurrences(of: #"\s*[:|]\s*"#, with: " - ", options: .regularExpression)
            .replacingOccurrences(of: #"[?*"<>\\\p{Cc}]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "/", with: "-")      // mai un percorso

        // 3. In testa: «UPDATE …».
        for p in ["update ", "upd ", "dlc "] where kind != .game && (p != "dlc " || GameNames.titleID(in: fileName) != nil) && base.lowercased().hasPrefix(p) { base = String(base.dropFirst(p.count)) }

        // 4. Parole: rumore ovunque, etichette solo in coda (una alla volta, finché ce ne sono).
        var words = base.split(separator: " ").map(String.init).filter { w in
            let l = w.lowercased()
            if isSwitch, l.count > 1, l.first == "v", l.dropFirst().allSatisfy(\.isNumber) { return false }
            return !Self.isSite(l) && !["decrypted", "encrypted", "decrypt"].contains(l)
        }
        // «Disc 2» / «cd1» senza parentesi in coda
        if disc == nil, let m = Self.firstMatch(#"(?i)\s(?:disc|disk|disco|cd)\s?(\d{1,2})$"#, " " + words.joined(separator: " ")), words.count > 1 {
            let t = (" " + words.joined(separator: " "))[m].trimmingCharacters(in: .whitespaces)
            disc = "Disc " + t.drop { !$0.isNumber }
            words.removeLast(t.contains(" ") ? 2 : 1)
        }
        var stripped: [String] = [], versioned = false
        while words.count > 1 {
            while words.count > 1, ["-", "–", "~"].contains(words[words.count - 1]) { words.removeLast() }
            guard words.count > 1 else { break }
            let w = words[words.count - 1], l = w.lowercased(), prev = words[words.count - 2].lowercased()
            if words.count > 2, ["version", "versione", "ver", "ver.", "rev", "rev."].contains(prev),
                Self.matches(prev.hasPrefix("rev") ? #"^\d{1,2}(\.\d+)*$|^[a-d]$"# : #"^v?\d+(\.\d+)+[a-z]?$|^v\d+$"#, l) {
                stripped.insert(words.suffix(2).joined(separator: " "), at: 0); words.removeLast(2); versioned = true
            } else if Self.matches(#"^v\d+(\.\d+)*[a-z]?$"#, w) || (scene && words.count > 2 && Self.matches(#"^\d+(\.\d+)+[a-z]?$"#, l)) || Self.matches(#"^rev[a-d0-9]$"#, l) {
                stripped.insert(w, at: 0); words.removeLast(); versioned = true
            } else if scene, versioned, words.count > 4, Self.matches(#"^(19|20)\d\d$"#, w), !words.contains(where: { Self.yearTitles.contains($0.lowercased()) }) {
                stripped.insert(w, at: 0); words.removeLast()      // anno davanti alla versione: è la data dell'edizione
            } else if Self.regionWords.contains(w) || (scene && Self.sceneWords.contains(l)), !["in", "the", "of", "daytona", "cruisn", "cruis'n", "speedway", "racing", "racer"].contains(prev) {
                stripped.insert(w, at: 0); words.removeLast()
            } else if ["copia", "copy"].contains(l), words.count > 2, prev == "-" || fileName.lowercased().contains(" copia.") || fileName.lowercased().contains(" copy.") {
                words.removeLast()
            } else if kind == .update, ["update", "upd", "patch"].contains(l) {
                words.removeLast()
            } else if kind == .dlc, l == "dlc" {
                words.removeLast()
            } else { break }
        }
        details = (stripped + details).map { $0.replacingOccurrences(of: #"[/:?*"<>|\\\p{Cc}]"#, with: "-", options: .regularExpression) }
        base = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -_."))

        // 5. Articolo in coda («Legend of Zelda, The - …») e maiuscole dei nomi scritti tutti uguali.
        base = Self.leadingArticle(base)
        rebuilt = scene
        let multi = base.contains(" ")
        if multi, base == base.lowercased() || (scene && base == base.uppercased()) {
            base = Self.titleCase(base)
            rebuilt = true
        }
        base = Self.joinedNames(base)
        if base.isEmpty { title = original; details = []; return }

        if let hack { base += " (\(hack))" }
        if let disc { base += " (\(disc))" }
        switch kind {
        case .update: base += " (Update)"
        case .dlc: base += dlc.map { $0.isEmpty ? " (DLC)" : " (DLC \($0))" } ?? " (DLC)"
        case .game: break
        }
        title = base
    }

    public var fileName: String { fileExtension.isEmpty ? title : "\(title).\(fileExtension)" }

    /// Nome con le etichette tolte, per distinguere due file che avrebbero lo stesso nome. nil = non c'è nulla da aggiungere.
    public var detailedFileName: String? {
        var seen = Set<String>()
        let d = details.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        guard !d.isEmpty else { return nil }
        let n = title + " " + d.map { "(\($0))" }.joined(separator: " ")
        return fileExtension.isEmpty ? n : "\(n).\(fileExtension)"
    }

    /// Titolo ufficiale scritto bene, se l'elenco ne contiene uno IDENTICO lettera per lettera (spazi, accenti, maiuscole e
    /// punteggiatura a parte). Serve solo per i nomi ricostruiti.
    public func spelled(with official: [String]) -> CleanName {
        guard rebuilt else { return self }
        let suffix = title.range(of: #" \((Disc|DLC|Update)[^)]*\)$"#, options: .regularExpression).map { String(title[$0]) } ?? ""
        let key = Self.key(String(title.dropLast(suffix.count)))
        guard key.count >= 4 else { return self }
        for o in official where Self.key(Self.leadingArticle(Self.brackets(o).0.trimmingCharacters(in: .whitespaces))) == key {
            let c = CleanName(o.replacingOccurrences(of: ".", with: "") == o ? o : o + ".x")
            guard Self.key(c.title) == key else { continue }
            var out = self
            out.title = c.title + suffix
            return out
        }
        return self
    }

    /// Lo stesso titolo? Contano le lettere e le cifre, non maiuscole, accenti, punteggiatura, regioni e versioni; «Version» non conta.
    public static func sameTitle(_ a: String, _ b: String) -> Bool {
        func k(_ s: String) -> String {
            let t = CleanName(s + ".x").title.replacingOccurrences(of: #" \((Disc|CD|Side)[^)]*\)$"#, with: "", options: .regularExpression)
            return key(t.replacingOccurrences(of: #"(?i)\b(version|versione)\b"#, with: "", options: .regularExpression))
        }
        let x = k(a)
        return !x.isEmpty && x == k(b)
    }

    // MARK: pezzi

    /// Testo tra parentesi che distingue una hack dal gioco originale, senza la versione. nil = etichetta qualunque.
    /// Lo è se lo dice («hack», «kaizo», «randomized»…), o se sono più parole che riprendono una parola del titolo.
    static func hackTitle(_ tag: String, base: String) -> String? {
        let text = tag.replacingOccurrences(of: #"\s*\b[vV]\d+(\.\d+)*[a-z]?$"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard !words.isEmpty, !text.contains(","), !text.contains("+"), GameNames.titleID(in: "[\(tag)]") == nil else { return nil }
        if words.contains(where: hackWords.contains) { return text }
        guard words.count >= 2, words.count <= 8, !words.contains(where: plainTagWords.contains) else { return nil }
        let title = Set(base.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)).subtracting(smallWords)
        return words.contains(where: { $0.count > 3 && !$0.allSatisfy(\.isNumber) && title.contains($0) }) ? text : nil
    }
    static let hackWords: Set<String> = ["hack", "romhack", "kaizo", "redux", "randomizer", "randomized", "randomised", "nuzlocke", "rebalanced", "hardmode", "fangame", "fanmade", "mod"]
    /// Parole delle etichette normali, anche se compaiono nel titolo.
    static let plainTagWords: Set<String> = ["edition", "version", "rev", "beta", "proto", "demo", "sample", "virtual", "console", "collection", "disc", "disk", "cd", "side",
                                             "enhanced", "usa", "europe", "japan", "club", "nintendo", "sega", "sony", "capcom", "namco", "konami", "english", "patched", "promo",
                                             "bonus", "reprint", "release", "unl", "pirate", "arcade", "classics", "anniversary", "pack", "bundle", "update"]

    static func key(_ s: String) -> String {
        String(s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
            .replacingOccurrences(of: "&", with: "and").filter { $0.isLetter || $0.isNumber })
    }

    private static func brackets(_ s: String) -> (String, [String], String?, String?) {
        var out = "", tags: [String] = [], dlc: String?, disc: String?, close: Character?, buffer = ""
        for ch in s {
            if close == nil, let c = ["[": "]", "(": ")", "{": "}"][ch] as Character? { close = c; buffer = ""; continue }
            guard let c = close else { out.append(ch); continue }
            guard ch == c else { buffer.append(ch); continue }
            close = nil
            let inner = buffer.trimmingCharacters(in: .whitespaces)
            if inner.lowercased().hasPrefix("dlc"), dlc == nil {
                dlc = String(inner.dropFirst(3)).trimmingCharacters(in: CharacterSet(charactersIn: " -:"))
                    .replacingOccurrences(of: #"[/:?*"<>|\\\p{Cc}]"#, with: "-", options: .regularExpression)
            } else if c == ")", inner.lowercased() == "update" {
                // lo rimette il tipo
            } else if matches(#"(?i)^(disc|disk|disco|cd|side|lato)\s?([0-9]{1,2}|[a-d])(\s?(of|di)\s?\d{1,2})?$"#, inner), disc == nil {
                let word = inner.prefix { $0.isLetter }, rest = inner.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
                disc = "\(word.prefix(1).uppercased())\(word.dropFirst().lowercased()) \(rest)".replacingOccurrences(of: "Cd ", with: "CD ")
            } else if !isSite(inner.lowercased()), !matches(#"(?i)^[\d.,]+ ?[kmg]i?b$|^!$"#, inner), inner != "" {
                tags.append(inner)
            }
            out.append(s.contains(" ") ? " " : "_")
        }
        if close != nil { out += buffer }        // parentesi mai chiusa
        while out.contains("  ") { out = out.replacingOccurrences(of: "  ", with: " ") }
        if !s.contains(" ") && !tags.isEmpty || disc != nil || dlc != nil {
            while out.contains("__") { out = out.replacingOccurrences(of: "__", with: "_") }
            out = out.replacingOccurrences(of: #"^_+|_+(?=\.|$)"#, with: "", options: .regularExpression)
        }
        return (out, tags, dlc, disc)
    }

    private static func isScene(_ s: String) -> Bool {
        guard !s.contains(" ") else { return false }
        if s.contains("_") { return true }
        if s.filter({ $0 == "+" }).count >= 2 { return true }
        let parts = s.split(separator: ".")
        if parts.count >= 3 { return parts.filter { $0.count == 1 }.count * 2 < parts.count }      // non «S.T.A.L.K.E.R.»
        return s.filter { $0 == "-" }.count >= 2 && s == s.lowercased()
    }

    static func leadingArticle(_ s: String) -> String {
        guard let m = firstMatch(#", (The|A|An|Il|Lo|La|I|Gli|Le|Les|Der|Die|Das|El|Los|Las|L')(?= - |$)"#, s) else { return s }
        let article = String(s[m].dropFirst(2))
        let head = s[..<m.lowerBound]
        guard !head.contains(" - ") else { return s }
        return article + (article.hasSuffix("'") ? "" : " ") + head + s[m.upperBound...]
    }

    private static func titleCase(_ s: String) -> String {
        var first = true
        return s.split(separator: " ").map { raw -> String in
            let l = raw.lowercased()
            defer { first = l == "-" }
            if acronyms.contains(l) || matches(#"^\d+[a-z]\d*$"#, l) || matches(#"^(ii|iii|iv|vi|vii|viii|ix|xi|xii|xiii|xiv|xv)$"#, l) { return l.uppercased() }
            if matches(#"^v\d"#, l) || (!first && smallWords.contains(l)) { return l }
            return l.split(separator: "-", omittingEmptySubsequences: false).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: "-")
        }.joined(separator: " ")
    }

    /// Nomi che si scrivono col trattino, persi sostituendo i separatori.
    private static func joinedNames(_ s: String) -> String {
        guard s.contains(" ") else { return s }
        var out = s
        for (a, b) in [("Yu Gi Oh", "Yu-Gi-Oh"), ("Pac Man", "Pac-Man"), ("Spider Man", "Spider-Man"), ("X Men", "X-Men"),
                       ("F Zero", "F-Zero"), ("R Type", "R-Type"), ("Bomber Man", "Bomberman")] {
            out = out.replacingOccurrences(of: "\\b\(a)\\b", with: b, options: .regularExpression)
        }
        return out
    }

    private static func isSite(_ w: String) -> Bool { matches(#"^(www\.)?[a-z0-9-]{2,}\.(com|net|org|info|ru|cc|xyz)$"#, w) }
    private static func lastWord(_ s: String) -> String { s.split { "_. -".contains($0) }.last.map { $0.lowercased() } ?? "" }
    private static func matches(_ p: String, _ s: String) -> Bool { s.range(of: p, options: .regularExpression) != nil }
    private static func firstMatch(_ p: String, _ s: String) -> Range<String.Index>? { s.range(of: p, options: .regularExpression) }

    /// Numeri che in testa a un nome SONO il titolo.
    static let titleNumbers: Set<String> = ["007", "1080", "1941", "1942", "1943", "1944", "1945", "2010", "2048", "720"]
    /// Titoli in cui un anno fa parte del nome.
    static let yearTitles: Set<String> = ["fifa", "nba", "nfl", "nhl", "mlb", "wwe", "wwf", "pes", "madden", "olympic", "olympics", "tour", "pga", "soccer",
                                          "football", "cup", "racing", "formula", "f1", "motogp", "wrc", "tokyo", "championship", "rally", "manager", "world"]
    static let regionWords: Set<String> = ["EUR", "PAL", "NTSC", "NTSC-U", "NTSC-J", "JPN", "JAP", "ITA", "ENG", "ESP", "FRA", "GER", "MULTI", "MULTI2",
                                           "MULTI3", "MULTI4", "MULTI5", "MULTI6", "MULTI7", "MULTI8", "MULTi5", "MULTi6"]
    static let sceneWords: Set<String> = ["usa", "eur", "europe", "pal", "ntsc", "jpn", "jap", "japan", "ita", "italy", "italian", "eng", "english", "esp", "fra", "ger", "multi",
                                          "multi2", "multi3", "multi4", "multi5", "multi6", "multi7", "multi8", "ps1", "psx", "ps2", "ps2dvd", "ps2cd", "dvd", "dvd5", "dvd9",
                                          "dvdrip", "psp", "ngc", "gcn", "wii", "wiiu", "nds", "3ds", "gba", "gbc", "nsw", "nsp", "nsz", "xci", "cia", "iso", "rom",
                                          "repack", "proper", "readnfo", "rip", "eshop", "undub", "patched", "fixed", "final", "complete"]
    static let smallWords: Set<String> = ["of", "the", "a", "an", "and", "or", "in", "on", "to", "for", "vs", "at", "by", "from", "with", "de", "di", "del", "della", "dei",
                                          "delle", "da", "la", "le", "lo", "il", "gli", "e", "el", "los", "las", "du", "des", "et", "y", "no"]
    static let acronyms: Set<String> = ["gta", "nba", "nfl", "nhl", "mlb", "wwe", "wwf", "ufc", "fifa", "pes", "dbz", "dx", "hd", "gp", "rpg", "tmnt", "nes", "gba", "ds", "ea",
                                        "kof", "smt", "ff", "ntsc", "usa", "gt", "wrc", "pga", "3d", "2d", "ex", "dc", "lego", "uefa", "f1", "nfs", "sd"]
}

/// Nomi finali di un gruppo di file nella stessa cartella: mai due uguali, mai il posto di un altro file già lì per colpa di
/// un nome scelto da Cartuccia.
public enum NamePlan {
    public struct Entry: Sendable {
        /// Nome originale (con l'estensione con cui arriva).
        public var original: String
        /// nil = non ancora noto (conversione).
        public var size: Int64?
        public var clean: CleanName?
        public init(original: String, size: Int64?, clean: CleanName?) { self.original = original; self.size = size; self.clean = clean }
        var candidates: [String] {
            guard let clean else { return [original] }
            return [clean.fileName] + [clean.detailedFileName].compactMap { $0 } + [original]
        }
    }

    public static func assign(_ entries: [Entry], existing: [String: Int64]) -> [String] {
        let there = Dictionary(existing.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
        var level = entries.map { _ in 0 }
        func name(_ i: Int) -> String { let c = entries[i].candidates; return c[min(level[i], c.count - 1)] }
        func last(_ i: Int) -> Bool { level[i] >= entries[i].candidates.count - 1 }
        // Occupato da un ALTRO file (dimensione diversa): non si prende il suo posto con un nome inventato.
        func taken(_ i: Int) -> Bool {
            guard name(i) != entries[i].original, let s = there[name(i).lowercased()], let mine = entries[i].size else { return false }
            return s != mine
        }
        for _ in 0..<4 {
            var moved = false
            let groups = Dictionary(grouping: entries.indices, by: { name($0).lowercased() })
            for (_, g) in groups {
                // Lo stesso nome di partenza (il gioco e il suo zip) non si distingue aggiungendo etichette: si numera.
                let different = Set(g.map { entries[$0].original.lowercased() }).count > 1
                for i in g where (different || taken(i)) && !last(i) { level[i] += 1; moved = true }
            }
            if !moved { break }
        }
        // Stesso nome originale da due cartelle diverse: si numerano.
        var used = Set<String>(), out: [String] = []
        for i in entries.indices {
            var n = name(i), k = 2
            let base = (n as NSString).deletingPathExtension, ext = (n as NSString).pathExtension
            while !used.insert(n.lowercased()).inserted { n = ext.isEmpty ? "\(base) (\(k))" : "\(base) (\(k)).\(ext)"; k += 1 }
            out.append(n)
        }
        return out
    }
}
