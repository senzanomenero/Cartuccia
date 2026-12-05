import SwiftUI
import ADBKit
import CartucciaCore

/// Salute della libreria: in un'unica schermata i problemi della cartella ROM del Thor, ognuno con la sua correzione.
/// I controlli leggono soltanto; ogni modifica sul Thor passa da una conferma (o dalle schermate già esistenti).
@MainActor
final class HealthModel: ObservableObject {
    static let shared = HealthModel()
    /// Problemi da sistemare (i suggerimenti non contano): numero sull'icona nella barra in basso.
    var problemCount: Int { issues.filter { !$0.info }.count }
    enum Action {
        case convertOnThor([FileItem])
        case createPlaylists([(folder: String, playlist: MultiDisc.Playlist)])
        case openBIOS, openDuplicates
        case moveToUpdates([FileItem])
        case reveal(FileItem)
    }

    struct Issue: Identifiable {
        let id: String
        let icon: String
        let title: String
        let explanation: String
        let lines: [String]
        var count: Int? = nil   // file coinvolti, quando le righe li raggruppano (es. per gioco)
        let actionTitle: String?
        let action: Action?
        var info = false        // solo informativo (niente da correggere per forza)
    }

    @Published private(set) var issues: [Issue] = []
    /// Console con giochi ma senza un BIOS valido (per la scheda BIOS del pannello Thor); nil = non ancora controllato.
    @Published private(set) var biosMissing: [String]?
    /// Console con giochi che hanno bisogno di un BIOS (per dire «tutti presenti» solo quando ha senso).
    @Published private(set) var biosNeeded: [String] = []
    /// BIOS trovati sul Thor nell'ultimo controllo (per la scheda BIOS della panoramica).
    @Published private(set) var biosScan: BIOSView.Scan?

    /// Esito del controllo BIOS (console con giochi): aggiorna lo stato e dà la voce da sistemare, se serve.
    func applyBIOS(_ scan: BIOSView.Scan) -> Issue? {
        let lib = ConsoleLibrary.shared
        let have = Set(lib.nonEmpty.map { $0.system })
        let needed = BIOSCatalog.consoles.filter { have.contains($0.id) && $0.need == .required }
        let bad = needed.filter { ConsoleBIOSRow(console: $0, scan: scan).lines.contains { $0.mark == .bad } }
        biosScan = scan
        biosNeeded = needed.map { lib.folder(named: $0.id)?.displayName ?? $0.id }
        biosMissing = bad.map { lib.folder(named: $0.id)?.displayName ?? $0.id }
        guard !bad.isEmpty else { return nil }
        return Issue(id: "bios", icon: "memorychip", title: L("BIOS mancanti o non riconosciuti"),
                     explanation: L("Queste console hanno giochi ma l'emulatore non trova un BIOS valido. Cartuccia non scarica né fornisce BIOS: puoi copiare sul Thor quelli che hai sul Mac."),
                     lines: bad.map { "\(lib.folder(named: $0.id)?.displayName ?? $0.id) · \($0.emulator)" },
                     actionTitle: nil, action: .openBIOS)
    }

    /// Solo il controllo BIOS (dopo una copia dal Mac), senza rifare tutta la Salute.
    func refreshBIOS(client c: ADBClient) async {
        guard let scan = try? await BIOSView.scanThor(c) else { return }
        let issue = applyBIOS(scan)
        issues.removeAll { $0.id == "bios" }
        if let issue { issues.append(issue) }
    }
    @Published private(set) var running = false
    @Published private(set) var step = ""
    @Published private(set) var lastRun: Date?
    /// Resoconto a pagina intera (scheda Salute cliccata).
    @Published var pageOpen = false
    /// Controllo completo partito dal pulsante della scheda: libreria e BIOS, poi integrità delle ROM.
    @Published private(set) var fullRunning = false
    @Published private(set) var fullStep = ""
    @Published private(set) var fullRun: Date?

    func runAll(device: DeviceManager) async {
        guard !fullRunning else { return }
        fullRunning = true
        fullStep = L("Controllo la libreria…")
        await run(device: device)
        if let c = device.client {
            fullStep = L("Controllo l'integrità delle ROM…")
            await IntegrityModel.shared.runAsync(client: c, files: ConsoleLibrary.shared.gameFiles)
        }
        fullRun = .now
        fullRunning = false
        // Fine del controllo: due battiti e un rintocco (solo con Cartuccia in primo piano e «Suoni» acceso).
        if NSApp?.isActive == true { SplashSound.play("health-done", volume: 0.35, setting: "toolSounds") }
    }
    @Published var raNote: String?

