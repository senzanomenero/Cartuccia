import Foundation

/// Avvio di un gioco sul Thor dal Mac con lo STESSO emulatore che usa Cocoon.
///
/// Cocoon scrive in `/sdcard/Cocoon/launch_debug.log` ogni avvio: emulatore (`Player:`), file (`Resolved file:`),
/// intent (`Intent: action=…, data=…, component=…`) e nomi degli extra. Da lì si ricava come avviare ogni sistema.
/// Il problema: Cocoon passa un indirizzo `content://` sotto la SUA cartella (`tree/primary:ROMs`) e concede il permesso
/// all'emulatore; dal Mac (utente shell, UID 2000) quel permesso non si può dare («UID 2000 does not have permission»).
/// Soluzione PROVATA (Eden, melonDS, Lime3DS): ogni emulatore ha già un permesso persistente su una sua cartella
/// (`dumpsys activity permissions`, es. Eden → `tree/primary:ROMs/switch`): si costruisce l'indirizzo del file SOTTO
/// quella cartella e non serve concedere nulla.
public enum GameLaunch {

    /// Un avvio letto dal registro di Cocoon.
    public struct Record: Equatable, Sendable {
        public var player: String          // «Eden», «RetroArch (64 bits) - mgba»
        public var component: String       // «dev.eden.eden_emulator/org.yuzu.yuzu_emu.activities.EmulationActivity»
        public var action: String
        public var hasData: Bool
        public var extras: [String]
        public var file: String            // /storage/emulated/0/ROMs/…
        /// Ora dell'avvio (riga «Player:», ora locale del Thor).
        public var date: Date? = nil
        public var package: String { String(component.prefix { $0 != "/" }) }
    }

