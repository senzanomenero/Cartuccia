import SwiftUI
import AppKit
import ADBKit

// MARK: - Icona di un file

struct FileIcon: View {
    let item: FileItem
    var size: CGFloat = 16
    /// Riga selezionata nell'elenco: l'icona (simbolo) diventa bianca col tema scuro, nera col chiaro.
    var selected = false

    var body: some View {
        Group {
            if item.isConsoleFolder {
                ConsoleIcon(folderName: item.name, size: size)
            } else if item.isGame == true {
                // Immagine del gioco da Cocoon/ES-DE sul Thor, se c'è.
                GameArtIcon(system: RemotePath.name(RemotePath.parent(item.path)),
                            romBase: (item.name as NSString).deletingPathExtension, size: size) {
                    symbolIcon
                }
            } else if ThumbnailStore.canThumbnail(item) {
                // Immagini: la miniatura vera (anche dal Thor), più grande nella vista a icone.
                ThumbnailIcon(item: item, size: size) { symbolIcon }
            } else if let u = item.localURL {
                Image(nsImage: NSWorkspace.shared.icon(forFile: u.path))
                    .resizable()
            } else {
                symbolIcon
            }
        }
        .frame(width: size, height: size)
    }

    var symbolIcon: some View {
        Image(systemName: symbol)
            .resizable()
            .scaledToFit()
            .foregroundStyle(color)
            .padding(size * 0.06)
            .frame(width: size, height: size)
    }

    /// Icone standard per estensione (prima della categoria): archivi, testi, audio, video, chiavi, playlist…
    static let extensionSymbols: [String: (String, Color)] = {
        var m: [String: (String, Color)] = [:]
        for e in ["zip", "7z", "rar", "gz", "tar", "tgz", "xz", "bz2"] { m[e] = ("doc.zipper", Color(hex: 0xC9A227)) }
        for e in ["txt", "log", "md", "nfo", "cfg", "ini", "conf", "cht"] { m[e] = ("doc.text.fill", .secondary) }
        for e in ["json", "xml", "yml", "yaml"] { m[e] = ("curlybraces.square.fill", .teal) }
        m["pdf"] = ("doc.richtext.fill", .red)
        m["apk"] = ("app.badge.fill", .green)
        for e in ["mp3", "wav", "ogg", "flac", "m4a", "aac", "opus"] { m[e] = ("music.note", .pink) }
        for e in ["mp4", "mkv", "avi", "mov", "webm", "m4v"] { m[e] = ("film.fill", .purple) }
        for e in ["keys", "key"] { m[e] = ("key.fill", Color(hex: 0xC9A227)) }
        for e in ["m3u", "cue", "gdi"] { m[e] = ("list.bullet.rectangle.fill", .orange) }
        for e in ["ttf", "otf"] { m[e] = ("textformat", .secondary) }
        for e in ["sav", "srm", "state", "dsv", "mcd", "ps2"] { m[e] = ("tray.full.fill", .green) }
        return m
    }()

    var symbol: String {
        if item.isDirectory { return item.consoleID.isEmpty ? "folder.fill" : "folder.fill.badge.gearshape" }
        if let s = Self.extensionSymbols[item.fileExtension] { return s.0 }
        switch item.category {
        case .rom:
            return ["iso", "bin", "cue", "chd", "gdi", "cdi", "rvz", "gcz", "wia", "wbfs", "cso", "img"]
                .contains(item.fileExtension) ? "opticaldisc.fill" : "gamecontroller.fill"
        case .save: return "tray.full.fill"
        case .image: return "photo.fill"
        default: return "doc.fill"
        }
    }

    var color: Color {
        if selected { return .primary }
        if !item.isDirectory, let s = Self.extensionSymbols[item.fileExtension] { return s.1 }
        if item.isDirectory { return item.consoleID.isEmpty ? Color.cartuccia : .purple }
        switch item.category {
        case .rom: return .orange
        case .save: return .green
        case .image: return .pink
        default: return .secondary
        }
    }
}

// MARK: - Nome con rinomina inline

struct NameField: View {
    @ObservedObject var model: ExplorerModel
    let item: FileItem
    var alignment: TextAlignment = .leading
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        if model.renamingID == item.id {
            TextField("Nome", text: $text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(alignment)
                .focused($focused)
                .onAppear {
                    text = item.name
                    DispatchQueue.main.async { focused = true }
                }
                .onSubmit { model.rename(item, to: text) }
                .onExitCommand { model.renamingID = nil }
                .onChange(of: focused) { _, f in
                    if !f && model.renamingID == item.id { model.rename(item, to: text) }
                }
        } else {
            Text(item.displayName)
                .help(item.displayName == item.name ? "" : "File: \(item.name)")
                .lineLimit(alignment == .center ? 2 : 1)
                .truncationMode(.middle)
                .multilineTextAlignment(alignment)
        }
    }
}

// MARK: - Vista elenco

struct FileListView: View {
    @EnvironmentObject var model: ExplorerModel
    @State private var moreBelow = false
    @State private var columns: [TableTuner.ColumnFrame] = []

    var body: some View {
        // Intestazione di Cartuccia SOPRA la tabella (quella di macOS è nascosta): le righe non le scorrono più sotto.
        VStack(spacing: 0) {
            ListHeader(model: model, columns: columns)
            table
        }
    }

