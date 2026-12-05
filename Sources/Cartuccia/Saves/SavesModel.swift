import SwiftUI
import CryptoKit
import ADBKit
import CartucciaCore

/// Strumento «Salvataggi»: per ogni gioco portatile sul Thor trova i suoi salvataggi (cartella ROM, RetroArch,
/// PokeDaisy e simili) e quelli dello stesso gioco sul Mac (OpenEmu, DeSmuME), con il riepilogo Pokémon dove si legge.
/// Si può rendere «ufficiale» il salvataggio del Mac: prima copia di sicurezza del Thor sul Mac, poi sovrascrittura,
/// SOLO dopo conferma. La scansione legge soltanto.
@MainActor
final class SavesModel: ObservableObject {
    static let shared = SavesModel()

    struct SaveFile: Identifiable, Hashable {
        var id: String { path }
        let path: String          // sul Thor o sul Mac
        let onMac: Bool
        let place: String         // «RetroArch», «PokeDaisy», «OpenEmu»…
        let size: Int64
        let modified: Date
        let summary: PokemonSave.Summary?
        /// Pieno di 0xFF o di zeri: il gioco non ha mai salvato lì.
        var blank = false
        var empty: Bool { size == 0 || blank || (summary == nil && size < 1024) }
    }

    struct Game: Identifiable {
        var id: String { romPath }
        let title: String
        let system: String
        let romPath: String
        var thor: [SaveFile]
        var mac: [SaveFile]
        /// Il salvataggio del Thor da considerare «attuale»: il più recente che si riesce a leggere (o il più recente).
        var current: SaveFile? {
            thor.filter { $0.summary != nil }.max { $0.modified < $1.modified } ?? thor.filter { !$0.empty }.max { $0.modified < $1.modified }
        }
        var bestMac: SaveFile? { mac.max { $0.modified < $1.modified } }
        /// Titolo breve per le schede piccole («Pokemon - Versione Verde Foglia» → «Verde Foglia»).
        var shortTitle: String {
            var t = title
            for p in ["Pokemon - Versione ", "Pokémon - Versione ", "Pokemon - ", "Pokémon - "] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)) }
            return t
        }
        /// Ore in più del Mac rispetto al Thor (se entrambi leggibili).
        var macAhead: Int? {
            guard let m = bestMac?.summary, let t = current?.summary else { return nil }
            return m.playSeconds - t.playSeconds
        }
    }

    enum Phase: Equatable { case idle, confirming(game: String, mac: String, target: String), running, done(String) }

    @Published private(set) var games: [Game] = []
    @Published private(set) var scanning = false
    /// Avanzamento VERO della ricerca (0…1), per la cartuccia che si compone nella scheda.
    @Published private(set) var scanProgress: Double = 0
    /// `--prova-caricamento`: la ricerca si ferma un attimo a ogni passo, per vedere la cartuccia che si compone.
    #if DEBUG
    static let slowScan = CommandLine.arguments.contains("--prova-caricamento")
    #else
    static let slowScan = false
    #endif
    private func step(_ v: Double) async {
        scanProgress = v
        if Self.slowScan { try? await Task.sleep(for: .milliseconds(700)) }
    }
    @Published private(set) var lastScan: Date?
    @Published var phase: Phase = .idle
    @Published var pageOpen = false
    /// Scelte dell'utente (niente parte da solo): per gioco, quale salvataggio del Mac usare e quale del Thor sostituire.
    /// Senza scelta = «Tieni Thor».
    @Published var useMacFor: [String: (mac: String, target: String)] = [:]
    /// Salvataggio del Thor mostrato/scelto come bersaglio per gioco (di base quello attuale).
    @Published var picked: [String: String] = [:]

    func target(_ g: Game) -> SaveFile? {
        if let id = picked[g.id], let s = g.thor.first(where: { $0.id == id }) { return s }
        return g.current ?? g.thor.first
    }
    func canUseMac(_ g: Game) -> Bool { g.bestMac != nil && !(target(g)?.empty ?? true) }
    func choose(useMac: Bool, for g: Game) {
        if useMac, let m = g.bestMac, let t = target(g), !t.empty { useMacFor[g.id] = (m.id, t.id) }
        else { useMacFor[g.id] = nil }
    }
    var chosenCount: Int { useMacFor.count }

    /// Salvataggi del Thor senza il loro gioco (cartella ROM e RetroArch; le copie di PokeDaisy e simili hanno le loro
    /// ROM e non si toccano). Si possono solo SPOSTARE sul Mac, scelti a mano (niente preselezionato).
    @Published private(set) var orphans: [SaveFile] = []
    @Published var orphanPick = Set<String>()
    var totalChosen: Int { useMacFor.count + orphanPick.count }

    /// Sposta sul Mac i salvataggi senza gioco scelti: copia, confronto SHA‑1, solo allora toglie dal Thor.
    func moveOrphans(client c: ADBClient) async -> (ok: Int, failed: [String]) {
        let todo = orphans.filter { orphanPick.contains($0.id) }
        let stamp = Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash))   // ora locale, non UTC
        let dest = CleanupModel.macFolder.appendingPathComponent(stamp, isDirectory: true).appendingPathComponent("Salvataggi senza gioco", isDirectory: true)
        var ok = 0, failed: [String] = [], moved = Set<String>()
        for s in todo {
            let name = RemotePath.name(s.path)
            if Self.demo { ok += 1; continue }      // anteprima: non si tocca nulla
            do {
                let rel = s.path.hasPrefix("/sdcard/") ? String(s.path.dropFirst(8)) : name
                let local = dest.appendingPathComponent(rel)
                try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard !FileManager.default.fileExists(atPath: local.path) else { throw ADBError.failed(L("già presente sul Mac")) }
                try await c.background { try $0.pull(s.path, to: local) }
                let q = AndroidShell.quote(s.path)
                let remote = (try? await c.background { try $0.sha1(s.path) }) ?? ""
                let mine = try await Task.detached { try CleanupModel.sha1(local) }.value
                guard !remote.isEmpty, remote == mine else { throw ADBError.failed(L("la copia sul Mac non coincide")) }
                _ = try await c.background { try $0.run("rm -f -- \(q)", timeout: ADBClient.longTimeout) }
                ok += 1; moved.insert(s.id)
            } catch {
                failed.append(name)
            }
        }
        orphans.removeAll { moved.contains($0.id) }
        orphanPick = []
        return (ok, failed)
    }

    /// Esegue tutte le sostituzioni scelte (dopo la conferma), una dopo l'altra.
    func runChosen(client c: ADBClient, root: String) async {
        let todo = useMacFor
        var done = 0, failed: [String] = []
        let orphanCount = orphanPick.count
        let moved: (ok: Int, failed: [String]) = orphanCount > 0 ? await moveOrphans(client: c) : (0, [])
        failed += moved.failed
        for (gid, pick) in todo {
            guard let g = games.first(where: { $0.id == gid }),
                  let m = g.mac.first(where: { $0.id == pick.mac }), let t = g.thor.first(where: { $0.id == pick.target }) else { continue }
            await useMac(m, over: t, client: c, root: root, rescan: false)
            if case .done(let msg) = phase, msg.hasPrefix(L("Non riuscito: \("")")) { failed.append(g.shortTitle) } else { done += 1 }
        }
        useMacFor = [:]
        if !Self.demo && !todo.isEmpty { await scan(client: c, root: root) }
        let parts = (todo.isEmpty ? [] : ["\(done) \(done == 1 ? L("salvataggio sostituito") : L("salvataggi sostituiti"))"])
            + (orphanCount == 0 ? [] : [L("\(moved.0) senza gioco \(moved.0 == 1 ? L("spostato") : L("spostati")) sul Mac (\(BackupFolders.Part.moved.shownPath))")])
        phase = .done((Self.demo ? L("Anteprima: ") : "") + parts.joined(separator: " · ")
                      + (failed.isEmpty ? "" : L(" · non riusciti: \(failed.joined(separator: ", "))"))
                      + (Self.demo ? L(". Niente è stato cambiato davvero.") : (todo.isEmpty ? "." : L(". Le copie di prima sono in \(BackupFolders.Part.saves.shownPath)."))))
    }
    private var autoScanned = Set<String>()

    static let systems: Set<String> = ["gba", "gb", "gbc", "nds"]
    /// `--salvataggi-demo`: aggiunge salvataggi del Mac FINTI (per mostrare la pagina) e «Usa quello del Mac» non
    /// tocca nulla.
    #if DEBUG
    static let demo = CommandLine.arguments.contains("--salvataggi-demo")
    #else
    static let demo = false
    #endif
    static let romPlace = L("Cartella ROM")
    static let statesRoot = "/sdcard/RetroArch/states"
    static let statesPlace = L("RetroArch · stati")
    static let thorRoots: [(String, String)] = [
        ("/sdcard/RetroArch/saves", L("RetroArch")),
        ("/sdcard/Android/data/com.pokelock.app/files/roms", L("PokeLock")),
        ("/sdcard/Android/data/com.pokedaisy.app/files/roms", L("PokeDaisy")),
    ]

    var withSaves: [Game] { games.filter { !$0.thor.allSatisfy(\.empty) || !$0.mac.isEmpty } }
    var macMatches: Int { games.filter { !$0.mac.isEmpty }.count }

    static var cacheDir: URL {
        BackupFolders.cache.appendingPathComponent("salvataggi", isDirectory: true)
    }

    nonisolated static func key(_ fileName: String) -> String {
        let base = (GameNames.cleanName(fileName) as NSString).deletingPathExtension.lowercased()
        return base.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    nonisolated static func official(_ title: String) -> Bool {
        let t = title.lowercased()
        let names = ["rosso fuoco", "verde foglia", "smeraldo", "rubino", "zaffiro", "firered", "leafgreen", "emerald", "ruby",
                     "sapphire", "heartgold", "soulsilver", "oro heartgold", "argento soulsilver"]
        return names.contains { t.contains($0) } && !t.contains("hack") && !t.contains("patched") && !t.contains("redux")
    }

    // MARK: scansione (solo lettura)

    func autoScan(client: ADBClient, root: String) async {
        while scanning { try? await Task.sleep(for: .milliseconds(500)) }   // una ricerca interrotta sta ancora finendo
        guard !autoScanned.contains(client.serial) else { return }
        autoScanned.insert(client.serial)
        if !(await scan(client: client, root: root)) { autoScanned.remove(client.serial) }   // interrotta: si ripete al ricollegamento
    }

    /// Come la Pulizia: una lettura fallita non vale come «nessun salvataggio». Thor scollegato = risultato scartato (`false`).
    @discardableResult
    func scan(client c: ADBClient, root: String) async -> Bool {
        guard !scanning else { return false }
        scanning = true
        scanProgress = 0.04
        // La cartuccia del caricamento segue l'avanzamento vero; a fine ricerca arriva piena e resta in vista
        // un attimo (0,8 s) prima di lasciare il posto ai risultati — anche quando la ricerca dura pochissimo.
        defer {
            scanProgress = 1
            Task { @MainActor in try? await Task.sleep(for: .seconds(0.8)); self.scanning = false }
        }
        let romGames = ConsoleLibrary.shared.gameFiles.filter {
            Self.systems.contains($0.folder.lowercased()) && GameNames.kind(of: $0.name) == .game
        }
        // 1. File di salvataggio sul Thor
        let dirs = Self.systems.map { AndroidShell.quote(RemotePath.join(root, $0)) + "/" }
            + Self.thorRoots.map { AndroidShell.quote($0.0) + "/" }
        let cmd = "{ find \(dirs.joined(separator: " ")) -maxdepth 3 -type f \\( -iname '*.sav' -o -iname '*.srm' -o -iname '*.dsv' \\) -not -path '*pokedaisy-backups*' \(AndroidShell.skipNewlines) -exec stat -c '%s|%Y|%n' {} + 2>/dev/null\n} ; true"
        var failed = false
        var out = ""
        for _ in 0..<2 {
            do { out = try await c.background { try $0.run(cmd) }; failed = false; break }
            catch { failed = true; guard await c.isAlive() else { return false } }
        }
        await step(0.3)
        var thorFiles: [(path: String, size: Int64, date: Date)] = []
        for line in out.split(separator: "\n") {
            let p = line.split(separator: "|", maxSplits: 2)
            guard p.count == 3, let s = Int64(p[0]), let t = Double(p[1]) else { continue }
            thorFiles.append((String(p[2]), s, Date(timeIntervalSince1970: t)))
        }
        try? FileManager.default.createDirectory(at: Self.cacheDir, withIntermediateDirectories: true)
        var thorSaves: [String: [SaveFile]] = [:]
        for (n, f) in thorFiles.enumerated() {
            await step(0.3 + 0.45 * Double(n) / Double(max(1, thorFiles.count)))
            let place = Self.thorRoots.first { f.path.hasPrefix($0.0) }?.1 ?? Self.romPlace
            var summary: PokemonSave.Summary?
            var blank = false
            if f.size >= 0x20000 && f.size <= 0x100000 {
                let local = Self.cacheDir.appendingPathComponent(Self.cacheName(f.path, f.size, f.date))
                if !FileManager.default.fileExists(atPath: local.path) {
                    do { try await c.background { try $0.pull(f.path, to: local) } }
                    catch { try? FileManager.default.removeItem(at: local); failed = true }
                }
                if let d = try? Data(contentsOf: local) {
                    summary = PokemonSave.summary(d, officialTitle: Self.official(RemotePath.name(f.path)))
                    blank = summary == nil && (d.allSatisfy { $0 == 0xFF } || d.allSatisfy { $0 == 0 })
                }
            }
            thorSaves[Self.key(RemotePath.name(f.path)), default: []]
                .append(SaveFile(path: f.path, onMac: false, place: place, size: f.size, modified: f.date, summary: summary, blank: blank))
        }
        if failed, !(await c.isAlive()) { return false }
        // 2. Salvataggi sul Mac
        await step(0.78)
        var macSaves: [String: [SaveFile]] = [:]
        for s in Self.macSaves() { macSaves[Self.key(URL(fileURLWithPath: s.path).lastPathComponent), default: []].append(s) }
        // 3. Giochi
        await step(0.9)
        var list: [Game] = []
        for g in romGames {
            let k = Self.key(g.name)
            let title = (GameNames.cleanName(g.name) as NSString).deletingPathExtension
            let t = (thorSaves[k] ?? []).sorted { $0.modified > $1.modified }
            let m = (macSaves[k] ?? []).sorted { $0.modified > $1.modified }
            guard !t.isEmpty || !m.isEmpty else { continue }
            list.append(Game(title: title, system: g.folder.lowercased(), romPath: g.path, thor: t, mac: m))
        }
        list.sort { ($0.current?.modified ?? .distantPast) > ($1.current?.modified ?? .distantPast) }
        // 4. Salvataggi senza gioco: nessun gioco della libreria (di qualsiasi console) con quel nome.
        let allGames = ConsoleLibrary.shared.gameFiles
        if !allGames.isEmpty {
            let known = Set(allGames.map { Self.key($0.name) })
            // anche i salvataggi di stato di RetroArch (.state, .stateN, .state.auto e le loro miniature)
            let stateCmd = "{ find \(AndroidShell.quote(Self.statesRoot))/ -maxdepth 3 -type f -iname '*.state*' \(AndroidShell.skipNewlines) -exec stat -c '%s|%Y|%n' {} + 2>/dev/null\n} ; true"
            let stateOut = (try? await c.background { try $0.run(stateCmd) }) ?? ""
            var stateFiles: [String: (Int64, Date)] = [:]
            for line in stateOut.split(separator: "\n") {
                let p = line.split(separator: "|", maxSplits: 2)
                guard p.count == 3, let sz = Int64(p[0]), let t = Double(p[1]) else { continue }
                stateFiles[String(p[2])] = (sz, Date(timeIntervalSince1970: t))
            }
            let orphanStates = OrphanFiles.orphanStates(Array(stateFiles.keys), gameKeys: known, key: Self.key).map { path in
                SaveFile(path: path, onMac: false, place: Self.statesPlace, size: stateFiles[path]!.0, modified: stateFiles[path]!.1, summary: nil)
            }
            orphans = (thorSaves.filter { !known.contains($0.key) }.flatMap(\.value)
                .filter { $0.place == Self.romPlace || $0.place == "RetroArch" } + orphanStates)
                .sorted { $0.modified > $1.modified }
            orphanPick.formIntersection(Set(orphans.map(\.id)))
        }
        if Self.demo && orphans.isEmpty {
            // Due salvataggi senza gioco FINTI, per vedere la sezione («Sposta sul Mac» in anteprima non tocca nulla).
            orphans = [SaveFile(path: "/sdcard/ROMs/gba/Pokemon - Versione Rubino (Italy).sav", onMac: false, place: Self.romPlace,
                                size: 131_072, modified: .now.addingTimeInterval(-40 * 86400), summary: nil),
                       SaveFile(path: "/sdcard/RetroArch/saves/mGBA/Golden Sun (Italy).srm", onMac: false, place: L("RetroArch"),
                                size: 65_536, modified: .now.addingTimeInterval(-200 * 86400), summary: nil)]
        }
        if Self.demo {
            // Mac più avanti, Mac più indietro, Mac allo stesso punto: i tre casi da vedere.
            for (i, var g) in list.enumerated() where g.mac.isEmpty {
                guard let t = g.current?.summary else { continue }
                var m = t
                let delta = [5 * 3600 + 20 * 60, -2 * 3600, 0][i % 3]
                let total = max(60, t.playSeconds + delta)
                m.hours = total / 3600; m.minutes = (total % 3600) / 60
                if let b = m.badges, delta > 0 { m.badges = min(8, b + 1) }
                g.mac = [SaveFile(path: "demo:\(g.id)", onMac: true, place: i % 2 == 0 ? "OpenEmu · mGBA" : "DeSmuME",
                                  size: g.current?.size ?? 0, modified: .now.addingTimeInterval(Double(-i) * 86400), summary: m)]
                list[i] = g
            }
        }
        games = list
        lastScan = .now
        return true
    }

    nonisolated static func cacheName(_ path: String, _ size: Int64, _ date: Date) -> String {
        let h = SHA256.hash(data: Data("\(path)|\(size)|\(Int(date.timeIntervalSince1970))".utf8))
        return h.prefix(12).map { String(format: "%02x", $0) }.joined() + ".sav"
    }

    /// OpenEmu (mGBA, Gambatte, DeSmuME…: «Battery Saves») e DeSmuME da solo («Battery»).
    nonisolated static func macSaves() -> [SaveFile] {
        let fm = FileManager.default
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var roots: [(URL, String)] = []
        let oe = support.appendingPathComponent("OpenEmu")
        if let cores = try? fm.contentsOfDirectory(at: oe, includingPropertiesForKeys: nil) {
            for c in cores { roots.append((c.appendingPathComponent("Battery Saves"), L("OpenEmu · \(c.lastPathComponent)"))) }
        }
        let desmume = support.appendingPathComponent("DeSmuME")
        if let vers = try? fm.contentsOfDirectory(at: desmume, includingPropertiesForKeys: nil) {
            for v in vers { roots.append((v.appendingPathComponent("Battery"), L("DeSmuME"))) }
        }
        var out: [SaveFile] = []
        for (dir, place) in roots {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
            for f in files where ["sav", "srm", "dsv"].contains(f.pathExtension.lowercased()) {
                let v = try? f.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let d = try? Data(contentsOf: f)
                out.append(SaveFile(path: f.path, onMac: true, place: place, size: Int64(v?.fileSize ?? 0),
                                    modified: v?.contentModificationDate ?? .distantPast,
                                    summary: d.flatMap { PokemonSave.summary($0, officialTitle: official(f.lastPathComponent)) }))
            }
        }
        return out
    }

    // MARK: rendere ufficiale il salvataggio del Mac (solo dopo conferma)

    static var backupFolder: URL {
        BackupFolders.location(.saves)
    }

    /// Copia il salvataggio del Mac sopra quello scelto del Thor. Prima: copia di sicurezza del Thor sul Mac.
    /// Formato: .dsv di DeSmuME → grezzo; se il file del Thor ha una coda in più (es. .srm di mGBA con l'orologio, +16 byte)
    /// la coda del Thor si conserva.
    func useMac(_ mac: SaveFile, over target: SaveFile, client c: ADBClient, root: String, rescan: Bool = true) async {
        phase = .running
        if mac.path.hasPrefix("demo:") {
            try? await Task.sleep(for: .milliseconds(rescan ? 900 : 500))
            phase = .done(L("Anteprima: qui il salvataggio del Mac (\(mac.summary?.line ?? "")) avrebbe sostituito quello di \(target.place), dopo una copia di sicurezza. Niente è stato cambiato."))
            return
        }
        do {
            guard var data = FileManager.default.contents(atPath: mac.path) else { throw ADBError.failed(L("Non riesco a leggere il salvataggio del Mac.")) }
            data = PokemonSave.rawSave(data)
            // copia di sicurezza del Thor
            let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd HH.mm.ss"   // come le altre cartelle di backup
            let stamp = fmt.string(from: .now)
            let rel = target.path.hasPrefix("/sdcard/") ? String(target.path.dropFirst(8)) : target.path
            let backup = Self.backupFolder.appendingPathComponent(stamp, isDirectory: true).appendingPathComponent(rel)
            try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
            try await c.background { try $0.pull(target.path, to: backup) }
            let old = (try? Data(contentsOf: backup)) ?? Data()
            let mine = Insecure.SHA1.hash(data: old).map { String(format: "%02x", $0) }.joined()
            guard Int64(old.count) == target.size, try await c.background({ try $0.sha1(target.path) }) == mine else { throw ADBError.failed(L("La copia di sicurezza non è completa: non tocco il Thor.")) }
            if old.count > data.count, data.count >= 0x20000 { data += old.subdata(in: data.count..<old.count) }
            // invio e sostituzione
            let tmp = Self.cacheDir.appendingPathComponent("invio-\(UUID().uuidString).sav")
            try data.write(to: tmp)
            defer { try? FileManager.default.removeItem(at: tmp) }
            let local = Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
            // temporaneo accanto, dimensione e SHA‑1 giuste, poi lo scambio
            try await c.background { try $0.push(tmp, to: target.path, existing: .replace, verifySHA1: local) }
            // data di modifica = adesso: il trasferimento conservava quella vecchia e il salvataggio nuovo non risultava
            // il più recente (visto nella prova vera)
            _ = try await c.background { try $0.run("touch \(AndroidShell.quote(target.path))") }
            SplashSound.play("confirm", volume: 0.35, setting: "toolSounds")
            phase = .done(L("Fatto: il salvataggio del Mac è ora quello del Thor (\(target.place)). La copia di prima è in \(BackupFolders.Part.saves.shownPath) › \(stamp)."))
            if rescan { await scan(client: c, root: root) }
        } catch {
            phase = .done(L("Non riuscito: \((error as? LocalizedError)?.errorDescription ?? "\(error)")"))
        }
    }
}
