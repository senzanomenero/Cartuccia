import Foundation
import SwiftUI
import AppKit
import ADBKit
import CartucciaCore

/// Pannello "Smistamento": file trascinati → console riconosciuta → cartella → trasferimento.
@MainActor
final class SortingModel: ObservableObject {
    enum ItemState: Equatable {
        case pending, converting, queued, done, skipped
        case failed(String)
    }

    struct Item: Identifiable {
        let id = UUID()
        var source: FileItem
        var detection: Detection
        var decision: SortDecision
        /// Cartella di destinazione scelta ("" = da assegnare).
        var folder: String
        var manual = false
        /// File che segue un altro (tracce di un .cue/.gdi, playlist .m3u).
        var linkedTo: UUID?
        var note: String
        /// Già presente nella destinazione con stesso nome e dimensione, o con un altro nome ma stesso contenuto.
        var present = false
        /// Nome del file già presente con lo stesso contenuto (ROM rinominata).
        var presentAs: String?
        /// File arrivati davvero nella destinazione dopo una conversione/estrazione (nome finale e dimensione).
        var delivered: [(name: String, size: Int64)] = []
        var state: ItemState = .pending
        /// Conversione applicabile e scelta dell'utente per questo file.
        var conversion: ConversionChoice?
        var convertOverride: Bool?
        /// Traccia assorbita dalla conversione del suo .cue/.gdi (non si trasferisce da sola).
        var absorbed = false
        var convertProgress: Double?

        /// Verrà convertito prima del trasferimento (solo file del Mac).
        var willConvert: Bool {
            guard let c = conversion else { return false }
            // I file già sul Thor: solo NSZ → NSP, eseguita sul Thor stesso.
            if source.source.isDevice && !(c.rule.id == "switch-nsz" && ThorConverter.isAvailable) { return false }
            return convertOverride ?? c.enabled
        }
        var convertsOnThor: Bool { willConvert && source.source.isDevice }
        /// Nome finale nella destinazione, se diverso da quello del file (per mostrarlo).
        var cleanTarget: String?
        /// Nome deciso per l'arrivo (vedi SortingModel.resolveNames).
        var resolved: String?
        /// Nome del file che arriverà nella destinazione (dopo la conversione).
        var outputName: String {
            guard willConvert, let r = conversion?.rule, !r.output.isEmpty else { return name }
            return ConversionPlanner.outputName(for: name, rule: r)
        }

        var name: String { source.name }
        var ext: String { source.fileExtension }

        enum Status { case certain, check, unknown, present }
        var status: Status {
            if present { return .present }
            if folder.isEmpty { return .unknown }
            if manual || linkedTo != nil || decision.isCertain { return .certain }
            return .check
        }
    }

    /// Dove vanno i file.
    enum Destination: Equatable {
        case thor(root: String)
        case local(URL)

        var label: String {
            switch self {
            case .thor(let r): return L("Thor · \(RemotePath.friendly(r))")
            case .local(let u): return L("Mac · \(u.path)")
            }
        }
    }