    var table: some View {
        Table(of: FileItem.self, selection: $model.selection, sortOrder: $model.sortOrder) {
            TableColumn("Nome", value: \.displayName, comparator: .localizedStandard) { item in
                HStack(spacing: 6) {
                    FileIcon(item: item, selected: model.selection.contains(item.id))
                    NameField(model: model, item: item)
                }
                .rowSelection(model.selection.contains(item.id), edge: .leading)
            }
            .width(min: 160, ideal: 226)
            TableColumn("Dimensione", value: \.sortSize) { item in
                // (giro dei temi) «2 el. · 33,6 MB» veniva tagliato: solo la dimensione, il numero di giochi nel suggerimento
                Text(item.isDirectory
                     ? ((item.gameCount ?? 0) > 0 ? fmtSize(item.size) : "—")
                     : fmtSize(item.size))
                    .foregroundStyle(.secondary)
                    .monospacedDigit().lineLimit(1)
                    .help(item.isDirectory && (item.gameCount ?? 0) > 0 ? "\(item.gameCount!) giochi" : "")
                    .rowSelection(model.selection.contains(item.id))
            }
            .width(min: 60, ideal: 74)
            TableColumn("Data modifica", value: \.modified) { item in
                // data e ora separate: in inglese « at » in mezzo le faceva troncare
                Text(item.modified.formatted(.dateTime.day().month(.abbreviated).year()) + "  " + item.modified.formatted(.dateTime.hour().minute()))
                    .foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                    .rowSelection(model.selection.contains(item.id))
            }
            .width(min: 118, ideal: 134)
            TableColumn("Tipo", value: \.kindLabel) { item in
                Text(item.kindLabel).foregroundStyle(.secondary)
                    .rowSelection(model.selection.contains(item.id))
            }
            .width(min: 60, ideal: 82)
            TableColumn("Console", value: \.sortConsole) { item in
                Text(item.console).foregroundStyle(.secondary)
                    .rowSelection(model.selection.contains(item.id), edge: .trailing)
            }
            .width(min: 60, ideal: 92)
        } rows: {
            ForEach(model.displayedItems) { item in
                TableRow(item)
                    .itemProvider { model.dragProvider(for: item) }
                    .dropDestination(for: DropItem.self) { drops in
                        // Su una cartella: dentro la cartella; su un file: nella cartella corrente.
                        let dest = item.isDirectory ? item.place : (model.place ?? item.parentPlace)
                        model.handleDrop(drops, into: dest)
                    }
            }
        }
        .tableColumnHeaders(.hidden)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
        .modifier(NoScrollEdgeEffect())   // l'intestazione non si scurisce quando il contenuto le passa sotto
        .alternatingRowBackgrounds(.disabled)
        // Riapplicato a ogni cambio (selezione, contenuto): AppKit rimette le barre classiche quando ridisegna.
        .background(TableTuner(trigger: model.selection.count &* 31 &+ model.displayedItems.count, moreBelow: $moreBelow,
                               columns: $columns))
        .overlay(alignment: .bottom) { ScrollMoreHint(visible: moreBelow) }   // niente selezione di sistema (viola): la disegniamo noi nel colore di Cartuccia
        .folderDropTarget(model, nil)
        .contextMenu(forSelectionType: FileItem.ID.self) { ids in
            ItemMenu(model: model, ids: ids)
        } primaryAction: { ids in
            if let id = ids.first, ids.count == 1,
               let item = model.displayedItems.first(where: { $0.id == id }) {
                model.open(item)
            }
        }
        .onKeyPress(.return) {
            guard model.renamingID == nil else { return .ignored }
            model.beginRename()
            return .handled
        }
        .onKeyPress(.space) {
            guard model.renamingID == nil else { return .ignored }
            model.toggleQuickLook()
            return .handled
        }
        // frecce senza cliccare prima: la tabella prende la tastiera aprendo una cartella e col Tab
        .onAppear { TableFileDrop.model = model; if model.thorPanel == nil { KeyNav.focusFileTable() } }
        .onChange(of: model.place) { if model.thorPanel == nil { KeyNav.focusFileTable() } }
        .onChange(of: model.thorPanel) { _, p in
            if p == nil { KeyNav.focusFileTable() }
            else if let w = NSApp.keyWindow, w.firstResponder is NSTableView { w.makeFirstResponder(nil) }
        }
        .onReceive(KeyNav.shared.$contentFocusTick.dropFirst()) { _ in KeyNav.focusFileTable() }
    }
}

// MARK: - Vista icone

struct FileIconGridView: View {
    @EnvironmentObject var model: ExplorerModel
    @State private var anchor: FileItem.ID?
    @State private var viewportHeight: CGFloat = 400
    @State private var contentBottom: CGFloat = 0
    /// Selezione a riquadro (come nel Finder): rettangolo trascinato sullo spazio vuoto e posizione delle icone visibili.
    /// Il riquadro vive in un oggetto a parte: muoverlo ridisegna solo il riquadro, non tutta la griglia (era a scatti).
    @State private var bandState = BandState()
    @State private var bandSelection = BandSelection()
    @State private var bandBase: Set<FileItem.ID> = []
    @State private var bandActive = false
    @State private var cellFrames: [FileItem.ID: CGRect] = [:]
    @FocusState private var focused: Bool
    @State private var scroller: ScrollViewProxy?
    @State private var typed = ""
    @State private var typedAt = Date.distantPast
    /// Intestazione richiudibile («Vuote», un gruppo) raggiunta con le frecce: Invio/spazio la aprono o chiudono.
    @State private var focusedHeader: String?
    @State private var headerFrames: [String: CGRect] = [:]

    @AppStorage("romRootShowEmpty") private var showEmpty = true
    /// Cartelle console: giochi divisi per gruppo (interruttore «Gruppi» nella riga dei filtri).
    @AppStorage("groupGamesInFolders") private var groupGames = false
    @AppStorage("collapsedGameGroups") private var collapsedRaw = ""
    @ObservedObject private var collections = GameCollections.shared

    /// Sezioni dei gruppi nella cartella console aperta (solo quelli con giochi qui).
    func groupSections(_ list: [FileItem]) -> (loose: [FileItem], groups: [(name: String, items: [FileItem])])? {
        guard groupGames, model.inConsoleFolder, model.searchResults == nil, !collections.groups.isEmpty else { return nil }
        var sections: [(name: String, items: [FileItem])] = []
        var grouped = Set<String>()
        for g in collections.groups {
            let set = Set(g.paths)
            let its = list.filter { $0.isGame == true && set.contains($0.path) }
            if !its.isEmpty { sections.append((g.name, its)); grouped.formUnion(its.map(\.path)) }
        }
        return (list.filter { !grouped.contains($0.path) }, sections)
    }

    var collapsed: Set<String> { Set(collapsedRaw.split(separator: "\n").map(String.init)) }
    func toggleCollapsed(_ name: String) {
        var c = collapsed
        if c.contains(name) { c.remove(name) } else { c.insert(name) }
        collapsedRaw = c.sorted().joined(separator: "\n")
    }

