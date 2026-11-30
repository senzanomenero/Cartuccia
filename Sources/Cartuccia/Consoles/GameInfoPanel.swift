import SwiftUI
import ADBKit
import CartucciaCore

/// Informazioni su un gioco del Thor: update, DLC e mod presenti, salvataggi e ultimo stato salvato.
struct GameInfo: Sendable {
    struct Entry: Sendable, Identifiable, Hashable {
        let path: String
        let size: Int64
        let date: Date
        var name: String { (path as NSString).lastPathComponent }
        var id: String { path }
    }
    var updates: [Entry] = []
    var dlcs: [Entry] = []
    var mods: [String] = []
    var saves: [Entry] = []
    var states: [Entry] = []
    var stateImage: String?         // .png accanto allo stato (RetroArch)
    var serial: String?
    var titleID: String?
    var note: String?
    var playSeconds: Int?
    var lastPlayed: Date?
    var playSource: String?
    /// Configurazione di Eden letta sul Thor (Switch): dice se un update o un DLC è «installato», cioè in una cartella
    /// che Eden legge.
    var eden: EdenConfig?
    func edenTag(_ e: Entry) -> String {
        guard let eden else { return "" }
        return eden.reads(e.path) ? L(" · ✓ in Eden") : L(" · Eden non lo vede")
    }
}

enum GameInfoLoader {
    static let eden = "/sdcard/Android/data/dev.eden.eden_emulator/files"
    static let ps2States = "/sdcard/Android/data/xyz.aethersx2.android/files/sstates"
    static let saveExt: Set<String> = ["sav", "srm", "dsv", "sav0", "eep", "fla", "mcd", "mcr"]

