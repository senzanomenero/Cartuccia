import Foundation

/// Avvio con QUALSIASI emulatore Android: i comandi di avvio di ES-DE per Android (`es_systems.xml` +
/// `es_find_rules.xml`, licenza MIT, copiati in `Resources/esde` con la licenza) interpretati per `am start`.
///
/// ES-DE scrive per ogni sistema una lista di comandi (il primo è il predefinito), es.
/// `%EMULATOR_PPSSPP% %ACTION%=android.intent.action.VIEW %DATA%=%ROMSAF%`, e per ogni emulatore i pacchetti/attività.
/// Differenza dal Mac: ES-DE passa il file con un permesso concesso da lui (`%ROMSAF%`/`%ROMPROVIDER%`); dalla shell
/// non si può concedere nulla, quindi:
///   1. l'emulatore ha già un permesso su una cartella che contiene il file → indirizzo del documento sotto di essa
///      (provato: Eden, melonDS, Lime3DS);
///   2. l'emulatore può leggere tutti i file (MANAGE_EXTERNAL_STORAGE) → `file://` (provato: Lime3DS);
///   3. altrimenti si prova lo stesso `file://` (PPSSPP senza permessi lo apre); se l'emulatore non parte, Cartuccia
///      spiega di aggiungere la cartella dei giochi nell'emulatore (`needsFolder` solo con `tryFile` spento).
/// `%ROM%` (percorso semplice) si passa così com'è.
public enum ESDELaunch {

    public struct Command: Equatable, Sendable {
        public var label: String          // «PPSSPP (Standalone)»
        public var emulator: String       // «PPSSPP» (dopo %EMULATOR_)
        public var template: String
    }

    public struct Catalog: Sendable {
        /// sistema (id della cartella ES-DE) → comandi nell'ordine di ES-DE
        public var systems: [String: [Command]] = [:]
        /// emulatore → «pacchetto/attività» nell'ordine di ES-DE
        public var emulators: [String: [String]] = [:]
        /// Console di ES-DE con nome completo ed estensioni (per leggere cartelle ROM non standard).
        public var infos: [FolderSystems.Info] = []
        public init() {}

        public static func parse(systems: Data, rules: Data) -> Catalog {
            var c = Catalog()
            let s = SystemsParser(); let p1 = XMLParser(data: systems); p1.delegate = s; p1.parse()
            c.systems = s.out
            c.infos = s.infos
            let r = RulesParser(); let p2 = XMLParser(data: rules); p2.delegate = r; p2.parse()
            c.emulators = r.out
            c.addCartucciaExtras()
            return c
        }

        /// Emulatori che ES-DE non conosce, con un avvio PROVATO dal vivo da Cartuccia (in coda ai comandi del sistema).
        /// PokeDaisy 1.4.0: `LibraryActivity` accetta VIEW con un `file://` di .gba/.gb/.gbc/.nds e tipo MIME
        /// (senza tipo Android non trova l'attività). La vecchia `LaunchActivity` del registro di Cocoon non c'è più.
        public static let cartucciaExtras: [(emulator: String, component: String, label: String, systems: [String], template: String)] = [
            ("POKEDAISY", "com.pokedaisy.app/.LibraryActivity", "PokeDaisy (Standalone)", ["nds", "gba", "gb", "gbc"],
             "%EMULATOR_POKEDAISY% %ACTION%=android.intent.action.VIEW %DATA%=%ROMSAF% %MIMETYPE%=application/octet-stream"),
        ]

        /// Pacchetti avviati con un comando di Cartuccia: il modo del registro di Cocoon non vale per loro.
        public static var cartucciaPackages: Set<String> {
            Set(cartucciaExtras.map { String($0.component.prefix { $0 != "/" }) })
        }

        mutating func addCartucciaExtras() {
            for x in Self.cartucciaExtras where emulators[x.emulator] == nil {
                emulators[x.emulator] = [x.component]
                for sys in x.systems {
                    systems[sys, default: []].append(Command(label: x.label, emulator: x.emulator, template: x.template))
                }
            }
        }

        /// Pacchetti di un emulatore con la loro attività.
        public func components(_ emulator: String) -> [(package: String, component: String)] {
            (emulators[emulator] ?? []).map { e in
                let pkg = String(e.prefix { $0 != "/" })
                return (pkg, e)
            }
        }
    }