    var body: some View {
        let compact = model.isROMRoot && model.searchResults == nil && model.collection == nil
        // Cartella ROM: prima le console con giochi (dalla più piena), poi le vuote sotto «Vuote» (richiudibili).
        let shown = model.displayedItems
        let sections = groupSections(shown)
        let full = compact ? shown.filter { ($0.gameCount ?? 0) > 0 }
            .sorted { ($0.gameCount ?? 0) > ($1.gameCount ?? 0) } : (sections?.loose ?? shown)
        let empty = compact ? shown.filter { ($0.gameCount ?? 0) == 0 } : []
        let openGroups = (sections?.groups ?? []).filter { !collapsed.contains($0.name) }
        let items = full + (showEmpty ? empty : []) + openGroups.flatMap(\.items)
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                grid(full, all: items, compact: compact)
                ForEach(sections?.groups ?? [], id: \.name) { sec in
                    let open = !collapsed.contains(sec.name)
                    Button { withAnimation(.smooth(duration: 0.2)) { toggleCollapsed(sec.name) } } label: {
                        HStack(spacing: 6) {
                            Text(sec.name).font(.title3.weight(.semibold))
                            Image(systemName: "chevron.right").font(.callout.weight(.semibold))
                                .rotationEffect(.degrees(open ? 90 : 0))
                            Text("\(sec.items.count)").font(.callout).foregroundStyle(.secondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .modifier(HeaderKeyFocus(on: focusedHeader == "group:" + sec.name))
                    .modifier(HeaderFrame(id: "group:" + sec.name))
                    .padding(.top, 12).padding(.leading, 4)
                    if open { grid(sec.items, all: items, compact: false) }
                }
                if !empty.isEmpty {
                    Button { withAnimation(.smooth(duration: 0.2)) { showEmpty.toggle() } } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.right").rotationEffect(.degrees(showEmpty ? 90 : 0))
                            Text("Vuote").fontWeight(.semibold)
                            Text("\(empty.count)").foregroundStyle(.secondary)
                        }
                        .font(.callout)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .modifier(HeaderKeyFocus(on: focusedHeader == "vuote"))
                    .modifier(HeaderFrame(id: "vuote"))
                    .padding(.top, 10).padding(.leading, 4)
                    if showEmpty { grid(empty, all: items, compact: compact) }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: viewportHeight, alignment: .top)
            // Clic sul vuoto (dietro le icone): deseleziona. Trascinando sul vuoto: selezione a riquadro.
            // Sta sotto le icone, quindi non le disturba (trascinare un'icona la sposta, come nel Finder).
            .background(
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { model.selection = []; model.renamingID = nil; focusedHeader = nil; focused = true }
                    .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("iconGrid"))
                        .onChanged { v in
                            if !bandActive {
                                bandActive = true
                                focused = true
                                let f = NSEvent.modifierFlags
                                bandBase = f.contains(.command) || f.contains(.shift) ? model.selection : []
                            }
                            let r = CGRect(x: min(v.startLocation.x, v.location.x), y: min(v.startLocation.y, v.location.y),
                                           width: abs(v.location.x - v.startLocation.x), height: abs(v.location.y - v.startLocation.y))
                            bandState.rect = r
                            // La selezione si aggiorna solo quando cambia davvero (meno ridisegni).
                            let hit = bandBase.union(cellFrames.filter { $0.value.intersects(r) }.map(\.key))
                            if hit != bandSelection.ids { bandSelection.ids = hit }
                        }
                        .onEnded { _ in
                            bandState.rect = nil
                            bandActive = false
                            if let ids = bandSelection.ids, ids != model.selection { model.selection = ids }
                            bandSelection.ids = nil
                        })
            )
            // Rilascio nella cartella aperta: sul contenuto (su una ScrollView macOS non arriva).
            .folderDropTarget(model, nil)
            .background(GeometryReader { g in
                Color.clear
                    .onAppear { contentBottom = g.frame(in: .named("iconGrid")).maxY }
                    .onChange(of: g.frame(in: .named("iconGrid")).maxY) { _, y in contentBottom = y }
            })
        }
        .onPreferenceChange(CellFramesKey.self) { cellFrames = $0 }
        .onPreferenceChange(HeaderFramesKey.self) { headerFrames = $0 }
        .overlay { BandOverlay(state: bandState) }
        .coordinateSpace(name: "iconGrid")
        .scrollIndicators(.never)   // niente barra: in basso la freccetta finché c'è altro
        .overlay(alignment: .bottom) { ScrollMoreHint(visible: contentBottom > viewportHeight + 8) }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewportHeight = $0 }
        .id(model.place)                 // torna in cima a ogni cambio di cartella
        .defaultScrollAnchor(.top)
        .onAppear { scroller = proxy }
        }
        .contextMenu { ItemMenu(model: model, ids: []) }
        .focusable()
        .focused($focused)   // un clic sulle icone porta qui la tastiera: ⌘C/⌘X/⌘V e Canc agiscono sui file
        .focusEffectDisabled()
        // la tastiera arriva alla griglia anche senza cliccare: aprendo una cartella, tornando dalle
        // pagine del Thor e col Tab; nelle pagine (griglia invisibile sotto) la lascia
        .onAppear { autoFocus() }
        .onChange(of: model.place) { autoFocus() }
        .onChange(of: model.thorPanel) { _, p in if p == nil { autoFocus() } else { focused = false } }
        .onReceive(KeyNav.shared.$contentFocusTick.dropFirst()) { _ in autoFocus() }
        // dalle barre in alto si scende nella cartella: primo elemento (o la prima intestazione)
        .onReceive(KeyNav.shared.$gridEnterTick.dropFirst()) { _ in enterFromBars() }
        .onChange(of: model.selection) { _, sel in if !sel.isEmpty { focusedHeader = nil } }
        .onChange(of: model.place) { focusedHeader = nil }
        .onKeyPress(.return) {
            if let h = focusedHeader { toggleHeader(h); return .handled }
            guard model.renamingID == nil else { return .ignored }
            model.beginRename()
            return .handled
        }
        .onKeyPress(.space) {
            if let h = focusedHeader { toggleHeader(h); return .handled }
            guard model.renamingID == nil else { return .ignored }
            model.toggleQuickLook()
            return .handled
        }
        // Frecce: alla cella più vicina in quella direzione (per posizione a schermo: funziona anche con
        // le sezioni dei gruppi e le «Vuote», le cui intestazioni sono tappe anch'esse); ⇧ aggiunge alla selezione.
        // Sulla prima riga ↑ sale alle barre (ricerca, filtri, Console/Preferiti/gruppi). Su un'intestazione → apre, ← chiude.
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            guard model.renamingID == nil, !press.modifiers.contains(.command) else { return .ignored }
            if let h = focusedHeader, press.key == .leftArrow || press.key == .rightArrow {
                if isOpen(h) != (press.key == .rightArrow) { toggleHeader(h) }
                return .handled
            }
            return moveSelection(press.key, extend: press.modifiers.contains(.shift), fallback: items)
        }
        // Lettere iniziali: si salta al primo elemento il cui nome comincia così (come nel Finder; 1 s per continuare)
        .onKeyPress(characters: .alphanumerics.union(.punctuationCharacters).union(.whitespaces)) { press in
            guard model.renamingID == nil, press.modifiers.subtracting([.shift]).isEmpty, press.characters != " " || !typed.isEmpty
            else { return .ignored }
            typed = Date().timeIntervalSince(typedAt) > 1 ? press.characters : typed + press.characters
            typedAt = Date()
            let q = typed.lowercased()
            if let hit = items.first(where: { $0.displayName.lowercased().hasPrefix(q) })
                ?? items.first(where: { $0.displayName.lowercased().contains(q) }) {
                model.selection = [hit.id]
                withAnimation(.smooth(duration: 0.2)) { scroller?.scrollTo(hit.id, anchor: .center) }
            }
            return .handled
        }
    }

    /// Selezione con le frecce: cella (o intestazione) più vicina nella direzione, per posizione a schermo.
    func moveSelection(_ key: KeyEquivalent, extend: Bool, fallback: [FileItem]) -> KeyPress.Result {
        // tappe: le celle con la loro chiave, le intestazioni con «#» davanti
        var frames: [String: CGRect] = cellFrames
        for (h, f) in headerFrames { frames["#" + h] = f }
        let curID: String? = focusedHeader.map { "#" + $0 }
            ?? model.selection.compactMap { cellFrames[$0] != nil ? $0 : nil }.last
        guard let curID, let c = frames[curID] else {
            if key == .upArrow, KeyNav.shared.enterBars() { return .handled }
            if let first = fallback.first { model.selection = [first.id]; scroller?.scrollTo(first.id, anchor: .center); return .handled }
            return .ignored
        }
        let candidates = frames.filter { $0.key != curID }.filter { _, f in
            switch key {
            case .rightArrow: return abs(f.midY - c.midY) < c.height / 2 && f.midX > c.midX
            case .leftArrow:  return abs(f.midY - c.midY) < c.height / 2 && f.midX < c.midX
            case .downArrow:  return f.minY >= c.maxY - 1
            default:          return f.maxY <= c.minY + 1
            }
        }
        // riga successiva/precedente più vicina, poi la colonna più vicina (le intestazioni stanno a sinistra)
        guard let next = candidates.min(by: { a, b in
            // righe allineate in alto: la distanza si misura dal bordo superiore (i nomi su due righe allungano la cella)
            let da = (abs(a.value.minY - c.minY), abs(a.value.minX - c.minX))
            let db = (abs(b.value.minY - c.minY), abs(b.value.minX - c.minX))
            return key == .leftArrow || key == .rightArrow ? abs(a.value.midX - c.midX) < abs(b.value.midX - c.midX)
                : (abs(da.0 - db.0) > 4 ? da.0 < db.0 : da.1 < db.1)
        }) else {
            if key == .upArrow, KeyNav.shared.enterBars() { focusedHeader = nil; return .handled }
            return .handled
        }
        if next.key.hasPrefix("#") {
            focusedHeader = String(next.key.dropFirst())
            model.selection = []
            withAnimation(.smooth(duration: 0.15)) { scroller?.scrollTo("hdr:" + focusedHeader!) }
        } else {
            focusedHeader = nil
            model.selection = extend ? model.selection.union([next.key]) : [next.key]
            withAnimation(.smooth(duration: 0.15)) { scroller?.scrollTo(next.key) }
        }
        return .handled
    }

    func isOpen(_ h: String) -> Bool {
        h == "vuote" ? showEmpty : !collapsed.contains(String(h.dropFirst("group:".count)))
    }

    func toggleHeader(_ h: String) {
        withAnimation(.smooth(duration: 0.2)) {
            if h == "vuote" { showEmpty.toggle() } else { toggleCollapsed(String(h.dropFirst("group:".count))) }
        }
    }

    /// Dalle barre in alto: primo elemento in alto a sinistra (o la prima intestazione, se non ci sono icone).
    func enterFromBars() {
        guard model.thorPanel == nil else { return }
        focused = true
        guard model.selection.isEmpty, focusedHeader == nil else { return }
        let top = { (a: (key: String, value: CGRect), b: (key: String, value: CGRect)) in
            abs(a.value.minY - b.value.minY) > 4 ? a.value.minY < b.value.minY : a.value.minX < b.value.minX }
        if let first = cellFrames.min(by: top) {
            model.selection = [first.key]; scroller?.scrollTo(first.key)
        } else if let h = headerFrames.min(by: top) {
            focusedHeader = h.key
        }
    }

    func grid(_ list: [FileItem], all items: [FileItem], compact: Bool) -> some View {
        // Colonne a larghezza fissa e allineate a sinistra: niente spazio vuoto tra la barra laterale e la prima icona.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 104 : 124, maximum: compact ? 104 : 124), spacing: 8)],
                  alignment: .leading, spacing: compact ? 6 : 10) {
            ForEach(list) { item in
                // Clic, trascinamento e riquadro valgono SOLO su icona + nome (non sullo spazio vuoto della cella,
                // alta abbastanza per due righe di testo): così il riquadro di selezione si può iniziare tra le icone.
                BandAwareCell(band: bandSelection, model: model, item: item, modelSelected: model.selection.contains(item.id),
                              renaming: model.renamingID == item.id, compact: compact)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { model.open(item) }
                    .simultaneousGesture(TapGesture().onEnded { click(item, in: items); focused = true })
                    .background(GeometryReader { g in
                        Color.clear.preference(key: CellFramesKey.self, value: [item.id: g.frame(in: .named("iconGrid"))])
                    })
                    .contextMenu {
                        ItemMenu(model: model, ids: model.selection.contains(item.id) ? model.selection : [item.id])
                    }
                    .onDrag { model.dragProvider(for: item) }
                    .modifier(OptionalFolderDrop(model: model, item: item))
                    // Altezza fissa della cella: la griglia non "salta" mentre arrivano le icone.
                    .frame(width: compact ? 104 : 124, height: compact ? 120 : 164, alignment: .top)
                    .padding(.vertical, 4)
            }
        }
    }

    /// Selezione stile Finder: clic, ⌘-clic (aggiunge/toglie), ⇧-clic (intervallo).
    func click(_ item: FileItem, in items: [FileItem]) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if model.selection.contains(item.id) { model.selection.remove(item.id) } else { model.selection.insert(item.id) }
            anchor = item.id
        } else if flags.contains(.shift), let a = anchor,
                  let i = items.firstIndex(where: { $0.id == a }), let j = items.firstIndex(where: { $0.id == item.id }) {
            model.selection = Set(items[min(i, j)...max(i, j)].map(\.id))
        } else {
            if model.renamingID != item.id { model.renamingID = nil }
            model.selection = [item.id]
            anchor = item.id
        }
    }
}