    private var raHashCache: [Int: Set<String>] = [:]

    func run(device: DeviceManager) async {
        guard let c = device.client, let serial = device.connectedDevice?.serial,
              let root = device.volumes.compactMap(\.romRoot).first else { issues = []; return }
        running = true
        defer { running = false; lastRun = Date() }
        let lib = ConsoleLibrary.shared
        let files = lib.gameFiles
        let config = ConversionCenter.shared.config
        let folders = lib.folders.map {
            LibraryHealth.Folder(name: $0.name, extensions: $0.extensions,
                                 convertible: GameFilter.convertibleExtensions(for: $0.system, config: config))
        }
        func item(_ f: Duplicates.File) -> FileItem {
            FileItem(source: .device(serial), name: f.name, path: f.path, isDirectory: false, size: f.size, modified: .distantPast)
        }
        var out: [Issue] = []

        // 1. Formati che l'emulatore non legge
        step = L("Formati…")
        let unsupported = LibraryHealth.unsupportedFormat(files, folders: folders)
        if !unsupported.isEmpty {
            let nsz = unsupported.filter { $0.ext == "nsz" }
            out.append(Issue(id: "format", icon: "doc.badge.gearshape", title: L("Formati che l'emulatore non legge"),
                             explanation: L("La cartella della console non elenca questo formato tra quelli supportati: il gioco non parte finché non viene convertito."),
                             lines: unsupported.map { "\(Self.cleanTitle($0.name)) · \($0.ext.uppercased()) · \($0.folder)" },
                             actionTitle: nsz.isEmpty ? nil : L("Converti in NSP sul Thor…"),
                             action: nsz.isEmpty ? nil : .convertOnThor(nsz.map(item))))
        }

        // 2. Giochi a più dischi senza .m3u (servono tutti i nomi della cartella, non solo i giochi)
        step = L("Giochi a più dischi…")
        let discFolders = Set(files.filter { MultiDisc.disc(of: $0.name) != nil }.map(\.folder))
        if !discFolders.isEmpty {
            let folders = discFolders.sorted()
            var listing = ""
            for script in LibraryHealth.listScripts(root: root, folders: folders) {
                listing += (try? await c.background { try $0.run(script) }) ?? ""
            }
            let names = LibraryHealth.parseLists(listing, folders: folders)
            if !names.isEmpty {
                let missing = LibraryHealth.missingPlaylists(names)
                if !missing.isEmpty {
                    out.append(Issue(id: "m3u", icon: "opticaldisc", title: L("Giochi a più dischi senza playlist"),
                                     explanation: L("Con una playlist .m3u l'emulatore vede un solo gioco e passa al disco successivo da solo."),
                                     lines: missing.map { L("\(($0.playlist.name as NSString).deletingPathExtension) · \($0.playlist.discs.count) dischi · \($0.folder)") },
                                     actionTitle: L("Crea le playlist"), action: .createPlaylists(missing)))
                }
            }
        }

        // 3. BIOS mancanti o sbagliati per le console che hanno giochi
        step = "BIOS…"
        if let scan = try? await BIOSView.scanThor(c), let issue = applyBIOS(scan) { out.append(issue) }

        // 4. File vuoti
        let empty = LibraryHealth.emptyFiles(files)
        if !empty.isEmpty {
            out.append(Issue(id: "empty", icon: "exclamationmark.triangle", title: L("File vuoti"),
                             explanation: L("Giochi da 0 byte: di solito una copia interrotta. Vanno ricaricati."),
                             lines: empty.map { "\($0.name) · \($0.folder)" },
                             actionTitle: empty.count == 1 ? L("Mostra") : nil, action: empty.first.map { .reveal(item($0)) }))
        }

        // 5. Duplicati
        let dups = Duplicates.find(files)
        if !dups.isEmpty {
            let space = dups.map(\.reclaimable).reduce(0, +)
            out.append(Issue(id: "dups", icon: "square.on.square", title: L("Duplicati"),
                             explanation: L("Lo stesso gioco più volte. Tenendo una copia sola si liberano \(ByteCountFormatter.string(fromByteCount: space, countStyle: .file))."),
                             lines: dups.prefix(8).map { L("\($0.title) · \($0.files.count) copie") } + (dups.count > 8 ? [L("… e altri \(dups.count - 8)")] : []),
                             actionTitle: L("Apri Duplicati"), action: .openDuplicates))
        }

        // 6. Switch: update e DLC da mettere nella cartella che Eden legge. Due casi: tra i giochi (Cocoon
        // li mostra come giochi separati) e in cartelle che Eden NON legge (es. «ROMs/updates»: Eden non li vede).
        await EdenContent.shared.refresh(c)
        let eden = EdenContent.shared.target(romRoot: root)
        let edenDir = RemotePath.join(root, eden.rel).lowercased()
        var extraItems = LibraryHealth.switchExtras(files).map(item)
        let switchExt = "\\( -iname '*.nsp' -o -iname '*.nsz' -o -iname '*.xci' -o -iname '*.xcz' \\)"
        let found = (try? await c.background { try $0.run("find \(AndroidShell.quote(root + "/")) -mindepth 2 -type f \(switchExt) \(AndroidShell.skipNewlines) -exec stat -c '%s|%n' {} + 2>/dev/null; true") }) ?? ""
        for line in found.split(separator: "\n") {
            let p = line.split(separator: "|", maxSplits: 1).map(String.init)
            guard p.count == 2, let size = Int64(p[0]) else { continue }
            let path = p[1], name = RemotePath.name(path)
            // tutto ciò che non è già nella cartella standard (anche le cartelle di un singolo gioco come «99 DLCs»)
            guard GameNames.kind(of: name) != .game, !path.lowercased().hasPrefix(edenDir + "/"),
                  !extraItems.contains(where: { $0.path == path }) else { continue }
            extraItems.append(FileItem(source: .device(serial), name: name, path: path, isDirectory: false, size: size, modified: .distantPast))
        }
        if !extraItems.isEmpty {
            let folderName = RemotePath.name(eden.rel)
            out.append(Issue(id: "switch", icon: "gamecontroller", title: L("Update e DLC Switch da riunire"),
                             explanation: L("Il modo più pulito: tutti gli update e i DLC in una sola cartella, «\(folderName)» dentro la cartella Switch. ")
                                + L("Cocoon non li mostra più come giochi separati e a Eden basta conoscere quella. ")
                                + (eden.active ? L("Eden la legge già.") : L("Cartuccia la crea e alla fine ti spiega come farla leggere a Eden.")),
                             lines: LibraryHealth.switchExtrasByGame(extraItems.map(\.name)), count: extraItems.count,
                             actionTitle: L("Sposta in «\(folderName)»"), action: .moveToUpdates(extraItems), info: true))
        }

        // 8–10. Aggiunti (sola lettura): una sola chiamata al Thor per app, file e copertine ES-DE.
        step = L("Controllo emulatori e copertine…")
        let q = AndroidShell.quote(root)
        let dump = (try? await c.background { try $0.run("{ pm list packages; echo @@FILES; find \(q)/ -mindepth 2 -maxdepth 2 -type f \(AndroidShell.skipNewlines); echo @@ESDE; find /sdcard/ES-DE/downloaded_media/ -mindepth 3 -maxdepth 3 -type f \(AndroidShell.skipNewlines); } 2>/dev/null; true") }) ?? ""
        let parts = dump.components(separatedBy: "@@FILES")
        let installed = Set(parts[0].split(separator: "\n").map { $0.replacingOccurrences(of: "package:", with: "").trimmingCharacters(in: .whitespaces) })
        let rest = parts.count > 1 ? parts[1].components(separatedBy: "@@ESDE") : [""]
        let allFiles: [(folder: String, name: String)] = rest[0].split(separator: "\n").compactMap { line in
            let rel = String(line).replacingOccurrences(of: root + "/", with: "")
            let comps = rel.split(separator: "/", maxSplits: 1).map(String.init)
            return comps.count == 2 ? (comps[0], comps[1]) : nil
        }
        // 8. Console con giochi ma senza un emulatore installato che le apra
        let withGames = lib.folders.filter { $0.games > 0 }.map(\.name)
        let noEmu = EmulatorMap.missing(consolesWithGames: withGames, installed: installed)
        if !noEmu.isEmpty {
            out.append(Issue(id: "noemu", icon: "gamecontroller", title: L("Console senza emulatore"),
                             explanation: L("Sul Thor non c'è nessuna app nota che apra questi giochi: installa un emulatore (o, se ne usi uno che Cartuccia non conosce, ignora questa voce)."),
                             lines: noEmu.map { lib.folder(named: $0)?.displayName ?? $0 }, actionTitle: nil, action: nil))
        }
        // 9. File nella cartella sbagliata (giochi di un'altra console)
        let wrong = LibraryHealth.misplaced(allFiles, folders: folders)
        if !wrong.isEmpty {
            out.append(Issue(id: "wrongfolder", icon: "folder.badge.questionmark", title: L("File nella cartella sbagliata"),
                             explanation: L("Sono giochi di un'altra console: in questa cartella l'emulatore non li apre. Spostali nella cartella giusta."),
                             lines: wrong.map { L("\($0.name) — in «\($0.folder)», va in «\($0.belongs)»") }, actionTitle: nil, action: nil))
        }
        // 10. Giochi senza copertina in Cocoon (né sua né di ES-DE)
        if device.hasCocoon {
            let esde = Set((rest.count > 1 ? rest[1] : "").split(separator: "\n").compactMap { line -> String? in
                let comps = line.split(separator: "/")
                guard comps.count >= 3 else { return nil }
                let sys = comps[comps.count - 3], file = (String(comps[comps.count - 1]) as NSString).deletingPathExtension
                return "\(sys.lowercased())/\(file.lowercased())"
            })
            let art = GameArtStore.shared
            let bare = files.filter { GameNames.kind(of: $0.name) == .game }.filter { f in
                let base = (f.name as NSString).deletingPathExtension
                return art.cocoonImages(system: f.folder, romBase: base).isEmpty && !esde.contains("\(f.folder.lowercased())/\(base.lowercased())")
            }
            if !bare.isEmpty {
                out.append(Issue(id: "nocover", icon: "photo", title: L("Giochi senza copertina in Cocoon"),
                                 explanation: L("Né Cocoon né la cartella ES-DE hanno un'immagine per questi giochi: scegline una con «Immagini…» nel pannello del gioco."),
                                 lines: bare.map { "\($0.name) · \($0.folder)" }, actionTitle: nil, action: nil, info: true))
            }
        }

        issues = out

        // 7. RetroAchievements (solo con l'account collegato; console a cartuccia)
        await checkRetroAchievements(client: c, serial: serial, files: files)
        step = ""
    }

