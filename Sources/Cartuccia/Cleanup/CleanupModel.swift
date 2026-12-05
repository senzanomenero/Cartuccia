import SwiftUI
import AppKit
import CryptoKit
@preconcurrency import UserNotifications
import ADBKit
import CartucciaCore

/// Strumento «Pulizia» (come CleanMyMac): scansione SOLO in lettura, poi l'utente sceglie ogni singola operazione
/// e conferma. Nulla viene eliminato, spostato o sovrascritto senza la sua conferma.
@MainActor
final class CleanupModel: ObservableObject {
    static let shared = CleanupModel()
    /// `--pulizia-demo`: «Conferma» simula tutto (nessun comando sul Thor, niente copie sul Mac).
    #if DEBUG
    static let demo = CommandLine.arguments.contains("--pulizia-demo")
    #else
    static let demo = false
    #endif
    /// C'è un trasferimento o una conversione: i temporanei non si propongono né si toccano (sostituito nei test).
    var writing: @MainActor () -> Bool = { ActiveWork.writing }

    enum Action: String, Hashable, Sendable {
        case delete      // elimina il file o la cartella (per sempre: su Android non c'è il cestino)
        case clear       // svuota il contenuto di una cartella (cache, shader)
        case trim        // `pm trim-caches`: Android svuota le cache interne di tutte le app
        case toMac       // copia sul Mac, verifica (dimensione + SHA‑1), poi toglie dal Thor

        var label: String {
            switch self {
            case .delete: return L("Elimina")
            case .clear: return L("Svuota")
            case .trim: return L("Svuota")
            case .toMac: return L("Sposta sul Mac")
            }
        }
        /// Operazioni che cancellano per sempre (vanno nel riepilogo finale).
        var destructive: Bool { self != .toMac }
    }

    struct Item: Identifiable, Hashable {
        let id: String
        var title: String
        var detail: String
        var size: Int64
        var path: String?
        var actions: [Action]
        /// Non selezionabile: perché (mostrato spento).
        var blocked: String?
        /// Doppioni: gruppo in cui resta sempre almeno una copia.
        var dupGroup: String?
        var dupGroupSize = 0
        /// Proposta già selezionata dopo la scansione (solo cose sicure).
        var suggested = false
        /// Dimensione esatta del file quando è stato trovato: se al momento di agire è diversa, non si tocca.
        var exact: Int64?
        /// Copia interrotta di Cartuccia: data di modifica vista nel controllo.
        var temporary: Int64?
    }

    struct Group: Identifiable, Hashable {
        let id: String
        var title: String
        var symbol: String
        var color: Color
        var explanation: String
        var items: [Item]
        var total: Int64 { items.filter { $0.blocked == nil }.map(\.size).reduce(0, +) }
    }

    enum Phase: Equatable { case idle, scanning, results, confirming, running, done }

    @Published var phase: Phase = .idle
    /// Pagina intera aperta nella panoramica del Thor.
    @Published var pageOpen = false
    @Published var groups: [Group] = []
    @Published private(set) var step = ""
    @Published private(set) var progress: Double = 0
    /// Durante il controllo: spazio trovato finora e passo in corso (per l'animazione della scheda).
    @Published private(set) var foundSoFar: Int64 = 0
    @Published private(set) var stepIndex = 0
    /// Ordine dei passi del controllo (= id dei gruppi).
    //: «Giochi mai giocati» al posto dei resti di app, che ora stanno in «Grandi e obsoleti».
    static let stepIDs = ["cache", "shader", "apk", "media", "switch", "unplayed", "dup", "big"]
    @Published var selection: Set<String> = []
    @Published var chosen: [String: Action] = [:]
    @Published private(set) var lastScan: Date?
    @Published private(set) var scanning = false
    @Published private(set) var report: [String] = []
    @Published private(set) var runStep = ""
    private var autoScanned = Set<String>()

    /// Spazio che si recupererebbe con tutto ciò che è selezionabile e superfluo (i «File grandi» sono giochi e
    /// documenti tuoi: si mostrano, ma non contano come spazio da recuperare).
    /// Quello che CONSIGLIAMO di togliere (le voci preselezionate): solo questo va nel cerchio, nel numero grande e nelle
    /// icone della scheda (non si conta ciò che è spento di base, es. i giochi mai giocati).
    var recommended: [Item] { groups.flatMap(\.items).filter { $0.suggested && $0.blocked == nil } }
    var reclaimable: Int64 { recommended.map(\.size).reduce(0, +) }
    /// Per sezione: GB consigliati (le sezioni senza voci consigliate non compaiono nel cerchio).
    var recommendedParts: [(id: String, size: Int64)] {
        groups.compactMap { g in
            let n = g.items.filter { $0.suggested && $0.blocked == nil }.map(\.size).reduce(0, +)
            return n > 0 ? (g.id, n) : nil
        }.sorted { $0.size > $1.size }
    }
    var recommendedCount: Int { recommended.count }
    /// Per il cerchio della scheda: ogni sezione con il consigliato (acceso) e il resto (tenue, non scelto di base).
    var donutParts: [CompositionDonut.Part] {
        groups.compactMap { g in
            let free = g.items.filter { $0.blocked == nil }
            let rec = free.filter(\.suggested).map(\.size).reduce(0, +)
            let other = free.filter { !$0.suggested }.map(\.size).reduce(0, +)
            return rec + other > 0 ? CompositionDonut.Part(id: g.id, recommended: rec, other: other) : nil
        }.sorted { ($0.recommended, $0.other) > ($1.recommended, $1.other) }
    }
    var selectedItems: [Item] { groups.flatMap(\.items).filter { selection.contains($0.id) } }
    var selectedSize: Int64 { selectedItems.map(\.size).reduce(0, +) }
    func action(for it: Item) -> Action { chosen[it.id] ?? it.actions[0] }
    var destructiveSelection: [Item] { selectedItems.filter { action(for: $0).destructive } }

    // MARK: selezione

    /// Percorso → gruppo di doppioni: il vincolo «una copia resta sempre» vale per il FILE, in qualunque sezione lo si scelga.
    private var dupPaths: [String: (group: String, size: Int)] {
        var m: [String: (group: String, size: Int)] = [:]
        for it in groups.flatMap(\.items) { if let g = it.dupGroup, let p = it.path { m[RemotePath.key(p)] = (g, it.dupGroupSize) } }
        return m
    }