/// Cella della griglia: NON osserva il modello (con la selezione a riquadro ogni cambio ridisegnava tutte le celle,
/// a scatti); si ridisegna solo quando cambiano i suoi valori (selezionata, in rinomina).
extension FileIconGridView {
    func autoFocus() {
        guard model.thorPanel == nil, model.renamingID == nil else { return }
        DispatchQueue.main.async { if !KeyNav.textFieldActive { focused = true } }
    }
}

struct IconCell: View, Equatable {
    let model: ExplorerModel
    let item: FileItem
    let selected: Bool
    var renaming = false
    var compact = false

    nonisolated static func == (a: IconCell, b: IconCell) -> Bool {
        a.item == b.item && a.selected == b.selected && a.renaming == b.renaming && a.compact == b.compact
    }

    var body: some View {
        VStack(spacing: compact ? 2 : 4) {
            FileIcon(item: item, size: compact ? 66 : 84)
                .overlay(alignment: .topTrailing) { FavoriteStar(path: item.path, isGame: item.isGame == true) }
                .padding(4)
                .background(selected ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 10))
            Group {
                if renaming {
                    NameField(model: model, item: item, alignment: .center)
                } else {
                    Text(item.displayName)
                        .help(item.displayName == item.name ? "" : "File: \(item.name)")
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.center)
                }
            }
                .font(compact ? .caption : .callout)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(selected ? Color.cartuccia : .clear, in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(selected ? Color.white : Color.primary)
            if item.isDirectory && !item.console.isEmpty && !compact {
                Text(item.console).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            if let n = item.gameCount, n > 0 {
                Text("\(n) · \(fmtSize(item.size))").font(.caption2).foregroundStyle(.secondary).lineLimit(1)   // .tertiary non si leggeva sul foglio chiaro
            }
        }
        .frame(width: compact ? 104 : 124)
    }
}

