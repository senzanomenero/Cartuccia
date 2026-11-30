import SwiftUI
import AppKit

/// Navigazione da tastiera di tutta la finestra.
/// Gestita a mano con un monitor locale: su macOS il Tab di SwiftUI raggiunge le viste solo con la «navigazione da
/// tastiera» attiva in Impostazioni di Sistema.
/// - Tab / ⇧Tab: barra laterale → schede della panoramica (se è davanti) o cartella → di nuovo barra laterale.
/// - Barra laterale: ↑↓ scorrono le righe e le aprono subito (come il Finder), → passa al contenuto.
/// - Schede: frecce scorrono, Invio/spazio aprono. Esc toglie il fuoco.
/// - Cartella: ↑ dalla prima riga sale alle barre (ricerca, filtri, Console/Preferiti/gruppi); ←→ scelgono subito,
///   apri/chiudi e interruttori con Invio o spazio; ↓ dall'ultima barra torna nella cartella.
@MainActor final class KeyNav: ObservableObject {
    static let shared = KeyNav()

    @Published var sidebarFocus: String?
    @Published var cardFocus: ThorHome.Card?
    /// Cresce quando il fuoco deve passare alla cartella (griglia o elenco).
    @Published var contentFocusTick = 0
    /// Voce delle barre sopra la cartella (ricerca, Giochi/Update/DLC/Tutti, Console/Preferiti/gruppi) con il fuoco.
    @Published var barFocus: String?
    /// Cresce quando dalle barre si scende nella cartella: la griglia (o l'elenco) seleziona il primo elemento.
    @Published var gridEnterTick = 0

    /// Azioni delle voci-pulsante delle barre (Togli dal gruppo, Rinomina, Elimina…), registrate dalle viste.
    static var barActions: [String: () -> Void] = [:]
    /// Ordine delle righe della barra laterale (aggiornato dalla barra stessa).
    var sidebarOrder: [String] = []
    static let thorID = "#thor", cartucciaID = "#cartuccia", streamID = "#stream"

    fileprivate weak var model: ExplorerModel?
    private var keyMonitor: Any?
    private var mouseMonitor: Any?

    private enum Stop: Equatable { case sidebar, card(ThorHome.Card), content }

