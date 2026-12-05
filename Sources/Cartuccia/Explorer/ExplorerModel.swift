import Foundation
import SwiftUI
import AppKit
import ADBKit
import CartucciaCore

@MainActor
final class ExplorerModel: ObservableObject {
    enum ViewMode: String, CaseIterable, Identifiable {
        case icons, list, columns
        var id: String { rawValue }
        var label: String {
            switch self {
            case .icons: return L("Icone")
            case .list: return L("Elenco")
            case .columns: return L("Colonne")
            }
        }
        var symbol: String {
            switch self {
            case .icons: return "square.grid.2x2"
            case .list: return "list.bullet"
            case .columns: return "rectangle.split.3x1"
            }
        }
    }

    enum QuickFilter: String, CaseIterable, Identifiable {
        case all, romFolders, roms, saves, images, other
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: return L("Tutto")
            case .romFolders: return L("Solo cartelle ROM")
            case .roms: return "ROM"
            case .saves: return L("Salvataggi")
            case .images: return L("Immagini")
            case .other: return L("Other")
            }
        }
    }

    /// Conferma richiesta prima di un'operazione distruttiva o con conflitti.
    struct PendingConflict: Identifiable {
        let id = UUID()
        let names: [String]
        let destination: Place
        let start: (ConflictPolicy) -> Void
    }

    // MARK: stato pubblicato

    @Published private(set) var place: Place?
    @Published private(set) var items: [FileItem] = []
    @Published private(set) var loading = false
    @Published var errorMessage: String?          // errori delle operazioni (avviso)
    @Published private(set) var listError: String?  // la cartella corrente non si apre
    @Published var selection = Set<FileItem.ID>()
    @Published var viewMode: ViewMode = ViewMode(rawValue: UserDefaults.standard.string(forKey: "viewMode") ?? "") ?? .list {
        didSet { UserDefaults.standard.set(viewMode.rawValue, forKey: "viewMode-\(viewCategory)") }
    }
    @Published var sortOrder: [KeyPathComparator<FileItem>] = [KeyPathComparator(\.name, comparator: .localizedStandard)]
    @Published var filterText = "" {
        didSet {
            if filterText.isEmpty { cancelSearch() }
            else { runDeepSearch() }   // sempre anche nelle sottocartelle (o in tutto il Thor), dopo una breve attesa
        }
    }
    /// Dove cerca: questa cartella CON le sottocartelle (risultati in due gruppi richiudibili), tutto il Thor, oppure
    /// solo i giochi di tutto il Thor.
    enum SearchScope: Hashable { case folder, global, games }
    @Published var searchScope: SearchScope = .folder {
        didSet { if !filterText.isEmpty { runDeepSearch() } }
    }
    /// Cartella ROM: `nil` = console; `favoritesCollection` = giochi preferiti; altrimenti il nome di un gruppo.
    static let favoritesCollection = "\u{2605}preferiti"
    /// I giochi dell'ultimo Smistamento (per cambiarne subito le immagini).
    static let recentCollection = "\u{2605}appena-caricati"
    @Published var collection: String?
    /// Giochi del preferito/gruppo scelto, presi da tutte le console.
    var collectionItems: [FileItem]? {
        guard let c = collection, isROMRoot, let serial, let root = romRoots.first else { return nil }
        let store = GameCollections.shared
        if c == Self.recentCollection {
            // Dalla lista salvata (la libreria potrebbe non essersi ancora aggiornata dopo il caricamento).
            let items = store.recent.map { FileItem(source: .device(serial), name: ($0.path as NSString).lastPathComponent, path: $0.path,
                                                    isDirectory: false, size: $0.size, modified: .distantPast) }
            return annotate(items, for: Place(source: .device(serial), path: root))
        }
        let paths: Set<String> = c == Self.favoritesCollection ? store.favorites
            : Set(store.groups.first { $0.name == c }?.paths ?? [])
        let files = ConsoleLibrary.shared.gameFiles.filter { paths.contains($0.path) }
        let items = files.map { FileItem(source: .device(serial), name: $0.name, path: $0.path, isDirectory: false,
                                         size: $0.size, modified: .distantPast) }
        return annotate(items, for: Place(source: .device(serial), path: root))
    }

    /// Gruppi dei risultati in «Questa cartella»: i file della cartella aperta e quelli delle sottocartelle.
    @Published var showLocalResults = true
    @Published var showSubfolderResults = true
    var localResults: [FileItem] { (searchResults ?? []).filter { $0.parentPlace == place } }
    var subfolderResults: [FileItem] { (searchResults ?? []).filter { $0.parentPlace != place } }
    @Published private(set) var searchResults: [FileItem]?
    @Published private(set) var searching = false
    @Published var quickFilter: QuickFilter = .all
    @Published var consoleFilter: String?
    @Published var showHidden = UserDefaults.standard.bool(forKey: "showHidden") {
        didSet { UserDefaults.standard.set(showHidden, forKey: "showHidden") }
    }
    @Published var renamingID: FileItem.ID?
    @Published var pendingDelete: [FileItem]?
    @Published var pendingConflict: PendingConflict?
    /// Trasferimenti chiesti, in attesa di leggere la destinazione.
    private(set) var startingTransfers = 0
    @Published var newFolderRequested = false
    @Published var infoItem: FileItem?
    @Published private(set) var listings: [Place: [FileItem]] = [:]   // per la vista a colonne
    @Published private(set) var favorites: [Place] = []
    @Published private(set) var clipboard: (items: [FileItem], cut: Bool)?
    @Published private(set) var localStorage: StorageInfo?
    @Published var searchPresented = false
    @Published var renamePlan: [RenameEntry]?
    /// Gioco di cui cambiare l'immagine.
    @Published var artItem: FileItem?
    /// Pannello «Thor» (stato, salute, duplicati, BIOS, Wi‑Fi): nil = chiuso.
    enum ThorSection: Hashable { case status, health, duplicates, bios, wifi, apps, cartuccia, stream }
    @Published var thorPanel: ThorSection?
    var showDuplicates: Bool {
        get { thorPanel != nil }
        set { thorPanel = newValue ? .status : nil }   // tutto sta nella panoramica
    }
    /// Apre la pagina Ayn Thor (chiudendo le altre pagine degli strumenti) ed eventualmente uno strumento sopra.
    func openThorPage(_ then: (() -> Void)? = nil) {
        HealthModel.shared.pageOpen = false; CleanupModel.shared.pageOpen = false
        AppsModel.shared.pageOpen = false; SavesModel.shared.pageOpen = false
        thorPanel = .status
        then?()
    }
    @Published var showSpace = false { didSet { if showSpace { thorPanel = nil; showPatch = false } } }
    /// «Applica patch»: pagina dentro il riquadro delle cartelle (barra laterale e Smistamento restano visibili).
    @Published var showPatch = false { didSet { if showPatch { thorPanel = nil; showSpace = false } } }
    /// Cartella aperta dalla pagina «Spazio sul Thor»: si vede in «Tutti» e Indietro torna alla pagina col filtro di prima.
    var fromSpace: (filter: ContentFilter, previous: Place?, opened: Place)?

    func openFromSpace(_ p: Place) {
        fromSpace = (contentFilter, place, p)
        navigate(to: p)
        contentFilter = .all
    }
    var showBIOS: Bool {
        get { thorPanel != nil }
        set { thorPanel = newValue ? .status : nil }   // tutto sta nella panoramica
    }
    var showHealth: Bool {
        get { thorPanel != nil }
        set { thorPanel = newValue ? .status : nil }   // tutto sta nella panoramica
    }
    @Published var showPlaylists = false

    /// Gioco da mostrare nel pannello informazioni: uno solo selezionato, filtro «Giochi», cartella console.
    var infoGame: FileItem? {
        // Un gioco selezionato, ovunque: cartella console (qualsiasi filtro), risultati di ricerca, preferiti e gruppi.
        guard selection.count == 1, let id = selection.first,
              let it = (searchResults ?? collectionItems ?? items).first(where: { $0.id == id }),
              it.isGame == true, !it.isDirectory else { return nil }
        return it
    }
    @Published var renameWorking = false
    @Published var renameReport: String?

    enum ContentFilter: String, CaseIterable, Identifiable {
        case games, updates, dlc, all
        var id: String { rawValue }
        var label: String {
            switch self {
            case .games: return L("Giochi")
            case .updates: return L("Update")
            case .dlc: return "DLC"
            case .all: return L("Tutti")
            }
        }
        func matches(_ k: ContentKind?) -> Bool {
            switch self {
            case .games: return k == .game
            case .updates: return k == .update
            case .dlc: return k == .dlc
            case .all: return true
            }
        }
    }
    /// Nelle cartelle console: quali contenuti di gioco mostrare.
    @Published var contentFilter = ContentFilter(rawValue: UserDefaults.standard.string(forKey: "contentFilter") ?? "") ?? .games {
        didSet { UserDefaults.standard.set(contentFilter.rawValue, forKey: "contentFilter") }
    }
    /// .nsz del Thor in attesa di conferma per la conversione sul Thor.
    @Published var pendingThorConvert: [FileItem]?
    @Published var quickLookURL: URL? {
        didSet { QuickLookPresenter.shared.show(quickLookURL) { [weak self] in self?.quickLookURL = nil } }
    }
    /// Elementi trascinati di recente, per riconoscerli quando vengono rilasciati in Cartuccia.
    var dragRegistry: [FileItem.ID: FileItem] = [:]
    /// Trascinamento partito da Cartuccia (identificativi separati da a capo): vedi `DragTrust`.
    func beginInternalDrag(_ ids: String) {
        DragWatch.shared.trust.beginInternal(ids)
        claimedDrag = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))      // macOS scrive gli appunti subito dopo
            DragWatch.shared.trust.noteInternal(ids, changeCount: DragWatch.changeCount)
        }
    }
    /// Trascinamento finito dentro Cartuccia.
    private(set) var claimedDrag: String?
    func claimInternalDrag() -> String? {
        guard let ids = internalDrag else { return nil }
        claimedDrag = ids
        return ids
    }
    /// Gli elementi del trascinamento IN CORSO, se è partito da Cartuccia.
    var internalDrag: String? {
        DragWatch.shared.trust.internalDrag(DragWatch.changeCount)
    }
    weak var sorting: SortingModel?

    let device: DeviceManager
    let queue: TransferQueue

    private var back: [Place] = []
    private var forward: [Place] = []
    private var annotator = FileAnnotator(rules: RulesStore.load())
    private var searchTask: Task<Void, Never>?
    private var loadToken = UUID()
    private var pasteboardChangeAtCopy = -1

    init(device: DeviceManager, queue: TransferQueue) {
        self.device = device
        self.queue = queue
        favorites = Self.loadFavorites()
        queue.onFinished = { [weak self] job in self?.transferFinished(job) }
    }

    // MARK: posizioni

    var serial: String? {
        if case .connected(let d) = device.status { return d.serial }
        return nil
    }

    var isDevicePlace: Bool { place?.source.isDevice ?? false }

    /// La posizione corrente è sul Thor ma il Thor non è collegato.
    var deviceUnavailable: Bool {
        guard case .device(let s)? = place?.source else { return false }
        return serial != s
    }

    var romRoots: [String] { device.volumes.compactMap(\.romRoot) }

    func devicePlace(_ path: String) -> Place? {
        serial.map { Place(source: .device($0), path: path) }
    }

    static let localShortcuts: [(String, String, String)] = {
        let home = NSHomeDirectory()
        return [
            (L("Scrivania"), home + "/Desktop", "menubar.dock.rectangle"),
            (L("Download"), home + "/Downloads", "arrow.down.circle"),
            (L("Documenti"), home + "/Documents", "doc"),
            (L("Inizio"), home, "house"),
        ]
    }()

    /// Nome leggibile della radice di un percorso (per breadcrumb e barra laterale).
    func rootName(for p: Place) -> (root: String, name: String) {
        switch p.source {
        case .device:
            for v in device.volumes where p.path == v.volume.path || p.path.hasPrefix(v.volume.path + "/") {
                return (v.volume.path, v.volume.kind == .sdCard ? "microSD" : L("Memoria interna"))
            }
            return ("/", L("Thor"))
        case .local:
            let home = NSHomeDirectory()
            if p.path == home || p.path.hasPrefix(home + "/") { return (home, L("Inizio")) }
            return ("/", L("Mac"))
        }
    }

    /// Componenti del percorso per la barra del percorso: (nome, posizione).
    var breadcrumb: [(String, Place)] {
        guard let p = place else { return [] }
        let r = rootName(for: p)
        var out: [(String, Place)] = [(r.name, Place(source: p.source, path: r.root))]
        let rel = p.path == r.root ? "" : String(p.path.dropFirst(r.root == "/" ? 1 : r.root.count + 1))
        var cur = r.root
        for comp in rel.split(separator: "/") {
            cur = RemotePath.join(cur, String(comp))
            out.append((String(comp), Place(source: p.source, path: cur)))
        }
        return out
    }

    // MARK: navigazione

    func navigate(to p: Place, recordHistory: Bool = true, select: FileItem.ID? = nil) {
        thorPanel = nil     // si torna ai file: le pagine del Thor si chiudono
        showSpace = false   // e anche la pagina dello spazio
        if !RomPatchModel.shared.running { showPatch = false }
        // uscendo dalla cartella aperta dallo spazio (non nelle sue sottocartelle) il filtro torna quello di prima
        if let fs = fromSpace, !p.path.hasPrefix(fs.opened.path) { contentFilter = fs.filter; fromSpace = nil }
        if let cur = place, cur != p, recordHistory {
            back.append(cur)
            forward.removeAll()
        }
        place = p
        // Subito l'ultimo elenco noto di questa cartella (o niente): mai il contenuto della cartella precedente.
        items = listings[p] ?? []
        listError = nil
        applyViewModeForPlace()
        selection = select.map { [$0] } ?? []
        renamingID = nil
        filterText = ""
        searchResults = nil
        Task { await reload() }
    }

    var canGoBack: Bool { !back.isEmpty }
    var canGoForward: Bool { !forward.isEmpty }
    var canGoUp: Bool { place.map { $0.path != "/" } ?? false }

    func goBack() {
        // Venuti dalla pagina dello spazio: si torna lì (cartella di prima e filtro di prima).
        if let fs = fromSpace, place == fs.opened {
            fromSpace = nil
            contentFilter = fs.filter
            if let prev = fs.previous { navigate(to: prev, recordHistory: false) }
            showSpace = true
            return
        }
        guard let p = back.popLast(), let cur = place else { return }
        forward.append(cur)
        navigate(to: p, recordHistory: false)
    }

    func goForward() {
        guard let p = forward.popLast(), let cur = place else { return }
        back.append(cur)
        navigate(to: p, recordHistory: false)
    }

    func goUp() {
        guard let p = place, canGoUp else { return }
        let parent = Place(source: p.source, path: RemotePath.parent(p.path))
        let child = FileItem(source: p.source, name: "", path: p.path, isDirectory: true, size: 0, modified: .now).id
        navigate(to: parent, select: child)
    }

    /// Apre una cartella o, sul Mac, un file con l'app predefinita.
    func open(_ item: FileItem) {
        if item.isDirectory {
            navigate(to: item.place)
        } else if let u = item.localURL {
            NSWorkspace.shared.open(u)
        } else if item.isGame == true, let c = device.client {
            // doppio clic su un gioco del Thor = Gioca (con conferma)
            Task { await GameLauncher.shared.confirmAndPlay(item, client: c) }
        } else {
            infoItem = item
        }
    }

    func openSelection() {
        let sel = selectedItems
        if sel.count == 1 { open(sel[0]) }
    }

    /// Chiamato quando cambia lo stato del Thor.
    func deviceChanged() {
        guard let s = serial else { return }
        if place == nil {
            // Aspetta di conoscere le memorie, così si apre direttamente la cartella ROM.
            guard !device.volumes.isEmpty else { return }
            var start = romRoots.first ?? "/sdcard", opened = false
            #if DEBUG   // `-openPath <percorso>` all'avvio apre direttamente quella cartella
            if let p = UserDefaults.standard.string(forKey: "openPath") { start = p; opened = true }
            #endif
            navigate(to: Place(source: .device(s), path: start), recordHistory: false)
            // si parte SEMPRE dalla pagina Ayn Thor (sotto resta pronta la Cartella ROM)
            if !opened {
                // riavvio dopo il cambio di lingua: si torna sulla pagina Cartuccia
                thorPanel = CommandLine.arguments.contains(AppLanguage.reopenFlag) ? .cartuccia
                    : sorting?.items.isEmpty == false ? nil : .status      // avviata aprendo dei file: si vede lo Smistamento
            }
            #if DEBUG   // `-cerca <testo>`: parte subito una ricerca «Globale» (con `-cercaGiochi YES` «Giochi»).
            if let q = UserDefaults.standard.string(forKey: "cerca"), !q.isEmpty {
                searchScope = UserDefaults.standard.bool(forKey: "cercaGiochi") ? .games : .global
                filterText = q
                runDeepSearch()
            }
            #endif
        } else if case .device(let old)? = place?.source {
            if old != s { place = Place(source: .device(s), path: place!.path) }
            Task { await reload() }
        }
    }

    // MARK: caricamento

    func reload() async {
        guard let p = place else { return }
        if deviceUnavailable { items = []; return }
        let token = UUID()
        loadToken = token
        loading = true
        do {
            let raw = try await FileOps.run { try FileOps.list(p) }
            guard loadToken == token else { return }
            items = annotate(raw, for: p)
            listings[p] = items
            listError = nil
            let valid = Set(items.map(\.id))
            selection = selection.filter { valid.contains($0) }
        } catch {
            guard loadToken == token else { return }
            items = []
            listError = describe(error)
        }
        if case .local = p.source { localStorage = FileOps.localStorage(p.path) }
        loading = false
        if viewMode == .columns { await loadColumns() }
    }

    private func annotate(_ items: [FileItem], for p: Place) -> [FileItem] {
        let root = p.source.isDevice ? romRoots.first { p.path == $0 || p.path.hasPrefix($0 + "/") } : nil
        var out = annotator.annotate(items, romRoot: root)
        guard let root else { return out }
        // Cartelle console: nome esteso, giochi e spazio da systeminfo.txt (ConsoleLibrary).
        let lib = ConsoleLibrary.shared
        for i in out.indices {
            let it = out[i]
            let parent = RemotePath.parent(it.path)
            if it.isDirectory && parent.lowercased() == root.lowercased() {
                out[i].isConsoleFolder = true
                if let f = lib.folder(named: it.name) {
                    if !f.fullName.isEmpty { out[i].console = f.fullName }
                    if out[i].consoleID.isEmpty && !f.fullName.isEmpty { out[i].consoleID = f.name.lowercased() }
                    out[i].gameCount = f.games
                    out[i].size = f.size
                }
            }
            // Elementi dentro una cartella console: gioco o no?
            if RemotePath.parent(parent).lowercased() == root.lowercased() {
                out[i].isGame = !it.isDirectory && lib.isGame(it.name, inFolder: RemotePath.name(parent))
                if out[i].isGame == true { out[i].contentKind = GameNames.kind(of: it.name) }
            }
            if !it.isDirectory, it.console.isEmpty || it.consoleID.isEmpty,
                      RemotePath.parent(parent).lowercased() == root.lowercased(),
                      let f = lib.folder(named: RemotePath.name(parent)), !f.fullName.isEmpty,
                      it.category == .rom || it.category == .other,
                      !FileAnnotator.documentExtensions.contains(it.fileExtension) {
                out[i].console = f.fullName
                out[i].consoleID = f.name.lowercased()
            }
        }
        return out
    }

    /// Riapplica nomi e statistiche quando la libreria delle console si aggiorna.
    func reannotate() {
        guard let p = place else { return }
        items = annotate(items, for: p)
        for (k, v) in listings { listings[k] = annotate(v, for: k) }
    }

    func reloadRules() {
        annotator = FileAnnotator(rules: RulesStore.load())
        Task { await reload() }
    }

    // MARK: vista a colonne

    /// Cartelle mostrate come colonne: dalla radice della memoria fino alla cartella corrente.
    var columnPlaces: [Place] {
        guard let p = place else { return [] }
        return breadcrumb.map(\.1).filter { $0.path.count <= p.path.count || $0 == p }
    }

    func loadColumns() async {
        for c in columnPlaces where listings[c] == nil {
            if let raw = try? await FileOps.run({ try FileOps.list(c) }) {
                listings[c] = annotate(raw, for: c)
            }
        }
    }

    func columnItems(_ c: Place) -> [FileItem] {
        let l = c == place ? items : (listings[c] ?? [])
        return arrange(l, applyFilters: c == place)
    }

    /// Clic su un elemento della vista a colonne.
    func selectInColumn(_ item: FileItem) {
        if item.isDirectory {
            if item.place != place { navigate(to: item.place) }
        } else if item.parentPlace != place {
            navigate(to: item.parentPlace, select: item.id)
        } else {
            selection = [item.id]
        }
    }

    // MARK: elementi visualizzati

    var displayedItems: [FileItem] {
        var base = searchResults ?? collectionItems ?? items
        if searchResults != nil && searchScope == .folder {
            base = base.filter { $0.parentPlace == place ? showLocalResults : showSubfolderResults }
        }
        return arrange(base, applyFilters: true)
    }

    private func arrange(_ list: [FileItem], applyFilters: Bool) -> [FileItem] {
        var l = list
        if !showHidden { l = l.filter { !$0.isHidden } }
        // Cartelle console: Giochi / Update / DLC; «Tutti» mostra ogni file (anche chiavi, cartelle, salvataggi).
        l = l.filter { it in
            switch it.isGame {
            case true?: return contentFilter.matches(it.contentKind)
            case false?: return contentFilter == .all
            case nil: return true
            }
        }
        if applyFilters {
            if searchResults == nil && !filterText.isEmpty {
                let q = filterText.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                l = l.filter { $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(q) }
            }
            switch quickFilter {
            case .all: break
            case .romFolders: l = l.filter { $0.isDirectory && !$0.consoleID.isEmpty }
            case .roms: l = l.filter { $0.isDirectory || $0.category == .rom }
            case .saves: l = l.filter { $0.isDirectory || $0.category == .save }
            case .images: l = l.filter { $0.isDirectory || $0.category == .image }
            case .other: l = l.filter { $0.isDirectory || $0.category == .other }
            }
            if let c = consoleFilter { l = l.filter { $0.consoleID == c } }
        }
        // Cartelle prima, poi l'ordinamento scelto.
        let sorted = l.sorted(using: sortOrder)
        var dirs = sorted.filter(\.isDirectory)
        // Nella cartella ROM: prima le console con giochi, poi le altre.
        if isROMRoot { dirs = dirs.filter { ($0.gameCount ?? 0) > 0 } + dirs.filter { ($0.gameCount ?? 0) == 0 } }
        return dirs + sorted.filter { !$0.isDirectory }
    }

    /// Console presenti nella cartella corrente (per il filtro per console).
    var consolesInView: [(id: String, name: String)] {
        var seen = Set<String>()
        var out: [(String, String)] = []
        for i in searchResults ?? items where !i.consoleID.isEmpty && !seen.contains(i.consoleID) {
            seen.insert(i.consoleID)
            out.append((i.consoleID, i.console))
        }
        return out.sorted { $0.1 < $1.1 }
    }

    /// La cartella aperta è la cartella ROM stessa.
    /// Vista ricordata per tipo di posto: Cartella ROM e console = icone, memoria e altre cartelle = elenco (predefiniti).
    var viewCategory: String { isROMRoot || inConsoleFolder ? "rom" : "files" }
    func applyViewModeForPlace() {
        let def: ViewMode = viewCategory == "rom" ? .icons : .list
        let m = ViewMode(rawValue: UserDefaults.standard.string(forKey: "viewMode-\(viewCategory)") ?? "") ?? def
        if m != viewMode { viewMode = m }
    }

    var isROMRoot: Bool {
        guard let p = place, p.source.isDevice else { return false }
        return romRoots.contains { p.path.lowercased() == $0.lowercased() }
    }

    /// La cartella aperta è una cartella console (dentro la cartella ROM).
    var inConsoleFolder: Bool {
        guard let p = place, p.source.isDevice else { return false }
        return romRoots.contains { RemotePath.parent(p.path).lowercased() == $0.lowercased() }
    }

    /// Elementi nascosti dal filtro "solo giochi" nella cartella aperta.
    var hiddenNonGames: Int {
        contentFilter == .all ? 0 : items.filter { $0.isGame == false && (showHidden || !$0.isHidden) }.count
    }

    /// Elementi visibili con «Tutti» (per il contatore del filtro).
    var allVisibleCount: Int { items.filter { showHidden || !$0.isHidden }.count }

    /// Quanti giochi/update/DLC ci sono nella cartella aperta.
    func contentCount(_ k: ContentKind) -> Int { items.filter { $0.isGame == true && $0.contentKind == k }.count }

    var selectedItems: [FileItem] {
        guard !selection.isEmpty else { return [] }
        // Prima ciò che si vede (veloce); le altre cartelle già lette (vista a colonne) solo se manca qualcosa.
        var seen = Set<FileItem.ID>()
        var out = (searchResults ?? collectionItems ?? items).filter { selection.contains($0.id) && seen.insert($0.id).inserted }
        if out.count < selection.count {
            for list in listings.values {
                out += list.filter { selection.contains($0.id) && seen.insert($0.id).inserted }
                if out.count >= selection.count { break }
            }
        }
        return out
    }

    var selectedSize: Int64 { selectedItems.filter { !$0.isDirectory }.reduce(0) { $0 + $1.size } }

    var currentStorage: StorageInfo? {
        guard let p = place else { return nil }
        switch p.source {
        case .device:
            return device.volumes.first { p.path == $0.volume.path || p.path.hasPrefix($0.volume.path + "/") }?.info
                ?? device.volumes.first?.info
        case .local:
            return localStorage
        }
    }

    // MARK: ricerca

    func runDeepSearch() {
        if searchScope != .folder { runGlobalSearch(); return }
        guard !filterText.isEmpty, let p = place, !deviceUnavailable else { return }
        searchTask?.cancel()
        searching = true
        let q = filterText
        let flag = CancelFlag()
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(350))   // si aspetta che finisca di scrivere
            guard !Task.isCancelled else { return }
            let results = (try? await withTaskCancellationHandler {
                try await FileOps.run { try FileOps.search(p, query: q, isCancelled: { flag.value }) }
            } onCancel: { flag.set() }) ?? []
            guard !Task.isCancelled else { return }
            searchResults = annotate(results, for: p)
            searching = false
        }
    }

    /// Ricerca «Globale»: in TUTTO il Thor (ogni memoria), qualunque sia la cartella aperta.
    /// Ogni parola cercata deve comparire nel nome o nel percorso (es. «pokemon gba», «mario 3ds»).
    func runGlobalSearch() {
        guard !filterText.isEmpty, let serial, !deviceUnavailable else { searchResults = []; return }
        searchTask?.cancel()
        searching = true
        let q = filterText
        let roots = device.volumes.map(\.volume.path)
        let flag = CancelFlag()
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(450))   // si aspetta che finisca di scrivere
            guard !Task.isCancelled else { return }
            var all: [FileItem] = []
            for r in roots {
                let p = Place(source: .device(serial), path: r)
                let found = (try? await withTaskCancellationHandler {
                    try await FileOps.run { try FileOps.search(p, query: q, isCancelled: { flag.value }) }
                } onCancel: { flag.set() }) ?? []
                // Annotati per cartella: dalla radice della memoria non si capirebbe che sono giochi (la Cartella ROM
                // si riconosce solo dalla cartella che contiene il file).
                for (parent, group) in Dictionary(grouping: found, by: { RemotePath.parent($0.path) }) {
                    all += annotate(group, for: Place(source: .device(serial), path: parent))
                }
            }
            all.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            guard !Task.isCancelled else { return }
            // «Giochi»: solo i giochi delle cartelle console, ovunque siano.
            searchResults = searchScope == .games ? all.filter { $0.isGame == true && ($0.contentKind ?? .game) == .game } : all
            searching = false
        }
    }

    func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        searching = false
        searchResults = nil
    }

    // MARK: operazioni

    func createFolder(named raw: String) {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let p = place, validName(name) else { return }
        let target = Place(source: p.source, path: RemotePath.join(p.path, name))
        perform(L("Impossibile creare la cartella")) {
            try await FileOps.run { try FileOps.makeDirectory(target) }
            let id = FileItem(source: p.source, name: name, path: target.path, isDirectory: true, size: 0, modified: .now).id
            self.selection = [id]
        }
    }

    func beginRename() {
        if let i = selectedItems.first, selectedItems.count == 1 { renamingID = i.id }
    }

    /// L'elemento sta nella cartella ROM del Thor (dove Cocoon tiene i giochi per percorso)?
    func inROMFolder(_ item: FileItem) -> Bool {
        item.source.isDevice && romRoots.contains { item.path.hasPrefix($0 + "/") }
    }

    func rename(_ item: FileItem, to raw: String) {
        renamingID = nil
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != item.name, validName(name) else { return }
        // (ripasso della sicurezza) LEZIONE del 14/11: Cocoon ricorda i giochi per percorso; rinominare nella cartella ROM
        // li fa sparire dalla sua Home. Prima si chiede, spiegando perché.
        if device.hasCocoon, inROMFolder(item) {
            let ok = Hints.confirm(.cocoonRename, title: L("Rinominare «\(item.name)» in «\(name)»?"),
                text: item.isDirectory
                    ? L("Cocoon ricorda i giochi per percorso: rinominando questa cartella i giochi che contiene spariranno dalla sua Home e andranno riaggiunti, e le immagini fatte a mano non li seguiranno.")
                    : L("Cocoon ricorda i giochi per nome del file: dopo la rinomina il gioco sparirà dalla sua Home e andrà riaggiunto, e le immagini fatte a mano non lo seguiranno. I salvataggi con il vecchio nome non verranno più trovati dall'emulatore. (Con ⌘Z si torna indietro.)"),
                proceed: L("Rinomina"))
            guard ok else { return }
        }
        doRename(item, to: name)
    }

    private func doRename(_ item: FileItem, to name: String) {
        let target = RemotePath.join(RemotePath.parent(item.path), name)
        perform(L("Impossibile rinominare")) {
            try await FileOps.run { try FileOps.move(item, to: target) }
            if case .device = item.source { GameCollections.shared.moved(from: item.path, to: target) }
            self.registerUndo([MovePair(source: item.source, from: item.path, to: target, isDirectory: item.isDirectory)],
                              name: L("Rinomina «\(item.name)»"))
            self.selection = [FileItem(source: item.source, name: name, path: target, isDirectory: item.isDirectory,
                                       size: 0, modified: .now).id]
        }
    }

    private func validName(_ name: String) -> Bool {
        if name.isEmpty || name == "." || name == ".." { return false }
        if name.contains("/") {
            errorMessage = L("Il nome non può contenere «/».")
            return false
        }
        return true
    }

    func requestDelete() {
        let sel = selectedItems
        if !sel.isEmpty { pendingDelete = sel }
    }

    func confirmDelete() {
        guard let list = pendingDelete else { return }
        pendingDelete = nil
        perform(L("Eliminazione non riuscita")) {
            for item in list { try await FileOps.run { try FileOps.delete(item) } }
            self.selection = []
            if case .device = list.first?.source { await self.device.refresh() }
        }
    }

    func duplicateSelection() {
        let sel = selectedItems
        guard let p = place, !sel.isEmpty else { return }
        if p.source.isDevice {
            queue.enqueue(TransferJob(kind: .deviceCopy, title: L("Duplica \(describeNames(sel))"),
                                      sources: sel, destination: p, policy: .skip))
        } else {
            perform(L("Impossibile duplicare")) {
                for item in sel {
                    let name = try await FileOps.run { try FileOps.freeName(for: item.name, in: p) }
                    try await FileOps.run { try FileOps.copy(item, to: RemotePath.join(p.path, name)) }
                }
            }
        }
    }

    // MARK: appunti (copia/taglia/incolla, anche tra Mac e Thor)

    func copySelection(cut: Bool = false) {
        let sel = selectedItems
        guard !sel.isEmpty else { return }
        clipboard = (sel, cut)
        // Anche nel pasteboard di sistema: i file del Mac si possono incollare nel Finder.
        let pb = NSPasteboard.general
        pb.clearContents()
        let urls = sel.compactMap(\.localURL)
        if !urls.isEmpty { pb.writeObjects(urls as [NSURL]) }
        else { pb.setString(sel.map(\.path).joined(separator: "\n"), forType: .string) }
        pasteboardChangeAtCopy = pb.changeCount
    }

    var canPaste: Bool {
        guard place != nil, !deviceUnavailable else { return false }
        return clipboard != nil || !finderURLs().isEmpty
    }

    /// File copiati nel Finder dopo l'ultima copia fatta in Cartuccia.
    private func finderURLs() -> [URL] {
        let pb = NSPasteboard.general
        guard pb.changeCount != pasteboardChangeAtCopy else { return [] }
        return (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }

    func paste() {
        guard let dest = place, !deviceUnavailable else { return }
        let finder = finderURLs()
        if !finder.isEmpty {
            transfer(finder.compactMap(Self.localItem), to: dest, cut: false)
            return
        }
        guard let cb = clipboard else { return }
        transfer(cb.items, to: dest, cut: cb.cut)
        if cb.cut { clipboard = nil }
    }

    nonisolated static func localItem(_ u: URL) -> FileItem? {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir) else { return nil }
        let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return FileItem(source: .local, name: u.lastPathComponent, path: u.path, isDirectory: isDir.boolValue,
                        size: Int64(size), modified: .now)
    }

    /// Copia o sposta elementi in una cartella, scegliendo il tipo di lavoro in base a sorgente e destinazione.
    func transfer(_ list: [FileItem], to dest: Place, cut: Bool) {
        // Spostare: chi è già nella destinazione resta dov'è (in una selezione mista non deve mai «sostituire» sé stesso).
        let sources = cut ? list.filter { !TransferPlanner.alreadyIn(dest, $0) } : list
        guard let first = sources.first else { return }
        // Niente copie di una cartella dentro sé stessa.
        if sources.contains(where: { $0.isDirectory && TransferPlanner.contains($0, dest) }) {
            errorMessage = L("Non puoi copiare una cartella dentro sé stessa.")
            return
        }
        let kind: TransferJob.Kind
        switch (first.source, dest.source) {
        case (.local, .device): kind = .upload
        case (.device, .local): kind = .download
        case (.device, .device): kind = cut ? .deviceMove : .deviceCopy
        case (.local, .local):
            if cut {
                perform(L("Spostamento non riuscito")) {
                    var done: [MovePair] = []
                    defer { self.registerUndo(done, name: L("Sposta \(self.describeNames(sources))")) }
                    for s in sources {
                        let to = RemotePath.join(dest.path, s.name)
                        try await FileOps.run { try FileOps.move(s, to: to) }
                        done.append(MovePair(source: s.source, from: s.path, to: to, isDirectory: s.isDirectory))
                    }
                }
                return
            }
            kind = .localCopy
        }
        // (ripasso della sicurezza) spostare giochi dentro il Thor li fa sparire dalla Home di Cocoon: prima si chiede
        if kind == .deviceMove, device.hasCocoon, sources.contains(where: inROMFolder) {
            let ok = Hints.confirm(.cocoonMove, title: L("Spostare \(describeNames(sources))?"),
                text: L("Cocoon ricorda i giochi per percorso: quelli spostati spariranno dalla sua Home e andranno riaggiunti dalla nuova cartella, e le immagini fatte a mano non li seguiranno. (Con ⌘Z si torna indietro.)"),
                proceed: L("Sposta"))
            guard ok else { return }
        }
        startTransfer(sources, to: dest, kind: kind)
    }

    private func startTransfer(_ sources: [FileItem], to dest: Place, kind: TransferJob.Kind) {
        let verb: String
        switch kind {
        case .upload: verb = L("Copia sul Thor")
        case .download: verb = L("Copia sul Mac")
        case .deviceMove: verb = L("Sposta")
        default: verb = L("Copia")
        }
        let title = "\(verb) \(describeNames(sources))"

        // Conflitti: controllo solo il primo livello; per le cartelle si unisce il contenuto. L'elenco si legge ADESSO (quello
        // a schermo può essere vecchio, o di un'altra cartella); se non si riesce a leggerlo non si copia nulla.
        startingTransfers += 1
        Task {
            defer { startingTransfers -= 1 }
            let there: [FileItem]
            do { there = try await FileOps.run { try FileOps.list(dest) } }
            catch {
                errorMessage = L("Non riesco a leggere la cartella di destinazione, quindi non ho copiato nulla: \(describe(error))")
                return
            }
            let names = Set(there.map { NameKey.fold($0.name) })
            let clashing = sources.filter { names.contains(NameKey.fold($0.name)) && !TransferPlanner.alreadyIn(dest, $0) }.map(\.name)
            let start: (ConflictPolicy) -> Void = { [weak self] policy in
                self?.queue.enqueue(TransferJob(kind: kind, title: title, sources: sources, destination: dest, policy: policy))
            }
            if clashing.isEmpty { start(.skip) }
            else { pendingConflict = PendingConflict(names: clashing, destination: dest, start: start) }
        }
    }

    /// Carica file del Mac nella cartella corrente del Thor (pannello di scelta).
    func chooseAndUpload() {
        guard let dest = place, dest.source.isDevice, !deviceUnavailable else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = L("Copia sul Thor")
        panel.message = L("Scegli file o cartelle da copiare in \(dest.path)")
        guard panel.runModal() == .OK else { return }
        transfer(panel.urls.compactMap(Self.localItem), to: dest, cut: false)
    }

    /// Scarica la selezione del Thor in una cartella del Mac.
    func chooseAndDownload() {
        let sel = selectedItems.filter { $0.source.isDevice }
        guard !sel.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = L("Copia qui")
        panel.message = L("Scegli dove copiare \(describeNames(sel)) sul Mac")
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/Downloads")
        guard panel.runModal() == .OK, let u = panel.url else { return }
        transfer(sel, to: Place(source: .local, path: u.path), cut: false)
    }

    private func transferFinished(_ job: TransferJob) {
        // Spostamento dentro il Thor riuscito (anche in parte): annullabile con ⌘Z, passo per passo
        if job.kind == .deviceMove, let steps = job.steps, case .device(let sn) = job.destination.source {
            let pairs: [MovePair] = steps.enumerated().compactMap { i, st in
                guard job.completed.contains(i), !job.notWritten.contains(i), case .remoteMove(_, let from, let to) = st.action else { return nil }
                return MovePair(source: .device(sn), from: from, to: to, isDirectory: false)
            }
            registerUndo(pairs, name: job.title)
        }
        registerCopyUndo(job)
        listings[job.destination] = nil
        for s in job.sources { listings[s.parentPlace] = nil }
        if job.destination == place || job.sources.contains(where: { $0.parentPlace == place }) {
            Task { await reload() }
        }
        if job.destination.source.isDevice { Task { await device.refresh() } }
        // La Salute già controllata si aggiorna da sola dopo uno spostamento o una copia sul Thor
        // (prima continuava a consigliare di spostare file già spostati): libreria ricaricata + consigli ricalcolati,
        // solo lettura, senza rifare il controllo d'integrità.
        if job.state == .done, job.destination.source.isDevice, HealthModel.shared.lastRun != nil,
           let c = device.client, let root = romRoots.first {
            Task {
                await ConsoleLibrary.shared.load(client: c, root: root)
                await HealthModel.shared.run(device: self.device)
            }
        }
        newGamesArt(from: job)
    }

    /// ROM copiate dal Mac in una cartella console del Thor (trascinate o incollate nell'esplora file):
    /// stesse regole dello Smistamento (`NewArtFlow`).
    private func newGamesArt(from job: TransferJob) {
        guard job.state == .done, job.kind == .upload, case .device(let serial) = job.destination.source,
              device.hasCocoon, let steps = job.steps else { return }
        let folders = Dictionary(ConsoleLibrary.shared.folders.map { ($0.path, $0.name) }, uniquingKeysWith: { a, _ in a })
        let accessories: Set<String> = ["bin", "img", "sub", "raw", "ape", "wav", "m3u"]
        var games: [(system: String, file: String, path: String)] = []
        for (i, st) in steps.enumerated() where !job.notWritten.contains(i) {
            guard case .copyFile(_, let to, _) = st.action, to.source.isDevice else { continue }
            let file = RemotePath.name(to.path)
            guard let system = folders[RemotePath.parent(to.path)],
                  ConsoleLibrary.shared.isGame(file, inFolder: system),
                  GameNames.kind(of: file) == .game,
                  !accessories.contains((file as NSString).pathExtension.lowercased()) else { continue }
            games.append((system, file, to.path))
        }
        if !games.isEmpty { NewGameArt.shared.prepare(games, serial: serial) }
    }

    // MARK: conversione sul Thor

    var selectedThorNSZ: [FileItem] {
        selectedItems.filter { $0.source.isDevice && !$0.isDirectory && $0.fileExtension == "nsz" }
    }

    func requestThorConvert() {
        let list = selectedThorNSZ
        guard !list.isEmpty else { return }
        guard ThorConverter.isAvailable else {
            errorMessage = L("Manca il convertitore per il Thor: va compilato una volta con Scripts/build_thor_tools.sh.")
            return
        }
        pendingThorConvert = list
    }

    /// Una conversione per cartella; gli .nsp finiscono accanto agli .nsz.
    func confirmThorConvert(deleteOriginals: Bool) {
        guard let list = pendingThorConvert else { return }
        pendingThorConvert = nil
        for (dir, group) in Dictionary(grouping: list, by: { $0.parentPlace }) {
            let job = TransferJob(kind: .thorConvert,
                                  title: L("Converti sul Thor: \(describeNames(group)) → NSP"),
                                  sources: group, destination: dir, policy: .skip)
            job.deleteOriginals = deleteOriginals
            queue.enqueue(job)
        }
    }

    // MARK: preferiti

    func isFavorite(_ p: Place) -> Bool { favorites.contains { Self.sameFavorite($0, p) } }

    func toggleFavorite(_ p: Place) {
        if isFavorite(p) { favorites.removeAll { Self.sameFavorite($0, p) } }
        else { favorites.append(p) }
        saveFavorites()
    }

    private static func sameFavorite(_ a: Place, _ b: Place) -> Bool {
        a.path == b.path && a.source.isDevice == b.source.isDevice
    }

    private static func loadFavorites() -> [Place] {
        let raw = UserDefaults.standard.array(forKey: "favorites") as? [[String: String]] ?? []
        return raw.compactMap { d in
            guard let path = d["path"] else { return nil }
            return Place(source: d["src"] == "device" ? .device("") : .local, path: path)
        }
    }

    private func saveFavorites() {
        UserDefaults.standard.set(favorites.map { ["src": $0.source.isDevice ? "device" : "local", "path": $0.path] },
                                  forKey: "favorites")
    }

    // MARK: utilità

    func describeNames(_ items: [FileItem]) -> String {
        items.count == 1 ? L("«\(items[0].name)»") : L("\(items.count) elementi")
    }

    func describe(_ error: Error) -> String { (error as? LocalizedError)?.errorDescription ?? "\(error)" }

    // MARK: annulla / ripristina (⌘Z / ⇧⌘Z)

    /// Gestore di annullamento della finestra (lo passa `ExplorerView`): così valgono anche Composizione → Annulla.
    weak var undoManager: UndoManager?
    struct MovePair: Sendable { let source: FileSource; let from: String; let to: String; let isDirectory: Bool }

    /// Registra come annullabile una rinomina o uno spostamento già riuscito.
    func registerUndo(_ pairs: [MovePair], name: String) {
        guard let um = undoManager, !pairs.isEmpty else { return }
        um.registerUndo(withTarget: self) { m in MainActor.assumeIsolated { m.revert(pairs, name: name) } }
        um.setActionName(name)
    }

    /// Rimette le cose com'erano (in ordine inverso). Mai sovrascrivere: se al vecchio posto c'è già qualcosa, si ferma
    /// con un messaggio (`FileOps.move` rifiuta). L'operazione inversa diventa a sua volta annullabile (= Ripristina).
    private func revert(_ pairs: [MovePair], name: String) {
        let back = pairs.reversed().map { MovePair(source: $0.source, from: $0.to, to: $0.from, isDirectory: $0.isDirectory) }
        registerUndo(back, name: name)
        perform(L("Impossibile annullare «\(name)»")) {
            for p in back {
                let item = FileItem(source: p.source, name: RemotePath.name(p.from), path: p.from, isDirectory: p.isDirectory,
                                    size: 0, modified: .now)
                try await FileOps.run { try FileOps.move(item, to: p.to) }
                if p.source.isDevice { GameCollections.shared.moved(from: p.from, to: p.to) }
                self.listings[Place(source: p.source, path: RemotePath.parent(p.from))] = nil
                self.listings[Place(source: p.source, path: RemotePath.parent(p.to))] = nil
            }
            if back.contains(where: { $0.source.isDevice }) { await self.device.refresh() }
        }
    }

    /// Copia dal Mac al Thor riuscita (anche in parte): ⌘Z toglie dal Thor i file appena arrivati, dopo conferma e verifica.
    /// I file che ne hanno sostituito un altro non si possono annullare: restano.
    private func registerCopyUndo(_ job: TransferJob) {
        guard job.kind == .upload, !job.deleteOriginals, case .device(let serial) = job.destination.source, let steps = job.steps, let um = undoManager else { return }
        var items: [CopyUndo.Item] = [], folders: [String] = []
        for (i, st) in steps.enumerated() where job.completed.contains(i) && !job.notWritten.contains(i) {
            switch st.action {
            case .copyFile(let from, let to, let size) where !st.replaces && !from.source.isDevice && to.source.isDevice:
                items.append(CopyUndo.Item(local: from.path, remote: to.path, size: size))
            case .makeDirectory(let p) where p.source.isDevice: folders.append(p.path)
            default: break
            }
        }
        guard !items.isEmpty else { return }
        let redo: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            let again = TransferJob(kind: .upload, title: job.title, sources: job.sources, destination: job.destination, policy: .skip)
            again.renameMap = job.renameMap
            self.queue.enqueue(again)
        }
        registerCopyUndo(um, items: items, folders: folders, serial: serial, name: job.title, redo: redo)
    }

    private func registerCopyUndo(_ um: UndoManager, items: [CopyUndo.Item], folders: [String], serial: String, name: String,
                                  redo: @escaping @MainActor @Sendable () -> Void) {
        um.registerUndo(withTarget: self) { m in
            MainActor.assumeIsolated {
                um.registerUndo(withTarget: m) { _ in MainActor.assumeIsolated { redo() } }      // = Ripristina: copia di nuovo
                um.setActionName(name)
                // L'avviso fuori dall'annullamento in corso: una finestra modale lì dentro ne romperebbe i gruppi.
                Task { @MainActor in
                    guard m.confirmCopyUndo(items) else {
                        // rinunciato: ⌘Z si può premere di nuovo
                        m.registerCopyUndo(um, items: items, folders: folders, serial: serial, name: name, redo: redo)
                        return
                    }
                    m.perform(L("Impossibile annullare «\(name)»")) {
                        let r = try await FileOps.run { try CopyUndo.run(CopyUndo.Device(ADBClient(serial: serial)), items: items, folders: folders) }
                        for p in Set(items.map { RemotePath.parent($0.remote) } + folders.map { RemotePath.parent($0) }) {
                            m.listings[Place(source: .device(serial), path: p)] = nil
                        }
                        await m.device.refresh()
                        if !r.kept.isEmpty {
                            m.errorMessage = L("Rimasti sul Thor perché cambiati o senza originale sul Mac: ")
                                + r.kept.prefix(5).map { RemotePath.name($0.remote) }.joined(separator: ", ")
                                + (r.kept.count > 5 ? L(" e altri \(r.kept.count - 5)") : "")
                        }
                    }
                }
            }
        }
        um.setActionName(name)
    }

    private func confirmCopyUndo(_ items: [CopyUndo.Item]) -> Bool {
        let a = NSAlert()
        a.messageText = items.count == 1 ? L("Togliere dal Thor «\(RemotePath.name(items[0].remote))»?")
                                         : L("Togliere dal Thor i \(items.count) file appena copiati?")
        a.informativeText = L("Gli originali restano sul Mac. Android non ha il Cestino: tolgo solo i file ancora identici all'originale.")
        a.addButton(withTitle: L("Togli dal Thor"))
        a.addButton(withTitle: L("Annulla"))
        return a.runModal() == .alertFirstButtonReturn
    }

    private func perform(_ what: String, _ body: @escaping () async throws -> Void) {
        Task {
            do { try await body() } catch { errorMessage = "\(what): \(describe(error))" }
            await reload()
        }
    }
}

/// Flag di annullamento condiviso con il thread di ricerca.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var v = false
    var value: Bool { lock.lock(); defer { lock.unlock() }; return v }
    func set() { lock.lock(); v = true; lock.unlock() }
}