// MARK: - Vista a colonne

struct FileColumnsView: View {
    @EnvironmentObject var model: ExplorerModel
    @FocusState private var focused: Bool
    @State private var typed = ""
    @State private var typedAt = Date.distantPast

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(model.columnPlaces, id: \.self) { col in
                        ColumnList(column: col, onClick: { focused = true })
                            .frame(width: 240)
                        Divider()
                    }
                    if let sel = model.selectedItems.first, model.selectedItems.count == 1, !sel.isDirectory {
                        FilePreview(item: sel)
                            .frame(width: 260)
                            .id("preview")
                    }
                    Color.clear.frame(width: 1).id("end")
                }
            }
            .scrollIndicators(.never)
            .onChange(of: model.place) { _, _ in
                withAnimation { proxy.scrollTo("end", anchor: .trailing) }
            }
            .task(id: model.place) { await model.loadColumns() }
        }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { autoFocus() }
        .onChange(of: model.place) { autoFocus() }
        .onChange(of: model.thorPanel) { _, p in if p == nil { autoFocus() } else { focused = false } }
        .onReceive(KeyNav.shared.$contentFocusTick.dropFirst()) { _ in autoFocus() }
        // dalle barre in alto si scende nella colonna
        .onReceive(KeyNav.shared.$gridEnterTick.dropFirst()) { _ in
            guard model.thorPanel == nil, let p = model.place else { return }
            focused = true
            if model.selection.isEmpty { _ = enterColumn(p) }
        }
        .onKeyPress(.return) {
            guard model.renamingID == nil, !model.selection.isEmpty else { return .ignored }
            model.beginRename()
            return .handled
        }
        .onKeyPress(.space) {
            guard model.renamingID == nil else { return .ignored }
            model.toggleQuickLook()
            return .handled
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            guard model.renamingID == nil, press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
            return move(press.key)
        }
        .onKeyPress(characters: .alphanumerics.union(.punctuationCharacters).union(.whitespaces)) { press in
            guard model.renamingID == nil, press.modifiers.subtracting([.shift]).isEmpty, press.characters != " " || !typed.isEmpty else { return .ignored }
            return jump(press.characters)
        }
    }

    func autoFocus() {
        guard model.thorPanel == nil, model.renamingID == nil else { return }
        DispatchQueue.main.async { if !KeyNav.textFieldActive { focused = true } }
    }

    /// Dove si trova la tastiera: un elemento della cartella aperta, oppure la cartella aperta stessa nella colonna prima.
    private var current: (column: Place, items: [FileItem], index: Int)? {
        guard let p = model.place else { return nil }
        let here = model.columnItems(p)
        if let i = here.firstIndex(where: { model.selection.contains($0.id) }) { return (p, here, i) }
        let columns = model.columnPlaces
        guard let k = columns.firstIndex(of: p), k > 0 else { return nil }
        let parent = model.columnItems(columns[k - 1])
        return parent.firstIndex { $0.isDirectory && $0.place == p }.map { (columns[k - 1], parent, $0) }
    }

    /// Come nel Finder: ↑↓ nella colonna, → entra nella cartella, ← torna alla colonna prima.
    private func move(_ key: KeyEquivalent) -> KeyPress.Result {
        guard let p = model.place else { return .ignored }
        switch key {
        case .upArrow, .downArrow:
            guard let c = current else {
                if key == .upArrow { return KeyNav.shared.enterBars() ? .handled : .ignored }
                return enterColumn(p)
            }
            let next = c.index + (key == .downArrow ? 1 : -1)
            guard c.items.indices.contains(next) else {
                if key == .upArrow { _ = KeyNav.shared.enterBars() }
                return .handled
            }
            model.selectInColumn(c.items[next])
        case .rightArrow:
            if model.selection.isEmpty { return enterColumn(p) }
        default:
            if !model.selection.isEmpty { model.selection = [] }
            else if let k = model.columnPlaces.firstIndex(of: p), k > 0 { model.navigate(to: model.columnPlaces[k - 1]) }
        }
        return .handled
    }

    private func enterColumn(_ p: Place) -> KeyPress.Result {
        guard let first = model.columnItems(p).first else { return .handled }
        model.selectInColumn(first)
        return .handled
    }

    /// Le prime lettere saltano al nome (un secondo per continuare a scrivere).
    private func jump(_ chars: String) -> KeyPress.Result {
        guard let p = model.place else { return .ignored }
        typed = Date().timeIntervalSince(typedAt) < 1 ? typed + chars : chars
        typedAt = Date()
        let items = current?.items ?? model.columnItems(p)
        if let hit = items.first(where: { $0.displayName.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }) {
            model.selectInColumn(hit)
            return .handled
        }
        return .ignored
    }
}

struct ColumnList: View {
    @EnvironmentObject var model: ExplorerModel
    let column: Place
    var onClick: () -> Void = {}
    @State private var columnHeight: CGFloat = 400

    /// L'elemento evidenziato in questa colonna (per tenerlo in vista mentre si usa la tastiera).
    private var highlighted: FileItem.ID? {
        model.columnItems(column).first { i in
            model.selection.contains(i.id) || (i.isDirectory && (model.place?.path == i.path || (model.place?.path.hasPrefix(i.path + "/") ?? false)))
        }?.id
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.columnItems(column)) { item in
                    let onPath = item.isDirectory && (model.place?.path == item.path
                        || (model.place?.path.hasPrefix(item.path + "/") ?? false))
                    let selected = model.selection.contains(item.id) || onPath
                    HStack(spacing: 6) {
                        FileIcon(item: item)
                        NameField(model: model, item: item)
                        Spacer(minLength: 4)
                        if item.isDirectory {
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(selected ? Color.cartuccia.opacity(onPath && !model.selection.contains(item.id) ? 0.35 : 1) : .clear)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { model.open(item) }
                    .simultaneousGesture(TapGesture().onEnded { onClick(); model.selectInColumn(item) })
                    .id(item.id)
                    .contextMenu {
                        ItemMenu(model: model, ids: model.selection.contains(item.id) ? model.selection : [item.id])
                    }
                    .onDrag { model.dragProvider(for: item) }
                    .modifier(OptionalFolderDrop(model: model, item: item))
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: columnHeight, alignment: .top)
            .contentShape(Rectangle())
            .folderDropTarget(model, column)
        }
        .scrollIndicators(.never)
        .onChange(of: highlighted) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { columnHeight = $0 }
    }
}

/// Riquadro con i dettagli del file selezionato (ultima colonna).
struct FilePreview: View {
    let item: FileItem