    func canToggle(_ it: Item) -> Bool {
        guard it.blocked == nil else { return false }
        if selection.contains(it.id) { return true }
        let dups = dupPaths
        guard let p = it.path.map(RemotePath.key), let d = dups[p] else { return true }
        // copie già scelte, anche da altre sezioni (la stessa scelta due volte conta una)
        let chosen = Set(groups.flatMap(\.items).filter { selection.contains($0.id) }.compactMap { $0.path.map(RemotePath.key) }
            .filter { dups[$0]?.group == d.group && $0 != p })
        return Cleanup.canSelect(chosen.count, groupSize: d.size)
    }

    func toggle(_ it: Item) {
        if selection.contains(it.id) { selection.remove(it.id) } else if canToggle(it) { selection.insert(it.id) }
    }

    func toggleGroup(_ g: Group) {
        let free = g.items.filter { $0.blocked == nil }
        if free.allSatisfy({ selection.contains($0.id) }) || free.contains(where: { selection.contains($0.id) }) && g.id == "dup" {
            free.forEach { selection.remove($0.id) }
        } else {
            for it in free where canToggle(it) { selection.insert(it.id) }
        }
    }

    enum SmartChoice: String, CaseIterable {
        case smart = "In modo intelligente", all = "Tutto", none = "Niente"
        var label: String {
            switch self { case .smart: L("In modo intelligente"); case .all: L("Tutto"); case .none: L("Niente") }
        }
    }

    /// Gestione: per una sezione sceglie le voci consigliate, tutte o nessuna (le spente restano escluse).
    func choose(_ c: SmartChoice, in g: Group) {
        let free = g.items.filter { $0.blocked == nil }
        free.forEach { selection.remove($0.id) }
        switch c {
        case .smart: for it in free where it.suggested && canToggle(it) { selection.insert(it.id) }
        case .all: for it in free where canToggle(it) { selection.insert(it.id) }
        case .none: break
        }
    }

    func selectedSize(in g: Group) -> Int64 { g.items.filter { selection.contains($0.id) }.map(\.size).reduce(0, +) }
    func selectedCount(in g: Group) -> Int { g.items.filter { selection.contains($0.id) }.count }

    // MARK: scansione (solo lettura)

    /// All'avvio, una volta per collegamento: così la scheda mostra subito quanto si può liberare.
    func autoScan(client: ADBClient, root: String) async {
        // un controllo interrotto da uno scollegamento può essere ancora in chiusura: si aspetta che finisca
        while scanning { try? await Task.sleep(for: .milliseconds(500)) }
        guard !autoScanned.contains(client.serial) else { return }
        autoScanned.insert(client.serial)
        // interrotto: al ricollegamento si ripete
        if !(await scan(client: client, root: root)) { autoScanned.remove(client.serial) }
    }

    /// Scansione SEMPRE in sottofondo (l'avanzamento si vede nella scheda); a fine lavoro, con Cartuccia in secondo
    /// piano, una notifica. `quiet`: niente notifica (es. il controllo dopo una pulizia).
    /// Una lettura fallita NON vale come «nessun file»: se il Thor non risponde più il risultato si scarta (restano i dati
    /// di prima) e torna `false`; se risponde si ripete una volta.
    @discardableResult
    func scan(client c: ADBClient, root: String, quiet: Bool = false) async -> Bool {
        guard !scanning, !locked else { return false }
        scanning = true
        defer { scanning = false }
        for attempt in 0..<2 {
            readFailed = false
            let out = await collect(c, root: root)
            if readFailed {
                guard await c.isAlive() else { return false }
                if attempt == 0 { continue }
            }
            // Confermata nel frattempo: si sta eseguendo (o si sta per eseguire) ciò che l'utente ha visto. Non si cambia nulla.
            guard !locked else { return false }
            publish(out, quiet: quiet)
            return true
        }
        return false
    }

    private var readFailed = false
    /// Riepilogo in vista o pulizia in corso: voci, selezione e stato sono dell'utente.
    var locked: Bool { phase == .confirming || phase == .running }

    private func collect(_ c: ADBClient, root: String) async -> [Group] {
        step = L("Preparo il controllo…")
        progress = 0
        foundSoFar = 0
        stepIndex = 0
        var out: [Group] = []
        let steps: [(String, () async -> Group?)] = [
            (L("Cache delle app"), { await self.scanCaches(c) }),
            (L("Shader degli emulatori"), { await self.scanShaders(c) }),
            (L("File di installazione"), { await self.scanAPKs(c) }),
            (L("Immagini senza gioco"), { await self.scanOrphanMedia(c, root: root) }),
            (L("Firmware e chiavi Switch"), { await self.scanSwitchSetup(c) }),
            (L("Giochi mai giocati"), { await self.scanUnplayed(c, root: root) }),
            (L("Giochi doppi"), { await self.scanDuplicates(c) }),
            (L("File grandi e obsoleti"), { await self.scanBigFiles(c, root: root, seen: Set(out.flatMap(\.items).compactMap(\.path))) }),
        ]
        for (i, s) in steps.enumerated() {
            step = s.0
            stepIndex = i
            withAnimation(.smooth(duration: 0.3)) { progress = Double(i) / Double(steps.count) }
            if let g = await s.1(), !g.items.isEmpty {
                out.append(g)
                let rec = g.items.filter { $0.suggested && $0.blocked == nil }.map(\.size).reduce(0, +)
                if rec > 0 { withAnimation(.smooth(duration: 0.5)) { foundSoFar += rec } }
            }
        }
        stepIndex = steps.count
        return out
    }

    private func publish(_ out: [Group], quiet: Bool) {
        withAnimation(.smooth(duration: 0.4)) {
            groups = out
            lastScan = .now
            progress = 1
        }
        // Scelte proposte: solo ciò che è sicuro (cache, APK già installati, immagini e resti senza app). Il resto
        // (shader, firmware, doppioni, file grandi) resta da scegliere a mano. Niente parte senza «Conferma».
        selection = Set(out.flatMap(\.items).filter { $0.suggested && $0.blocked == nil }.map(\.id))
        chosen = [:]
        if !quiet { notifyIfBackground() }
    }

