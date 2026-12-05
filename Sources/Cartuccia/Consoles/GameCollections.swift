import SwiftUI
import AppKit
import CartucciaCore

/// Giochi preferiti e gruppi (raccolte) scelti dall'utente. Solo in Cartuccia, sul Mac: sul Thor non cambia nulla
/// (Cocoon non ne risente). Salvati in `Application Support/Cartuccia/raccolte.json`, per percorso del gioco sul Thor.
@MainActor
final class GameCollections: ObservableObject {
    static let shared = GameCollections()

    struct Stored: Codable {
        var favorites: [String] = []
        var groups: [Group] = []
        var recent: [Recent]? = nil
        var recentDate: Date? = nil
    }
    /// Gioco arrivato con l'ultimo Smistamento (per sistemarne subito le immagini).
    struct Recent: Codable, Equatable {
        var path: String
        var size: Int64
    }
    struct Group: Codable, Identifiable, Equatable {
        var name: String
        var paths: [String]
        var id: String { name }
    }

    @Published private(set) var favorites: Set<String> = []
    @Published private(set) var groups: [Group] = []
    /// «Appena caricati»: solo i giochi dell'ULTIMO Smistamento finito (sostituiti dal successivo).
    @Published private(set) var recent: [Recent] = []
    @Published private(set) var recentDate: Date?

    static var fileURL: URL { AppFolders.supportBase.appendingPathComponent(AppFolders.name, isDirectory: true).appendingPathComponent("raccolte.json") }

    private init() {
        if let d = try? Data(contentsOf: Self.fileURL), let s = try? JSONDecoder().decode(Stored.self, from: d) {
            favorites = Set(s.favorites)
            groups = s.groups
            recent = (s.recent ?? []).filter { !$0.path.contains("SelfTest/") }   // resti di un autotest, mai giochi veri
            recentDate = recent.isEmpty ? nil : s.recentDate
        }
    }

    private func save() {
        let s = Stored(favorites: favorites.sorted(), groups: groups, recent: recent, recentDate: recentDate)
        try? FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.fileURL, options: .atomic) }
    }

    // MARK: appena caricati

    func setRecent(_ games: [Recent]) {
        let games = games.filter { !$0.path.contains("SelfTest/") }
        guard !games.isEmpty else { return }
        recent = games
        recentDate = .now
        save()
    }

    // MARK: preferiti

    func isFavorite(_ path: String) -> Bool { favorites.contains(path) }

    /// Tutti preferiti → li toglie; altrimenti li aggiunge.
    func toggleFavorite(_ paths: [String]) {
        if paths.allSatisfy(favorites.contains) { paths.forEach { favorites.remove($0) } }
        else { paths.forEach { favorites.insert($0) } }
        save()
    }

    // MARK: gruppi

    func groups(containing path: String) -> [Group] { groups.filter { $0.paths.contains(path) } }

    func add(_ paths: [String], to name: String) {
        if let i = groups.firstIndex(where: { $0.name == name }) {
            for p in paths where !groups[i].paths.contains(p) { groups[i].paths.append(p) }
        } else {
            groups.append(Group(name: name, paths: paths))
        }
        save()
    }

    func remove(_ paths: [String], from name: String) {
        guard let i = groups.firstIndex(where: { $0.name == name }) else { return }
        groups[i].paths.removeAll { paths.contains($0) }
        save()
    }

    func rename(_ name: String, to newName: String) {
        let n = newName.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !groups.contains(where: { $0.name == n }),
              let i = groups.firstIndex(where: { $0.name == name }) else { return }
        groups[i].name = n
        save()
    }

    func deleteGroup(_ name: String) {
        groups.removeAll { $0.name == name }
        save()
    }

    /// Un gioco (o una cartella che contiene giochi) spostato o rinominato da Cartuccia: preferito e gruppi seguono
    /// il nuovo percorso.
    func moved(from old: String, to new: String) {
        func map(_ p: String) -> String? {
            if p == old { return new }
            if p.hasPrefix(old + "/") { return new + p.dropFirst(old.count) }
            return nil
        }
        var changed = false
        for f in favorites { if let n = map(f) { favorites.remove(f); favorites.insert(n); changed = true } }
        for i in groups.indices {
            for k in groups[i].paths.indices { if let n = map(groups[i].paths[k]) { groups[i].paths[k] = n; changed = true } }
        }
        if changed { save() }
        GameOriginStore.shared.moved(from: old, to: new)
        LaunchPrefsStore.shared.moved(from: old, to: new)
    }

    /// Da qualsiasi thread (coda dei trasferimenti).
    nonisolated static func noteMove(from old: String, to new: String) {
        Task { @MainActor in shared.moved(from: old, to: new) }
    }

    /// Chiede il nome di un gruppo (nuovo o da rinominare).
    static func askName(title: String, initial: String = "") -> String? {
        let a = NSAlert()
        a.messageText = title
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: L("Annulla"))
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        f.stringValue = initial
        f.placeholderString = L("Es. Pokémon, Da finire")
        a.accessoryView = f
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let n = f.stringValue.trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? nil : n
    }
}

