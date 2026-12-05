import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ADBKit
import CartucciaCore

/// "Cambia immagine": immagini online (copertina, titolo, gioco), quelle di Cocoon o un file del Mac.
/// Anteprima con la cornice della console; opzionalmente applica l'immagine anche in Cocoon.
struct ArtPickerSheet: View {
    @ObservedObject var store = GameArtStore.shared
    @ObservedObject var sources = ArtSources.shared
    @ObservedObject var sync = CocoonSync.shared
    /// Cartella console (id del sistema), nome della ROM senza estensione, nome del file e titolo mostrato.
    let system: String
    let romBase: String
    let fileName: String
    let title: String
    /// ROM non ancora sul Thor (es. appena patchata): la scelta resta in Cartuccia e arriva sul Thor con la ROM.
    var deferCocoon = false
    let close: () -> Void

    init(item: FileItem, close: @escaping () -> Void) {
        self.system = RemotePath.name(RemotePath.parent(item.path))
        self.romBase = (item.name as NSString).deletingPathExtension
        self.fileName = item.name
        self.title = item.displayName
        self.close = close
    }

    init(system: String, fileName: String, title: String, deferCocoon: Bool, close: @escaping () -> Void) {
        self.system = system
        self.romBase = (fileName as NSString).deletingPathExtension
        self.fileName = fileName
        self.title = title
        self.deferCocoon = deferCocoon
        self.close = close
    }

    @State private var candidates: [GameArtStore.Candidate] = []
    @State private var previews: [ArtSource: NSImage] = [:]
    @State private var flats: [ArtSource: NSImage] = [:]
    @State private var selections: [ArtRole: ArtSource] = [:]
    @State private var touched = Set<ArtRole>()
    @State var role: ArtRole = .icon
    @State private var loading = true
    @State private var working = false
    @State private var message: String?
    @State private var dropTargeted = false
    @State private var searchingWeb = false
    @State private var applyError: String?
    @State private var query = ""
    @State private var expanded: Set<String> = ["Cocoon"]

    /// Scelta per il ruolo corrente (icona, logo o sfondo).
    var selected: ArtSource? {
        get { selections[role] }
        nonmutating set { selections[role] = newValue; touched.insert(role) }
    }