    private func notifyIfBackground() {
        guard let app = NSApp, !app.isActive, Bundle.main.bundlePath.hasSuffix(".app") else { return }   // test: niente notifiche
        let c = UNMutableNotificationContent()
        c.title = L("Controllo del Thor finito")
        c.body = reclaimable > 0 ? L("\(fmtSize(reclaimable)) da liberare: apri Cartuccia per scegliere cosa pulire.")
                                 : L("Niente da liberare.")
        c.sound = .default
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            guard ok else { return }
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "cartuccia.pulizia", content: c, trigger: nil))
        }
    }

    private func sh(_ c: ADBClient, _ cmd: String) async -> String {
        // `; true`: find/grep escono con 1 per un solo file illeggibile o niente trovato, ma l'output serve comunque.
        do { return try await c.background { try $0.run("{ \(cmd)\n} ; true", timeout: ADBClient.longTimeout) } }
        catch { readFailed = true; return "" }
    }

    nonisolated private static func q(_ s: String) -> String { AndroidShell.quote(s) }
    nonisolated private static let noNL = AndroidShell.skipNewlines

    private func scanCaches(_ c: ADBClient) async -> Group? {
        var items: [Item] = []
        let stats = await sh(c, "dumpsys diskstats")
        if let line = stats.split(separator: "\n").first(where: { $0.hasPrefix("App Cache Size:") }),
           let n = Int64(line.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? ""), n > 50_000_000 {
            items.append(Item(id: "trim", title: L("Cache interne di tutte le app"), detail:
                L("Le svuota Android stesso (come quando manca spazio); le app la ricreano quando serve. Subito dopo Cartuccia riavvia Cocoon (ricostruisce le icone delle cartucce, circa un minuto)."),
                size: n, path: nil, actions: [.trim], suggested: true))
        }
        let du = await sh(c, "du -sk /sdcard/Android/data/*/cache 2>/dev/null")
        for line in du.split(separator: "\n") {
            let p = line.split(separator: "\t", maxSplits: 1)
            guard p.count == 2, let kb = Int64(p[0]), kb > 10_000 else { continue }
            let path = String(p[1])
            let pkg = RemotePath.name(RemotePath.parent(path))
            // `du` scrive riga per riga: si accetta solo ciò che ha esattamente la forma attesa
            guard AndroidShell.isValidPackage(pkg), path == "/sdcard/Android/data/\(pkg)/cache" else { continue }
            items.append(Item(id: "ext:\(path)", title: L("Cache esterna di \(Self.appName(pkg))"),
                              detail: L("File temporanei dell'app in Android/data (per esempio download già finiti)."),
                              size: kb * 1024, path: path, actions: [.clear], suggested: true))
        }
        items += await scanTemporaries(c)
        return Group(id: "cache", title: L("Cache"), symbol: "internaldrive", color: ThorHome.blue,
                     explanation: L("File temporanei: si ricreano da soli, non contengono dati tuoi."), items: items.sorted { $0.size > $1.size })
    }

    /// Copie interrotte di Cartuccia in tutte le memorie. Mai con un trasferimento o una conversione in corso.
    private func scanTemporaries(_ c: ADBClient) async -> [Item] {
        guard !writing() else { return [] }
        var volumes = ["/sdcard"]
        volumes += ((try? await c.background { try $0.list("/storage") }) ?? []).filter { $0.name != "emulated" && $0.name != "self" }.map(\.path)
        var items: [Item] = []
        for v in volumes {
            for t in Cleanup.temporaries(await sh(c, Cleanup.temporaryCommand(v)), volume: v) {
                items.append(Item(id: "tmp:\(t.path)", title: L("Copia interrotta di Cartuccia"),
                                  detail: L("File temporaneo rimasto quando il collegamento si è interrotto: nessun gioco lo usa. ") + RemotePath.friendly(RemotePath.parent(t.path)),
                                  size: t.size, path: t.path, actions: [.delete], suggested: true,
                                  exact: t.isFolder ? nil : t.size, temporary: t.modified))
            }
        }
        return items
    }

    private func scanShaders(_ c: ADBClient) async -> Group? {
        let dir = "/sdcard/Android/data/dev.eden.eden_emulator/files/shader"
        let du = await sh(c, "du -sk \(Self.q(dir))/* 2>/dev/null")
        // ID titolo → nome del gioco (dai file della libreria)
        var names: [String: String] = [:]
        for f in ConsoleLibrary.shared.gameFiles {
            // Il nome viene dal gioco base (non dall'update o dal DLC con lo stesso ID di base).
            if let t = GameNames.titleID(in: f.name), let b = GameNames.baseTitleID(of: t),
               GameNames.kind(of: f.name) == .game || names[b.lowercased()] == nil {
                var n = (GameNames.cleanName(f.name) as NSString).deletingPathExtension
                if let r = n.range(of: #" \((Update|DLC)[^)]*\)$"#, options: .regularExpression) { n.removeSubrange(r) }
                names[b.lowercased()] = n
            }
        }
        var items: [Item] = []
        // cartelle di giochi che sul Thor non ci sono più (nel dubbio nessuna: vedi OrphanFiles)
        let switchGames = ConsoleLibrary.shared.gameFiles
            .filter { ConsoleLibrary.systemID($0.folder) == "switch" && GameNames.kind(of: $0.name) == .game }.map(\.name)
        let folders = du.split(separator: "\n").compactMap { $0.split(separator: "\t", maxSplits: 1).last.map { RemotePath.name(String($0)) } }
        let orphan = switchGames.isEmpty ? [] : OrphanFiles.orphanShaderIDs(folders: folders, switchGames: switchGames)
        for line in du.split(separator: "\n") {
            let p = line.split(separator: "\t", maxSplits: 1)
            guard p.count == 2, let kb = Int64(p[0]) else { continue }
            let path = String(p[1]), tid = RemotePath.name(path).lowercased()
            guard Cleanup.isShaderFolder(path, root: dir) else { continue }
            let isOrphan = orphan.contains(tid)
            guard kb > 5_000 || (isOrphan && kb > 0) else { continue }
            items.append(Item(id: "shader:\(path)", title: (names[tid] ?? L("Gioco \(tid.uppercased())")) + (isOrphan ? L(" · senza gioco") : ""),
                              detail: isOrphan
                                ? L("Eden · il gioco non è più sul Thor: la cache non serve più.")
                                : L("Eden · se ci stai giocando non svuotarla: tornerebbero gli scatti dei primi minuti."),
                              size: kb * 1024, path: path, actions: [.clear]))
        }
        return Group(id: "shader", title: L("Shader degli emulatori"), symbol: "cube.transparent", color: ThorHome.lavender,
                     explanation: L("Cache grafiche per gioco: non selezionate, perché svuotarle fa scattare i giochi che stai giocando. Utile solo se un gioco ha glitch dopo un cambio di driver."),
                     items: items.sorted { $0.size > $1.size })
    }

    private func scanAPKs(_ c: ADBClient) async -> Group? {
        // Pacchetto e versione letti dal manifest dentro l'APK (sul Thor: unzip -p | base64), confrontati con l'app installata.
        let list = await sh(c, "find /sdcard/Download/ /sdcard/ -maxdepth 1 -type f -iname '*.apk' \(Self.noNL) -exec stat -c '%s|%n' {} + 2>/dev/null")
        var apks: [(path: String, size: Int64)] = []
        for line in Set(list.split(separator: "\n").map(String.init)) {
            guard let bar = line.firstIndex(of: "|"), let s = Int64(line[..<bar]) else { continue }
            apks.append((String(line[line.index(after: bar)...]), s))
        }
        guard !apks.isEmpty else { return nil }
        let apkPaths = apks.map(\.path)
        var manifests: [String: AXML.Manifest] = [:]
        for script in Cleanup.apkManifestScripts(paths: apkPaths) {
            var cur: Int?
            for line in (await sh(c, script)).split(separator: "\n") {
                if line.hasPrefix("A|") { cur = Int(line.dropFirst(2)) }
                else if let i = cur, apkPaths.indices.contains(i), let d = Data(base64Encoded: String(line)), let m = AXML.manifest(d),
                        AndroidShell.isValidPackage(m.package) { manifests[apkPaths[i]] = m; cur = nil }
            }
        }
        var installed: [String: Int] = [:]
        let versions = Cleanup.packageVersionScripts(Set(manifests.values.map(\.package)).sorted())
        for script in versions.scripts {
            var cur: Int?
            for line in (await sh(c, script)).split(separator: "\n") {
                if line.hasPrefix("P|") { cur = Int(line.dropFirst(2)); continue }
                if let i = cur, versions.valid.indices.contains(i), let range = line.range(of: "versionCode=") {
                    installed[versions.valid[i]] = Int(line[range.upperBound...].prefix { $0.isNumber })
                }
            }
        }
        var items: [Item] = []
        for a in apks {
            let m = manifests[a.path]
            let st = Cleanup.apkState(apkVersion: m?.versionCode, installedVersion: m.flatMap { installed[$0.package] },
                                      readable: m != nil)
            let name = m.map { Self.appName($0.package) } ?? RemotePath.name(a.path)
            let ver = m?.versionName.map { " \($0)" } ?? ""
            var it = Item(id: "apk:\(a.path)", title: RemotePath.name(a.path), detail: "", size: a.size, path: a.path, actions: [.delete, .toMac], exact: a.size)
            switch st {
            case .installed:
                it.detail = L("\(name)\(ver) è già installata (stessa versione o più nuova): l'APK non serve più.")
                it.suggested = true
            case .notInstalled: it.detail = L("\(name)\(ver) non è installata sul Thor.")
            case .newerThanInstalled:
                it.detail = L("Più nuovo dell'app installata: serve per aggiornare \(name).")
                it.blocked = L("Serve ancora per l'aggiornamento")
            case .unreadable: it.detail = L("Non riesco a leggere questo APK (forse incompleto).")
            }
            items.append(it)
        }
        return Group(id: "apk", title: L("File di installazione"), symbol: "shippingbox", color: ThorHome.green,
                     explanation: L("APK rimasti dopo l'installazione. Quelli che servono ancora per aggiornare un'app restano spenti."),
                     items: items.sorted { ($0.blocked == nil ? 0 : 1, -$0.size) < ($1.blocked == nil ? 0 : 1, -$1.size) })
    }

    private func scanOrphanMedia(_ c: ADBClient, root: String) async -> Group? {
        // I giochi di TUTTE le cartelle ROM (interna e microSD). Se anche una sola non si legge, di nessuna immagine si può
        // dire che è senza gioco: non si propone nulla.
        let chosen = UserDefaults.standard.string(forKey: DeviceManager.romRootKey(c.serial))
        guard let found = try? await c.background({ try DeviceManager.allROMRoots($0, chosen: chosen) }) else { readFailed = true; return nil }
        var roots: [OrphanMedia.Root] = []
        for p in found.roots + (found.roots.contains { RemotePath.key($0) == RemotePath.key(root) } ? [] : [root]) {
            let r = OrphanMedia.Root(path: p, entries: OrphanMedia.parse(await sh(c, OrphanMedia.listCommand(p)), root: p))
            guard r.entries != nil else { readFailed = true; return nil }
            roots.append(r)
        }
        // Elenco incompleto (manca un gioco che la libreria conosce): nessuna immagine si può dire «senza gioco».
        let seen = Set(roots.flatMap { r in (r.entries ?? []).map { RemotePath.key(r.path + "/" + $0) } })
        guard ConsoleLibrary.shared.gameFiles.allSatisfy({ !$0.path.hasPrefix(root + "/") || seen.contains(RemotePath.key($0.path)) }) else { return nil }
        let names = OrphanMedia.names(roots)
        let sure = OrphanMedia.preselect(roots, volumes: found.volumes)
        var items: [Item] = []
        for (label, mediaRoot) in [("Cocoon", "/sdcard/Cocoon/downloaded_media"), ("ES-DE", "/sdcard/ES-DE/downloaded_media")] {
            let list = await sh(c, "find \(Self.q(mediaRoot)) -type f \(Self.noNL) -exec stat -c '%s|%n' {} + 2>/dev/null")
            // nome della ROM → immagini (icona, logo, sfondo…) dello stesso gioco, raggruppate in una riga
            var byGame: [String: (sys: String, size: Int64, paths: [(path: String, size: Int64)])] = [:]
            for line in list.split(separator: "\n") {
                guard let bar = line.firstIndex(of: "|"), let s = Int64(line[..<bar]) else { continue }
                let path = String(line[line.index(after: bar)...])
                let rel = path.dropFirst(mediaRoot.count + 1).split(separator: "/")
                guard rel.count >= 3 else { continue }
                let sys = String(rel[0]).lowercased()
                // Solo console che hanno giochi (non app Android, scorciatoie, Steam…)
                guard let base = Cleanup.mediaROMBase(RemotePath.name(path)),
                      OrphanMedia.isOrphan(RemotePath.name(path), system: sys, names: names) else { continue }
                let key = "\(label)|\(sys)|\(base)"
                var e = byGame[key] ?? (sys, 0, [])
                e.size += s; e.paths.append((path, s))
                byGame[key] = e
            }
            for (key, e) in byGame {
                let base = key.split(separator: "|", maxSplits: 2).last.map(String.init) ?? key
                for (p, size) in e.paths {
                    items.append(Item(id: "media:\(p)", title: base,
                                      detail: L("\(label) · \(e.sys) · \(RemotePath.name(RemotePath.parent(p))): non c'è più nessuna ROM con questo nome."),
                                      size: size, path: p, actions: [.delete], suggested: sure, exact: size))
                }
            }
        }
        return Group(id: "media", title: L("Immagini senza gioco"), symbol: "photo.on.rectangle", color: ThorHome.yellow,
                     explanation: sure ? L("Icone, loghi e sfondi di giochi che non sono più sul Thor.")
                        : L("Icone, loghi e sfondi di cui non trovo il gioco. Ci sono più memorie o più cartelle ROM, quindi niente è selezionato: controlla prima di eliminare."), items: items.sorted { $0.title < $1.title })
    }

    private func scanSwitchSetup(_ c: ADBClient) async -> Group? {
        let eden = "/sdcard/Android/data/dev.eden.eden_emulator/files"
        let r = await sh(c, """
            [ -s \(Self.q(eden))/keys/prod.keys ] && echo KEYS; \
            [ -n "$(ls \(Self.q(eden))/nand/system/Contents/registered 2>/dev/null)" ] && echo FW; \
            find /sdcard/ -maxdepth 4 -type f \\( -iname '*.keys' -o -iname '*.zip' \\) -not -path '*/Android/*' \(Self.noNL) -exec stat -c '%s|%n' {} + 2>/dev/null
            """)
        let lines = r.split(separator: "\n").map(String.init)
        let hasKeys = lines.contains("KEYS"), hasFW = lines.contains("FW")
        var items: [Item] = []
        for line in lines {
            guard let bar = line.firstIndex(of: "|"), let s = Int64(line[..<bar]) else { continue }
            let path = String(line[line.index(after: bar)...]), name = RemotePath.name(path)
            guard Cleanup.isSwitchSetupFile(name) else { continue }
            let isFW = name.lowercased().contains("firmware")
            var it = Item(id: "sw:\(path)", title: name, detail: "", size: s, path: path, actions: [.toMac, .delete], exact: s)
            if isFW {
                it.detail = hasFW ? L("Eden ha già un firmware installato: questo file serviva solo per installarlo.")
                                  : L("Eden non ha un firmware installato: tienilo.")
                if !hasFW { it.blocked = L("Serve per installare il firmware") }
            } else {
                it.detail = hasKeys ? L("Eden ha già le sue chiavi: questa è una copia.") : L("Eden non ha chiavi installate: tienilo.")
                if !hasKeys { it.blocked = L("Eden non ha ancora le chiavi") }
            }
            it.detail += " · " + RemotePath.friendly(RemotePath.parent(path))
            items.append(it)
        }
        return Group(id: "switch", title: L("Firmware e chiavi Switch"), symbol: "key", color: ThorHome.red,
                     explanation: L("Copie sparse di firmware e chiavi già installati in Eden. Meglio spostarle sul Mac come scorta."),
                     items: items)
    }

    private func scanLeftovers(_ c: ADBClient) async -> Group? {
        let r = await sh(c, "pm list packages; echo @@DATA; find /sdcard/Android/data/ -mindepth 1 -maxdepth 1 \(Self.noNL); echo @@OBB; "
            + "find /sdcard/Android/obb/ -mindepth 1 -maxdepth 1 \(Self.noNL)")
        var installed = Set<String>(), data: [String] = [], obb: [String] = []
        var mode = 0
        for line in r.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line == "@@DATA" { mode = 1; continue }
            if line == "@@OBB" { mode = 2; continue }
            switch mode {
            case 0: if line.hasPrefix("package:") { installed.insert(String(line.dropFirst(8))) }
            case 1: if AndroidShell.isValidPackage(RemotePath.name(line)) { data.append(RemotePath.name(line)) }
            default: if AndroidShell.isValidPackage(RemotePath.name(line)) { obb.append(RemotePath.name(line)) }
            }
        }
        guard !installed.isEmpty else { return nil }   // elenco delle app non letto: meglio non proporre nulla
        var paths: [String] = []
        paths += Cleanup.leftoverPackages(folders: data, installed: installed).map { "/sdcard/Android/data/\($0)" }
        paths += Cleanup.leftoverPackages(folders: obb, installed: installed).map { "/sdcard/Android/obb/\($0)" }
        guard !paths.isEmpty else { return Group(id: "left", title: "", symbol: "", color: .clear, explanation: "", items: []) }
        let du = await sh(c, "du -sk " + paths.map(Self.q).joined(separator: " ") + " 2>/dev/null")
        var items: [Item] = []
        for line in du.split(separator: "\n") {
            let p = line.split(separator: "\t", maxSplits: 1)
            guard p.count == 2, let kb = Int64(p[0]) else { continue }
            let path = String(p[1])
            guard paths.contains(path) else { continue }
            items.append(Item(id: "left:\(path)", title: RemotePath.name(path),
                              detail: L("L'app non è più installata · \(path.contains("/obb/") ? L("Android/obb") : L("Android/data"))"),
                              size: kb * 1024, path: path, actions: [.delete, .toMac], suggested: true))
        }
        return Group(id: "left", title: L("Resti di app disinstallate"), symbol: "trash", color: ThorHome.lavender,
                     explanation: L("Cartelle di app che non sono più sul Thor."), items: items.sorted { $0.size > $1.size })
    }

    /// Giochi mai avviati: né dal registro dei lanci di Cocoon, né con tempo di gioco in Eden o RetroArch. Mai
    /// selezionati: si sceglie a mano (di base «Sposta sul Mac»).
    private func scanUnplayed(_ c: ADBClient, root: String) async -> Group? {
        let eden = "/sdcard/Android/data/dev.eden.eden_emulator/files/play_time/playtime.bin"
        let r = await sh(c, """
            grep 'Resolved file:' /sdcard/Cocoon/launch_debug.log 2>/dev/null; echo @@FIRST; head -c 25 /sdcard/Cocoon/launch_debug.log 2>/dev/null;             echo; echo @@RA; ls /sdcard/RetroArch/playlists/logs/*/ 2>/dev/null; echo @@EDEN; base64 \(Self.q(eden)) 2>/dev/null
            """)
        guard r.contains("@@FIRST") else { return nil }
        let parts = r.components(separatedBy: "@@FIRST")
        var played = Set<String>()
        for line in parts[0].split(separator: "\n") {
            guard let a = line.range(of: "Resolved file: ") else { continue }
            var path = String(line[a.upperBound...])
            if let e = path.range(of: " (exists") { path = String(path[..<e.lowerBound]) }
            path = path.replacingOccurrences(of: "/storage/emulated/0/", with: "/sdcard/")
            played.insert(path.lowercased())
        }
        let rest = parts.count > 1 ? parts[1] : ""
        let since = rest.split(separator: "\n").first.map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "[ ")) }
            .map { String($0.prefix(10)) } ?? ""
        let raPart = rest.components(separatedBy: "@@RA").dropFirst().first?.components(separatedBy: "@@EDEN").first ?? ""
        let raNames = Set(raPart.split(separator: "\n").map { (String($0) as NSString).deletingPathExtension.lowercased() })
        var edenIDs = Set<String>()
        if let b64 = rest.components(separatedBy: "@@EDEN").dropFirst().first,
           let d = Data(base64Encoded: b64.components(separatedBy: .whitespacesAndNewlines).joined()) {
            let b = [UInt8](d)
            var o = 0
            while o + 16 <= b.count {
                var tid: UInt64 = 0, secs: UInt64 = 0
                for i in 0..<8 { tid |= UInt64(b[o + i]) << (8 * UInt64(i)); secs |= UInt64(b[o + 8 + i]) << (8 * UInt64(i)) }
                if secs > 0 { edenIDs.insert(String(format: "%016llX", tid)) }
                o += 16
            }
        }
        var items: [Item] = []
        for f in ConsoleLibrary.shared.gameFiles where GameNames.kind(of: f.name) == .game {
            if played.contains(f.path.lowercased()) { continue }
            let base = (f.name as NSString).deletingPathExtension.lowercased()
            if raNames.contains(base) { continue }
            if let tid = GameNames.titleID(in: f.name), edenIDs.contains(tid.uppercased()) { continue }
            items.append(Item(id: "unplayed:\(f.path)", title: (GameNames.cleanName(f.name) as NSString).deletingPathExtension,
                              detail: L("\(ConsoleLibrary.shared.folder(named: f.folder)?.displayName ?? f.folder) · mai avviato"),
                              size: f.size, path: f.path, actions: [.toMac, .delete], exact: f.size))
        }
        return Group(id: "unplayed", title: L("Giochi mai giocati"), symbol: "gamecontroller", color: ThorHome.lavender,
                     explanation: L("Giochi che non risultano mai avviati: né da Cocoon") + (since.isEmpty ? "" : L(" (registro dal \(since))"))
                        + L(" né con tempo di gioco in Eden o RetroArch. Niente è selezionato: spostandoli sul Mac restano al sicuro."),
                     items: items.sorted { $0.size > $1.size })
    }

    private func scanDuplicates(_ c: ADBClient) async -> Group? {
        var items: [Item] = []
        // «identiche» solo con la stessa SHA‑1 (letta per i gruppi di file della stessa dimensione, fino a 1 GB)
        let paths = Duplicates.worthHashing(Duplicates.find(ConsoleLibrary.shared.gameFiles))
        let sha1 = paths.isEmpty ? [:] : ((try? await c.background { try CleanRenamePlanner.sha1($0, paths) }) ?? [:])
        for g in Duplicates.find(ConsoleLibrary.shared.gameFiles, sha1: sha1) {
            for f in g.files.sorted(by: { $0.size < $1.size }) {
                items.append(Item(id: "dup:\(f.path)", title: f.name,
                                  detail: L("\(g.title) · \(g.files.count) copie in \(f.folder)") + (g.kind == .identical ? L(" · identiche") : ""),
                                  size: f.size, path: f.path, actions: [.delete, .toMac], dupGroup: g.key, dupGroupSize: g.files.count, exact: f.size))
            }
        }
        return Group(id: "dup", title: L("Giochi doppi"), symbol: "square.on.square", color: ThorHome.yellow,
                     explanation: L("Lo stesso gioco più volte (anche in regioni diverse). Una copia resta sempre."), items: items)
    }

    private func scanBigFiles(_ c: ADBClient, root: String, seen: Set<String>) async -> Group? {
        // File grandi (oltre 500 MB, fuori da Android/) + tutto quello che c'è nella cartella Download (spesso roba
        // dimenticata). Niente è selezionato: sono file tuoi, si decide a mano.
        let r = await sh(c, """
            find /sdcard/ -type f -size +500M -not -path '/sdcard/Android/*' \(Self.noNL) -exec stat -c 'B|%s|%n' {} + 2>/dev/null; \
            find /sdcard/Download/ -type f \(Self.noNL) -exec stat -c 'D|%s|%n' {} + 2>/dev/null
            """)
        var big: [Item] = [], downloads: [Item] = []
        var added = Set<String>()
        for line in r.split(separator: "\n") {
            let p = line.split(separator: "|", maxSplits: 2)
            guard p.count == 3, let size = Int64(p[1]) else { continue }
            let path = String(p[2])
            guard !seen.contains(path), !added.contains(path), RemotePath.name(path) != ".nomedia" else { continue }
            added.insert(path)
            let inDownload = p[0] == "D"
            // Giochi (nella cartella ROM): di base «Sposta sul Mac»; tutto il resto: di base «Elimina».
            let isGame = path.hasPrefix(root + "/")
            let it = Item(id: "big:\(path)",
                          title: inDownload ? RemotePath.name(path) : (GameNames.cleanName(RemotePath.name(path)) as NSString).deletingPathExtension,
                          detail: RemotePath.friendly(RemotePath.parent(path)) + (inDownload ? "" : " · " + RemotePath.name(path)),
                          size: size, path: path, actions: isGame ? [.toMac, .delete] : [.delete, .toMac], exact: size)
            if inDownload { downloads.append(it) } else { big.append(it) }
        }
        big.sort { $0.size > $1.size }
        downloads.sort { $0.size > $1.size }
        // resti di app disinstallate (prima una sezione a sé): anche loro qui, non selezionati come il resto
        let leftovers: [Item] = ((await scanLeftovers(c))?.items ?? []).map { (it: Item) -> Item in var x = it; x.suggested = false; return x }
        return Group(id: "big", title: L("File grandi e obsoleti"), symbol: "externaldrive", color: ThorHome.blue,
                     explanation: L("I file più pesanti (oltre 500 MB), quello che è rimasto in Download e le cartelle di app disinstallate. Niente è selezionato: spostandoli sul Mac restano al sicuro."),
                     items: Array(big.prefix(30)) + downloads + leftovers)
    }

    static func appName(_ pkg: String) -> String {
        let known = ["com.android.chrome": "Chrome", "com.android.vending": "Play Store", "dev.imranr.obtainium": "Obtainium",
                     "org.telegram.messenger": L("Telegram"), "dev.eden.eden_emulator": L("Eden"), "rip.moth.cocoonshell": L("Cocoon"),
                     "com.retroarch.aarch64": L("RetroArch"), "xyz.aethersx2.android": L("NetherSX2"), "app.gamenative": L("GameNative"),
                     "com.pokelock.app": L("PokeLock"), "com.pokedaisy.app": L("PokeDaisy"), "io.github.lime3ds.android": L("Azahar"),
                     "org.ppsspp.ppsspp": "PPSSPP", "org.dolphinemu.dolphinemu": L("Dolphin"), "info.cemu.cemu": L("Cemu"),
                     "me.magnum.melondualds": "melonDS", "com.github.stenzek.duckstation": L("DuckStation"),
                     "com.supercell.brawlstars": L("Brawl Stars"), "com.discord": L("Discord"), "com.reddit.frontpage": L("Reddit")]
        return known[pkg] ?? pkg
    }

    // MARK: esecuzione (solo dopo «Conferma»)

    static var macFolder: URL {
        BackupFolders.location(.moved)
    }

    /// Annulla: non si fa nulla e alla prossima apertura tornano le scelte proposte.
    func cancel() {
        phase = .idle
        selection = Set(groups.flatMap(\.items).filter { $0.suggested && $0.blocked == nil }.map(\.id))
        chosen = [:]
    }

    /// Subito prima di agire: la voce è ancora quella vista nel controllo? Lancia un errore (e non si tocca nulla) se il file è
    /// cambiato, se è di una copia viva o se toglierlo lascerebbe un gioco senza nemmeno una copia.
    private func recheck(_ it: Item, _ c: ADBClient, gone: Set<String>) async throws {
        guard let p = it.path else { return }
        let e = try await c.background { try $0.stat(p) }
        guard let e else { throw ADBError.failed(L("non c'è più: niente da fare.")) }
        if let exact = it.exact, e.size != exact || e.isDirectory {
            throw ADBError.failed(L("è cambiato dopo il controllo: non l'ho toccato. Rifai il controllo."))
        }
        if let t = it.temporary {
            guard !writing(), ADBClient.isTemporary(p), Int64(e.modified.timeIntervalSince1970) == t else {
                throw ADBError.failed(L("c'è un lavoro in corso o il file è cambiato: non l'ho toccato."))
            }
        }
        // doppioni: almeno un'ALTRA copia deve esserci davvero, adesso
        if let d = dupPaths[RemotePath.key(p)] {
            let others = groups.flatMap(\.items).filter { $0.dupGroup == d.group }.compactMap { i in i.path.map { (path: $0, size: i.exact) } }
                .filter { RemotePath.key($0.path) != RemotePath.key(p) && !gone.contains(RemotePath.key($0.path)) }
            let alive = try await c.background { c in try others.contains { o in try c.stat(o.path).map { o.size == nil || $0.size == o.size } ?? false } }
            guard alive else { throw ADBError.failed(L("è l'ultima copia rimasta: non l'ho toccata.")) }
        }
    }

    func run(client c: ADBClient, root: String, sounds: Bool = true) async {
        withSounds = sounds
        // lo stesso file scelto in due sezioni conta una volta sola
        var seen = Set<String>()
        let chosenItems = selectedItems
        let todo = chosenItems.filter { it in it.path.map { seen.insert(RemotePath.key($0)).inserted } ?? true }
        guard !todo.isEmpty else { return }
        phase = .running
        playTool("bin-open", volume: 0.7)
        report = []
        progress = 0
        let stamp = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash))   // ora locale, non UTC
        let dest = Self.macFolder.appendingPathComponent(stamp, isDirectory: true)
        // Spazio sul Mac per ciò che va spostato
        let toMac = todo.filter { action(for: $0) == .toMac }.map(\.size).reduce(0, +)
        if toMac > 0 && !Self.demo {
            let free = (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
                .volumeAvailableCapacityForImportantUsage ?? 0
            if free < toMac + 1_000_000_000 {
                report = [L("Sul Mac non c'è abbastanza spazio per spostare \(fmtSize(toMac)) (liberi \(fmtSize(free))). Niente è stato toccato.")]
                phase = .done
                return
            }
        }
        var freed: Int64 = 0, ok = 0, failed = 0
        var done = Set<String>(), gone = Set<String>()
        for (i, it) in todo.enumerated() {
            let a = action(for: it)
            runStep = "\(a.label): \(it.title)"
            progress = Double(i) / Double(todo.count)
            do {
                // Anteprima (`--pulizia-demo`): si vede tutto (animazione, suoni, risultato) ma sul Thor non si tocca nulla.
                if Self.demo {
                    try await Task.sleep(for: .milliseconds(650))
                    freed += it.size; ok += 1; done.insert(it.id)
                    if a.destructive { playDelete() }
                    continue
                }
                try await recheck(it, c, gone: gone)
                switch a {
                case .trim:
                    _ = try await c.background { try $0.run("pm trim-caches 9999G", timeout: ADBClient.longTimeout) }
                case .clear:
                    guard let p = it.path else { continue }
                    guard !ADBClient.isProtected(p) else { throw ADBError.failed(L("Per sicurezza Cartuccia non svuota «\(p)».")) }
                    _ = try await c.background { try $0.run("find \(Self.q(p)) -mindepth 1 -delete", timeout: ADBClient.longTimeout) }
                case .delete:
                    guard let p = it.path else { continue }
                    guard !ADBClient.isProtected(p) else { throw ADBError.failed(L("Per sicurezza Cartuccia non elimina «\(p)».")) }
                    try await c.background { try $0.remove(p) }
                case .toMac:
                    guard let p = it.path else { continue }
                    try await moveToMac(c, path: p, under: dest)
                }
                freed += it.size; ok += 1
                done.insert(it.id)
                if a != .clear, let p = it.path {
                    gone.insert(RemotePath.key(p))
                    // la stessa voce in un'altra sezione è fatta anche lei
                    done.formUnion(groups.flatMap(\.items).filter { $0.path.map(RemotePath.key) == RemotePath.key(p) }.map(\.id))
                }
                if a.destructive { playDelete() }
            } catch {
                failed += 1
                report.append("\(it.title): \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
            }
        }
        progress = 1
        // Cache svuotate mentre Cocoon è aperto: Cocoon perde le icone già composte e mostra le cartucce vuote finché non
        // riparte. Lo si riavvia subito (griglia intatta).
        if !Self.demo, todo.contains(where: { done.contains($0.id)
                && (action(for: $0) == .trim || ($0.path?.contains("rip.moth.cocoonshell") ?? false)) }) {
            if (try? await c.background({ try CocoonSync.restartCocoon($0) })) != nil {
                report.append(L("Cocoon riavviato per ricostruire le icone (svuotare le cache le cancella)."))
            }
        }
        report.insert((Self.demo ? L("Anteprima — ") : "") + L("Fatto: \(ok) \(ok == 1 ? L("operazione") : L("operazioni")) · \(fmtSize(freed)) liberati sul Thor")
                      + (failed > 0 ? L(" · \(failed) non riuscite") : ""), at: 0)
        if Self.demo { report.insert(L("Niente è stato toccato: era una simulazione."), at: 1) }
        else if toMac > 0 { report.insert(L("Copie sul Mac in \(BackupFolders.Part.moved.shownPath) › \(stamp)"), at: 1) }
        // Subito il risultato: le voci fatte spariscono dall'elenco senza rifare tutto il controllo (prima si rifaceva
        // la scansione intera e anche un solo APK sembrava lentissimo). La libreria si aggiorna dopo, in sottofondo,
        // e solo se sono stati toccati file della cartella ROM.
        groups = groups.map { g in var g = g; g.items.removeAll { done.contains($0.id) }; return g }.filter { !$0.items.isEmpty }
        selection.subtract(done)
        phase = .done
        if ok > 0 { playTool("trash-empty", volume: 0.7) }
        if !Self.demo, todo.contains(where: { done.contains($0.id) && ($0.path?.hasPrefix(root + "/") ?? false) }) {
            Task { await ConsoleLibrary.shared.load(client: c, root: root) }
        }
    }

    /// Suoni della pulizia: coperchio del bidone all'inizio, fruscio a ogni eliminazione, cestino svuotato alla fine.
    /// SOLO nell'app (nella barra dei menu c'è solo il suono dello Smistamento): dal pannello
    /// della barra `run(sounds: false)`.
    private var withSounds = true
    private func playTool(_ name: String, volume: Float) {
        guard withSounds else { return }
        SplashSound.play(name, volume: volume, setting: "toolSounds")
    }
    private var lastDeleteSound = Date.distantPast
    /// Fruscio dell'eliminazione (al massimo uno ogni 0,18 s, così cento file non diventano un rumore).
    private func playDelete() {
        guard withSounds, Date().timeIntervalSince(lastDeleteSound) > 0.18 else { return }
        lastDeleteSound = Date()
        SplashSound.play("delete", volume: 0.5, setting: "toolSounds")
    }

    /// Copia sul Mac, verifica dimensione e SHA‑1, solo allora toglie dal Thor. Mai sovrascrivere sul Mac.
    private func moveToMac(_ c: ADBClient, path: String, under dest: URL) async throws {
        let rel = path.hasPrefix("/sdcard/") ? String(path.dropFirst(8)) : String(path.drop { $0 == "/" })
        var local = dest.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        var n = 2
        while FileManager.default.fileExists(atPath: local.path) {
            let base = (rel as NSString).deletingPathExtension, ext = (rel as NSString).pathExtension
            local = dest.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"); n += 1
        }
        let target = local
        let isDir = (await sh(c, "[ -d \(Self.q(path)) ] && echo D")).contains("D")
        if isDir {
            // Cartelle (resti di app): ogni file verificato (percorso, byte, SHA‑1) prima di toglierlo, vedi FolderMove.
            do { try await c.background { try FolderMove.run(FolderMove.Device($0), from: path, to: target) } }
            catch {
                let why = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                throw ADBError.failed(L("\(why) I file non verificati restano sul Thor."))
            }
            return
        } else {
            try await c.background { try $0.pull(path, to: target) }
            let remote = try await c.background { try $0.sha1(path) }
            let localHash = try await Task.detached { try Self.sha1(target) }.value
            guard remote == localHash else {
                throw ADBError.failed(L("L'impronta della copia sul Mac non coincide: lasciato sul Thor."))
            }
        }
        guard !ADBClient.isProtected(path) else { throw ADBError.failed(L("Per sicurezza Cartuccia non elimina «\(path)».")) }
        try await c.background { try $0.remove(path) }
    }

    nonisolated static func sha1(_ url: URL) throws -> String { try FolderMove.sha1(url) }
}