    func install(model: ExplorerModel) {
        self.model = model
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            // solo la finestra principale (niente fogli, avvisi, Quick Look, pannello della barra) e nessun campo di testo
            guard let w = e.window, w.isKeyWindow, !(w is NSPanel), w.sheetParent == nil, w.attachedSheet == nil,
                  e.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return e }
            if w.firstResponder is NSText {
                // ↓ nel campo di ricerca (con del testo): si scende alle barre dei risultati, come nel Finder
                // ↓ nel campo di ricerca: alle barre dei risultati, come nel Finder.
                // Esc: esce dal campo (la ricerca resta) e la tastiera torna a muoversi tra barre e cartella.
                let done = MainActor.assumeIsolated { () -> Bool in
                    guard e.keyCode == 125 || e.keyCode == 53, let m = KeyNav.shared.model, m.thorPanel == nil,
                          m.renamingID == nil, KeyNav.isSearchField(w.firstResponder) else { return false }
                    if e.keyCode == 125 && m.filterText.isEmpty { return false }
                    w.makeFirstResponder(nil)
                    if !m.filterText.isEmpty, let row = KeyNav.shared.barRows(m).first {
                        KeyNav.shared.barFocus = KeyNav.shared.chosen(in: row, m)
                    } else { KeyNav.shared.contentFocusTick &+= 1 }
                    return true
                }
                return done ? nil : e
            }
            let handled = MainActor.assumeIsolated { KeyNav.shared.handle(e) }
            return handled ? nil : e
        }
        // Un clic con il mouse toglie il fuoco della tastiera (l'evento prosegue invariato).
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { e in
            if !(e.window is NSPanel) {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        let k = KeyNav.shared
                        if k.sidebarFocus != nil { k.sidebarFocus = nil }
                        if k.cardFocus != nil { k.cardFocus = nil }
                        if k.barFocus != nil { k.barFocus = nil }
                    }
                }
            }
            return e
        }
    }

    /// La riga della barra laterale che corrisponde a dove si è (per una sottocartella: la riga che la contiene).
    func currentSidebarID(_ m: ExplorerModel) -> String? {
        switch m.thorPanel {
        case .cartuccia: return Self.cartucciaID
        case .stream: return Self.streamID
        case .some: return Self.thorID
        case nil:
            guard let p = m.place?.path else { return sidebarOrder.first }
            if sidebarOrder.contains(p) { return p }
            return sidebarOrder.filter { !$0.hasPrefix("#") && p.hasPrefix($0 + "/") }
                .max { $0.count < $1.count } ?? sidebarOrder.first
        }
    }

    private func handle(_ e: NSEvent) -> Bool {
        guard let m = model, m.serial != nil else { return false }
        let toolOpen = HealthModel.shared.pageOpen || CleanupModel.shared.pageOpen
            || AppsModel.shared.pageOpen || SavesModel.shared.pageOpen
        let onOverview = m.thorPanel == .status && !toolOpen
        if !onOverview, cardFocus != nil { cardFocus = nil }
        let shift = e.modifierFlags.contains(.shift)
        if barFocus != nil, m.thorPanel != nil { barFocus = nil }
        if barFocus != nil, e.keyCode != 48, let r = handleBar(e, m) { return r }
        // Elenco: ↑ sulla prima riga sale alle barre (come la griglia)
        if e.keyCode == 126, !shift, sidebarFocus == nil, cardFocus == nil, m.thorPanel == nil,
           let t = e.window?.firstResponder as? NSTableView, t.selectedRow <= 0, enterBars() { return true }

        switch e.keyCode {
        case 48:   // Tab / ⇧Tab
            var stops: [Stop] = [.sidebar]
            if onOverview { stops += ThorHome.Card.allCases.map { .card($0) } }
            if m.thorPanel == nil { stops.append(.content) }
            let now: Stop? = sidebarFocus != nil ? .sidebar
                : cardFocus.map { .card($0) } ?? (m.thorPanel == nil ? .content : nil)
            let n: Int
            if let now, let i = stops.firstIndex(of: now) {
                n = (i + (shift ? stops.count - 1 : 1)) % stops.count
            } else { n = shift ? stops.count - 1 : 0 }
            go(stops[n], m)
            return true

        case 125, 126:   // ↓ ↑
            if sidebarFocus != nil { moveSidebar(e.keyCode == 125 ? 1 : -1); return true }
            if cardFocus != nil { moveCard(e.keyCode == 125 ? 2 : -2); return true }
            return false
        case 123, 124:   // ← →
            if sidebarFocus != nil {
                if e.keyCode == 124 {   // → passa al contenuto
                    if onOverview { go(.card(ThorHome.Card.allCases[0]), m) }
                    else if m.thorPanel == nil { go(.content, m) }
                }
                return true
            }
            if cardFocus != nil {
                if e.keyCode == 123, cardFocus == ThorHome.Card.allCases.first { go(.sidebar, m) }
                else { moveCard(e.keyCode == 124 ? 1 : -1) }
                return true
            }
            return false

        case 36, 76, 49:   // Invio, Invio del tastierino, spazio
            if let id = sidebarFocus { activate(id, m); return true }
            if let c = cardFocus, let act = CardFocus.actions[c] { act(); return true }
            return false

        case 53:   // Esc
            guard sidebarFocus != nil || cardFocus != nil else { return false }
            withAnimation(.smooth(duration: 0.15)) { sidebarFocus = nil; cardFocus = nil }
            return true
        default:
            // con il fuoco nella barra laterale le lettere non finiscono nella cartella (invisibile al fuoco)
            return sidebarFocus != nil && !(e.characters ?? "").isEmpty
        }
    }

    private func go(_ s: Stop, _ m: ExplorerModel) {
        barFocus = nil
        withAnimation(.smooth(duration: 0.15)) {
            switch s {
            case .sidebar: sidebarFocus = currentSidebarID(m); cardFocus = nil
            case .card(let c): cardFocus = c; sidebarFocus = nil
            case .content: sidebarFocus = nil; cardFocus = nil
            }
        }
        if s == .content { contentFocusTick &+= 1 }
    }

    private func moveSidebar(_ d: Int) {
        guard !sidebarOrder.isEmpty else { return }
        let i = sidebarFocus.flatMap { sidebarOrder.firstIndex(of: $0) } ?? 0
        let n = min(max(i + d, 0), sidebarOrder.count - 1)
        guard n != i || sidebarFocus == nil else { return }
        withAnimation(.smooth(duration: 0.12)) { sidebarFocus = sidebarOrder[n] }
        // come nel Finder: la voce si apre subito (Invio resta valido)
        if let m = model { activate(sidebarOrder[n], m) }
    }

    private func moveCard(_ d: Int) {
        let all = ThorHome.Card.allCases
        guard let c = cardFocus, let i = all.firstIndex(of: c) else { return }
        let n = min(max(i + d, 0), all.count - 1)
        withAnimation(.smooth(duration: 0.15)) { cardFocus = all[n] }
    }

    private func activate(_ id: String, _ m: ExplorerModel) {
        switch id {
        case Self.thorID: instant { m.openThorPage() }
        case Self.cartucciaID: instant { m.thorPanel = .cartuccia }
        case Self.streamID: instant { m.thorPanel = .stream }
        default:
            guard let serial = m.serial else { return }
            instant { m.navigate(to: Place(source: .device(serial), path: id)) }
        }
    }

    // MARK: barre sopra la cartella

    /// Righe delle barre dall'alto in basso, come appaiono (vedi `ExplorerView.detail`).
    func barRows(_ m: ExplorerModel) -> [[String]] {
        var rows: [[String]] = []
        if !m.filterText.isEmpty {
            // ambiti e gruppi dei risultati sulla stessa linea ma tappe distinte: ↓ passa dagli uni agli altri
            // (prima per arrivare a «In questa cartella» si attraversavano Globale e Giochi, che lanciavano la ricerca)
            rows.append(["scope.folder", "scope.global", "scope.games"])
            if m.searchScope == .folder && m.searchResults != nil { rows.append(["res.local", "res.sub"]) }
        }
        let groups = GameCollections.shared.groups
        if m.inConsoleFolder {
            var r = ExplorerModel.ContentFilter.allCases.map { "filter." + $0.rawValue }
            if m.viewMode == .icons && !groups.isEmpty { r.append("toggle.groups") }
            rows.append(r)
        } else if m.isROMRoot && m.searchResults == nil && m.collection != ExplorerModel.recentCollection {
            rows.append(["coll.", "coll." + ExplorerModel.favoritesCollection] + groups.map { "coll." + $0.name })
            // sotto: le azioni del gruppo aperto (o dei preferiti con giochi selezionati)
            let sel = m.selectedItems.filter { $0.source.isDevice && !$0.isDirectory }.map(\.path)
            if let g = groups.first(where: { $0.name == m.collection }) {
                rows.append((sel.contains(where: g.paths.contains) ? ["gact.remove"] : []) + ["gact.rename", "gact.delete"])
            } else if m.collection == ExplorerModel.favoritesCollection, !sel.isEmpty {
                rows.append(["fact.remove"])
            }
        }
        return rows
    }

    /// La voce già scelta di una riga (dove arriva il fuoco), altrimenti la prima.
    fileprivate func chosen(in row: [String], _ m: ExplorerModel) -> String {
        let candidates: [String] = [
            "scope." + { switch m.searchScope { case .folder: "folder"; case .global: "global"; case .games: "games" } }(),
            "filter." + m.contentFilter.rawValue,
            "coll." + (m.collection ?? ""),
        ]
        return row.first(where: candidates.contains) ?? row[0]
    }

    /// Dalla cartella (prima riga) si sale all'ultima barra. false = nessuna barra.
    @discardableResult func enterBars() -> Bool {
        guard let m = model, let row = barRows(m).last else { return false }
        withAnimation(.smooth(duration: 0.12)) { barFocus = chosen(in: row, m) }
        return true
    }

    /// Voci che si scelgono arrivandoci (come i segmenti); le altre (apri/chiudi, interruttore) vogliono Invio o spazio.
    private func selectsOnArrival(_ id: String) -> Bool {
        id.hasPrefix("scope.") || id.hasPrefix("filter.") || id.hasPrefix("coll.")
    }

    private func activateBar(_ id: String, _ m: ExplorerModel) {
        let v = String(id.drop(while: { $0 != "." }).dropFirst())
        if id.hasPrefix("scope.") {
            m.searchScope = v == "global" ? .global : v == "games" ? .games : .folder
        } else if id.hasPrefix("filter.") {
            if let f = ExplorerModel.ContentFilter(rawValue: v) { m.contentFilter = f }
        } else if id.hasPrefix("coll.") {
            m.collection = v.isEmpty ? nil : v
        } else if id == "res.local" {
            m.showLocalResults.toggle()
        } else if id == "res.sub" {
            m.showSubfolderResults.toggle()
        } else if let act = Self.barActions[id] {
            act()
        } else if id == "toggle.groups" {
            let d = UserDefaults.standard
            d.set(!d.bool(forKey: "groupGamesInFolders"), forKey: "groupGamesInFolders")
        }
    }

    /// Tasti con il fuoco su una barra. nil = tasto non gestito qui (prosegue).
    private func handleBar(_ e: NSEvent, _ m: ExplorerModel) -> Bool? {
        let rows = barRows(m)
        // la voce è sparita (es. «Togli dal gruppo» dopo averlo fatto): resta nella stessa riga
        if let id = barFocus, !rows.contains(where: { $0.contains(id) }) {
            let kind = id.prefix { $0 != "." }
            barFocus = rows.first { $0.contains { $0.hasPrefix(kind + ".") } }?.first
        }
        guard let id = barFocus, let r = rows.firstIndex(where: { $0.contains(id) }) else { barFocus = nil; return nil }
        let row = rows[r]
        switch e.keyCode {
        case 123, 124:   // ← →
            let i = row.firstIndex(of: id)!
            let n = min(max(i + (e.keyCode == 124 ? 1 : -1), 0), row.count - 1)
            guard n != i else { return true }
            withAnimation(.smooth(duration: 0.12)) { barFocus = row[n] }
            if selectsOnArrival(row[n]) { activateBar(row[n], m) }
            return true
        case 126:   // ↑ riga sopra
            if r > 0 { withAnimation(.smooth(duration: 0.12)) { barFocus = chosen(in: rows[r - 1], m) } }
            else if !m.filterText.isEmpty { barFocus = nil; m.searchPresented = true; Self.focusSearchField() }   // di nuovo nel campo
            return true
        case 125:   // ↓ riga sotto, o dentro la cartella
            if r < rows.count - 1 { withAnimation(.smooth(duration: 0.12)) { barFocus = chosen(in: rows[r + 1], m) } }
            else {
                barFocus = nil
                gridEnterTick &+= 1
                if m.viewMode == .list { Self.focusFileTable(selectFirst: true) }
            }
            return true
        case 36, 76, 49:
            activateBar(id, m); return true
        case 53:
            withAnimation(.smooth(duration: 0.12)) { barFocus = nil }; return true
        default:
            return nil
        }
    }

    /// Porta il fuoco della tastiera sulla tabella dell'elenco (le frecce funzionano senza cliccare prima).
    static func focusFileTable(selectFirst: Bool = false) {
        DispatchQueue.main.asyncAfter(deadline: .now() + (selectFirst ? 0 : 0.15)) {
            guard let w = NSApp.keyWindow ?? NSApp.mainWindow, !(w is NSPanel), !(w.firstResponder is NSText),
                  let t = TableTuner.findAllTables(in: w.contentView).first else { return }
            if w.firstResponder !== t { w.makeFirstResponder(t) }
            if selectFirst, t.selectedRow < 0, t.numberOfRows > 0 {
                t.selectRowIndexes([0], byExtendingSelection: false)
                t.scrollRowToVisible(0)
            }
        }
    }

    nonisolated static var searchPrompt: String { L("Filtra per nome") }

    /// Il primo risponditore è il campo «Filtra per nome» della barra in alto (o il suo editor di testo).
    static func isSearchField(_ r: NSResponder?) -> Bool {
        if let f = r as? NSTextField { return f.placeholderString == searchPrompt }
        if let t = r as? NSTextView, t.isFieldEditor, let f = t.delegate as? NSTextField { return f.placeholderString == searchPrompt }
        return false
    }

    /// ⌘F: porta la tastiera nel campo di ricerca. Il fuoco di SwiftUI non sempre ci arriva (la griglia lo tiene):
    /// si cerca il campo nella barra in alto e lo si attiva con AppKit.
    static func focusSearchField() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            guard let w = NSApp.keyWindow ?? NSApp.mainWindow, !isSearchField(w.firstResponder) else { return }
            @MainActor func find(_ v: NSView) -> NSTextField? {
                if let f = v as? NSTextField, f.placeholderString == searchPrompt, f.isEditable { return f }
                for s in v.subviews { if let f = find(s) { return f } }
                return nil
            }
            guard let root = w.contentView?.superview, let f = find(root) else { return }
            shared.barFocus = nil; shared.sidebarFocus = nil
            w.makeFirstResponder(f)
            (w.firstResponder as? NSTextView)?.selectAll(nil)
        }
    }

    /// Il campo di ricerca (o un altro campo di testo) ha la tastiera: non rubargliela.
    static var textFieldActive: Bool {
        guard let w = NSApp.keyWindow else { return false }
        return w.firstResponder is NSText
    }
}

/// Contorno lavanda di una riga della barra laterale che ha il fuoco della tastiera.
struct SidebarKeyFocus: ViewModifier {
    let id: String
    var radius: CGFloat = 9
    @ObservedObject private var nav = KeyNav.shared
    func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Color(hex: 0xB4ADDC), lineWidth: 2)
                .opacity(nav.sidebarFocus == id ? 1 : 0)
                .allowsHitTesting(false)
        )
    }
}

/// Contorno lavanda di una voce delle barre sopra la cartella che ha il fuoco della tastiera.
/// `prefix` = vale per tutte le voci che cominciano così (es. il selettore segmentato della ricerca).
struct BarKeyFocus: ViewModifier {
    let id: String
    var prefix = false
    @ObservedObject private var nav = KeyNav.shared
    func body(content: Content) -> some View {
        let on = nav.barFocus.map { prefix ? $0.hasPrefix(id) : $0 == id } ?? false
        content.overlay(
            Capsule().strokeBorder(Color(hex: 0xB4ADDC), lineWidth: 2)
                .opacity(on ? 1 : 0)
                .allowsHitTesting(false)
        )
    }
}