    /// Dove sta il file per l'emulatore scelto.
    public struct Env: Sendable {
        public var path: String               // /storage/emulated/0/ROMs/psp/Gioco.iso
        public var package: String
        public var component: String          // pacchetto/attività
        public var trees: [String]            // cartelle con permesso (id dei documenti)
        public var allFiles: Bool
        /// Prova `file://` anche senza accesso a tutti i file.
        public var tryFile = true
        public init(path: String, package: String, component: String, trees: [String], allFiles: Bool, tryFile: Bool = true) {
            self.path = path; self.package = package; self.component = component; self.trees = trees; self.allFiles = allFiles
            self.tryFile = tryFile
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        case needsFolder              // l'emulatore non può leggere il file: va aggiunta la cartella dei giochi
        case unsupported(String)      // comando che dalla shell non si può fare (es. app Android, file iniettati)
    }

    /// Indirizzo da dare al posto di %ROMSAF%/%ROMPROVIDER%.
    public static func uri(_ env: Env) -> String? {
        if let u = GameLaunch.documentURI(for: env.path, trees: env.trees) { return u }
        // PROVATO: Lime3DS (accesso a tutti i file) e PPSSPP (SENZA permessi: Android 13 lascia leggere il file) aprono
        // il gioco da `file://`. Si prova sempre; se l'emulatore rifiuta, lo dice il controllo dopo l'avvio.
        if env.allFiles || env.tryFile { return "file://" + env.path.split(separator: "/", omittingEmptySubsequences: false)
            .map { GameLaunch.encode(String($0)) }.joined(separator: "/") }
        return nil
    }

    /// Argomenti di `am start` per un comando di ES-DE. `inject` legge un file sul Thor (per %INJECT%).
    public static func arguments(_ cmd: Command, env: Env, quote: (String) -> String,
                                 inject: (String) -> String? = { _ in nil }) -> Result<String, Failure> {
        let rom = env.path
        let dir = (rom as NSString).deletingLastPathComponent
        let base = ((rom as NSString).lastPathComponent as NSString).deletingPathExtension
        let romPath = (dir as NSString).deletingLastPathComponent
        let known = ["%ROMRAW%": rom, "%ROM%": rom, "%GAMEDIRRAW%": dir, "%ROMPATHRAW%": romPath, "%ROMPATH%": romPath,
                     "%BASENAME%": base, "%EXTERNALDATA%": "/storage/emulated/0", "%INTERNALDATA%": "/data/data",
                     "%ANDROIDPACKAGE%": env.package]
        /// Sostituzione in UNA passata sul testo di ES-DE: ciò che arriva dal nome della ROM non viene mai riletto
        /// («Gioco %ROM%.gba» resta così com'è).
        func expand(_ text: String) -> Result<String, Failure> {
            var out = "", rest = Substring(text)
            while let r = rest.range(of: "%[A-Z_]+%", options: .regularExpression) {
                out += rest[..<r.lowerBound]
                let key = String(rest[r])
                if let v = known[key] { out += v }
                else if key == "%ROMSAF%" || key == "%ROMPROVIDER%" {
                    guard let u = uri(env) else { return .failure(.needsFolder) }
                    out += u
                } else { return .failure(.unsupported(text)) }
                rest = rest[r.upperBound...]
            }
            return .success(out + rest)
        }
        func value(_ raw: String) -> Result<String, Failure> {
            var v = raw
            if v.hasPrefix("\""), v.hasSuffix("\""), v.count >= 2 { v = String(v.dropFirst().dropLast()) }
            guard v.hasPrefix("%INJECT%=") else { return expand(v) }
            let file: String
            switch expand(String(v.dropFirst("%INJECT%=".count))) { case .failure(let f): return .failure(f); case .success(let x): file = x }
            let target = file.hasPrefix("/") ? file : (dir as NSString).appendingPathComponent(file)
            guard let text = inject(target)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return .failure(.unsupported(L("file \(file) mancante")))
            }
            return .success(text)
        }
        var out: [String] = []
        for tok in tokens(cmd.template) {
            if tok.hasPrefix("%EMULATOR_") { out.append("-n " + quote(env.component)); continue }
            switch tok {
            case "%ACTIVITY_CLEAR_TASK%": out.append("--activity-clear-task"); continue
            case "%ACTIVITY_CLEAR_TOP%": out.append("--activity-clear-top"); continue
            case "%ACTIVITY_NO_HISTORY%": out.append("--activity-no-history"); continue
            default: break
            }
            guard let eq = tok.range(of: "%=") else { return .failure(.unsupported(tok)) }
            let key = String(tok[tok.startIndex..<eq.lowerBound]) + "%"
            let raw = String(tok[eq.upperBound...])
            let v: String
            switch value(raw) { case .failure(let f): return .failure(f); case .success(let s): v = s }
            switch key {
            case "%ACTION%": out.append("-a " + quote(v))
            case "%CATEGORY%": out.append("-c " + quote(v))
            case "%MIMETYPE%": out.append("-t " + quote(v))
            case "%DATA%": out.append("-d " + quote(v))
            default:
                func name(_ p: String) -> String { String(key.dropFirst(p.count).dropLast()) }
                if key.hasPrefix("%EXTRABOOL_") {
                    guard ["true", "false", "1", "0"].contains(v.lowercased()) else { return .failure(.unsupported(tok)) }
                    out.append("--ez \(quote(name("%EXTRABOOL_"))) \(quote(v))")
                }
                else if key.hasPrefix("%EXTRAINTEGER_") { out.append("--ei \(quote(name("%EXTRAINTEGER_"))) \(quote(v))") }
                else if key.hasPrefix("%EXTRAARRAY_") { out.append("--esa \(quote(name("%EXTRAARRAY_"))) \(quote(v))") }
                else if key.hasPrefix("%EXTRA_") { out.append("--es \(quote(name("%EXTRA_"))) \(quote(v))") }
                else { return .failure(.unsupported(key)) }
            }
        }
        // l'attività va sempre indicata (anche quando il comando non la nomina)
        if !out.contains(where: { $0.hasPrefix("-n ") }) { out.insert("-n " + quote(env.component), at: 0) }
        return .success(out.joined(separator: " "))
    }