/// Voci del tasto destro per i giochi selezionati: preferiti e gruppi.
struct CollectionMenu: View {
    @ObservedObject var store = GameCollections.shared
    let paths: [String]

    var body: some View {
        let allFav = !paths.isEmpty && paths.allSatisfy(store.favorites.contains)
        Button(allFav ? "Togli dai preferiti" : "Aggiungi ai preferiti ★") { store.toggleFavorite(paths) }
        Menu("Aggiungi al gruppo") {
            ForEach(store.groups) { g in
                Button(g.name) { store.add(paths, to: g.name) }
            }
            if !store.groups.isEmpty { Divider() }
            Button("Nuovo gruppo…") {
                if let n = GameCollections.askName(title: L("Nuovo gruppo di giochi")) { store.add(paths, to: n) }
            }
        }
        let inGroups = store.groups.filter { g in paths.contains { g.paths.contains($0) } }
        if !inGroups.isEmpty {
            Menu("Togli dal gruppo") {
                ForEach(inGroups) { g in Button(g.name) { store.remove(paths, from: g.name) } }
            }
        }
    }
}

/// Riga della Cartella ROM: Console · ★ Preferiti · gruppi. Un preferito o un gruppo mostra i suoi giochi da tutte le console.
struct CollectionFilterBar: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject var store = GameCollections.shared

    @State private var overflow = false

    var body: some View {
        if model.collection == ExplorerModel.recentCollection { recentHeader } else {
            VStack(alignment: .leading, spacing: 6) {
                bar
                // Gestione VISIBILE del gruppo aperto (prima solo nel tasto destro della pillola, che
                // il trascinamento della riga si mangiava): nome, rinomina, togli i selezionati, elimina.
                if let g = store.groups.first(where: { $0.name == model.collection }) { groupActions(g) }
                else if model.collection == ExplorerModel.favoritesCollection, !selectedPaths.isEmpty { favoriteActions }
            }
        }
    }

    /// Percorsi dei giochi selezionati nella vista.
    var selectedPaths: [String] { model.selectedItems.filter { $0.source.isDevice && !$0.isDirectory }.map(\.path) }

    func groupActions(_ g: GameCollections.Group) -> some View {
        let sel = selectedPaths.filter { g.paths.contains($0) }
        return HStack(spacing: 8) {
            Image(systemName: "folder.fill").foregroundStyle(Color.cartuccia)
            Text(g.name).font(.callout.weight(.semibold)).lineLimit(1)
            Text("\(g.paths.count) \(g.paths.count == 1 ? L("gioco") : L("giochi"))").font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if !sel.isEmpty {
                Button { store.remove(sel, from: g.name) } label: {
                    Label("Togli \(sel.count) dal gruppo", systemImage: "minus.circle")
                }
                .help("I giochi restano sul Thor: escono solo da questo gruppo")
                .modifier(BarKeyFocus(id: "gact.remove"))
            } else {
                Text("Seleziona giochi per toglierli dal gruppo").font(.caption).foregroundStyle(.secondary)
            }
            Button { renameGroup(g) } label: { Label("Rinomina…", systemImage: "pencil") }
                .modifier(BarKeyFocus(id: "gact.rename"))
            Button(role: .destructive) { deleteGroup(g) } label: { Label("Elimina gruppo…", systemImage: "trash") }
                .help("Elimina solo il gruppo: i giochi restano sul Thor")
                .modifier(BarKeyFocus(id: "gact.delete"))
        }
        .onAppear(perform: registerKeyActions)
        .controlSize(.small)
        .frame(height: 24)
    }

    var favoriteActions: some View {
        HStack(spacing: 8) {
            Spacer()
            Button { store.toggleFavorite(selectedPaths.filter(store.favorites.contains)) } label: {
                Label("Togli \(selectedPaths.count) dai preferiti", systemImage: "star.slash")
            }
            .modifier(BarKeyFocus(id: "fact.remove"))
        }
        .controlSize(.small)
        .frame(height: 24)
        .onAppear(perform: registerKeyActions)
    }

    /// Le stesse azioni per la tastiera (Invio sulla voce con il fuoco): leggono gruppo e selezione al momento.
    func registerKeyActions() {
        let bar = self
        func open() -> GameCollections.Group? { bar.store.groups.first { $0.name == bar.model.collection } }
        KeyNav.barActions["gact.remove"] = {
            guard let g = open() else { return }
            bar.store.remove(bar.selectedPaths.filter { g.paths.contains($0) }, from: g.name)
        }
        KeyNav.barActions["gact.rename"] = { if let g = open() { bar.renameGroup(g) } }
        KeyNav.barActions["gact.delete"] = { if let g = open() { bar.deleteGroup(g) } }
        KeyNav.barActions["fact.remove"] = {
            bar.store.toggleFavorite(bar.selectedPaths.filter(bar.store.favorites.contains))
        }
    }

    func renameGroup(_ g: GameCollections.Group) {
        guard let n = GameCollections.askName(title: L("Rinomina il gruppo «\(g.name)»"), initial: g.name), n != g.name else { return }
        if store.groups.contains(where: { $0.name == n }) {
            let a = NSAlert(); a.messageText = L("Esiste già un gruppo «\(n)»."); a.runModal(); return
        }
        if model.collection == g.name { model.collection = n }
        store.rename(g.name, to: n)
    }

    func deleteGroup(_ g: GameCollections.Group) {
        // Non tocca nessun file (i giochi restano): avviso che si può spegnere con «Non mostrare più».
        guard Hints.confirm(.groupDelete, title: L("Eliminare il gruppo «\(g.name)»?"),
                            text: L("Si toglie solo il gruppo: i \(g.paths.count) giochi restano sul Thor e in Cocoon."),
                            proceed: L("Elimina gruppo")) else { return }
        if model.collection == g.name { model.collection = nil }
        store.deleteGroup(g.name)
    }

    func newGroup() {
        let sel = selectedPaths
        guard let n = GameCollections.askName(title: sel.isEmpty ? L("Nuovo gruppo di giochi") : L("Nuovo gruppo con \(sel.count) giochi")) else { return }
        if store.groups.contains(where: { $0.name == n }) {
            let a = NSAlert(); a.messageText = L("Esiste già un gruppo «\(n)»."); a.runModal(); return
        }
        store.add(sel, to: n)
        model.collection = n
    }

    /// «Appena caricati»: una pagina a sé (come la Cartella ROM) con i giochi dell'ultimo Smistamento.
    var recentHeader: some View {
        HStack(spacing: 10) {
            Button { model.collection = nil } label: {
                Label("Cartella ROM", systemImage: "chevron.left").font(.callout.weight(.semibold))
            }
            .buttonStyle(.plain).foregroundStyle(Color.cartuccia)
            Divider().frame(height: 16)
            Image(systemName: "tray.and.arrow.down.fill").foregroundStyle(ThorHome.yellow)
            Text("Appena caricati").font(.headline)
            Text("\(store.recent.count) \(store.recent.count == 1 ? L("file") : L("file"))" + (store.recentDate.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""))
                .font(.callout).foregroundStyle(.secondary)
            Spacer()
            Text("Seleziona un gioco per cambiarne le immagini").font(.caption).foregroundStyle(.secondary)
        }
        .frame(height: 24)
    }

    var bar: some View {
        HStack(spacing: 6) {
            chip(L("Consoles"), count: nil, value: nil, symbol: "square.grid.2x2")
            chip(L("Preferiti"), count: store.favorites.count, value: ExplorerModel.favoritesCollection, symbol: "star.fill")

            if !store.groups.isEmpty {
                Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 1, height: 16).padding(.horizontal, 2)
            }
            // Tanti gruppi: si scorrono trascinandoli (clic e tieni premuto, come una barra di scorrimento) o col
            // trackpad/rotellina; sfumature ai lati finché c'è altro; il menu ▾ li elenca tutti.
            GeometryReader { _ in
                HStack(spacing: 6) {
                    ForEach(store.groups) { g in
                        chip(g.name, count: g.paths.count, value: g.name, symbol: "folder")
                            .contextMenu { groupMenu(g) }
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("chipRow")) } action: { chipFrames[g.name] = $0 }
                    }
                }
                .fixedSize()
                .coordinateSpace(name: "chipRow")
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in contentWidth = w; updateOverflow() }
                .offset(x: -offset)
            }
            .frame(height: 24)
            .clipped()
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in viewWidth = w; updateOverflow(); clamp() }
            // Trascinando (anche partendo da una pillola) la riga scorre; un clic senza movimento resta un clic.
            .highPriorityGesture(DragGesture(minimumDistance: 4)
                .onChanged { v in
                    if dragStart == nil { dragStart = offset }
                    offset = (dragStart ?? 0) - v.translation.width
                    clamp()
                }
                .onEnded { _ in dragStart = nil })
            .onContinuousHover { phase in
                if case .active = phase { installWheel() } else { removeWheel() }
            }
            .onDisappear { removeWheel() }
            .mask(HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(canLeft ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 28)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(canRight ? 0 : 1)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 28)
            })
            .onChange(of: model.collection) { _, c in
                // Gruppo scelto dal menu ▾: lo porta in vista.
                guard let c, let f = chipFrames[c] else { return }
                if f.minX < offset || f.maxX > offset + viewWidth {
                    withAnimation(.smooth(duration: 0.3)) { offset = f.midX - viewWidth / 2; clamp() }
                }
            }
            Button(action: newGroup) {
                Image(systemName: "plus").font(.system(size: 10, weight: .bold))
                    .frame(width: 24, height: 22)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Nuovo gruppo (con i giochi selezionati, se ce ne sono)")
            if overflow || !store.groups.isEmpty {
                Menu {
                    ForEach(store.groups) { g in
                        Button { model.collection = g.name } label: { Text("\(g.name)  \(g.paths.count)") }
                    }
                    if !store.groups.isEmpty { Divider() }
                    Button("Nuovo gruppo…", action: newGroup)
                    if let g = store.groups.first(where: { $0.name == model.collection }) {
                        Button("Rinomina «\(g.name)»…") { renameGroup(g) }
                        Button("Elimina «\(g.name)»…", role: .destructive) { deleteGroup(g) }
                    }
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
                        .frame(width: 24, height: 22)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                        .contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .help("Tutti i gruppi (\(store.groups.count))")
            }
        }
    }

    @State private var offset: CGFloat = 0
    @State private var dragStart: CGFloat?
    @State private var chipFrames: [String: CGRect] = [:]
    @State private var wheel: Any?
    var canLeft: Bool { overflow && offset > 1 }
    var canRight: Bool { overflow && offset < contentWidth - viewWidth - 1 }

    func clamp() { offset = min(max(0, offset), max(0, contentWidth - viewWidth)) }

    /// Rotellina o trackpad sopra la riga: scorre in orizzontale (anche con lo scorrimento verticale del mouse).
    func installWheel() {
        guard wheel == nil else { return }
        wheel = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { e in
            guard overflow else { return e }
            let d = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) ? e.scrollingDeltaX : e.scrollingDeltaY
            guard d != 0 else { return e }
            offset -= d * (e.hasPreciseScrollingDeltas ? 1 : 8)
            clamp()
            return nil
        }
    }
    func removeWheel() {
        if let w = wheel { NSEvent.removeMonitor(w) }
        wheel = nil
    }

    @State private var contentWidth: CGFloat = 0
    @State private var viewWidth: CGFloat = 0
    func updateOverflow() { overflow = contentWidth > viewWidth + 1 }

    @ViewBuilder func groupMenu(_ g: GameCollections.Group) -> some View {
        Button("Rinomina…") { renameGroup(g) }
        Button("Elimina il gruppo…", role: .destructive) { deleteGroup(g) }
    }

    func chip(_ title: String, count: Int?, value: String?, symbol: String) -> some View {
        let on = model.collection == value
        return Button { model.collection = value } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                Text(title).lineLimit(1)
                if let count { Text("\(count)").foregroundStyle(on ? Color.white.opacity(0.8) : .secondary) }
            }
            .font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(on ? Color.white : Color.primary)
            .background(Capsule().fill(on ? Color.cartuccia : Color.primary.opacity(0.07)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(BarKeyFocus(id: "coll." + (value ?? "")))
    }
}