    func preview(_ s: ArtSource) -> NSImage? { role == .icon ? previews[s] : flats[s] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $role) {
                ForEach(ArtRole.allCases) { r in Text(r.label).tag(r) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("Icona: nella griglia · Logo e Sfondo: nel pannello Gioco")
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(Color.secondary.opacity(0.08))
                    if let s = selected, let img = preview(s) {
                        Image(nsImage: img).resizable().scaledToFit().padding(10)
                    } else if loading {
                        ProgressView()
                    } else {
                        Image(systemName: "photo").font(.largeTitle).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 200, height: 200)
                .overlay {
                    if dropTargeted { RoundedRectangle(cornerRadius: 14).stroke(Color.cartuccia, lineWidth: 3) }
                }
                .dropDestination(for: URL.self) { urls, _ in
                    guard let u = urls.first(where: { NSImage(contentsOf: $0) != nil }) else { return false }
                    useMacFile(u)
                    return true
                } isTargeted: { dropTargeted = $0 }
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.title3.bold()).lineLimit(2)
                    Text(selected?.label ?? L("Nessuna immagine selezionata")).foregroundStyle(.secondary)
                    if case .online(_, let name)? = selected {
                        Text(name).font(.caption).foregroundStyle(.tertiary).lineLimit(2)
                    }
                    Spacer()
                    Button("Scegli dal Mac…") { chooseFromMac() }
                    Text("…oppure trascina un'immagine sull'anteprima.").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 8) {
                Text("Fonti").font(.headline)
                Spacer()
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Nome da cercare online", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 300)
                    .onSubmit { Task { await research() } }
                    .help("Cambia il nome con cui si cercano le immagini su Libretro, LaunchBox e SteamGridDB (es. il titolo inglese). Invio per cercare.")
                Button("Cerca") { Task { await research() } }
                if query.trimmingCharacters(in: .whitespaces) != romBase {
                    Button { query = romBase; Task { await research() } } label: { Image(systemName: "arrow.uturn.backward") }
                        .iconHelp(L("Torna al nome della ROM"))
                        .buttonStyle(.borderless)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Self.providers, id: \.self) { p in providerSection(p) }
                }
            }
            .frame(minHeight: 160)
            HStack(spacing: 8) {
                if searchingWeb { ProgressView().controlSize(.small); Text("Cerco su LaunchBox e SteamGridDB…") }
                else { Text(webSummary) }
                Spacer()
                if !sources.launchBoxReady { LaunchBoxStatusRow().fixedSize() }
                Button("Fonti…") { close(); AppSettings.open() }
            }
            .font(.caption).foregroundStyle(.secondary)
            if !loading && !searchingWeb && candidates.isEmpty {
                Text(Thumbnails.repos[ConsoleLibrary.systemID(system)] == nil
                     ? "Per questa console non ci sono immagini online: scegline una dal Mac."
                     : "Nessuna immagine trovata online per questo nome: scegline una dal Mac.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            if deferCocoon {
                Text("Le immagini scelte arrivano sul Thor insieme alla ROM, e le grafiche automatiche non le sostituiscono.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
            Toggle(sync.cocoonPath(role: role, system: system, romBase: romBase) != nil
                   ? "Applica anche in Cocoon (sostituisce l'immagine attuale; «Applica ora» svuoterà la cache)"
                   : "Applica anche in Cocoon tramite la cartella ES-DE (sostituisce l'immagine attuale; basta riavviare Cocoon)",
                   isOn: $sync.applyByDefault)
            .toggleStyle(.cartucciaCheckbox)
                .font(.caption)
            }
            if let message { Text(message).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Button("Predefinita") {
                    store.setChoice(nil, system: system, romBase: romBase, role: role)
                    touched.remove(role)
                    Task { selections[role] = await store.defaultSource(role: role, system: system, romBase: romBase) }
                }
                .iconHelp(L("Torna all'immagine scelta automaticamente"))
                Spacer()
                Button("Annulla", role: .cancel) { close() }.keyboardShortcut(.cancelAction)
                Button(working ? L("Applico…") : L("Usa queste immagini")) { Task { await apply() } }
                    .buttonStyle(.borderedProminent)
                    .disabled((touched.isEmpty && !(sync.applyByDefault && hasChoices && !deferCocoon)
                               && query.trimmingCharacters(in: .whitespaces) == store.searchName(system: system, romBase: romBase)) || working)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 680, height: 720)
        .task { await load() }
        .alert("Non sono riuscito ad applicare tutto in Cocoon", isPresented: Binding(get: { applyError != nil }, set: { if !$0 { applyError = nil } })) {
            Button("OK") { applyError = nil; close() }
        } message: {
            Text((applyError ?? "") + L("\n\nIn Cartuccia la scelta è salvata comunque."))
        }
        .onChange(of: role) { _, r in if let s = selections[r] { expanded.insert(Self.provider(s)) } }
        .onChange(of: sources.launchBoxReady) { _, ready in if ready { Task { await loadWeb() } } }
    }

    var webSummary: String {
        var on: [String] = ["libretro", "Cocoon"]
        if sources.launchBoxReady { on.append("LaunchBox") }
        if !sources.keys.steamGridKey.isEmpty { on.append("SteamGridDB") }
        return L("Fonti attive: ") + on.joined(separator: " · ")
    }

    func loadWeb() async {
        searchingWeb = true
        let web = await store.webCandidates(system: system, romBase: romBase, fileName: fileName)
        for c in web where !candidates.contains(where: { $0.source == c.source }) { candidates.append(c) }
        searchingWeb = false
        for c in web { await loadPreview(c.source) }
        candidates.removeAll { previews[$0.source] == nil && !selections.values.contains($0.source) }
    }

    /// Riepilogo: per ogni ruolo cosa si usa e se in Cocoon cambia qualcosa.
    var summary: String {
        ArtRole.allCases.map { r in
            guard let s = selections[r] else { return "\(r.label): —" }
            return "\(r.label): \(s.label)"
        }.joined(separator: " · ")
    }

    /// Nuova ricerca online con il nome scritto (Cocoon e «Dal Mac» restano).
    /// Il nome si salva solo confermando con «Usa queste immagini».
    func research() async {
        let typed = query.trimmingCharacters(in: .whitespaces)
        let q = typed.isEmpty ? romBase : typed
        candidates.removeAll { c in
            let p = Self.provider(c.source)
            return p != "Cocoon" && p != "Dal Mac" && !selections.values.contains(c.source)
        }
        let online = await store.candidates(system: system, romBase: romBase, query: q)
            .filter { Self.provider($0.source) == "Libretro" }
        for c in online where !candidates.contains(where: { $0.source == c.source }) { candidates.append(c) }
        for c in online { await loadPreview(c.source) }
        searchingWeb = true
        let web = await store.webCandidates(system: system, romBase: romBase, fileName: fileName, query: q)
        for c in web where !candidates.contains(where: { $0.source == c.source }) { candidates.append(c) }
        searchingWeb = false
        for p in ["Libretro", "LaunchBox", "SteamGridDB"] { expanded.insert(p) }
        for c in web { await loadPreview(c.source) }
        candidates.removeAll { previews[$0.source] == nil && !selections.values.contains($0.source) }
    }

    func load() async {
        if query.isEmpty { query = store.searchName(system: system, romBase: romBase) }
        candidates = await store.candidates(system: system, romBase: romBase)
        for r in ArtRole.allCases where selections[r] == nil {
            selections[r] = await store.defaultSource(role: r, system: system, romBase: romBase)
        }
        for s in selections.values where !candidates.contains(where: { $0.source == s }) {
            candidates.insert(GameArtStore.Candidate(source: s), at: 0)
        }
        loading = false
        if let s = selections[role] { expanded.insert(Self.provider(s)) }
        async let web: Void = loadWeb()
        for c in candidates { await loadPreview(c.source) }
        await web
        // Le alternative online che non esistono (es. nessuna schermata) spariscono.
        candidates.removeAll { previews[$0.source] == nil && !selections.values.contains($0.source) && !isWeb($0.source) }
    }

    static let providers = ["Cocoon", "Libretro", "LaunchBox", "SteamGridDB", "Dal Mac"]

    static func provider(_ s: ArtSource) -> String {
        switch s {
        case .cocoon: return "Cocoon"          // identificatori (titolo tradotto con LD)
        case .online: return "Libretro"
        case .web(let p, _, _): return p
        case .custom: return "Dal Mac"
        }
    }

    /// Etichetta breve dentro la sezione (la fonte è già nel titolo).
    static func kindLabel(_ s: ArtSource) -> String {
        switch s {
        case .web(_, let k, _): return ArtSource.kindName(k)
        case .cocoon(let p): return RemotePath.name(RemotePath.parent(p))
        default: return s.label
        }
    }

    @ViewBuilder func providerSection(_ p: String) -> some View {
        let list = candidates.filter { Self.provider($0.source) == p && GameArtStore.fits($0.source, role: role) }
        let inactive = inactiveReason(p)
        DisclosureGroup(isExpanded: Binding(get: { expanded.contains(p) },
                                            set: { if $0 { expanded.insert(p) } else { expanded.remove(p) } })) {
            if list.isEmpty {
                Text(inactive ?? (p == "Dal Mac" ? L("Usa «Scegli dal Mac…» o trascina un'immagine sull'anteprima.") : L("Nessuna immagine trovata.")))
                    .font(.caption).foregroundStyle(.secondary).padding(.vertical, 4)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 10) {
                    ForEach(list) { c in tile(c) }
                }
                .padding(.vertical, 4)
            }
        } label: {
            HStack {
                Text(LD(p)).font(.subheadline.bold())
                if !list.isEmpty { Text("\(list.count)").font(.caption).foregroundStyle(.secondary) }
                else if inactive != nil { Text("non attiva").font(.caption).foregroundStyle(.tertiary) }
                if p == "LaunchBox" || p == "SteamGridDB", searchingWeb, list.isEmpty, inactive == nil {
                    ProgressView().controlSize(.mini)
                }
            }
        }
    }

    func inactiveReason(_ p: String) -> String? {
        switch p {
        case "LaunchBox": return sources.launchBoxReady ? nil : L("Scarica il database LaunchBox da Fonti… (una volta sola).")
        case "SteamGridDB": return sources.keys.steamGridKey.isEmpty ? L("Serve la chiave API: Fonti…") : nil
        case "Libretro": return Thumbnails.repos[ConsoleLibrary.systemID(system)] == nil ? L("Libretro non ha immagini per questa console.") : nil
        default: return nil
        }
    }

    func tile(_ c: GameArtStore.Candidate) -> some View {
        tileButton(c)
        .overlay(alignment: .topTrailing) {
            if case .custom = c.source {
                Button { deleteCustom(c.source) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.black.opacity(0.65))
                }
                .buttonStyle(.plain)
                .iconHelp(L("Cancella questa immagine dal Mac"))
                .offset(x: 4, y: -4)
            }
        }
    }

    func deleteCustom(_ s: ArtSource) {
        store.deleteCustom(s, system: system, romBase: romBase)
        candidates.removeAll { $0.source == s }
        previews[s] = nil
        flats[s] = nil
        for r in ArtRole.allCases where selections[r] == s {
            touched.remove(r)
            Task { selections[r] = await store.defaultSource(role: r, system: system, romBase: romBase) }
        }
    }

    func tileButton(_ c: GameArtStore.Candidate) -> some View {
        Button { selected = c.source } label: {
            VStack(spacing: 4) {
                ZStack {
                    if let img = preview(c.source) {
                        Image(nsImage: img).resizable().scaledToFit()
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .frame(width: 96, height: 96)
                Text(Self.kindLabel(c.source)).font(.caption2).lineLimit(1)
            }
            .padding(4)
            .background(selected == c.source ? Color.cartuccia.opacity(0.25) : .clear,
                        in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    var hasChoices: Bool { ArtRole.allCases.contains { store.choice(system: system, romBase: romBase, role: $0) != nil } }

    func isWeb(_ s: ArtSource) -> Bool { if case .web = s { return true }; return false }

    func loadPreview(_ s: ArtSource) async {
        guard previews[s] == nil, let flat = await store.image(for: s, system: system) else { return }
        flats[s] = flat
        previews[s] = await store.framed(flat, system: system)
    }

    func chooseFromMac() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.prompt = L("Usa questa immagine")
        if p.runModal() == .OK, let u = p.url { useMacFile(u) }
    }

    func useMacFile(_ u: URL) {
        guard let src = store.importCustom(u, system: system, romBase: romBase, role: role) else { return }
        if !candidates.contains(where: { $0.source == src }) { candidates.insert(GameArtStore.Candidate(source: src), at: 0) }
        previews[src] = nil
        flats[src] = nil
        selected = src
        Task { await loadPreview(src) }
    }

    func apply() async {
        working = true
        defer { working = false }
        store.setSearchName(query, system: system, romBase: romBase)
        for r in touched { store.setChoice(selections[r], system: system, romBase: romBase, role: r) }
        var errors: [String] = []
        if sync.applyByDefault, !deferCocoon, let serial = store.serial {
            let client = ADBClient(serial: serial)
            // Tutte le immagini scelte in Cartuccia (anche quelle scelte in passato), non solo quelle toccate ora;
            // si salta solo se la scelta È già il file di Cocoon.
            for r in ArtRole.allCases where touched.contains(r) || store.choice(system: system, romBase: romBase, role: r) != nil {
                // Gioco modificato a mano in Cocoon → si riscrive il suo file; altrimenti → cartella ES-DE.
                guard let src = selections[r] else { continue }
                guard let img = await store.image(for: src, system: system, maxSize: r == .hero ? 2400 : 1024) else {
                    errors.append(L("\(r.label): immagine non disponibile")); continue
                }
                do { try await sync.applyAuto(img, role: r, system: system, romBase: romBase, client: client) }
                catch { errors.append("\(r.label): " + ((error as? LocalizedError)?.errorDescription ?? "\(error)")) }
            }
        }
        if errors.isEmpty { close() } else { applyError = errors.joined(separator: "\n") }
    }



}

/// Menu Vista → Immagini dei giochi.
struct GameArtMenu: View {
    @ObservedObject var store = GameArtStore.shared

    var body: some View {
        Menu("Immagini dei giochi") {
            Toggle("Preferisci le immagini online a quelle di Cocoon", isOn: $store.preferOnline)
                .toggleStyle(.cartucciaCheckbox)
            Toggle("Cornici a cartuccia/disco", isOn: $store.useFrames)
                .toggleStyle(.cartucciaCheckbox)
            if !store.overlayPacks.isEmpty {
                Picker("Cornici", selection: Binding(get: { store.overlayPackID ?? "" },
                                                     set: { store.overlayPackID = $0 })) {
                    ForEach(store.overlayPacks.keys.sorted(), id: \.self) { p in
                        Text("\(p.components(separatedBy: "-").dropLast().joined(separator: " ").capitalized) (\(store.overlayPacks[p]?.count ?? 0))").tag(p)
                    }
                }
            }
            Text("Immagini online: libretro-thumbnails, LaunchBox, SteamGridDB · cornici: pacchetti di Cocoon sul Thor")
        }
    }
}
