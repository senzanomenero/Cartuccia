import Foundation
import Testing

/// Italiano e inglese allineati. Le chiavi sono le frasi italiane (`keys.json`, estratte dal compilatore con
/// `Scripts/strings.sh`), le traduzioni stanno in `en.json`; `intentional.json` elenca le eccezioni volute.
@Suite struct LocalizationTests {
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let base = root.appendingPathComponent("Resources/Localization")
    static func json<T: Decodable>(_ name: String, as type: T.Type) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(contentsOf: base.appendingPathComponent(name)))
    }
    struct Intentional: Decodable { let same: [String]; let runtime: [String] }

    static let keys = Set((try? json("keys.json", as: [String].self)) ?? [])
    static let en = (try? json("en.json", as: [String: String].self)) ?? [:]
    static let it = (try? json("it.json", as: [String: String].self)) ?? [:]
    static let same = Set((try? json("intentional.json", as: Intentional.self))?.same ?? [])
    static let runtime = Set((try? json("intentional.json", as: Intentional.self))?.runtime ?? [])

    /// Segnaposto di un formato, in ordine di argomento («%2$@» = il secondo).
    static func specs(_ s: String) -> [String] {
        let t = s.replacingOccurrences(of: "%%", with: "")
        let re = try! NSRegularExpression(pattern: #"%(?:(\d+)\$)?(@|lld|ld|d|lf|\.\d+f)"#)
        var out: [Int: String] = [:], next = 1
        for m in re.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
            let n = Range(m.range(at: 1), in: t).flatMap { Int(t[$0]) } ?? next
            out[n] = Range(m.range(at: 2), in: t).map { String(t[$0]) }
            next += 1
        }
        return out.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value)" }
    }

    @Test func filesAreThere() {
        #expect(Self.keys.count > 1500 && Self.en.count > 1500 && !Self.same.isEmpty)
    }

    @Test func everyKeyIsTranslated() {
        #expect(Self.keys.subtracting(Self.en.keys).subtracting(Self.same).sorted() == [], "in italiano ma non in inglese")
    }

    @Test func noOrphanTranslations() {
        #expect(Set(Self.en.keys).subtracting(Self.keys).subtracting(Self.runtime).sorted() == [], "in inglese ma non più nel codice")
        #expect(Set(Self.it.keys).subtracting(Self.keys).sorted() == [])
        #expect(Self.same.subtracting(Self.keys).subtracting(Self.runtime).sorted() == [], "eccezioni che non servono più")
        #expect(Self.runtime.subtracting(Self.en.keys).subtracting(Self.same).sorted() == [])
    }

    @Test func identicalTextsAreIntentional() {
        #expect(Self.en.filter { $0.key == $0.value && !Self.same.contains($0.key) }.keys.sorted() == [])
        #expect(Self.same.filter { Self.en[$0] != nil && Self.en[$0] != $0 }.sorted() == [], "tradotti: non sono eccezioni")
        #expect(Self.en.filter { $0.value.trimmingCharacters(in: .whitespaces).isEmpty }.keys.sorted() == [])
    }

    @Test func placeholdersAndEdgesMatch() {
        #expect(Self.en.filter { Self.specs($0.key) != Self.specs($0.value) }.keys.sorted() == [])
        func edges(_ s: String) -> [String] {
            [String(s.prefix { $0.isWhitespace }), String(s.reversed().prefix { $0.isWhitespace }.reversed())]
        }
        #expect(Self.en.filter { edges($0.key) != edges($0.value) }.keys.sorted() == [])
    }

    /// I file inclusi nell'app vengono da `en.json` / `it.json` (rigenerati con `Scripts/strings.sh`).
    @Test func generatedFilesAreFresh() throws {
        for (lang, table) in [("en", Self.en), ("it", Self.it)] {
            let d = try Data(contentsOf: Self.base.appendingPathComponent("\(lang).lproj/Localizable.strings"))
            let got = d.isEmpty ? [:] : try PropertyListSerialization.propertyList(from: d, format: nil) as? [String: String]
            #expect(got == table, "\(lang).lproj: rilancia Scripts/strings.sh")
        }
    }

    /// Parole che in un testo inglese non esistono, e calchi dall'italiano già corretti una volta.
    @Test func englishIsEnglish() {
        // nomi veri di cartelle sul Mac: restano come sono
        let names = ["Spostati dal Thor", "Backup salvataggi"]
        let italian: Set<String> = ["il", "lo", "gli", "della", "delle", "dei", "degli", "del", "nel", "nella", "dal", "dalla", "sul", "sulla", "che",
            "con", "una", "sono", "questo", "questa", "già", "più", "anche", "giochi", "gioco", "cartella", "salvataggi", "tutti", "tutte", "niente", "elimina", "annulla"]
        let calques = ["by hand", "the newest", "nothing chosen", ", instead,", "by myself", "forever", "on its own", "on their own"]
        for (k, v) in Self.en {
            var t = v.lowercased()
            for n in names { t = t.replacingOccurrences(of: n.lowercased(), with: "") }
            t = t.replacingOccurrences(of: "e.g. ", with: "")
            let words = Set(t.components(separatedBy: CharacterSet.letters.inverted))
            #expect(words.isDisjoint(with: italian), "italiano in «\(v)» (chiave «\(k)»)")
            #expect(!t.contains("«") && !t.contains("»"), "virgolette italiane in «\(v)»")
            for c in calques { #expect(!t.contains(c), "«\(c)» in «\(v)»") }
        }
    }

    // MARK: il codice

    struct Literal { let file: String; let line: Int; let text: String; let before: String }

    /// Testi tra virgolette di un sorgente Swift (`\(…)` = `\u{0}`), senza commenti né blocchi `#if DEBUG`.
    static func literals(_ source: String, file: String) -> [Literal] {
        var lines: [Substring] = [], debug = 0
        for l in source.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = l.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("#if") { if t == "#if DEBUG" || t.hasPrefix("#if DEBUG ") || debug > 0 { debug += 1 } }
            else if t.hasPrefix("#else"), debug == 1 { debug = -1 }
            let hide = debug > 0 || t.hasPrefix("#")
            if t.hasPrefix("#endif") { debug = debug == -1 ? 0 : max(0, debug - 1) }
            lines.append(hide ? "" : l)
        }
        let s = Array(lines.joined(separator: "\n").unicodeScalars)
        var out: [Literal] = [], line = 1, i = 0
        func at(_ p: String, _ i: Int) -> Bool {
            let u = Array(p.unicodeScalars)
            return i + u.count <= s.count && Array(s[i..<i + u.count]) == u
        }
        func str(_ start: Int) -> (end: Int, text: String) {
            var j = start, hashes = 0
            while s[j] == "#" { hashes += 1; j += 1 }
            let q = at("\"\"\"", j) ? "\"\"\"" : "\""
            j += q.count
            let close = q + String(repeating: "#", count: hashes), esc = "\\" + String(repeating: "#", count: hashes)
            var t = ""
            while j < s.count {
                if at(close, j) { return (j + close.count, t) }
                if at(esc, j) {
                    j += esc.count
                    guard j < s.count else { break }
                    if s[j] == "(" {
                        var depth = 0
                        while j < s.count {
                            if s[j] == "\"" {
                                let inner = str(j)
                                out.append(Literal(file: file, line: line + s[start..<j].filter { $0 == "\n" }.count, text: inner.text,
                                                   before: String(String.UnicodeScalarView(s[max(0, j - 40)..<j]))))
                                j = inner.end; continue
                            }
                            if s[j] == "(" { depth += 1 } else if s[j] == ")" { depth -= 1; if depth == 0 { j += 1; break } }
                            j += 1
                        }
                        t += "\u{0}"
                    } else { t += s[j] == "n" ? "\n" : String(s[j]); j += 1 }
                    continue
                }
                t.unicodeScalars.append(s[j]); j += 1
            }
            return (j, t)
        }
        while i < s.count {
            if s[i] == "\n" { line += 1; i += 1; continue }
            if at("//", i) { while i < s.count && s[i] != "\n" { i += 1 }; continue }
            if at("/*", i) { while i < s.count && !at("*/", i) { if s[i] == "\n" { line += 1 }; i += 1 }; i += 2; continue }
            if s[i] == "\"" || (s[i] == "#" && i + 1 < s.count && (s[i + 1] == "\"" || at("##\"", i))) {
                let before = String(String.UnicodeScalarView(s[max(0, i - 40)..<i]))
                let r = str(i)
                out.append(Literal(file: file, line: line, text: r.text, before: before))
                line += s[i..<min(r.end, s.count)].filter { $0 == "\n" }.count
                i = r.end; continue
            }
            i += 1
        }
        return out
    }

    static let sources: [Literal] = {
        var out: [Literal] = []
        let dir = root.appendingPathComponent("Sources")
        for case let u as URL in FileManager.default.enumerator(at: dir, includingPropertiesForKeys: nil)! where u.pathExtension == "swift" {
            let n = u.lastPathComponent
            if n == "SelfTest.swift" || u.path.contains("/cartuccia-cli/") { continue }
            if let s = try? String(contentsOf: u, encoding: .utf8) { out += literals(s, file: n) }
        }
        return out
    }()

    static func normal(_ s: String) -> String {
        s.replacingOccurrences(of: #"%(?:\d+\$)?(@|lld|ld|d|lf|\.\d+f)"#, with: "\u{0}", options: .regularExpression)
            .replacingOccurrences(of: "%%", with: "%")
    }
    static let known = Set(keys.map(normal))

    @Test func scannerReadsLiterals() {
        let l = Self.literals("let a = L(\"Ciao \\(x ? \"uno\" : y(\")\")) due\\n\") // \"no\"\n#if DEBUG\nprint(\"prova\")\n#endif\nlet b = #\"c\"#", file: "x")
        #expect(l.map(\.text) == ["uno", ")", "Ciao \u{0} due\n", "c"])
        #expect(Self.sources.count > 3000)
    }

    /// Ogni `L("…")` del codice sta in `keys.json` (se no: rilancia `Scripts/strings.sh`).
    @Test func everyLInTheCodeIsExtracted() {
        for l in Self.sources where l.before.hasSuffix("L(") && !l.before.hasSuffix("URL(") && !l.before.hasSuffix("SQL(") && !l.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            #expect(Self.known.contains(Self.normal(l.text)), "\(l.file):\(l.line) «\(l.text)»")
        }
    }

    /// Nessuna frase italiana scritta fissa nel codice (cioè non tra le chiavi): comparirebbe in italiano anche in inglese.
    @Test func noHardcodedItalian() {
        // non sono testi dell'interfaccia: testi di Android letti dallo schermo, parole dei nomi dei file, cartelle e file sul Mac
        let skipFiles: Set<String> = ["ThorScreen.swift", "CleanName.swift", "GameDetails.swift", "MultiDisc.swift", "ESDELaunch.swift"]
        let allowed: Set<String> = ["Backup salvataggi/\u{0}", "Backup salvataggi", "Cartuccia/Backup salvataggi", "Cartuccia/Spostati dal Thor", "Salvataggi senza gioco", "Storico salvataggi",
            "Pokemon - Versione ", "Pokémon - Versione ", "giochi", "nome", "cartelle", "estensioni", "sistemi", "regole", "strumenti", "rosso fuoco",
            "verde foglia", "salvataggi", "BIOS…", "invio-\u{0}.sav", "indice-\u{0}.json", "Titolo", "Box - Front - Reconstructed", "PCE", "< 1 min", "Icone", "Copertine"]
        // parole che esistono solo nelle chiavi italiane, mai nelle traduzioni
        func words(_ s: String) -> Set<String> { Set(s.lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { $0.count > 2 }) }
        let italian = Self.keys.reduce(into: Set<String>()) { $0.formUnion(words($1)) }
        let english = Self.en.values.reduce(into: Set<String>()) { $0.formUnion(words($1)) }.union(Self.same.reduce(into: Set<String>()) { $0.formUnion(words($1)) })
        let lexicon = italian.subtracting(english)
        // nomi di console dei database e identificatori dei tipi d'immagine (tradotti dove si mostrano)
        let notText: Set<String> = ["ArtDatabases.swift", "RetroAchievements.swift", "Rules.swift"]
        for l in Self.sources where !skipFiles.contains(l.file) && !notText.contains(l.file) && !allowed.contains(l.text) {
            guard !Self.known.contains(Self.normal(l.text)) else { continue }
            // frasi (almeno due parole, o una con maiuscola iniziale): percorsi, pacchetti, comandi e identificatori no
            let t = l.text.replacingOccurrences(of: "\u{0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard t.range(of: #"^[\w-]+-\s*$|^[A-Z]+-[A-Z]+$|[/@|_=$;{}]|\w\.\w|--|-$"#, options: .regularExpression) == nil else { continue }
            guard t.contains(" ") || t.first?.isUppercase == true || t.hasSuffix("…") else { continue }
            // «calcolo…», « o »: testi di stato e congiunzioni anche se la parola non compare altrove
            guard t.contains("«") || (t.hasSuffix("…") && t.count > 1) || l.before.hasSuffix("separator: ") && words(t).isEmpty && t.contains(where: \.isLetter) || !words(t).isDisjoint(with: lexicon) else { continue }
            Issue.record("italiano fisso in \(l.file):\(l.line): «\(l.text)»")
        }
    }

    /// Testi italiani usati come chiave altrove ma messi nell'interfaccia SENZA traduzione (es. `["Emulatori"][i]`):
    /// una chiave che compare nel codice solo fuori dai contesti tradotti.
    @Test func plainTextsAreNotShownUntranslated() {
        let contexts = ["L(", "LD(", "Text(", "Button(", "Label(", "Toggle(", "Section(", "Picker(", "Menu(", "help(", "Link(", "ProgressView(", "TextField(",
            "SecureField(", "PasswordField(", "GroupBox(", "DisclosureGroup(", "TableColumn(", "LabeledContent(", "CommandMenu(", "alert(", "confirmationDialog(",
            "accessibilityLabel(", "accessibilityHint(", "ContentUnavailableView(", "navigationTitle(", "Window(", "Stepper(", "EmptyState(", "Tab(", "chip(", "row(", "? ", ": ", "prompt:", "title:", "text:"]
        // identificatori (tipi d'immagine, fonti) tradotti solo dove si mostrano, e voci uguali alle chiavi
        let identifiers: Set<String> = ["Sfondo", "Gioco", "Titolo", "Copertina", "Icona", "Quadrata", "Cartuccia", "Disco", "Scatola 3D", "Dal Mac", "Tutto", "Niente",
            "In modo intelligente",
            // cartelle di Cartuccia sul Mac (nomi veri)
            "Salvataggi senza gioco", "Icone", "Copertine", "Spostati dal Thor", "Backup APK"]
        for l in Self.sources where Self.en[l.text] != nil && !identifiers.contains(l.text) && l.text.first?.isUppercase == true {
            let b = l.before.trimmingCharacters(in: CharacterSet(charactersIn: "\n\t "))
            let spaced = l.before
            let ok = contexts.contains { b.hasSuffix($0.trimmingCharacters(in: .whitespaces)) || spaced.hasSuffix($0) }
            #expect(ok, "\(l.file):\(l.line): «\(l.text)» non passa dalle traduzioni")
        }
    }
}