    private func checkRetroAchievements(client c: ADBClient, serial: String, files: [Duplicates.File]) async {
        let src = ArtSources.shared
        guard src.raConfigured else { raNote = L("Collega RetroAchievements (Impostazioni → Fonti e account) per sapere quali giochi hanno gli obiettivi."); return }
        raNote = nil
        let user = src.keys.raUser.trimmingCharacters(in: .whitespaces), key = src.keys.raKey.trimmingCharacters(in: .whitespaces)
        var unknown: [String] = []
        var checked = 0
        for (folder, group) in Dictionary(grouping: files.filter { GameNames.kind(of: $0.name) == .game }, by: \.folder) {
            guard let method = RetroAchievements.hashMethod(forFolder: folder),
                  let console = RetroAchievements.consoleIDs[ConsoleLibrary.systemID(folder)] else { continue }
            step = L("RetroAchievements: \(folder)…")
            // Impronte riconosciute da RA (una richiesta per console, poi in memoria).
            if raHashCache[console] == nil, let url = RetroAchievements.gameHashesURL(console: console, user: user, key: key),
               let (data, _) = try? await URLSession.shared.data(from: url) {
                raHashCache[console] = RetroAchievements.parseGameHashes(data)
            }
            guard let known = raHashCache[console] else { continue }
            // Impronte dei file calcolate sul Thor (niente download sul Mac). Gli archivi .zip/.7z non si possono controllare.
            let plain = group.filter { !["zip", "7z"].contains($0.ext) }
            guard !plain.isEmpty else { continue }
            let paths = plain.map(\.path)
            let scripts = RetroAchievements.hashScripts(method, paths: paths)
            for script in scripts {
                // gli indici sono quelli dell'elenco completo, anche con i comandi divisi in più invii
                guard let outText = try? await c.background({ try $0.run(script) }) else { continue }
                for (i, hash) in RetroAchievements.parseHashes(outText) where paths.indices.contains(i) && !hash.isEmpty {
                    checked += 1
                    if !known.contains(hash) {
                        unknown.append(L("\(Self.cleanTitle(RemotePath.name(paths[i]))) · \(folder)"))
                    }
                }
            }
        }
        if !unknown.isEmpty {
            issues.append(Issue(id: "ra", icon: "trophy", title: L("Senza obiettivi RetroAchievements"),
                                explanation: L("RetroAchievements non riconosce questi file, quindi gli obiettivi non si attivano. Succede per esempio con ROM modificate o tradotte. Sul sito di RetroAchievements, nella pagina del gioco, c'è l'elenco dei file supportati."),
                                lines: unknown.sorted(), actionTitle: nil, action: nil, info: true))
        } else if checked > 0 {
            raNote = L("RetroAchievements: tutti i \(checked) giochi controllati sono riconosciuti.")
        }
    }