    static func load(_ c: ADBClient, item: FileItem, system: String, romRoot: String?, origins: GameOrigins = GameOrigins()) throws -> GameInfo {
        var info = GameInfo()
        let dir = RemotePath.parent(item.path)
        let base = (item.name as NSString).deletingPathExtension
        func parse(_ out: String) -> [GameInfo.Entry] {
            out.split(separator: "\n").compactMap { l in
                let p = l.split(separator: "|", maxSplits: 2).map(String.init)
                guard p.count == 3, let s = Int64(p[0]), let t = Double(p[1]) else { return nil }
                return GameInfo.Entry(path: p[2], size: s, date: Date(timeIntervalSince1970: t))
            }
        }
        let stat = AndroidShell.skipNewlines + " -exec stat -c '%s|%Y|%n' {} + 2>/dev/null"

        // Switch: update e DLC (stessi primi 12 caratteri dell'ID titolo), mod di Eden, salvataggi di Eden.
        if let tid = GameNames.titleID(in: item.name) ?? origins.original(path: item.path, size: item.size).flatMap(GameNames.titleID) {
            info.titleID = tid
            let prefix = String(tid.prefix(12))
            let root = romRoot ?? dir
            let found = parse(try c.run("find \(AndroidShell.quote(root)) -maxdepth 3 -type f -iname '*\(prefix)*' \(stat); exit 0"))
                .filter { $0.path != item.path }
            // Update e DLC arrivati col nome pulito: l'ID sta nel nome originale.
            let renamed = origins.entries.filter { $0.value.name.uppercased().contains(prefix) && $0.key != item.path && $0.key.hasPrefix(root + "/") }.map(\.key).prefix(200)
            let extra = renamed.isEmpty ? [] : parse(try c.run("find \(renamed.map(AndroidShell.quote).joined(separator: " ")) -maxdepth 0 -type f \(stat); exit 0"))
                .filter { e in !found.contains { $0.path == e.path } }
            for e in found + extra {
                switch GameNames.kind(of: origins.original(path: e.path, size: e.size) ?? e.name) {
                case .update: info.updates.append(e)
                case .dlc: info.dlcs.append(e)
                case .game: break
                }
            }
            // DLC in sottocartelle con nomi senza ID (es. "99 DLCs"): stessi file del gioco con "DLC" nel nome.
            if let ini = try? c.run("cat \(eden)/config/config.ini 2>/dev/null; exit 0"), ini.contains("gamedirs") {
                info.eden = EdenConfig.parse(ini)
            }
            let mods = try c.run("find \(AndroidShell.quote(eden + "/load/" + tid + "/")) -mindepth 1 -maxdepth 1 \(AndroidShell.skipNewlines) 2>/dev/null; exit 0")
            info.mods = mods.split(separator: "\n").map { RemotePath.name(String($0)) }.filter { !$0.isEmpty }.sorted()
            // Ore di gioco di Eden: play_time/playtime.bin = coppie (ID titolo u64, secondi u64) little-endian.
            if let b64 = try? c.run("base64 -w0 \(eden)/play_time/playtime.bin 2>/dev/null; exit 0"),
               let d = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)) {
                let want = UInt64(tid, radix: 16) ?? 0
                let bytes = [UInt8](d)
                var i = 0
                while i + 16 <= bytes.count {
                    let pid = (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[i + $1]) << (8 * UInt64($1)) }
                    let sec = (0..<8).reduce(UInt64(0)) { $0 | UInt64(bytes[i + 8 + $1]) << (8 * UInt64($1)) }
                    if pid == want { info.playSeconds = Int(sec); info.playSource = L("Eden") }
                    i += 16
                }
            }
            info.saves = parse(try c.run("find \(eden)/nand/user/save -maxdepth 3 -type d -iname \(AndroidShell.quote(tid)) \(AndroidShell.skipNewlines) 2>/dev/null | while IFS= read -r d; do find \"$d\" -type f \(stat); done; exit 0"))
                .sorted { $0.date > $1.date }
            if let newest = info.saves.first {
                info.saves = [GameInfo.Entry(path: RemotePath.parent(newest.path), size: info.saves.reduce(0) { $0 + $1.size }, date: newest.date)]
            }
            info.updates.sort { $0.name < $1.name }
            info.dlcs.sort { $0.name < $1.name }
            return info
        }

        // PS2: seriale dal SYSTEM.CNF dell'ISO (letto a pezzi sul Thor), poi gli stati di NetherSX2.
        if system == "ps2", ["iso", "bin"].contains(item.fileExtension) {
            let path = item.path
            let iso = ISO9660(reader: { off, n in
                let skip = off / 512, count = (Int(off % 512) + n + 511) / 512
                guard let b64 = try? c.run("dd if=\(AndroidShell.quote(path)) bs=512 skip=\(skip) count=\(count) 2>/dev/null | base64 -w0"),
                      let d = Data(base64Encoded: b64.trimmingCharacters(in: .whitespacesAndNewlines)) else { return [] }
                let start = Int(off % 512)
                return Array(d.dropFirst(start).prefix(n))
            })
            if let cnf = iso?.file("SYSTEM.CNF"), let serial = PlayStationSerial.from(systemCnf: String(decoding: cnf, as: UTF8.self)) {
                info.serial = serial
                info.states = parse(try c.run("find \(ps2States) -maxdepth 1 -type f -name '\(serial)*' \(stat); exit 0"))
                    .sorted { $0.date > $1.date }
                info.note = L("I salvataggi PS2 stanno nelle memory card di NetherSX2 (condivise da tutti i giochi).")
                // playtime.dat: "SERIALE  secondi  ultimo avvio (epoch)"
                let pt = (try? c.run("cat /sdcard/Android/data/xyz.aethersx2.android/files/playtime.dat 2>/dev/null; exit 0")) ?? ""
                for line in pt.split(separator: "\n") {
                    let f = line.split(separator: " ", omittingEmptySubsequences: true)
                    if f.count >= 2, f[0] == serial, let sec = Int(f[1]) {
                        info.playSeconds = sec
                        if f.count >= 3, let t = Double(f[2]) { info.lastPlayed = Date(timeIntervalSince1970: t) }
                        info.playSource = L("NetherSX2")
                    }
                }
            }
            return info
        }

        // Altri: salvataggi accanto alla ROM e in RetroArch (saves/states), stesso nome della ROM.
        let candidates = parse(try c.run("""
            find \(AndroidShell.quote(dir + "/")) -mindepth 1 -maxdepth 1 \(stat)
            find /sdcard/RetroArch/saves /sdcard/RetroArch/states -maxdepth 2 -type f \(stat)
            exit 0
            """))
        for e in candidates {
            let n = e.name
            guard n.hasPrefix(base + "."), e.path != item.path else { continue }
            let rest = String(n.dropFirst(base.count + 1)).lowercased()
            if rest.hasPrefix("state") && !rest.hasSuffix(".png") { info.states.append(e) }
            else if saveExt.contains(rest) { info.saves.append(e) }
        }
        info.saves.sort { $0.date > $1.date }
        info.states.sort { $0.date > $1.date }
        // RetroArch: playlists/logs/<core>/<rom>.lrtl (JSON con "runtime" H:MM:SS e "last_played").
        let logs = (try? c.run("find /sdcard/RetroArch/playlists/logs -name '*.lrtl' -exec sh -c 'for f; do printf \"@@%s\\n\" \"$f\"; cat \"$f\"; echo; done' sh {} + 2>/dev/null; exit 0")) ?? ""
        var total = 0, last: Date?
        for chunk in logs.components(separatedBy: "@@").dropFirst() {
            let path = chunk.prefix { $0 != "\n" }
            guard (String(path) as NSString).lastPathComponent == base + ".lrtl",
                  let json = chunk.firstIndex(of: "{").map({ String(chunk[$0...]) }),
                  let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] else { continue }
            if let r = obj["runtime"] as? String {
                let p = r.split(separator: ":").compactMap { Int($0) }
                if p.count == 3 { total += p[0] * 3600 + p[1] * 60 + p[2] }
            }
            if let l = obj["last_played"] as? String {
                let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss"
                if let d = f.date(from: l), d > (last ?? .distantPast) { last = d }
            }
        }
        if total > 0 || last != nil { info.playSeconds = total; info.lastPlayed = last; info.playSource = L("RetroArch") }
        if let s = info.states.first, candidates.contains(where: { $0.path == s.path + ".png" }) { info.stateImage = s.path + ".png" }
        return info
    }
}