    @Published private(set) var items: [Item] = []
    @Published var selection = Set<UUID>()
    @Published private(set) var analyzing = 0
    @Published var skipExisting = UserDefaults.standard.object(forKey: "sortSkipExisting") as? Bool ?? true {
        didSet { UserDefaults.standard.set(skipExisting, forKey: "sortSkipExisting") }
    }
    @Published var destination: Destination?
    /// I giochi che arrivano dal Mac prendono il nome pulito (i file già sul Thor non si rinominano mai).
    @Published var cleanNames = UserDefaults.standard.object(forKey: "sortCleanNames") as? Bool ?? true {
        didSet { UserDefaults.standard.set(cleanNames, forKey: "sortCleanNames"); scheduleCheck() }
    }
    /// Crea le playlist .m3u per i giochi a più dischi appena trasferiti.
    @Published var autoPlaylists = UserDefaults.standard.object(forKey: "sortAutoM3U") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoPlaylists, forKey: "sortAutoM3U") }
    }
    @Published private(set) var localFolders: [DestinationFolder] = []
    @Published var report: String?
    /// Giochi arrivati con l'ultimo Smistamento (pulsante «Vedi i giochi appena caricati»).
    @Published var lastUploadCount = 0
    /// Invito Ko-fi discreto in fondo al pannello dopo un trasferimento riuscito. «Non mostrare più» vale
    /// solo fino alla chiusura dell'app: `Support.hiddenThisSession`, mai salvato.
    @Published var showSupport = false
    @Published var confirmTransfer = false

    let device: DeviceManager
    let queue: TransferQueue
    weak var explorer: ExplorerModel?
    private(set) var memory = SortMemory.load()
    private var rules = RulesStore.load()
    /// File di una cartella di destinazione (nome → dimensione): i nomi si confrontano senza maiuscole, come fa il Thor.
    struct Listing {
        private(set) var sizes: [String: Int64] = [:]
        private var real: [String: String] = [:]
        init(_ items: [FileItem] = []) {
            for f in items { sizes[f.name] = f.size; real[NameKey.fold(f.name)] = f.name }
        }
        func name(_ n: String) -> String? { real[NameKey.fold(n)] }
        subscript(_ n: String) -> Int64? { name(n).flatMap { sizes[$0] } }
    }
    private var presenceCache: [String: Listing] = [:]   // cartella → contenuto
    /// Cartelle che non si sono lasciate leggere: finché non si leggono non si trasferisce nulla lì.
    @Published private(set) var unreadableFolders = Set<String>()
    /// Controlli di ciò che c'è già (in corso o richiesti): finché non finiscono «Trasferisci» è spento.
    @Published private(set) var checks = 0
    /// NSZ già sul Thor: dopo la conversione si eliminano SOLO se l'utente lo sceglie (mai ricordato).
    @Published var deleteThorNSZ = false
    private var hashCache: [String: String] = [:]
    /// File di gioco dentro ogni archivio (percorso nell'archivio e dimensione).
    private var archiveGames: [String: [(name: String, size: Int64?)]] = [:]

    init(device: DeviceManager, queue: TransferQueue) {
        self.device = device
        self.queue = queue
    }

    // MARK: destinazione

    var serial: String? {
        if case .connected(let d) = device.status { return d.serial }
        return nil
    }

    /// La destinazione predefinita è la cartella ROM del Thor.
    func ensureDestination() {
        if destination == nil, let root = device.volumes.compactMap(\.romRoot).first {
            destination = .thor(root: root)
            refreshDecisions()
            #if DEBUG   // `-sortAdd <cartella>` all'avvio: precarica il pannello
            if let p = UserDefaults.standard.string(forKey: "sortAdd"), let it = ExplorerModel.localItem(URL(fileURLWithPath: p)) {
                add([it])
            }
            #endif
        }
    }

    var destinationRoot: Place? {
        switch destination {
        case .thor(let root)?: return serial.map { Place(source: .device($0), path: root) }
        case .local(let u)?: return Place(source: .local, path: u.path)
        case nil: return nil
        }
    }

    var destinationFolders: [DestinationFolder] {
        switch destination {
        case .thor?:
            return ConsoleLibrary.shared.folders.map {
                DestinationFolder(name: $0.name, fullName: $0.fullName, extensions: $0.extensions, system: $0.systemID)
            }
        case .local?: return localFolders
        case nil: return []
        }
    }

    var engine: SortEngine { SortEngine(rules: rules, folders: destinationFolders, memory: memory) }

    func chooseLocalDestination() {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.prompt = L("Usa questa cartella")
        p.message = L("Scegli la cartella ROM di destinazione (per esempio la microSD del Thor nel lettore del Mac)")
        guard p.runModal() == .OK, let u = p.url else { return }
        destination = .local(u)
        let subs = (try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: [.isDirectoryKey],
                                                                  options: [.skipsHiddenFiles])) ?? []
        localFolders = subs.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map { sub in
                // Se la cartella ha un systeminfo.txt di ES-DE, ne leggiamo nome ed estensioni.
                let info = (try? String(contentsOf: sub.appendingPathComponent("systeminfo.txt"), encoding: .utf8))?
                    .components(separatedBy: .newlines) ?? []
                let full = info.count > 4 ? info[4] : ""
                let exts = info.count > 7 ? info[7].split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) } : []
                return DestinationFolder(name: sub.lastPathComponent, fullName: full, extensions: exts)
            }
        presenceCache = [:]
        refreshDecisions()
    }

    // MARK: aggiunta

    func add(_ drops: [DropItem]) {
        var fileItems: [FileItem] = []
        for d in drops {
            if let ids = d.internalID {
                fileItems += ids.split(separator: "\n").compactMap { explorer?.dragRegistry[String($0)] }
            } else if let u = d.url, u.isFileURL, let it = ExplorerModel.localItem(u) { fileItems.append(it) }
        }
        add(fileItems)
    }

    func add(_ sources: [FileItem]) {
        guard !sources.isEmpty else { return }
        // Clic della cartuccia quando le ROM entrano nello Smistamento (app e barra dei menu)
        SplashSound.play("sort-click", volume: 1.0, setting: "toolSounds")
        ensureDestination()
        analyzing += 1
        let rules = self.rules
        let already = Set(items.map(\.source.id))
        Task {
            defer { analyzing -= 1 }
            // Espansione delle cartelle e riconoscimento, in background.
            let found: [(FileItem, Detection)] = (try? await FileOps.run {
                let det = Detector(rules: rules)
                var out: [(FileItem, Detection)] = []
                for s in sources {
                    for f in try Self.expand(s) where !already.contains(f.id) {
                        if let u = f.localURL { out.append((f, det.detect(u, size: f.size))) }
                        else {
                            let c = det.candidates(forExtension: f.fileExtension)
                            out.append((f, Detection(candidates: c, note: c.isEmpty ? "" : L("dall'estensione"))))
                        }
                    }
                }
                return out
            }) ?? []
            let engine = self.engine
            for (f, d) in found where !items.contains(where: { $0.source.id == f.id }) {
                let dec = engine.decide(detection: d, fileExtension: f.fileExtension,
                                        sourceFolderPath: RemotePath.parent(f.path))
                items.append(Item(source: f, detection: d, decision: dec, folder: switchExtraFolder(dec.folder, file: f.name), note: d.note))
            }
            link()
            computeConversions()
            await checkPresence()
        }
    }

    /// File e cartelle trascinati → elenco dei file da smistare (ignorati documenti, immagini, salvataggi).
    nonisolated static func expand(_ item: FileItem) throws -> [FileItem] {
        if item.source == .local {
            if !item.isDirectory { return Detector.isCandidate(URL(fileURLWithPath: item.path)) ? [item] : [] }
            return Detector.expand([URL(fileURLWithPath: item.path)]).compactMap { lf in
                FileItem(source: .local, name: lf.url.lastPathComponent, path: lf.url.path, isDirectory: false,
                         size: lf.size, modified: .now)
            }
        }
        if !item.isDirectory { return Detector.isCandidate(URL(fileURLWithPath: item.path)) ? [item] : [] }
        let all = try FileOps.search(item.place, query: "", limit: 20000, isCancelled: { false })
        return all.filter { !$0.isDirectory && Detector.isCandidate(URL(fileURLWithPath: $0.path)) }
    }

    /// Le tracce di .cue / .gdi e le playlist .m3u seguono il loro gioco.
    private func link() {
        var index: [String: Int] = [:]
        for (i, it) in items.enumerated() { index[it.source.path.lowercased()] = i }
        func find(_ base: FileItem, _ name: String) -> Int? {
            index[RemotePath.join(RemotePath.parent(base.path), name).lowercased()]
        }
        for i in items.indices {
            let it = items[i]
            guard let u = it.source.localURL else { continue }
            let refs: [String]
            switch it.ext {
            case "cue": refs = Detector.cueFiles(u)
            case "gdi": refs = Detector.gdiFiles(u)
            default: continue
            }
            for r in refs {
                guard let j = find(it.source, r), j != i else { continue }
                items[j].linkedTo = it.id
                items[j].folder = it.folder
                items[j].detection = it.detection
                items[j].note = L("traccia di \(it.name)")
            }
        }
        for i in items.indices where items[i].ext == "m3u" && items[i].folder.isEmpty {
            guard let u = items[i].source.localURL else { continue }
            for r in Detector.m3uFiles(u) {
                if let j = find(items[i].source, r), !items[j].folder.isEmpty {
                    items[i].folder = items[j].folder
                    items[i].linkedTo = items[j].id
                    items[i].note = L("playlist di \(items[j].name)")
                    break
                }
            }
        }
    }

    /// Ricalcola le destinazioni (non quelle scelte a mano), per esempio dopo un cambio di destinazione.
    func refreshDecisions() {
        let engine = self.engine
        for i in items.indices where !items[i].manual && items[i].linkedTo == nil && items[i].state == .pending {
            let dec = engine.decide(detection: items[i].detection, fileExtension: items[i].ext,
                                    sourceFolderPath: RemotePath.parent(items[i].source.path))
            items[i].decision = dec
            items[i].folder = dec.folder
        }
        link()
        computeConversions()
        presenceCache = [:]
        scheduleCheck()
    }

    /// Cartelle e formati in cui il nome del file conta per l'emulatore: mai toccato.
    private static let fixedNameFolders: Set<String> = ["arcade", "mame", "fbneo", "fba", "neogeo", "cps1", "cps2", "cps3", "naomi", "atomiswave",
                                                        "scummvm", "dos", "pc", "ports", "easyrpg", "daphne", "model2", "model3", "steam"]
    private static let fixedNameTypes: Set<String> = ["cue", "gdi", "m3u", "bin", "toc", "ccd", "sub", "img", "mds", "zip", "7z", "rar", "scummvm", "svm", "conf", "bat", "exe", "sh", "lnk"]

    /// Nome e dimensione con cui il file arriva prima della pulizia (per un archivio con un solo gioco: quello dentro).
    private func arriving(_ it: Item) -> (name: String, size: Int64?) {
        guard it.willConvert else { return (it.name, it.source.size) }
        if it.conversion?.rule.output.isEmpty == true {
            if let g = it.source.localURL.flatMap({ archiveGames[$0.path] }), g.count == 1 { return ((g[0].name as NSString).lastPathComponent, g[0].size) }
            return (it.name, nil)
        }
        return (it.outputName, nil)
    }

    /// Mai per i file del Thor (Cocoon li conosce per nome) né per i file legati da .cue/.gdi/.m3u.
    private func mayRename(_ it: Item, arriving name: String, playlists: Set<String>) -> Bool {
        cleanNames && !playlists.contains(it.name.lowercased()) && it.source.source == .local && it.linkedTo == nil
            && !items.contains(where: { $0.linkedTo == it.id })
            && !Self.fixedNameTypes.contains((name as NSString).pathExtension.lowercased())
            && !Self.fixedNameFolders.contains((it.folder.split(separator: "/").first.map(String.init) ?? it.folder).lowercased())
    }

    /// Nome definitivo nella destinazione (deciso in `resolveNames`).
    func targetName(_ it: Item) -> String { it.resolved ?? arriving(it).name }

    /// Nomi di tutto il gruppo insieme: puliti, mai due uguali, mai al posto di un altro file già nella cartella.
    private func resolveNames(root: Place) async {
        // Una playlist che arriva insieme ai dischi li chiama per nome: quei dischi non cambiano nome.
        let playlists = Set(items.filter { $0.ext == "m3u" }.compactMap(\.source.localURL).flatMap(Detector.m3uFiles)
            .map { ($0 as NSString).lastPathComponent.lowercased() })
        for folder in Set(items.filter { $0.state == .pending && !$0.folder.isEmpty }.map(\.folder)) {
            let ids = items.filter { $0.folder == folder && $0.state == .pending && !($0.source.source.isDevice && !$0.willConvert) && !$0.absorbed }.map(\.id)
            var entries: [NamePlan.Entry] = [], official: [String]?
            for id in ids {
                guard let it = item(id) else { entries.append(.init(original: "", size: nil, clean: nil)); continue }
                let a = arriving(it)
                var clean = mayRename(it, arriving: a.name, playlists: playlists) ? CleanName(a.name) : nil
                // Nome ricostruito: si scrive come nell'elenco ufficiale, se c'è lo stesso titolo.
                if clean?.rebuilt == true {
                    if official == nil {
                        let system = folder.split(separator: "/").first.map(String.init) ?? folder
                        let lb = await ArtSources.shared.launchBoxGames(system: system).map(\.name)
                        official = await GameArtStore.shared.onlineNames(system: system) + lb
                    }
                    clean = clean?.spelled(with: official ?? [])
                }
                entries.append(.init(original: a.name, size: a.size, clean: clean))
            }
            // Stesso nome pulito e stessa dimensione di un file già lì: è lo stesso gioco solo se lo è il contenuto
            // (le ROM di una console hanno spesso tutte la stessa dimensione).
            var existing = presenceCache[folder]?.sizes ?? [:]
            let lower = Dictionary(existing.map { ($0.key.lowercased(), $0.key) }, uniquingKeysWith: { a, _ in a })
            for (n, id) in ids.enumerated() {
                let e = entries[n]
                for c in [e.clean?.fileName, e.clean?.detailedFileName].compactMap({ $0 }) where c != e.original {
                    guard let real = lower[c.lowercased()], let size = existing[real], size == e.size, let it = item(id) else { continue }
                    let f = FileItem(source: root.source, name: real, path: RemotePath.join(RemotePath.join(root.path, folder), real),
                                     isDirectory: false, size: size, modified: .distantPast)
                    let mine = await arrivingHash(it, size: size), theirs = await contentHash(f)
                    if mine == nil || mine != theirs { existing[real] = -1 }
                }
            }
            let names = NamePlan.assign(entries, existing: existing)
            for (n, id) in ids.enumerated() {
                if let i = items.firstIndex(where: { $0.id == id }) { items[i].resolved = names[n] }
            }
        }
    }

    private func arrivingHash(_ it: Item, size: Int64) async -> String? {
        guard it.willConvert else { return await contentHash(it.source) }
        guard it.conversion?.rule.output.isEmpty == true, let u = it.source.localURL, let g = archiveGames[u.path], g.count == 1 else { return nil }
        let entry = g[0].name
        return await Task.detached(priority: .utility) { Detector.archiveSHA1(u, entry: entry, size: size) }.value
    }

    /// Chiede un controllo: da subito «Trasferisci» aspetta che finisca.
    func scheduleCheck() {
        checks += 1
        Task {
            await checkPresence()
            checks -= 1
        }
    }

    /// Dopo un errore di lettura: si riprova.
    func retryCheck() {
        for f in unreadableFolders { presenceCache[f] = nil }
        unreadableFolders = []
        scheduleCheck()
    }

    /// Segna i file già presenti nella destinazione (stesso nome e stessa dimensione).
    func checkPresence() async {
        checks += 1
        defer { checks -= 1 }
        guard let root = destinationRoot else { return }
        await refreshFree()
        let folders = Set(items.map(\.folder).filter { !$0.isEmpty })
        for folder in folders where presenceCache[folder] == nil {
            let place = Place(source: root.source, path: RemotePath.join(root.path, folder))
            // Un errore NON vale come cartella vuota: lì non si trasferisce finché non si legge. (Una cartella che non c'è
            // ancora è vuota davvero.)
            do {
                let list = try await FileOps.run { try place.source.isDevice || FileOps.exists(place) ? FileOps.list(place) : [] }
                presenceCache[folder] = Listing(list)
                unreadableFolders.remove(folder)
            } catch { unreadableFolders.insert(folder) }
        }
        for it in items where it.willConvert && it.conversion?.rule.output.isEmpty == true {
            guard let u = it.source.localURL, archiveGames[u.path] == nil else { continue }
            archiveGames[u.path] = await Task.detached(priority: .utility) {
                (Detector.archiveFiles(u) ?? (Detector.archiveEntries(u) ?? []).map { ($0, nil) })
                    .filter { !Detector.ignoredExtensions.contains(($0.name as NSString).pathExtension.lowercased()) }
            }.value
        }
        await resolveNames(root: root)
        for i in items.indices {
            let it = items[i]
            let target = targetName(it)
            items[i].cleanTarget = target == it.name ? nil : target
            let listing = presenceCache[it.folder] ?? Listing()
            if it.willConvert, it.conversion?.rule.output.isEmpty == true, let u = it.source.localURL {
                // Archivio da estrarre: già presente se tutti i file di gioco dentro ci sono già (nome originale o scelto).
                let inner = (archiveGames[u.path] ?? []).map { (($0.name as NSString).lastPathComponent, $0.size) }
                func there(_ n: String, _ size: Int64?) -> Bool { listing[n].map { size == nil || $0 == size } ?? false }
                items[i].present = !it.folder.isEmpty && !inner.isEmpty
                    && (inner.count == 1 ? there(target, inner[0].1) || there(inner[0].0, inner[0].1)
                                         : inner.allSatisfy { there($0.0, $0.1) })
            } else if it.willConvert {
                items[i].present = !it.folder.isEmpty && (listing[target] != nil || listing[it.outputName] != nil)
            } else {
                // Già presente col nome pulito o con quello originale (stessa dimensione).
                items[i].present = !it.folder.isEmpty && (listing[target] == it.source.size || listing[it.name] == it.source.size)
                if items[i].present { items[i].presentAs = nil }
            }
        }
        // Stesso nome e stessa dimensione non bastano: una hack applicata senza rinominare il file ha l'uno e l'altra uguali
        // all'originale. Fino a 1 GB si confronta il contenuto (oltre, la lettura durerebbe minuti).
        for id in items.filter({ $0.present && $0.state == .pending && !$0.willConvert && $0.source.source == .local
            && $0.source.size > 0 && $0.source.size <= 1 << 30 }).map(\.id) {
            guard let it = item(id) else { continue }
            let listing = presenceCache[it.folder] ?? Listing()
            guard let mine = await contentHash(it.source) else { continue }
            var same = false, read = false
            for name in Set([targetName(it), it.name].compactMap(listing.name)) where listing[name] == it.source.size {
                let f = FileItem(source: root.source, name: name, path: RemotePath.join(RemotePath.join(root.path, it.folder), name),
                                 isDirectory: false, size: it.source.size, modified: .distantPast)
                guard let theirs = await contentHash(f) else { continue }
                read = true
                if theirs == mine { same = true; break }
            }
            if read, !same, let i = items.firstIndex(where: { $0.id == id }) { items[i].present = false }
        }
        // Stesso contenuto con un altro nome (ROM rinominata): solo per i file con la stessa dimensione esatta di uno già
        // presente si confronta lo SHA‑1 (sul Thor con sha1sum). Le dimensioni identiche sono rare: costa poco.
        for id in items.filter({ !$0.present && !$0.willConvert && !$0.folder.isEmpty && $0.source.size > 0 }).map(\.id) {
            guard let it = items.first(where: { $0.id == id }) else { continue }
            let same = (presenceCache[it.folder]?.sizes ?? [:]).filter { $0.value == it.source.size }.map(\.key).sorted()
            guard !same.isEmpty, let mine = await contentHash(it.source) else { continue }
            let dir = RemotePath.join(root.path, it.folder)
            for name in same {
                let f = FileItem(source: root.source, name: name, path: RemotePath.join(dir, name), isDirectory: false,
                                 size: it.source.size, modified: .distantPast)
                if await contentHash(f) == mine, let i = items.firstIndex(where: { $0.id == id }) {
                    items[i].present = true
                    items[i].presentAs = name
                    break
                }
            }
        }
    }

    /// SHA‑1 con memoria (percorso + dimensione): ogni file si legge una volta sola.
    private func contentHash(_ f: FileItem) async -> String? {
        let key = "\(f.source)|\(f.path)|\(f.size)"
        if let h = hashCache[key] { return h }
        let h = try? await FileOps.run { try FileOps.sha1(f) }
        if let h { hashCache[key] = h }
        return h
    }

    // MARK: correzione

    /// Assegna una cartella agli elementi (e ai loro file collegati), con eventuale memoria della scelta.
    func assign(_ folder: String, to ids: Set<UUID>, rememberExtension: Bool = false, rememberSource: Bool = false) {
        var touched = Set<UUID>()
        for i in items.indices where ids.contains(items[i].id) || (items[i].linkedTo.map(ids.contains) ?? false) {
            items[i].folder = folder
            items[i].manual = true
            if items[i].state != .done { items[i].state = .pending }
            touched.insert(items[i].id)
        }
        if rememberExtension || rememberSource {
            for it in items where ids.contains(it.id) {
                if rememberExtension && !it.ext.isEmpty { memory.byExtension[it.ext] = folder }
                if rememberSource { memory.bySourceFolder[RemotePath.parent(it.source.path)] = folder }
            }
            memory.save()
        }
        computeConversions()
        scheduleCheck()
    }

    func forgetMemory() {
        memory = SortMemory()
        memory.save()
        refreshDecisions()
    }

    func remove(_ ids: Set<UUID>) {
        items.removeAll { ids.contains($0.id) || ($0.linkedTo.map(ids.contains) ?? false) }
        selection.subtract(ids)
    }

    func clear() {
        items.removeAll { $0.state != .queued }
        selection = []
        report = nil
        showSupport = false
    }

    // MARK: gruppi e riepilogo

    struct Group: Identifiable {
        var folder: String
        var items: [Item]
        var id: String { folder.isEmpty ? "\u{0}" : folder }
    }

    /// Prima i file da assegnare, poi una sezione per cartella.
    var groups: [Group] {
        var dict: [String: [Item]] = [:]
        for it in items { dict[it.folder, default: []].append(it) }
        return dict.map { Group(folder: $0.key, items: $0.value.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) }
            .sorted { a, b in
                if a.folder.isEmpty != b.folder.isEmpty { return a.folder.isEmpty }
                return displayName(a.folder).localizedStandardCompare(displayName(b.folder)) == .orderedAscending
            }
    }

    /// Update e DLC della Switch: non tra i giochi (Cocoon li mostrerebbe come giochi separati) ma nella
    /// cartella di update e DLC che Eden legge (`EdenContent`); solo verso il Thor.
    func switchExtraFolder(_ folder: String, file: String) -> String {
        guard folder.lowercased() == "switch", GameNames.kind(of: file) != .game,
              case .thor(let root)? = destination else { return folder }
        return EdenContent.shared.target(romRoot: root, switchFolder: folder).rel
    }

    func displayName(_ folder: String) -> String {
        if folder.isEmpty { return L("Da assegnare") }
        // sottocartella (es. «switch/99 DLCs»): nome della console + nome della sottocartella
        if folder.contains("/"), let top = folder.split(separator: "/").first {
            return displayName(String(top)) + " · " + folder.split(separator: "/").dropFirst().joined(separator: "/")
        }
        if let f = destinationFolders.first(where: { $0.name.lowercased() == folder.lowercased() }), !f.fullName.isEmpty {
            return f.fullName
        }
        if let s = rules.systems.first(where: { $0.id.lowercased() == folder.lowercased() }) { return s.name }
        return folder
    }

    func isNewFolder(_ folder: String) -> Bool {
        let top = folder.split(separator: "/").first.map(String.init) ?? folder
        return !folder.isEmpty && !destinationFolders.contains { $0.name.lowercased() == top.lowercased() }
    }

    struct Summary {
        var files = 0, bytes: Int64 = 0, skipped = 0, unassigned = 0
        var newFolders: [String] = []
        /// Stesso nome ma contenuto diverso: verranno sostituiti (anche ciò che esce da archivi e conversioni).
        var overwrites: [String] = []
        /// NSZ già sul Thor da convertire lì.
        var thorConversions = 0
        var conversions = 0
        var missingTools: [ConversionTool] = []
        var needsKeys = false
        var tempSpace: Int64 = 0
        /// Byte che arrivano nella destinazione (circa: le conversioni si stimano), meno i file sostituiti.
        var needed: Int64 = 0
        /// Parte sicura (senza conversioni né archivi da estrarre): se già questa non c'entra, il trasferimento non parte.
        var neededSure: Int64 = 0
        var estimated = false
    }

    /// Spazio libero nella destinazione (letto con la presenza dei file; nil = non ancora letto).
    @Published private(set) var destinationFree: Int64?

    /// Spazio: `fits` = c'entra col margine; `sureFails` = non c'entra nemmeno la parte certa.
    struct SpaceCheck { var free: Int64; var after: Int64; var fits: Bool; var sureFails: Bool }
    var spaceCheck: SpaceCheck? {
        guard let free = destinationFree else { return nil }
        let s = summary
        guard s.needed > 0 else { return nil }
        let m = TransferQueue.spaceMargin
        return SpaceCheck(free: free, after: free - s.needed, fits: s.needed + m <= free, sureFails: s.neededSure + m > free)
    }

    var toTransfer: [Item] {
        items.filter { it in
            guard it.state == .pending || isFailed(it.state), !it.folder.isEmpty, !it.absorbed else { return false }
            return !(skipExisting && it.present)
        }
    }

    var summary: Summary {
        var s = Summary()
        let list = toTransfer
        s.files = list.count
        s.bytes = list.reduce(0) { $0 + $1.source.size }
        s.skipped = items.filter { $0.state == .pending && $0.present && skipExisting }.count
        s.unassigned = items.filter { $0.folder.isEmpty && $0.state == .pending }.count
        s.newFolders = Array(Set(list.map(\.folder).filter(isNewFolder))).sorted()
        s.overwrites = list.flatMap { conflicts($0) }
        s.thorConversions = list.filter(\.convertsOnThor).count
        let conv = list.filter(\.willConvert)
        s.conversions = conv.count
        let center = ConversionCenter.shared
        var seen = Set<String>()
        for it in conv where !it.convertsOnThor {
            guard let r = it.conversion?.rule else { continue }
            if let t = center.missingTool(for: r), seen.insert(t.name).inserted { s.missingTools.append(t) }
            if r.needsKeys && center.keysPath == nil { s.needsKeys = true }
            s.tempSpace += Int64(Double(it.source.size + absorbedSize(of: it)) * r.sizeFactor)
        }
        // Spazio nella destinazione (stessa regola della coda: spostamenti sulla stessa memoria = zero).
        let dest = destinationRoot?.source
        for it in list {
            let size = it.source.size + absorbedSize(of: it)
            if it.convertsOnThor { s.needed += Int64(Double(size) * 1.6); s.estimated = true; continue }
            if it.source.source == dest { continue }
            if it.willConvert, let r = it.conversion?.rule {
                s.needed += Int64(Double(size) * r.sizeFactor); s.estimated = true
            } else {
                // anche chi sostituisce occupa tutto: il vecchio file resta finché il nuovo non è arrivato intero
                s.needed += size; s.neededSure += size
            }
        }
        return s
    }

    func refreshFree() async {
        guard let root = destinationRoot else { destinationFree = nil; return }
        destinationFree = await TransferQueue.freeSpace(root)
    }

    private func isFailed(_ s: ItemState) -> Bool { if case .failed = s { return true } else { return false } }

    /// Il controllo di ciò che c'è già è finito e vale per tutto quello che si trasferisce.
    var presenceReady: Bool {
        checks == 0 && analyzing == 0 && toTransfer.allSatisfy { presenceCache[$0.folder] != nil && !unreadableFolders.contains($0.folder) }
    }
    var canTransfer: Bool { destinationRoot != nil && !toTransfer.isEmpty && presenceReady && spaceCheck?.sureFails != true }

    /// Nomi con cui il file arriverà davvero nella destinazione (un archivio può contenerne più d'uno).
    func arrivals(_ it: Item) -> [String] {
        if it.convertsOnThor { return [] }                          // ThorConverter non scrive mai sopra un altro file
        guard it.willConvert else { return [it.source.source == .local ? targetName(it) : it.name] }
        var names = Set(it.delivered.map(\.name))                   // già convertito una volta: i nomi veri
        if it.conversion?.rule.output.isEmpty == true {
            let inner = (it.source.localURL.flatMap { archiveGames[$0.path] } ?? []).map { ($0.name as NSString).lastPathComponent }
            if inner.count == 1 {
                let t = targetName(it)
                names.insert((t as NSString).pathExtension.lowercased() == (inner[0] as NSString).pathExtension.lowercased() ? t : inner[0])
            } else { names.formUnion(inner) }
        } else { names.insert(targetName(it)) }
        return names.sorted()
    }

    /// Nomi dei file già nella destinazione che questo elemento sostituirebbe.
    func conflicts(_ it: Item) -> [String] {
        guard let root = destinationRoot, let listing = presenceCache[it.folder] else { return [] }
        let dir = Place(source: root.source, path: RemotePath.join(root.path, it.folder))
        if !it.willConvert, TransferPlanner.alreadyIn(dir, it.source) { return [] }      // è già lui
        return arrivals(it).compactMap { listing.name($0) }
    }

    /// I soli file che si possono sostituire: quelli che il riepilogo mostra.
    private func approved(_ list: [Item], root: Place) -> Set<String> {
        Set(list.flatMap { it in
            conflicts(it).map { TransferPlanner.key(Place(source: root.source, path: RemotePath.join(RemotePath.join(root.path, it.folder), $0))) }
        })
    }

    /// Sistema esistente per la scelta dalla griglia: console del Thor + console delle regole senza cartella.
    var pickerChoices: [(folder: String, name: String, exists: Bool)] {
        let existing = destinationFolders.filter { !$0.fullName.isEmpty }
            .map { (folder: $0.name, name: $0.fullName, exists: true) }
        let names = Set(destinationFolders.map { $0.name.lowercased() })
        let engine = self.engine
        let missing = rules.systems.compactMap { s -> (folder: String, name: String, exists: Bool)? in
            let f = engine.folder(forSystem: s.id)
            return names.contains(f.lowercased()) ? nil : (folder: f, name: s.name, exists: false)
        }
        return (existing + missing).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: conversioni

    /// Decide per ogni file se va convertito (regole + formati supportati dalla cartella di destinazione).
    func computeConversions() {
        let center = ConversionCenter.shared
        let folders = destinationFolders
        for i in items.indices {
            let it = items[i]
            guard !it.folder.isEmpty, it.state == .pending || isFailed(it.state) else {
                if it.folder.isEmpty { items[i].conversion = nil }
                continue
            }
            let supported = folders.first { $0.name.lowercased() == it.folder.lowercased() }?.extensions ?? []
            items[i].conversion = ConversionPlanner.choice(for: it.ext, folder: it.folder, supported: supported,
                                                           config: center.config, settings: center.settings)
        }
        // Le tracce di un .cue/.gdi che diventa CHD viaggiano dentro il CHD.
        let converting = Set(items.filter { $0.willConvert && ["cue", "gdi", "toc"].contains($0.ext) }.map(\.id))
        for i in items.indices {
            items[i].absorbed = items[i].linkedTo.map(converting.contains) ?? false
        }
    }

    func setConversion(_ on: Bool, for ids: Set<UUID>) {
        for i in items.indices where ids.contains(items[i].id) && items[i].conversion != nil {
            items[i].convertOverride = on
        }
        computeConversions()
        scheduleCheck()
    }

    private func absorbedSize(of it: Item) -> Int64 {
        items.filter { $0.linkedTo == it.id && $0.absorbed }.reduce(0) { $0 + $1.source.size }
    }

    private var progressBoxes: [UUID: ConversionProgress] = [:]

    var convertingCount: Int { items.filter { $0.state == .converting }.count }

    func cancelConversions() {
        for p in progressBoxes.values { p.cancel() }
    }

    // MARK: trasferimento

    /// Converte (se serve) e crea i lavori nella coda dei trasferimenti, poi prepara il report.
    func transfer() {
        guard let root = destinationRoot, canTransfer else { return }
        lastUploadCount = 0
        showSupport = false
        let list = toTransfer
        let skippedPresent = items.filter { $0.state == .pending && $0.present && skipExisting }
        for it in skippedPresent { setState(it.id, .skipped) }
        report = nil
        let ok = approved(list, root: root)
        Task { await runTransfer(list, root: root, approved: ok) }
        // update/DLC Switch verso una cartella che Eden ancora non conosce: guida, una volta per cartella
        if case .device = root.source, EdenContent.shared.hasEden {
            let eden = EdenContent.shared.target(romRoot: root.path)
            let key = "edenGuide-" + eden.rel
            if !eden.active, list.contains(where: { $0.folder == eden.rel }), !UserDefaults.standard.bool(forKey: key) {
                UserDefaults.standard.set(true, forKey: key)
                EdenContent.showSetupGuide(folder: RemotePath.join(root.path, eden.rel),
                                           oldDirs: EdenContent.shared.otherContentDirs(romRoot: root.path))
            }
        }
    }

    private func runTransfer(_ list: [Item], root: Place, approved: Set<String>) async {
        var jobs: [(TransferJob, [UUID])] = []
        var workdirs: [UUID: URL] = [:]   // job.id → cartella temporanea

        // 1. File senza conversione: un lavoro per cartella e per tipo di sorgente.
        let direct = list.filter { !$0.willConvert }
        for (folder, group) in Dictionary(grouping: direct, by: \.folder).sorted(by: { $0.key < $1.key }) {
            let dest = Place(source: root.source, path: RemotePath.join(root.path, folder))
            for fromDevice in Set(group.map { $0.source.source.isDevice }) {
                let part = group.filter { $0.source.source.isDevice == fromDevice }
                var sources = part.map(\.source)
                // Le playlist .m3u dei dischi convertiti vanno riscritte con i nuovi nomi.
                sources = sources.map { rewrittenPlaylist($0) ?? $0 }
                let job = TransferJob(kind: kind(fromDevice: fromDevice, toDevice: root.source.isDevice),
                                      title: L("Smistamento → \(displayName(folder)) (\(part.count) file)"),
                                      sources: sources, destination: dest, policy: .replace)
                job.approvedReplacements = approved
                for it in part where it.source.source == .local {
                    let t = targetName(it)
                    if t != it.name { job.renameMap[it.source.path] = t }
                }
                for id in part.map(\.id) { setState(id, .queued) }
                queue.enqueue(job)
                jobs.append((job, part.map(\.id)))
            }
        }

        // 2a. NSZ già sul Thor: conversione sul Thor nella cartella giusta; l'.nsz si elimina solo se l'utente l'ha scelto.
        let deleteNSZ = deleteThorNSZ
        let onThor = list.filter(\.convertsOnThor)
        for (folder, group) in Dictionary(grouping: onThor, by: \.folder) where root.source.isDevice {
            let dest = Place(source: root.source, path: RemotePath.join(root.path, folder))
            let job = TransferJob(kind: .thorConvert, title: L("Smistamento → \(displayName(folder)): \(group.count) NSZ → NSP sul Thor"),
                                  sources: group.map(\.source), destination: dest, policy: .skip)
            job.deleteOriginals = deleteNSZ
            for id in group.map(\.id) { setState(id, .queued) }
            queue.enqueue(job)
            jobs.append((job, group.map(\.id)))
        }

        // 2b. File del Mac da convertire: conversioni in parallelo; ognuna, appena finita, entra nella coda.
        let toConvert = list.filter { $0.willConvert && !$0.convertsOnThor }.map(\.id)
        let limit = max(1, ConversionCenter.shared.settings.parallel)
        await withTaskGroup(of: (TransferJob, [UUID], URL)?.self) { group in
            var next = 0
            func launch() {
                guard next < toConvert.count else { return }
                let id = toConvert[next]
                next += 1
                group.addTask { await self.convert(id, root: root, approved: approved) }
            }
            for _ in 0..<min(limit, toConvert.count) { launch() }
            while let r = await group.next() {
                if let (job, ids, work) = r {
                    jobs.append((job, ids))
                    workdirs[job.id] = work
                }
                launch()
            }
        }

        // 3. Attesa della coda e report.
        while jobs.contains(where: { $0.0.isActive }) { try? await Task.sleep(for: .milliseconds(300)) }
        var ok = 0, failed = 0, bytes: Int64 = 0
        var errors: [String] = []
        let deleteOriginals = ConversionCenter.shared.settings.deleteOriginals
        for (job, ids) in jobs {
            switch job.state {
            case .done:
                for id in ids { setState(id, .done) }
                // Nome originale (versione, regione) di ciò che è arrivato col nome pulito.
                if root.source.isDevice, job.kind == .upload {
                    GameOriginStore.shared.note(job.sources.filter { !$0.isDirectory }.map { f in
                        let name = job.renameMap[f.path] ?? f.name
                        return (RemotePath.join(job.destination.path, name), f.name, f.size)
                    })
                }
                ok += ids.count
                bytes += job.bytesTotal
                if let w = workdirs[job.id] {
                    try? FileManager.default.removeItem(at: w)
                    if deleteOriginals {
                        // Solo dopo conversione e trasferimento riusciti, e nel Cestino (recuperabile).
                        for id in ids { if let u = item(id)?.source.localURL { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) } }
                    }
                }
            case .failed(let msg):
                for id in ids { setState(id, .failed(msg)) }
                failed += ids.count
                errors.append("\(job.title): \(msg)")
                if let w = workdirs[job.id] { try? FileManager.default.removeItem(at: w) }
            default:
                for id in ids { setState(id, .pending) }
                if let w = workdirs[job.id] { try? FileManager.default.removeItem(at: w) }
            }
        }
        for it in items where list.contains(where: { $0.id == it.id }) {
            if case .failed(let m) = it.state, !errors.contains(where: { $0.contains(it.name) }) {
                failed += 1
                errors.append("\(it.name): \(m)")
            }
        }
        // 4. Playlist .m3u per i giochi a più dischi appena arrivati (mai sovrascritte, dischi non spostati).
        var playlists = 0
        if autoPlaylists {
            let doneNames = Dictionary(grouping: list.filter { item($0.id)?.state == .done }, by: \.folder)
                .mapValues { Set($0.map { $0.willConvert ? $0.outputName : targetName($0) }) }
            for (folder, names) in doneNames {
                let dir = Place(source: root.source, path: RemotePath.join(root.path, folder))
                guard let all = try? await FileOps.run({ try FileOps.list(dir).filter { !$0.isDirectory }.map(\.name) }) else { continue }
                for p in MultiDisc.plan(files: all) where p.discs.contains(where: names.contains) {
                    if (try? await FileOps.run({ try PlaylistWriter.write(p, in: dir, hideDiscs: false, allFiles: all) })) != nil {
                        playlists += 1
                    }
                }
            }
        }
        var r = L("Trasferiti \(ok) file (\(fmtSize(bytes)))")
        if playlists > 0 { r += L(" · \(playlists) playlist .m3u create") }
        let converted = list.filter(\.willConvert).filter { item($0.id)?.state == .done }.count
        if converted > 0 { r += L(" · \(converted) convertiti") }
        let skipped = items.filter { $0.state == .skipped }.count
        if skipped > 0 { r += L(" · \(skipped) già presenti saltati") }
        if failed > 0 { r += L(" · \(failed) con errori:\n") + errors.joined(separator: "\n") }
        report = r
        showSupport = ok > 0 && failed == 0 && !Support.hiddenThisSession
        // «Appena caricati»: i giochi di questo Smistamento finiti sul Thor (per sistemarne subito le immagini).
        if root.source.isDevice {
            let accessories: Set<String> = ["bin", "img", "sub", "raw", "ape", "wav", "m3u", "cue", "gdi"]
            // nomi VERI arrivati sul Thor (un archivio estratto non si chiama come l'archivio); giochi, update e DLC
            let recent = list.compactMap { item($0.id) }.filter { $0.state == .done }.flatMap { it -> [GameCollections.Recent] in
                let files: [(name: String, size: Int64)] = it.delivered.isEmpty
                    ? [(it.willConvert ? it.outputName : targetName(it), it.source.size)] : it.delivered
                return files.filter { !accessories.contains(($0.name as NSString).pathExtension.lowercased()) }
                    .map { GameCollections.Recent(path: RemotePath.join(RemotePath.join(root.path, it.folder), $0.name), size: $0.size) }
            }
            GameCollections.shared.setRecent(recent)
            lastUploadCount = recent.count
        }
        // 5. Immagini dei giochi nuovi arrivati dal Mac (regole in `NewArtFlow`).
        if case .device(let serial) = root.source, device.hasCocoon {
            // Solo i giochi veri: niente update/DLC, niente tracce o file accessori dei giochi su disco.
            let accessories: Set<String> = ["bin", "img", "sub", "raw", "ape", "wav", "m3u"]
            let games = list.filter { $0.source.source == .local && item($0.id)?.state == .done }.compactMap { it -> (String, String, String)? in
                let it = item(it.id) ?? it
                let file = it.delivered.first?.name ?? (it.willConvert ? it.outputName : targetName(it))
                guard GameNames.kind(of: file) == .game,
                      !accessories.contains((file as NSString).pathExtension.lowercased()) else { return nil }
                return (it.folder, file, RemotePath.join(RemotePath.join(root.path, it.folder), file))
            }
            NewGameArt.shared.prepare(games.map { (system: $0.0, file: $0.1, path: $0.2) }, serial: serial)
        }
        presenceCache = [:]
        unreadableFolders = []
        deleteThorNSZ = false
        hashCache = [:]        // i file nella destinazione possono essere cambiati
        // Il pannello si svuota da solo dei file trasferiti (e di quelli già presenti saltati); restano solo quelli con
        // errori, da riprovare. Il riepilogo resta visibile in basso.
        let finished = Set(items.filter { $0.state == .done || $0.state == .skipped }.map(\.id))
        items.removeAll { finished.contains($0.id) || ($0.linkedTo.map(finished.contains) ?? false) }
        selection.subtract(finished)
        await checkPresence()
        await device.refresh()
    }

    private func kind(fromDevice: Bool, toDevice: Bool) -> TransferJob.Kind {
        switch (fromDevice, toDevice) {
        case (false, true): return .upload
        case (true, true): return .deviceMove
        case (true, false): return .download
        case (false, false): return .localCopy
        }
    }

    private func item(_ id: UUID) -> Item? { items.first { $0.id == id } }

    /// Converte un file in una cartella temporanea e mette in coda il risultato.
    private func convert(_ id: UUID, root: Place, approved: Set<String>) async -> (TransferJob, [UUID], URL)? {
        guard let it = item(id), let rule = it.conversion?.rule, let input = it.source.localURL else { return nil }
        let center = ConversionCenter.shared
        guard let tool = center.toolPath(rule.tool) else {
            setState(id, .failed(L("Manca \(rule.tool): si installa da Cartuccia → Conversioni.")))
            return nil
        }
        let keys = center.keysPath
        if rule.needsKeys && keys == nil {
            setState(id, .failed(L("Serve il file prod.keys: Impostazioni → Conversioni.")))
            return nil
        }
        let need = Int64(Double(it.source.size + absorbedSize(of: it)) * rule.sizeFactor) + 500_000_000
        let free = ConversionCenter.freeSpace(at: ConversionCenter.workRoot)
        if free < need {
            setState(id, .failed(L("Spazio insufficiente sul Mac per convertire: servono \(fmtSize(need)), liberi \(fmtSize(free)).")))
            return nil
        }
        let work = ConversionCenter.workRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let progress = ConversionProgress()
        progressBoxes[id] = progress
        setState(id, .converting)
        let poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(300))
                if let i = self?.items.firstIndex(where: { $0.id == id }) { self?.items[i].convertProgress = progress.fraction }
            }
        }
        defer {
            poll.cancel()
            progressBoxes[id] = nil
        }
        let outputs: [URL]
        do {
            outputs = try await Task.detached(priority: .utility) {
                try ConversionExecutor.run(rule: rule, tool: tool, input: input, workdir: work, keys: keys, progress: progress)
            }.value
        } catch {
            try? FileManager.default.removeItem(at: work)
            if progress.cancelled || (error as? ADBError) == .cancelled { setState(id, .pending) }
            else { setState(id, .failed((error as? LocalizedError)?.errorDescription ?? "\(error)")) }
            return nil
        }
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].convertProgress = nil }
        let dest = Place(source: root.source, path: RemotePath.join(root.path, it.folder))
        let sources = outputs.compactMap(ExplorerModel.localItem)
        let names = sources.count == 1 ? sources[0].name : L("\(sources.count) file")
        let job = TransferJob(kind: kind(fromDevice: false, toDevice: root.source.isDevice),
                              title: L("Smistamento → \(displayName(it.folder)): \(names)"),
                              sources: sources, destination: dest, policy: .replace)
        job.approvedReplacements = approved
        if sources.count == 1, let only = sources.first {
            // Archivio estratto: il nome pulito si ricava dal file vero (l'archivio può chiamarsi diversamente).
            let t = targetName(item(id) ?? it)
            let sameType = (t as NSString).pathExtension.lowercased() == only.fileExtension
            if sameType, t != only.name { job.renameMap[only.path] = t }
        }
        if let i = items.firstIndex(where: { $0.id == id }) {
            items[i].delivered = sources.map { (job.renameMap[$0.path] ?? $0.name, $0.size) }
        }
        let ids = [id] + items.filter { $0.linkedTo == id && $0.absorbed }.map(\.id)
        for i in ids { setState(i, .queued) }
        queue.enqueue(job)
        return (job, ids, work)
    }

    /// Se una playlist .m3u elenca dischi che verranno convertiti, ne crea una copia con i nuovi nomi.
    private func rewrittenPlaylist(_ f: FileItem) -> FileItem? {
        guard f.fileExtension == "m3u", let u = f.localURL,
              var text = try? String(contentsOf: u, encoding: .utf8) else { return nil }
        let dir = RemotePath.parent(f.path)
        var changed = false
        for it in items where it.willConvert && RemotePath.parent(it.source.path) == dir && it.outputName != it.name {
            if text.contains(it.name) {
                text = text.replacingOccurrences(of: it.name, with: it.outputName)
                changed = true
            }
        }
        guard changed else { return nil }
        let tmp = ConversionCenter.workRoot.appendingPathComponent("m3u-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let out = tmp.appendingPathComponent(f.name)
        guard (try? text.write(to: out, atomically: true, encoding: .utf8)) != nil else { return nil }
        return ExplorerModel.localItem(out)
    }

    private func setState(_ id: UUID, _ s: ItemState) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].state = s }
    }
}

extension SortingModel {
    /// Conversioni nel riepilogo: quelle sul Mac (originali intatti) e, a parte, gli NSZ già sul Thor, con ciò che succede
    /// davvero all'originale.
    nonisolated static func conversionNotices(onMac: Int, onThor: Int, deleteThorNSZ: Bool) -> [String] {
        var out: [String] = []
        if onMac > 0 { out.append(L("\nConversioni sul Mac prima del trasferimento (originali intatti): \(onMac)")) }
        if onThor > 0 {
            out.append(L("\nNSZ da convertire sul Thor: \(onThor)"))
            out.append(deleteThorNSZ
                ? L("⚠️ Gli NSZ originali verranno ELIMINATI PER SEMPRE dal Thor appena l'NSP è pronto e verificato (Android non ha il cestino).")
                : L("Gli NSZ originali restano sul Thor."))
        }
        return out
    }

    /// Apre la Cartella ROM sui soli giochi dell'ultimo Smistamento.
    func showRecent() {
        guard let e = explorer, let serial, let root = device.volumes.compactMap(\.romRoot).first else { return }
        e.navigate(to: Place(source: .device(serial), path: root))
        e.collection = ExplorerModel.recentCollection
    }
}