    /// Parole del comando: separate da spazi, tranne dentro le virgolette.
    static func tokens(_ s: String) -> [String] {
        var out: [String] = [], cur = "", inQuote = false
        for ch in s {
            if ch == "\"" { inQuote.toggle(); cur.append(ch) }
            else if ch == " " && !inQuote { if !cur.isEmpty { out.append(cur); cur = "" } }
            else { cur.append(ch) }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    // MARK: lettura dei file di ES-DE

    private final class SystemsParser: NSObject, XMLParserDelegate {
        var out: [String: [Command]] = [:]
        var infos: [FolderSystems.Info] = []
        var name = "", text = "", label = "", full = "", exts = ""
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?,
                    attributes a: [String: String] = [:]) {
            text = ""
            if e == "command" { label = a["label"] ?? "" }
            if e == "system" { name = ""; full = ""; exts = "" }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if e == "name", name.isEmpty { name = t.lowercased() }
            if e == "fullname" { full = t }
            if e == "extension" { exts = t }
            if e == "system", !name.isEmpty {
                infos.append(FolderSystems.Info(id: name, fullName: full, extensions: exts.split(separator: " ").map(String.init)))
            }
            if e == "command", let r = t.range(of: "%EMULATOR_"), let end = t.range(of: "%", range: r.upperBound..<t.endIndex) {
                let emu = String(t[r.upperBound..<end.lowerBound])
                out[name, default: []].append(Command(label: label, emulator: emu, template: t))
            }
            text = ""
        }
    }

    private final class RulesParser: NSObject, XMLParserDelegate {
        var out: [String: [String]] = [:]
        var name = "", text = "", isPackage = false
        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?,
                    attributes a: [String: String] = [:]) {
            text = ""
            if e == "emulator" { name = a["name"] ?? "" }
            if e == "rule" { isPackage = a["type"] == "androidpackage" }
        }
        func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            if e == "entry", isPackage {
                let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if t.contains("/") { out[name, default: []].append(t) }
            }
            text = ""
        }
    }
}