struct GameInfoPanel: View {
    @ObservedObject private var origins = GameOriginStore.shared
    @ObservedObject var model: ExplorerModel
    @ObservedObject var art = GameArtStore.shared
    @ObservedObject var sync = CocoonSync.shared
    @EnvironmentObject var device: DeviceManager
    @EnvironmentObject var sorting: SortingModel
    let item: FileItem

    @State private var info: GameInfo?
    @State private var stateImage: NSImage?
    @State private var error: String?
    @State private var showDLC = false
    @Environment(\.colorScheme) private var colorScheme

    var system: String { RemotePath.name(RemotePath.parent(item.path)) }
    var romBase: String { (item.name as NSString).deletingPathExtension }
    var hero: NSImage? { art.image(role: .hero, system: system, romBase: romBase) }
    var logo: NSImage? { art.image(role: .logo, system: system, romBase: romBase) }
    var logoMissing: Bool { art.roleMissing.contains(GameArtStore.key(system, romBase) + ArtRole.logo.suffix) }

    @State private var raGame: RetroAchievements.GameProgress?
    @State private var raChecked = false
    @State private var showRA = false

    var body: some View {
        let h = hero
        VStack(spacing: 0) {
            // In alto il titolo intero (al posto di «Gioco»).
            HStack(alignment: .top) {
                // Spazio fisso per due righe: i blocchi sotto non si spostano mai da un gioco all'altro.
                Text(item.displayName).font(.headline).lineLimit(2).help(item.displayName)
                    .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .topLeading)
                    .shadow(color: .black.opacity(h != nil ? 0.5 : 0), radius: 3)
                Button { model.selection = [] } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).foregroundStyle(.secondary)
                    .iconHelp(L("Chiudi e torna allo Smistamento"))
            }
            .padding(12)
            VStack(spacing: 12) {
                logoView
                identityCard
            }
            .padding(.horizontal, 14)
            // Solo il blocco delle informazioni scorre.
            ScrollView {
                detailsCard.padding(.horizontal, 14).padding(.vertical, 12)
            }
            .scrollIndicators(.never)
            // Fila fissa UGUALE in ogni scheda: ore di gioco a sinistra, «Gioca» al centro,
            // obiettivi a destra. Tre posti indipendenti: se una pillola manca le altre non si spostano.
            HStack(spacing: 0) {
                HStack(spacing: 0) { timePill; Spacer(minLength: 0) }.frame(maxWidth: .infinity)
                Group {
                    if item.isGame == true, item.source.isDevice { PlayButton(item: item) } else { Color.clear }
                }
                .frame(width: PlayButton.width)
                HStack(spacing: 0) { Spacer(minLength: 0); raPill }.frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 14).padding(.bottom, 12).padding(.top, 4)
        }
        .background {
            HeroBackground(image: h)
                .overlay(alignment: .top) {
                    // Leggera sfumatura nera → trasparente dietro al titolo, per leggerlo anche su sfondi chiari.
                    if h != nil {
                        LinearGradient(colors: [.black.opacity(0.45), .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 90)
                            .allowsHitTesting(false)
                    }
                }
        }
        .clipped()
        .environment(\.colorScheme, h != nil ? .dark : colorScheme)
        .task { await load() }
        .task {
            if RetroAchievements.consoleIDs[ConsoleLibrary.systemID(system)] != nil {
                raGame = await ArtSources.shared.raGame(system: system, romBase: romBase)
            }
            raChecked = true
        }
    }

    /// Obiettivi: «sbloccati/totali», «?/?» se non disponibili. Clic = elenco (o accesso all'account).
    @ViewBuilder var raPill: some View {
        if RetroAchievements.consoleIDs[ConsoleLibrary.systemID(system)] != nil {
            Button { showRA = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trophy.fill").foregroundStyle(.yellow)
                    if let g = raGame { Text("\(g.awarded)/\(g.total)") } else if raChecked { Text("?/?") } else { Text("…") }
                }
                .font(.callout.monospacedDigit())
                .glassPill()
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Obiettivi RetroAchievements")
            .iconHelp(L("Obiettivi RetroAchievements"))
            .popover(isPresented: $showRA, arrowEdge: .top) {
                RAAchievementsView(system: system, romBase: romBase, game: $raGame)
            }
        }
    }

    var timePill: some View {
        HStack(spacing: 6) {
            Image(systemName: "clock.fill")
            if let i = info { Text(i.playSeconds.map(Self.duration) ?? "?") } else { Text("…") }
        }
        .font(.callout.monospacedDigit())
        .glassPill()
        .help(info?.playSource.map { L("Tempo registrato da \($0)") + (info?.lastPlayed.map { L(" · ultima partita ") + relDate($0) } ?? "") }
              ?? L("Tempo di gioco non registrato dall'emulatore"))
    }

    var logoView: some View {
        Group {
            if let l = logo {
                Image(nsImage: l).resizable().scaledToFit()
                    .frame(maxWidth: 240, maxHeight: 110)
                    .shadow(color: .black.opacity(0.6), radius: 8, y: 2)
            } else if logoMissing {
                Text(item.displayName).font(.title2.bold()).multilineTextAlignment(.center)
                    .shadow(color: .black.opacity(0.6), radius: 4)
            } else {
                ProgressView().frame(height: 110)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 110, maxHeight: 110)
        .padding(.top, 4)
    }

    // MARK: pannello 1: chi è il gioco

    /// Blocco 1 con le misure della prima versione (icona 46, nome in .headline, riga piccola sotto):
    /// a 300 pt di pannello ci sta per intero un titolo come «Pokemon - Versione Bianca 2»; se è più lungo, «…».
    var identityCard: some View {
        HStack(spacing: 10) {
            Group {
                if let img = art.icon(system: system, romBase: romBase) {
                    Image(nsImage: img).resizable().scaledToFit()
                } else {
                    FileIcon(item: item, size: 40)
                }
            }
            .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName).font(.headline).lineLimit(1).truncationMode(.tail)
                    .help(item.displayName)
                HStack(spacing: 5) {
                    ConsoleIcon(folderName: system, size: 14)
                    Text(ConsoleLibrary.shared.folder(named: system)?.displayName ?? system).lineLimit(1)
                    Text("·")
                    Text(fmtSize(item.size)).fixedSize()
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .glassCard(padding: 10)
    }

    /// Versione: per Switch l'update più recente, altrimenti dal nome originale del file.
    var versionText: String? {
        if GameNames.titleID(in: origins.original(item) ?? item.name) != nil {
            guard let n = info?.updates.compactMap(updateNumber).max() else { return nil }
            return L("update n. \(n)")
        }
        return origins.details(item).versionText
    }

    /// Versione, regione e nome originale: righe presenti solo se si sa qualcosa.
    @ViewBuilder var versionSection: some View {
        let d = origins.details(item)
        let lines = [versionText, d.regions.isEmpty ? nil : d.regions.joined(separator: ", ")].compactMap { $0 }
        if !lines.isEmpty { section(L("Versione"), systemImage: "tag", [lines.joined(separator: " · ")]) }
        if let o = origins.original(item) { section(L("Nome originale"), systemImage: "doc.badge.clock", [o]) }
    }

    func updateNumber(_ e: GameInfo.Entry) -> Int? {
        GameDetails.switchUpdate(origins.data.original(path: e.path, size: e.size) ?? e.name)
    }

    // MARK: pannello 2: tutto il resto, diviso per categorie, con i pulsanti in fondo

    var detailsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            section(L("File"), systemImage: "doc", [item.name])
            versionSection
            if let i = info {
                if i.titleID != nil {
                    Divider()
                    section(L("Update"), systemImage: "arrow.triangle.2.circlepath",
                            i.updates.isEmpty ? [L("Nessun update nella cartella ROM")]
                                : i.updates.map { L("\(updateNumber($0).map { L("Update n. \($0)") } ?? $0.name) · \(fmtSize($0.size))\(i.edenTag($0))") })
                    dlcSection(i)
                    section(L("Mod (Eden)"), systemImage: "hammer", i.mods.isEmpty ? [L("Nessuna mod installata")] : i.mods)
                }
                if let serial = i.serial {
                    Divider()
                    section(L("Seriale"), systemImage: "number", [serial])
                }
                Divider()
                let saveLines = i.saves.prefix(3).map { s in
                    i.titleID != nil ? L("Eden · \(relDate(s.date))") : "\(relDate(s.date)) · \(s.name)"
                }
                ZStack(alignment: .topTrailing) {
                    section(L("Salvataggi"), systemImage: "externaldrive",
                            saveLines.isEmpty ? [i.note ?? L("Nessun salvataggio trovato")] : saveLines + (i.note.map { [$0] } ?? []))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !i.saves.isEmpty {
                        // Copia sul Mac (backup, o per usarli con un altro emulatore): la classica finestra «Salva con nome».
                        Button { exportSaves(i.saves, eden: i.titleID != nil) } label: {
                            Label("Esporta…", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.borderless).controlSize(.small)
                        .help("Salva una copia dei salvataggi sul Mac")
                    }
                }
                stateSection(i)
            } else if let error {
                Divider()
                Text(error).foregroundStyle(.red).font(.callout)
            } else {
                Divider()
                ProgressView("Cerco update, DLC e salvataggi…").controlSize(.small).frame(maxWidth: .infinity)
            }
            if CocoonSync.shared.isPending(system: system, romBase: romBase) {
                Divider()
                Label("Immagini cambiate anche in Cocoon: si vedono dopo «Applica ora» (↻ nella barra in basso).",
                      systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption).foregroundStyle(.orange)
            }
            Divider()
            HStack {
                Button { model.artItem = item } label: { Label("Immagini…", systemImage: "photo") }
                Spacer()
                Button { model.prepareCleanRename(all: false) } label: { Label("Rinomina…", systemImage: "textformat") }
                    .disabled(item.displayName == item.name)
                    .help(item.displayName == item.name ? L("Il nome è già pulito") : L("Mostra l'anteprima della rinomina"))
            }
            .controlSize(.small)
        }
        .glassCard()
    }

    @ViewBuilder func dlcSection(_ i: GameInfo) -> some View {
        if i.dlcs.isEmpty {
            section("DLC", systemImage: "puzzlepiece.extension", [L("Nessun DLC trovato")])
        } else {
            DisclosureGroup(isExpanded: $showDLC) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(i.dlcs) { d in
                        Text("\((GameNames.cleanName(d.name) as NSString).deletingPathExtension) · \(fmtSize(d.size))\(i.edenTag(d))")
                            .font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .padding(.top, 4)
            } label: {
                HStack(spacing: 6) {
                    Label("DLC", systemImage: "puzzlepiece.extension").font(.subheadline.bold())
                    Text("\(i.dlcs.count)").font(.caption.bold())
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.cartuccia.opacity(0.35)))
                    Text(fmtSize(i.dlcs.reduce(0) { $0 + $1.size })).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder func stateSection(_ i: GameInfo) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Ultimo stato salvato", systemImage: "camera.viewfinder").font(.subheadline.bold())
            if let s = i.states.first {
                if let img = stateImage {
                    Image(nsImage: img).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 8))
                        .frame(maxWidth: .infinity)
                }
                Text("\(relDate(s.date)) · \(s.name)").font(.callout).foregroundStyle(.secondary)
                if stateImage == nil {
                    Text("L'emulatore non salva un'anteprima di questo stato.").font(.caption).foregroundStyle(.tertiary)
                }
            } else {
                Text("Nessuno stato salvato").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    /// Un salvataggio: «Salva con nome». Più salvataggi: si sceglie la cartella. Sempre copie: sul Thor non cambia nulla.
    func exportSaves(_ saves: [GameInfo.Entry], eden: Bool) {
        guard let serial = model.serial else { return }
        let items = saves.map { FileItem(source: .device(serial), name: $0.name, path: $0.path, isDirectory: eden,
                                         size: $0.size, modified: $0.date) }
        let title = item.displayName
        if items.count == 1 {
            let p = NSSavePanel()
            p.title = L("Esporta il salvataggio")
            p.prompt = L("Esporta")
            p.nameFieldStringValue = eden ? L("\(title) (salvataggio Eden)") : items[0].name
            p.canCreateDirectories = true
            guard p.runModal() == .OK, let url = p.url else { return }
            let job = TransferJob(kind: .download, title: L("Esporta il salvataggio di «\(title)»"), sources: items,
                                  destination: Place(source: .local, path: url.deletingLastPathComponent().path), policy: .replace)
            job.renameMap = [items[0].path: url.lastPathComponent]
            model.queue.enqueue(job)
        } else {
            let p = NSOpenPanel()
            p.title = L("Esporta i salvataggi")
            p.message = L("Scegli la cartella del Mac in cui copiare i \(items.count) salvataggi di «\(title)».")
            p.prompt = L("Esporta qui")
            p.canChooseFiles = false
            p.canChooseDirectories = true
            p.canCreateDirectories = true
            guard p.runModal() == .OK, let dir = p.url else { return }
            model.queue.enqueue(TransferJob(kind: .download, title: L("Esporta i salvataggi di «\(title)»"), sources: items,
                                            destination: Place(source: .local, path: dir.path), policy: .skip))
        }
    }

    func section(_ title: String, systemImage: String, _ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: systemImage).font(.subheadline.bold())
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                Text(l).font(.callout).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
            }
        }
    }

    static func duration(_ s: Int) -> String {
        let h = s / 3600, m = (s % 3600) / 60
        if h > 0 { return L("\(h) h \(m) min") }
        return m > 0 ? L("\(m) min") : "< 1 min"
    }

    func relDate(_ d: Date) -> String {
        d.formatted(.relative(presentation: .named)) + " (" + d.formatted(date: .abbreviated, time: .shortened) + ")"
    }

    func load() async {
        guard let c = device.client else { return }
        let it = item, sys = system.lowercased(), root = device.volumes.compactMap(\.romRoot).first
        let names = GameOriginStore.shared.data
        do {
            let i = try await c.background { try GameInfoLoader.load($0, item: it, system: sys, romRoot: root, origins: names) }
            info = i
            if let png = i.stateImage {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-state-\(UUID().uuidString).png")
                defer { try? FileManager.default.removeItem(at: tmp) }
                if (try? await c.background { try $0.pull(png, to: tmp) }) != nil { stateImage = NSImage(contentsOf: tmp) }
            }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }
}