    static func cleanTitle(_ name: String) -> String { (GameNames.cleanName(name) as NSString).deletingPathExtension }
}

struct HealthView: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject var health: HealthModel
    @EnvironmentObject var device: DeviceManager
    let close: () -> Void
    @State private var expanded: Set<String> = []
    @Environment(\.thorStyle) private var thorStyle
    @State private var confirmMove: ([FileItem], String)?
    @State private var newFolderItems: [FileItem]?
    @State private var newFolderName = "updates"
    @ObservedObject private var library = ConsoleLibrary.shared

    /// Sottocartelle della cartella ROM che non sono console (senza systeminfo.txt), es. «updates».
    var moveTargets: [String] {
        library.folders.filter { $0.extensions.isEmpty && $0.fullName.isEmpty }.map(\.name).sorted()
    }
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Salute della libreria").thorTitle(thorStyle)
                Spacer()
                if health.running {
                    ProgressView().controlSize(.small)
                    Text(health.step).font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Ricontrolla") { Task { await health.run(device: device) } }
                }
            }
            summary
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(health.issues) { issue in card(issue) }
                    if let n = health.raNote {
                        Label(n, systemImage: "trophy").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            if let message { Text(message).font(.callout).foregroundStyle(Color.cartuccia) }
            if !thorStyle { HStack { Spacer(); Button("Chiudi") { close() }.keyboardShortcut(.cancelAction) } }
        }
        .padding(20)
        .sectionFrame(thorStyle, width: 640, height: 600)
        .task { if health.lastRun == nil || health.issues.isEmpty { await health.run(device: device) } }
        .confirmationDialog("Spostare \(confirmMove?.0.count ?? 0) file in «\(confirmMove?.1 ?? "")»?", isPresented: Binding(
            get: { confirmMove != nil }, set: { if !$0 { confirmMove = nil } })) {
            Button("Sposta") { if let m = confirmMove { move(m.0, to: m.1) }; confirmMove = nil }
            Button("Annulla", role: .cancel) { confirmMove = nil }
        } message: {
            device.hasCocoon
                ? Text("Fallo solo se sono già installati in Eden: dopo lo spostamento Cocoon non li mostrerà più tra i giochi. I file restano sul Thor, nella cartella ROM → «\(confirmMove?.1 ?? "")».")
                : Text("Fallo solo se sono già installati in Eden. I file restano sul Thor, nella cartella ROM → «\(confirmMove?.1 ?? "")».")
        }
        .alert("Nuova cartella nella cartella ROM", isPresented: Binding(
            get: { newFolderItems != nil }, set: { if !$0 { newFolderItems = nil } })) {
            TextField("Nome", text: $newFolderName)
            Button("Continua") {
                let name = newFolderName.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
                if let items = newFolderItems, !name.isEmpty { confirmMove = (items, name) }
                newFolderItems = nil
            }
            Button("Annulla", role: .cancel) { newFolderItems = nil }
        }
    }

    @ViewBuilder var summary: some View {
        let problems = health.issues.filter { !$0.info }.count
        if health.running && health.issues.isEmpty {
            Text("Controllo la cartella ROM del Thor…").foregroundStyle(.secondary)
        } else if health.issues.isEmpty {
            Label("Tutto a posto: nessun problema trovato.", systemImage: "checkmark.seal.fill")
                .font(.headline).foregroundStyle(.green)
        } else {
            Label(problems == 0 ? "Nessun problema grave, solo qualche suggerimento."
                                : "\(problems) \(problems == 1 ? L("cosa da sistemare") : L("cose da sistemare"))",
                  systemImage: problems == 0 ? "checkmark.seal" : "stethoscope")
                .font(.headline).foregroundStyle(problems == 0 ? Color.green : Color.cartuccia)
        }
    }

    /// Colori dei tasti del logo per i tipi di problema.
    static func color(for id: String) -> Color {
        switch id {
        case "format", "empty", "wrongfolder", "noemu": return ThorHome.red
        case "m3u", "dups": return ThorHome.blue
        case "bios", "ra", "nocover": return ThorHome.yellow
        default: return ThorHome.green
        }
    }

    func card(_ i: HealthModel.Issue) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle().fill(Self.color(for: i.id))
                    Image(systemName: i.icon).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                }
                .frame(width: 30, height: 30)
                .opacity(i.info ? 0.85 : 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(i.title) (\(i.count ?? i.lines.count))").font(.headline)
                    Text(i.explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if case .moveToUpdates(let items)? = i.action {
                    // Cartelle della cartella ROM che non sono console (es. «updates»), più una nuova.
                    Menu("Sposta in") {
                        ForEach(moveTargets, id: \.self) { name in
                            Button(name) { confirmMove = (items, name) }
                        }
                        if !moveTargets.isEmpty { Divider() }
                        Button("Nuova cartella…") { newFolderItems = items; newFolderName = "updates" }
                    }
                    .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
                } else if let t = i.actionTitle, let a = i.action {
                    Button(t) { perform(a) }.controlSize(.small)
                }
            }
            DisclosureGroup(isExpanded: Binding(get: { expanded.contains(i.id) },
                                                set: { if $0 { expanded.insert(i.id) } else { expanded.remove(i.id) } })) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(i.lines.prefix(200).enumerated()), id: \.offset) { _, l in
                        Text(l).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text("Dettagli").font(.caption)
            }
            .padding(.leading, 36)
        }
        .padding(12)
        .thorCard(thorStyle, radius: thorStyle ? 16 : 10)
    }

    func perform(_ a: HealthModel.Action) {
        switch a {
        case .convertOnThor(let items):
            close()
            model.selection = Set(items.map(\.id))
            model.pendingThorConvert = items
        case .createPlaylists(let list):
            Task { await createPlaylists(list) }
        case .openBIOS:
            model.thorPanel = .bios
        case .openDuplicates:
            model.thorPanel = .duplicates
        case .moveToUpdates(let items):
            confirmMove = (items, "updates")
        case .reveal(let it):
            close(); model.navigate(to: it.parentPlace, select: it.id)
        }
    }

    func createPlaylists(_ list: [(folder: String, playlist: MultiDisc.Playlist)]) async {
        guard let serial = device.connectedDevice?.serial, let root = device.volumes.compactMap(\.romRoot).first else { return }
        var made = 0
        for (folder, p) in list {
            let dir = Place(source: .device(serial), path: RemotePath.join(root, folder))
            guard let all = try? await FileOps.run({ try FileOps.list(dir).map(\.name) }) else { continue }
            if (try? await FileOps.run({ try PlaylistWriter.write(p, in: dir, hideDiscs: false, allFiles: all) })) != nil { made += 1 }
        }
        message = L("Create \(made) playlist .m3u.")
        await health.run(device: device)
    }

    func move(_ items: [FileItem], to folder: String) {
        guard let serial = device.connectedDevice?.serial, let root = device.volumes.compactMap(\.romRoot).first else { return }
        let dest = Place(source: .device(serial), path: RemotePath.join(root, folder))
        Task {
            try? await FileOps.run { try FileOps.makeDirectory(dest) }
            model.transfer(items, to: dest, cut: true)
            message = L("Spostamento avviato: lo trovi nella coda dei trasferimenti.")
        }
    }
}