    var body: some View {
        VStack(spacing: 10) {
            FileIcon(item: item, size: 96).padding(.top, 30)
            Text(item.displayName).font(.headline).multilineTextAlignment(.center)
            if item.displayName != item.name {
                Text(item.name).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Grid(alignment: .leading, verticalSpacing: 4) {
                GridRow { Text("Tipo").foregroundStyle(.secondary); Text(item.kindLabel) }
                GridRow { Text("Dimensione").foregroundStyle(.secondary); Text(fmtSize(item.size)) }
                GridRow {
                    Text("Modificato").foregroundStyle(.secondary)
                    Text(item.modified, format: .dateTime.day().month().year().hour().minute())
                }
                if !item.console.isEmpty {
                    GridRow { Text("Console").foregroundStyle(.secondary); Text(item.console) }
                }
            }
            .font(.callout)
            Spacer()
        }
        .padding(.horizontal, 12)
    }
}

// MARK: - Menu contestuale

struct ItemMenu: View {
    @ObservedObject var model: ExplorerModel
    let ids: Set<FileItem.ID>

    var body: some View {
        if ids.isEmpty {
            Button("Nuova cartella") { model.newFolderRequested = true }
            Button("Incolla") { model.paste() }.disabled(!model.canPaste)
            if model.isDevicePlace {
                Button("Copia file dal Mac…") { model.chooseAndUpload() }
            }
        } else {
            let one = ids.count == 1
            Button("Apri") { select(); model.openSelection() }.disabled(!one)
            Button("Mostra informazioni") { select(); model.infoItem = model.selectedItems.first }.disabled(!one)
            Divider()
            Button("Rinomina") { select(); model.beginRename() }.disabled(!one)
            Button("Duplica") { select(); model.duplicateSelection() }
            Button("Copia") { select(); model.copySelection() }
            Button("Taglia") { select(); model.copySelection(cut: true) }
            Button("Incolla") { model.paste() }.disabled(!model.canPaste)
            Divider()
            if ids.contains(where: { id in model.items.first { $0.id == id }?.fileExtension == "nsz" }) && model.isDevicePlace {
                Button("Converti in NSP sul Thor…") { select(); model.requestThorConvert() }
            }
            if model.inConsoleFolder, one, let it = item, it.isGame == true {
                Button("Cambia immagine…") { select(); model.artItem = it }
            }
            if model.inConsoleFolder {
                Button("Rinomina in modo pulito…") { select(); model.prepareCleanRename(all: false) }
            }
            // Giochi: preferiti e gruppi (solo in Cartuccia, sul Thor non cambia nulla).
            let games = ids.compactMap { id in (model.searchResults ?? model.displayedItems).first { $0.id == id } }
                .filter { $0.isGame == true }
            if one, let g = games.first, g.source.isDevice {
                LaunchMenu(item: g, client: model.device.client)
            }
            if !games.isEmpty {
                CollectionMenu(paths: games.map(\.path))
                Divider()
            }
            Button("Aggiungi allo smistamento") {
                select(); model.sorting?.add(model.selectedItems)
            }
            if model.isDevicePlace {
                Button("Copia sul Mac…") { select(); model.chooseAndDownload() }
            }
            if one, let item = item, item.isDirectory {
                let fav = model.isFavorite(item.place)
                Button(fav ? "Rimuovi dai preferiti" : "Aggiungi ai preferiti") { model.toggleFavorite(item.place) }
            }
            if one, let item, model.searchResults != nil || item.parentPlace != model.place {
                // Risultati di ricerca: si apre la cartella che lo contiene, con il file selezionato.
                Button("Mostra nella cartella") {
                    model.navigate(to: item.parentPlace, select: item.id)
                }
                Button("Copia il percorso") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.path, forType: .string)
                }
            }
            if let item, item.source == .local {
                Button("Mostra nel Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                }
            }
            Divider()
            Button(model.isDevicePlace ? L("Elimina…") : L("Sposta nel Cestino"), role: .destructive) {
                select(); model.requestDelete()
            }
        }
    }

    var item: FileItem? {
        guard let id = ids.first else { return nil }
        return (model.searchResults ?? model.items).first { $0.id == id }
            ?? model.listings.values.lazy.flatMap { $0 }.first { $0.id == id }
    }

    func select() { model.selection = ids }
}