/// Sfondo del pannello Gioco: l'hero a tutta altezza. Se è molto più largo che alto (es. 1920×620) e il pannello è
/// stretto, viene ruotato di 90° così si ingrandisce molto meno e resta nitido.
struct HeroBackground: View {
    let image: NSImage?
    @AppStorage(GlassLook.dimKey) private var dim = 0.25

    var body: some View {
        if let image {
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                let iw = max(image.size.width, 1), ih = max(image.size.height, 1)
                let zoom = max(w / iw, h / ih), zoomRotated = max(w / ih, h / iw)
                let rotate = zoom > zoomRotated * 1.5
                ZStack {
                    // Riserva: la stessa immagine ingrandita e sfocata, così non restano mai bande vuote.
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: w, height: h).clipped()
                        .blur(radius: 24)
                    if rotate {
                        Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                            .frame(width: h, height: w).clipped()
                            .rotationEffect(.degrees(90))
                            .frame(width: w, height: h)
                    } else {
                        Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                            .frame(width: w, height: h).clipped()
                    }
                }
                .overlay(Color.black.opacity(dim))
            }
            .clipped()
            .allowsHitTesting(false)
        }
    }
}

/// Blocco dei dati sopra lo sfondo: Liquid Glass su macOS 26, materiale traslucido prima.
/// Aspetto del vetro (Impostazioni → Aspetto): trasparenza, scurimento dei blocchi, velo sullo sfondo.
enum GlassLook {
    static let clearKey = "glassClear"        // true = vetro più trasparente (.clear)
    static let tintKey = "glassTint"          // 0…0.8: quanto i blocchi sono scuriti
    static let dimKey = "heroDim"             // 0…0.7: velo nero sull'immagine di sfondo

    @available(macOS 26.0, *)
    static func glass(clear: Bool, tint: Double) -> Glass {
        let base: Glass = clear ? .clear : .regular
        return tint > 0.01 ? base.tint(.black.opacity(tint)) : base
    }
}

struct GlassCard: ViewModifier {
    var padding: CGFloat = 12
    @AppStorage(GlassLook.clearKey) private var clear = false
    @AppStorage(GlassLook.tintKey) private var tint = 0.0

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let padded = content.padding(padding).frame(maxWidth: .infinity, alignment: .leading)
        if #available(macOS 26.0, *) {
            padded.glassEffect(GlassLook.glass(clear: clear, tint: tint), in: shape)
        } else {
            padded.background(.ultraThinMaterial.opacity(1 - tint * 0.3), in: shape)
                .background(Color.black.opacity(tint), in: shape)
        }
    }
}

extension View {
    func glassCard(padding: CGFloat = 12) -> some View { modifier(GlassCard(padding: padding)) }
}