    /// Legge il registro: un record per avvio, nell'ordine del file.
    public static func parseLog(_ text: String, timeZone: TimeZone = .current) -> [Record] {
        var out: [Record] = []
        var player = "", file = "", component = "", action = "", hasData = false
        var date: Date?
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.timeZone = timeZone
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        func after(_ line: Substring, _ key: String) -> String? {
            guard let r = line.range(of: key) else { return nil }
            return String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        for line in text.split(separator: "\n") {
            if let v = after(line, "] Player: ") {
                player = v; file = ""; component = ""; action = ""
                date = line.hasPrefix("[") ? line.dropFirst().split(separator: "]").first.flatMap { fmt.date(from: String($0)) } : nil
                if let p = v.range(of: " (", options: .backwards) { player = String(v[..<p.lowerBound]) }
            } else if let v = after(line, "] Resolved file: ") {
                file = v.components(separatedBy: " (exists=").first ?? v
            } else if let v = after(line, "] Intent: ") {
                // action=…, data=…, component=ComponentInfo{pkg/cls}
                action = v.components(separatedBy: "action=").dropFirst().first?.components(separatedBy: ",").first ?? ""
                let data = v.components(separatedBy: "data=").dropFirst().first?.components(separatedBy: ", component=").first ?? "null"
                hasData = data != "null"
                if let c = v.range(of: "ComponentInfo{"), let e = v.range(of: "}", range: c.upperBound..<v.endIndex) {
                    component = String(v[c.upperBound..<e.lowerBound])
                }
            } else if let v = after(line, "] Intent extras: ") {
                let extras = v == "none" ? [] : v.components(separatedBy: ", ").map { $0.trimmingCharacters(in: .whitespaces) }
                if !component.isEmpty, !file.isEmpty {
                    out.append(Record(player: player, component: component, action: action, hasData: hasData,
                                      extras: extras, file: file, date: date))
                }
            }
        }
        return out
    }

    /// Percorso «vero» del Thor: /sdcard/… → /storage/emulated/0/…
    public static func storagePath(_ p: String) -> String {
        if p.hasPrefix("/sdcard/") { return "/storage/emulated/0/" + p.dropFirst("/sdcard/".count) }
        return p
    }

    /// Cartella del sistema (ultima cartella prima del file, es. «nds»).
    static func system(of path: String) -> String {
        (((storagePath(path) as NSString).deletingLastPathComponent) as NSString).lastPathComponent.lowercased()
    }

    /// L'avvio da imitare per un file: prima lo stesso file, poi l'ultimo avvio di un gioco della stessa cartella.
    public static func record(for path: String, in log: [Record]) -> Record? {
        let p = storagePath(path)
        if let same = log.last(where: { $0.file == p }) { return same }
        let sys = (p as NSString).deletingLastPathComponent
        return log.last { ($0.file as NSString).deletingLastPathComponent == sys }
    }

    /// Permessi persistenti per pacchetto dall'output di `dumpsys activity permissions`: id dei documenti delle
    /// cartelle (es. «primary:ROMs/switch»).
    public static func parseGrants(_ dump: String) -> [String: [String]] {
        var out: [String: [String]] = [:]
        var uri = "", pkg = ""
        for line in dump.split(separator: "\n") {
            if line.contains("UriPermission{"), let r = line.range(of: "content://") {
                uri = String(line[r.lowerBound...].prefix { $0 != " " })
            } else if let r = line.range(of: "targetPkg=") {
                pkg = String(line[r.upperBound...].prefix { $0 != " " })
            } else if line.contains("persisted=0x"), !line.contains("persisted=0x0"),
                      let t = uri.range(of: "/tree/") {
                let enc = String(uri[t.upperBound...])
                if let id = enc.removingPercentEncoding, !id.contains("/document/") {
                    if !(out[pkg] ?? []).contains(id) { out[pkg, default: []].append(id) }
                }
            }
        }
        return out
    }

    /// Codifica come `Uri.encode` di Android (lascia lettere, cifre e «_-!.~'()*»).
    public static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128)))
        allowed.insert(charactersIn: "_-!.~'()*")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    /// Indirizzo `content://` del file sotto una cartella su cui il pacchetto ha il permesso; nil se non ce l'ha.
    public static func documentURI(for path: String, trees: [String]) -> String? {
        let p = storagePath(path)
        guard p.hasPrefix("/storage/emulated/0/") else { return nil }
        let doc = "primary:" + p.dropFirst("/storage/emulated/0/".count)
        // la cartella più vicina al file
        guard let tree = trees.filter({ doc.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) else { return nil }
        return "content://com.android.externalstorage.documents/tree/\(encode(tree))/document/\(encode(doc))"
    }

    /// Perché non si può avviare dal Mac.
    public enum Problem: Error, Equatable, Sendable {
        case neverLaunched          // sistema sconosciuto: né Cocoon né ES-DE sanno con cosa aprirlo
        case noFolderPermission(String, folder: String)   // l'emulatore non può leggere il file: aggiungere la cartella
        case unknownShape(String)   // l'emulatore non si può avviare da fuori con un gioco (caso impossibile)
        case noEmulator(String)     // nessun emulatore adatto installato (nomi suggeriti)
    }

    // MARK: partita già aperta

    /// Compito di un emulatore nei recenti di Android (`dumpsys activity recents`): l'intent con cui è nato.
    /// Riaprirlo con lo STESSO intent (azione, dati, tipo, categorie, componente) non avvia nulla: Android porta
    /// davanti il compito com'è («its current task has been brought to the front», PROVATO su Impostazioni).
    public struct RecentTask: Equatable, Sendable {
        public var id: Int
        public var action: String?
        public var data: String?
        public var type: String?
        public var categories: [String]
        public var component: String       // pacchetto/attività (forma breve «pkg/.Cls» accettata da am)
        public var package: String { String(component.prefix { $0 != "/" }) }

        /// Argomenti di `am start` che riportano davanti questo compito.
        public func resumeArguments(quote: (String) -> String) -> String {
            var a: [String] = []
            if let action { a.append("-a " + quote(action)) }
            for c in categories { a.append("-c " + quote(c)) }
            if let data, let type { a.append("-d " + quote(data) + " -t " + quote(type)) }
            else if let data { a.append("-d " + quote(data)) }
            else if let type { a.append("-t " + quote(type)) }
            a.append("-n " + quote(component))
            return a.joined(separator: " ")
        }
    }

    /// Compiti dei recenti nell'ordine di Android (il primo è il più recente).
    public static func parseRecents(_ text: String) -> [RecentTask] {
        var out: [RecentTask] = []
        var id: Int?
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("* Recent #"), let r = line.range(of: " #", options: .backwards) {
                id = Int(line[r.upperBound...].prefix { $0.isNumber })
            } else if let tid = id, line.hasPrefix("intent={"), line.hasSuffix("}") {
                let body = String(line.dropFirst("intent={".count).dropLast())
                let f = fields(body)
                if let cmp = f["cmp"] {
                    let cats = f["cat"].map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
                        .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } } ?? []
                    out.append(RecentTask(id: tid, action: f["act"], data: f["dat"], type: f["typ"], categories: cats, component: cmp))
                }
                id = nil
            }
        }
        return out
    }

    /// «act=… cat=[a,b] dat=file:///… flg=0x1 cmp=pkg/.Cls» → campi (i valori possono contenere spazi solo in `dat`).
    static func fields(_ body: String) -> [String: String] {
        let keys = ["act", "cat", "dat", "typ", "flg", "pkg", "cmp", "bnds", "sel"]
        var marks: [(String, String.Index, String.Index)] = []   // chiave, inizio chiave, inizio valore
        var i = body.startIndex
        while i < body.endIndex {
            if i == body.startIndex || body[body.index(before: i)] == " " {
                for k in keys where body[i...].hasPrefix(k + "=") {
                    marks.append((k, i, body.index(i, offsetBy: k.count + 1)))
                    break
                }
                if body[i...].hasPrefix("(has ") { marks.append(("(has", i, i)) }   // «(has extras)», «(has clip)»
            }
            i = body.index(after: i)
        }
        var out: [String: String] = [:]
        for (n, m) in marks.enumerated() {
            let end = n + 1 < marks.count ? marks[n + 1].1 : body.endIndex
            out[m.0] = String(body[m.2..<end]).trimmingCharacters(in: .whitespaces)
        }
        return out
    }

    /// Gioco che l'emulatore ha aperto ADESSO: l'ultimo avvio (di Cocoon o di Cartuccia) dopo che il processo è
    /// partito. Prima della partenza del processo = l'emulatore è stato riaperto da allora: non si sa.
    public static func currentGame(package: String, records: [Record], cartuccia: (path: String, date: Date)?,
                                   processStart: Date) -> String? {
        var best: (String, Date)?
        for r in records where r.package == package {
            if let d = r.date, d > (best?.1 ?? .distantPast) { best = (storagePath(r.file), d) }
        }
        if let c = cartuccia, c.date > (best?.1 ?? .distantPast) { best = (storagePath(c.path), c.date) }
        guard let best, best.1 >= processStart.addingTimeInterval(-10) else { return nil }
        return best.0
    }

    public struct Plan: Equatable, Sendable {
        public var player: String
        public var package: String
        /// Argomenti di `am start` (già quotati per la shell).
        public var arguments: String
        /// Avvio con percorso del file (non ancora provato dal vivo).
        public var untested: Bool
    }

    /// Prepara il comando `am start`. `quote` = quoting della shell del Thor.
    /// Ordine («Automatico»): 1) l'emulatore con cui Cocoon ha aperto questo gioco (o l'ultimo della stessa cartella),
    /// con il modo di Cocoon; 2) i comandi di ES-DE per quel sistema, solo emulatori installati: prima quelli per i due
    /// schermi (DS/3DS), poi gli altri dedicati, in coda i multi-sistema (RetroArch). `allFiles` = pacchetti con accesso
    /// a tutti i file (si può passare `file://`). `preferred` = emulatore scelto per QUESTO gioco: se è installato e
    /// adatto si usa solo quello (con il modo di Cocoon se è lo stesso emulatore), altrimenti vale «Automatico».
    public static func plan(path: String, log: [Record], grants: [String: [String]], quote: (String) -> String,
                            catalog: ESDELaunch.Catalog? = nil, installed: Set<String> = [], allFiles: Set<String> = [],
                            systemID: String? = nil, preferred: String? = nil,
                            inject: (String) -> String? = { _ in nil }) -> Result<Plan, Problem> {
        let p = storagePath(path)
        let folder = "ROMs/" + system(of: path)
        let cocoon = record(for: path, in: log)
        // cartelle non standard: l'id della console lo dà la libreria (es. «Game Boy Advance» → gba)
        let sys = systemID ?? system(of: path)
        let cmds = catalog?.systems[sys] ?? []
        var candidates: [(ESDELaunch.Command, String, String)] = []   // comando, pacchetto, componente
        if let catalog {
            for c in cmds {
                for comp in catalog.components(c.emulator) where installed.contains(comp.package) {
                    candidates.append((c, comp.package, comp.component))
                }
            }
            // dal Mac non si vede se il core di RetroArch c'è: i dedicati prima, i multi-sistema in coda
            candidates = candidates.enumerated().sorted { a, b in
                let ra = rank(a.element.1, emulator: a.element.0.emulator, system: sys)
                let rb = rank(b.element.1, emulator: b.element.0.emulator, system: sys)
                return ra != rb ? ra < rb : a.offset < b.offset
            }.map(\.element)
        }
        // scelta per questo gioco: vale solo se l'emulatore c'è ed è adatto
        // (anche un emulatore che Cocoon ha usato per un altro gioco della cartella: si imita quell'avvio)
        let prefRecord = preferred.flatMap { pk in record(for: path, in: log.filter { $0.package == pk }) }
        let pref = preferred.flatMap { pk in
            (prefRecord != nil && installed.contains(pk)) || candidates.contains { $0.1 == pk } ? pk : nil
        }
        var firstFailure: Problem?
        // emulatori con un comando di Cartuccia provato: si usa quello (il modo registrato da Cocoon può essere vecchio)
        if let r = pref == nil ? cocoon : prefRecord, !(catalog != nil && ESDELaunch.Catalog.cartucciaPackages.contains(r.package)) {
            switch cocoonPlan(r, path: p, grants: grants, allFiles: allFiles, quote: quote, folder: folder) {
            case .success(let plan): return .success(plan)
            case .failure(let f): firstFailure = f
            }
        }
        if catalog != nil {
            if let pref {
                candidates = candidates.filter { $0.1 == pref }
            } else if let r = cocoon {
                // l'emulatore che usa Cocoon prima di tutti; con Cocoon, SOLO quello (niente cambi a sorpresa)
                let same = candidates.filter { $0.1 == r.package }
                if !same.isEmpty || firstFailure != nil { candidates = same }
            }
            for (c, pkg, comp) in candidates {
                let player = displayName(c.label)
                let env = ESDELaunch.Env(path: p, package: pkg, component: comp, trees: grants[pkg] ?? [],
                                         allFiles: allFiles.contains(pkg))
                switch ESDELaunch.arguments(c, env: env, quote: quote, inject: inject) {
                case .success(let args): return .success(Plan(player: player, package: pkg, arguments: args, untested: true))
                case .failure(.needsFolder): if firstFailure == nil { firstFailure = .noFolderPermission(player, folder: folder) }
                case .failure(.unsupported): if firstFailure == nil { firstFailure = .unknownShape(player) }
                }
            }
            if let f = firstFailure { return .failure(f) }
            if !cmds.isEmpty {
                var names: [String] = []
                for c in cmds where !names.contains(displayName(c.label)) { names.append(displayName(c.label)) }
                return .failure(.noEmulator(names.prefix(3).joined(separator: ", ")))
            }
        }
        return .failure(firstFailure ?? .neverLaunched)
    }

    /// Posto nella scelta automatica: 0 = due schermi su DS/3DS, 1 = dedicato, 2 = multi-sistema (RetroArch, Lemuroid).
    static func rank(_ package: String, emulator: String, system: String) -> Int {
        let entry = EmulatorUpdates.entry(package)
        if emulator == "RETROARCH" || entry?.system == .multi { return 2 }
        if ["nds", "n3ds"].contains(system), entry?.dualScreen == true { return 0 }
        return 1
    }

    /// Un emulatore che si può scegliere per un gioco.
    public struct Option: Equatable, Sendable, Identifiable {
        public var package: String
        public var name: String
        public var id: String { package }
        public init(package: String, name: String) { self.package = package; self.name = name }
    }

    /// Emulatori adatti al gioco e installati sul Thor, nell'ordine della scelta automatica (uno per pacchetto;
    /// RetroArch una volta sola: il core è quello di ES-DE o di Cocoon). Include l'emulatore di Cocoon per quella
    /// cartella anche se ES-DE non lo conosce (es. PokeDaisy per i GBA).
    public static func options(path: String, log: [Record], catalog: ESDELaunch.Catalog, installed: Set<String>,
                               systemID: String? = nil) -> [Option] {
        let sys = systemID ?? system(of: path)
        var list: [(option: Option, rank: Int, specific: Int)] = []
        for c in catalog.systems[sys] ?? [] {
            let comps = catalog.components(c.emulator)
            for comp in comps where installed.contains(comp.package) {
                let name = c.emulator == "RETROARCH" ? "RetroArch" : displayName(c.label)
                if let i = list.firstIndex(where: { $0.option.package == comp.package }) {
                    // stesso pacchetto sotto più nomi (melonDualDS = MELONDS e WATERMELONDS): vince il nome più preciso
                    if comps.count < list[i].specific { list[i].option.name = name; list[i].specific = comps.count }
                } else {
                    list.append((Option(package: comp.package, name: name),
                                 rank(comp.package, emulator: c.emulator, system: sys), comps.count))
                }
            }
        }
        // emulatori con cui Cocoon ha aperto giochi di questa cartella (anche se ES-DE non li conosce)
        let dir = (storagePath(path) as NSString).deletingLastPathComponent
        for r in log.reversed() where (r.file as NSString).deletingLastPathComponent == dir
            && installed.contains(r.package) && !list.contains(where: { $0.option.package == r.package }) {
            list.append((Option(package: r.package, name: r.player), rank(r.package, emulator: "", system: sys), 1))
        }
        return list.enumerated().sorted { a, b in
            a.element.rank != b.element.rank ? a.element.rank < b.element.rank : a.offset < b.offset
        }.map(\.element.option)
    }

    /// «PPSSPP (Standalone)» → «PPSSPP»; i core di RetroArch → «RetroArch · mGBA».
    static func displayName(_ label: String) -> String {
        if label.hasSuffix(" (Standalone)") { return String(label.dropLast(L(" (Standalone)").count)) }
        return L("RetroArch · ") + label
    }

    /// Il modo in cui Cocoon ha avviato quell'emulatore.
    static func cocoonPlan(_ r: Record, path p: String, grants: [String: [String]], allFiles: Set<String>,
                           quote: (String) -> String, folder: String) -> Result<Plan, Problem> {
        let pkg = r.package
        let base = "-n \(quote(r.component))"
        // AetherSX2/NetherSX2: percorso nel parametro bootPath
        if r.extras.contains("bootPath") {
            return .success(Plan(player: r.player, package: pkg,
                                 arguments: "-a android.intent.action.MAIN \(base) --es bootPath \(quote(p))", untested: true))
        }
        // RetroArch: ROM + core (dal nome del lettore, «… - mgba»)
        if r.extras.contains("ROM") && r.extras.contains("LIBRETRO") {
            guard let core = r.player.components(separatedBy: " - ").dropFirst().last?.trimmingCharacters(in: .whitespaces),
                  !core.isEmpty else { return .failure(.unknownShape(r.player)) }
            let ext = "/storage/emulated/0/Android/data/\(pkg)/files"
            let args = [
                "-a android.intent.action.MAIN", base,
                "--es ROM \(quote(p))",
                "--es LIBRETRO \(quote("/data/data/\(pkg)/cores/\(core)_libretro_android.so"))",
                "--es CONFIGFILE \(quote(ext + "/retroarch.cfg"))",
                "--es DATADIR \(quote("/data/data/\(pkg)"))",
                "--es SDCARD \(quote("/storage/emulated/0"))",
                "--es EXTERNAL \(quote(ext))",
            ].joined(separator: " ")
            return .success(Plan(player: r.player, package: pkg, arguments: args, untested: true))
        }
        let env = ESDELaunch.Env(path: p, package: pkg, component: r.component, trees: grants[pkg] ?? [],
                                 allFiles: allFiles.contains(pkg))
        guard let uri = ESDELaunch.uri(env) else { return .failure(.noFolderPermission(r.player, folder: folder)) }
        let viaTree = documentURI(for: p, trees: grants[pkg] ?? []) != nil
        // melonDS: indirizzo nel parametro «uri» con la sua azione
        if r.extras.contains("uri") {
            return .success(Plan(player: r.player, package: pkg,
                                 arguments: "-a \(quote(r.action)) \(base) --es uri \(quote(uri))", untested: !viaTree))
        }
        // Eden, Azahar/Lime3DS, PokeDaisy e simili: indirizzo come dati (azione VIEW: Eden la accetta, provato)
        if r.hasData {
            return .success(Plan(player: r.player, package: pkg,
                                 arguments: "-a android.intent.action.VIEW -d \(quote(uri)) \(base)", untested: !viaTree))
        }
        return .failure(.unknownShape(r.player))
    }
}