func fmtSize(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

/// Le cartelle accettano rilasci; i file no (il rilascio passa alla cartella che li contiene).
struct OptionalFolderDrop: ViewModifier {
    let model: ExplorerModel
    let item: FileItem
    func body(content: Content) -> some View {
        if item.isDirectory { content.folderDropTarget(model, item.place) } else { content }
    }
}

// MARK: - Selezione dell'elenco nel colore di Cartuccia

extension View {
    /// Fondo della riga selezionata, disegnato cella per cella (le celle si toccano: sembra una riga unica).
    func rowSelection(_ selected: Bool, edge: Edge.Set = []) -> some View {
        let r: CGFloat = 6
        return self
            .frame(maxWidth: .infinity, minHeight: 24, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, edge.contains(.leading) ? 6 : 4)
            .padding(.trailing, 4)
            .background {
                if selected {
                    UnevenRoundedRectangle(topLeadingRadius: edge.contains(.leading) ? r : 0,
                                           bottomLeadingRadius: edge.contains(.leading) ? r : 0,
                                           bottomTrailingRadius: edge.contains(.trailing) ? r : 0,
                                           topTrailingRadius: edge.contains(.trailing) ? r : 0, style: .continuous)
                        .fill(Color.cartuccia.opacity(0.42))
                }
            }
    }
}

/// Trova la tabella AppKit sotto la Table di SwiftUI e spegne l'evidenziazione di sistema; celle senza spazi tra loro.
struct TableTuner: NSViewRepresentable {
    var trigger = 0
    var moreBelow: Binding<Bool>? = nil
    var columns: Binding<[ColumnFrame]>? = nil

    /// Posizione e larghezza di ogni colonna (per l'intestazione disegnata da Cartuccia).
    struct ColumnFrame: Equatable { var x: CGFloat; var width: CGFloat }

    final class Coordinator {
        var observed = Set<ObjectIdentifier>()
        var moreBelow: Binding<Bool>?
        var columns: Binding<[ColumnFrame]>?
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        // Se macOS cambia lo stile delle barre (mouse collegato, preferenze), le rimettiamo sovrapposte.
        NotificationCenter.default.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                                               object: nil, queue: .main) { [weak v] _ in
            MainActor.assumeIsolated { if let v { TableTuner.tune(v, nil) } }
        }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {
        context.coordinator.moreBelow = moreBelow
        context.coordinator.columns = columns
        let coord = context.coordinator
        // Più tentativi: la tabella AppKit compare (o si ridisegna) un istante dopo questa vista.
        for delay in [0.0, 0.2, 0.6] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { Self.tune(v, coord) }
        }
    }

    @MainActor static func publishColumns(_ table: NSTableView, _ coord: Coordinator?) {
        guard let b = coord?.columns else { return }
        let dx = table.enclosingScrollView?.contentView.bounds.origin.x ?? 0
        let cols = (0..<table.numberOfColumns).map { i -> ColumnFrame in
            let r = table.rect(ofColumn: i)
            return ColumnFrame(x: r.minX - dx, width: r.width)
        }
        if b.wrappedValue != cols { b.wrappedValue = cols }
    }

    @MainActor static func tune(_ v: NSView, _ coord: Coordinator?) {
        installRightClickSelection()
        for table in findAllTables(in: v.window?.contentView) {
            publishColumns(table, coord)
            TableFileDrop.install(on: table)
            disableContextHighlight(type(of: table))
            if table.selectionHighlightStyle != .none { table.selectionHighlightStyle = .none }
            TableFileDrop.installPressMonitor()      // trascinamento verticale: dal nome sì, dallo spazio vuoto seleziona
            if table.intercellSpacing.width != 0 { table.intercellSpacing = NSSize(width: 0, height: table.intercellSpacing.height) }
            // Barre di scorrimento sovrapposte: niente riquadri sopra e sotto la barra verticale.
            if table.cornerView != nil { table.cornerView = nil }
            if let sv = table.enclosingScrollView {
                // Nessuna barra di scorrimento: in basso la freccetta finché ci sono altri elementi.
                if sv.hasVerticalScroller { sv.hasVerticalScroller = false }
                if sv.hasHorizontalScroller { sv.hasHorizontalScroller = false }
                if sv.scrollerStyle != .overlay { sv.scrollerStyle = .overlay }
                sv.drawsBackground = false
                // macOS 26: niente «pocket» (l'intestazione che si scurisce quando le righe le passano sotto).
                for key in ["allowedPocketEdges", "alwaysShownPocketEdges"]
                where sv.responds(to: NSSelectorFromString("set" + key.prefix(1).uppercased() + key.dropFirst() + ":")) {
                    if (sv.value(forKey: key) as? Int) != 0 { sv.setValue(0, forKey: key) }
                }

                // Intestazione (Nome, Dimensione…) trasparente come il foglio: macOS la scuriva a finestra attiva.
                // Le linee sottili tra le colonne (che AppKit disegna insieme allo sfondo) le rimettiamo noi.
                if let h = table.headerView {
                    if h.responds(to: NSSelectorFromString("setDrawsBackground:")),
                       (h.value(forKey: "drawsBackground") as? Bool) != false {
                        h.setValue(false, forKey: "drawsBackground")
                        let remove = NSSelectorFromString("_removeBackgroundView")
                        if h.responds(to: remove) { h.perform(remove) }
                        h.needsDisplay = true
                    }
                    layoutHeaderSeparators(table)
                    if let coord, !coord.observed.contains(ObjectIdentifier(table)) {
                        coord.observed.insert(ObjectIdentifier(table))
                        NotificationCenter.default.addObserver(forName: NSTableView.columnDidResizeNotification, object: table,
                                                               queue: .main) { [weak table] _ in
                            MainActor.assumeIsolated { if let table { TableTuner.layoutHeaderSeparators(table) } }
                        }
                        NotificationCenter.default.addObserver(forName: NSTableView.columnDidMoveNotification, object: table,
                                                               queue: .main) { [weak table] _ in
                            MainActor.assumeIsolated { if let table { TableTuner.layoutHeaderSeparators(table) } }
                        }
                    }
                }

                if let coord, !coord.observed.contains(ObjectIdentifier(sv)) {
                    coord.observed.insert(ObjectIdentifier(sv))
                    sv.contentView.postsBoundsChangedNotifications = true
                    let update: @MainActor @Sendable () -> Void = { [weak sv, weak coord, weak table] in
                        guard let sv, let coord, let doc = sv.documentView else { return }
                        let more = doc.frame.height - sv.contentView.bounds.maxY > 4
                        if coord.moreBelow?.wrappedValue != more { coord.moreBelow?.wrappedValue = more }
                        if let table { TableTuner.publishColumns(table, coord) }
                    }
                    for name in [NSView.boundsDidChangeNotification, NSView.frameDidChangeNotification] {
                        NotificationCenter.default.addObserver(forName: name, object: name == NSView.boundsDidChangeNotification ? sv.contentView : sv.documentView,
                                                               queue: .main) { _ in MainActor.assumeIsolated { update() } }
                    }
                    update()
                }
            }
        }
    }

    /// Linee sottili tra le colonne dell'intestazione, alla posizione reale di ogni colonna.
    static let separatorID = NSUserInterfaceItemIdentifier("cartuccia.headerSeparator")
    @MainActor static func layoutHeaderSeparators(_ table: NSTableView) {
        guard let h = table.headerView else { return }
        h.subviews.filter { $0.identifier == separatorID }.forEach { $0.removeFromSuperview() }
        let height = h.bounds.height
        // Stesso colore delle linee orizzontali del foglio (`ThinLine`: primario al 7%).
        let color = NSColor.labelColor.withAlphaComponent(0.07).cgColor
        func line(_ r: NSRect) {
            let v = NSView(frame: r)
            v.identifier = separatorID
            v.wantsLayer = true
            v.layer?.backgroundColor = color
            h.addSubview(v)
        }
        // Divisori tra le colonne a tutta altezza: toccano la linea sopra e quella sotto l'intestazione.
        for i in 1..<max(1, table.numberOfColumns) {
            line(NSRect(x: table.rect(ofColumn: i).minX - 0.5, y: 0, width: 1, height: height))
        }
        // Linea che divide l'intestazione dai file.
        line(NSRect(x: 0, y: h.isFlipped ? height - 1 : 0, width: max(h.bounds.width, table.bounds.width), height: 1))
    }

    /// Il contorno (o il fondo viola) che AppKit disegna sulla riga cliccata col tasto destro: spento sulla classe della tabella.
    @MainActor private static var patchedClasses = Set<ObjectIdentifier>()
    @MainActor static func disableContextHighlight(_ cls: AnyClass) {
        guard !patchedClasses.contains(ObjectIdentifier(cls)) else { return }
        patchedClasses.insert(ObjectIdentifier(cls))
        let sel = NSSelectorFromString("drawContextMenuHighlightForRow:")
        let block: @convention(block) (AnyObject, Int) -> Void = { _, _ in }
        class_replaceMethod(cls, sel, imp_implementationWithBlock(block), "v@:q")
    }

    /// Tasto destro su una riga non selezionata: prima la seleziona (banda lilla di Cartuccia), poi apre il menu.
    @MainActor private static var rightClickMonitor: Any?
    @MainActor static func installRightClickSelection() {
        guard rightClickMonitor == nil else { return }
        rightClickMonitor = NSEvent.addLocalMonitorForEvents(matching: .rightMouseDown) { event in
            guard let content = event.window?.contentView else { return event }
            for table in findAllTables(in: content) {
                let p = table.convert(event.locationInWindow, from: nil)
                guard table.bounds.contains(p) else { continue }
                let row = table.row(at: p)
                if row >= 0 && !table.selectedRowIndexes.contains(row) {
                    table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                }
            }
            return event
        }
    }

    /// Le tabelle con le intestazioni delle colonne (l'elenco dei file), non altre liste della finestra.
    /// Le tabelle dell'elenco dei file (la nostra ha l'intestazione nascosta: la si riconosce dal numero di colonne).
    static func findAllTables(in view: NSView?) -> [NSTableView] {
        guard let view else { return [] }
        // (la Table di SwiftUI è un NSOutlineView: va inclusa)
        if let t = view as? NSTableView, t.numberOfColumns >= 5 { return [t] }
        return view.subviews.flatMap { findAllTables(in: $0) }
    }

    static func findAll(in view: NSView?) -> [NSTableView] {
        guard let view else { return [] }
        if let t = view as? NSTableView { return t.headerView != nil ? [t] : [] }
        return view.subviews.flatMap { findAll(in: $0) }
    }
}

/// Freccetta in basso (come nelle schede del Thor) che suggerisce che ci sono altri elementi da scorrere.
struct ScrollMoreHint: View {
    let visible: Bool
    var body: some View {
        Image(systemName: "chevron.compact.down")
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(.secondary)
            .shadow(color: .black.opacity(0.25), radius: 2)
            .padding(.bottom, 4)
            .opacity(visible ? 0.8 : 0)
            .animation(.easeOut(duration: 0.2), value: visible)
            .allowsHitTesting(false)
    }
}

/// macOS 26 scurisce l'intestazione della tabella (effetto bordo di scorrimento) quando le righe le passano sotto,
/// per esempio dopo un doppio clic: lo spegniamo.
struct NoScrollEdgeEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
    }
}

/// Intestazione dell'elenco disegnata da Cartuccia: stesse colonne della tabella, clic = ordina (di nuovo = inverte),
/// divisori a tutta altezza e linea sotto, nel colore delle linee del foglio.
struct ListHeader: View {
    @ObservedObject var model: ExplorerModel
    let columns: [TableTuner.ColumnFrame]

    static var titles: [String] { [L("Nome"), L("Dimensione"), L("Data modifica"), L("Tipo"), L("Console")] }

    func comparator(_ i: Int, _ order: SortOrder) -> KeyPathComparator<FileItem> {
        switch i {
        case 0: return KeyPathComparator(\.displayName, comparator: .localizedStandard, order: order)
        case 1: return KeyPathComparator(\.sortSize, order: order)
        case 2: return KeyPathComparator(\.modified, order: order)
        case 3: return KeyPathComparator(\.kindLabel, order: order)
        default: return KeyPathComparator(\.sortConsole, order: order)
        }
    }

    var activeColumn: Int? {
        guard let k = model.sortOrder.first?.keyPath else { return nil }
        if k == \FileItem.displayName || k == \FileItem.name { return 0 }
        if k == \FileItem.sortSize { return 1 }
        if k == \FileItem.modified { return 2 }
        if k == \FileItem.kindLabel { return 3 }
        if k == \FileItem.sortConsole { return 4 }
        return nil
    }

    var body: some View {
        let active = activeColumn
        let order = model.sortOrder.first?.order ?? .forward
        ZStack(alignment: .topLeading) {
            ForEach(Array(columns.enumerated()), id: \.offset) { i, c in
                if i < Self.titles.count {
                    Button {
                        let newOrder: SortOrder = (active == i && order == .forward) ? .reverse : .forward
                        model.sortOrder = [comparator(i, newOrder)]
                    } label: {
                        HStack(spacing: 4) {
                            Text(Self.titles[i]).lineLimit(1)
                            if active == i {
                                Image(systemName: order == .forward ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            Spacer(minLength: 0)
                        }
                        .font(.callout.weight(.medium))
                        .foregroundStyle(active == i ? .primary : .secondary)
                        .padding(.leading, i == 0 ? 14 : 8)
                        .frame(width: c.width, height: 28, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .offset(x: c.x)
                    if i > 0 {
                        Rectangle().fill(Color.primary.opacity(0.07)).frame(width: 1, height: 28).offset(x: c.x - 0.5)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 28, maxHeight: 28, alignment: .topLeading)
        .clipped()
        .overlay(alignment: .bottom) { ThinLine() }
    }
}

/// Posizioni delle icone visibili (per la selezione a riquadro).
struct CellFramesKey: PreferenceKey {
    static let defaultValue: [FileItem.ID: CGRect] = [:]
    static func reduce(value: inout [FileItem.ID: CGRect], nextValue: () -> [FileItem.ID: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

/// Stato del riquadro di selezione (osservato solo dal suo disegno).
@MainActor final class BandState: ObservableObject {
    @Published var rect: CGRect?
}

/// Selezione durante il riquadro: resta qui (non nel modello) finché si trascina, così ridisegnano solo le celle
/// che cambiano e non tutta la finestra (barra in basso, pannello, menu…); al rilascio passa al modello.
@MainActor final class BandSelection: ObservableObject {
    @Published var ids: Set<FileItem.ID>?
}

/// Legge lo stato del riquadro e passa a `IconCell` (Equatable) solo «selezionata sì/no».
struct BandAwareCell: View {
    @ObservedObject var band: BandSelection
    let model: ExplorerModel
    let item: FileItem
    let modelSelected: Bool
    let renaming: Bool
    let compact: Bool
    var body: some View {
        IconCell(model: model, item: item, selected: band.ids.map { $0.contains(item.id) } ?? modelSelected,
                 renaming: renaming, compact: compact)
            .equatable()
    }
}

struct BandOverlay: View {
    @ObservedObject var state: BandState
    var body: some View {
        if let r = state.rect {
            Rectangle().fill(Color.cartuccia.opacity(0.15))
                .overlay(Rectangle().stroke(Color.cartuccia.opacity(0.8), lineWidth: 1))
                .frame(width: r.width, height: r.height)
                .position(x: r.midX, y: r.midY)
                .allowsHitTesting(false)
        }
    }
}

/// Stellina sui giochi preferiti.
struct FavoriteStar: View {
    let path: String
    let isGame: Bool
    @ObservedObject var store = GameCollections.shared
    var body: some View {
        if isGame && store.isFavorite(path) {
            Image(systemName: "star.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color(hex: 0xF3C704))
                .shadow(color: .black.opacity(0.5), radius: 1.5)
                .offset(x: 4, y: -4)
        }
    }
}

/// Posizione delle intestazioni richiudibili della griglia («Vuote», gruppi): tappe delle frecce.
struct HeaderFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct HeaderFrame: ViewModifier {
    let id: String
    func body(content: Content) -> some View {
        content
            .id("hdr:" + id)
            .background(GeometryReader { g in
                Color.clear.preference(key: HeaderFramesKey.self, value: [id: g.frame(in: .named("iconGrid"))])
            })
    }
}

/// Contorno lavanda di un'intestazione della griglia raggiunta con le frecce.
struct HeaderKeyFocus: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 6).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color(hex: 0xB4ADDC), lineWidth: 2).opacity(on ? 1 : 0).allowsHitTesting(false))
            .padding(.horizontal, -6).padding(.vertical, -2)
    }
}
