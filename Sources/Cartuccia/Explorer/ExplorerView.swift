import SwiftUI
import AppKit
import ADBKit
import CartucciaCore

struct ExplorerView: View {
    @EnvironmentObject var model: ExplorerModel
    @EnvironmentObject var device: DeviceManager
    @EnvironmentObject var queue: TransferQueue
    @State private var newFolderName = L("nuova cartella")
    @State private var showTransfers = false
    @ObservedObject private var library = ConsoleLibrary.shared
    @EnvironmentObject var sorting: SortingModel
    @AppStorage("showSorting") private var showSorting = true
    @AppStorage("showSidebar") private var showSidebar = true
    @ObservedObject private var systemLook = SystemAppearance.shared
    /// Larghezza del pannello destro come frazione dell'area (300 su ~980 della finestra predefinita).
    @AppStorage("rightPanelRatio") private var panelRatio: Double = 0.31

    @ObservedObject private var newArt = NewGameArt.shared
    @ObservedObject private var incoming = IncomingFiles.shared
    /// L'avvio si vede una volta sola per apertura dell'app; dopo il riavvio per il cambio di lingua non si mostra.
    @MainActor static var splashPlayed = CommandLine.arguments.contains(AppLanguage.reopenFlag)
    @State private var showSplash = !ExplorerView.splashPlayed
    @State private var showAccountsIntro = false
    @State private var showThorIntro = false
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        withSheets(withAlerts(layout))
            .onAppear { model.undoManager = undoManager; KeyNav.shared.install(model: model) }
            .onChange(of: undoManager) { _, u in model.undoManager = u }
            .overlay(alignment: .bottomTrailing) {
                Group {
                    if model.thorPanel != nil || !showSorting || model.infoGame != nil || device.client == nil { NewGameArtToast() }
                }
                .padding(.trailing, 16).padding(.bottom, 40)
                .animation(.spring(response: 0.4, dampingFraction: 0.85), value: newArt.banner)
            }
            .sheet(isPresented: Binding(get: { newArt.flow.listVisible }, set: { newArt.flow.listVisible = $0 })) { NewGameArtList().cartucciaSheet() }
            .sheet(isPresented: $showAccountsIntro) { AccountsIntroView(isPresented: $showAccountsIntro).cartucciaSheet() }
            .sheet(isPresented: $showThorIntro, onDismiss: {
                if AccountsIntroView.shouldShow {
                    Task { try? await Task.sleep(for: .milliseconds(400)); showAccountsIntro = true }
                }
            }) { ThorIconIntroView(isPresented: $showThorIntro) }
            .onReceive(incoming.$pending) { urls in
                guard !urls.isEmpty else { return }
                // @Published avvisa PRIMA di cambiare il valore: si legge l'elenco al giro successivo.
                DispatchQueue.main.async {
                    let items = SortingRouter.route(incoming.take(), model: sorting).compactMap { ExplorerModel.localItem($0) }
                    guard !items.isEmpty else { return }
                    showSorting = true
                    showSortingPanel()
                    sorting.add(items)
                }
            }
    }

    /// Da una pagina del Thor o con un gioco aperto a destra lo Smistamento non si vede: si torna ai file.
    func showSortingPanel() {
        model.selection = []
        guard model.thorPanel != nil, device.client != nil else { return }
        instant {
            if case .device? = model.place?.source { model.thorPanel = nil }
            else if let s = model.serial, let root = model.romRoots.first { model.navigate(to: .init(source: .device(s), path: root)) }
        }
    }

    /// Pannello destro: informazioni sul gioco selezionato (filtro «Giochi»), altrimenti lo Smistamento.
    @ViewBuilder var rightPanel: some View {
        if let g = model.infoGame {
            GameInfoPanel(model: model, item: g).id(g.id)
        } else {
            SortingPanel(model: sorting)
        }
    }

    var title: String {
        if let sec = model.thorPanel {
            switch sec {
            case .status: return L("Thor")
            case .health: return L("Salute")
            case .duplicates: return L("Duplicati")
            case .bios: return "BIOS"
            case .wifi: return L("Wi‑Fi")
            case .apps: return L("App")
            case .cartuccia: return L("Cartuccia")
            case .stream: return L("Gioca sul Mac")
            }
        }
        guard let p = model.place else { return L("Cartuccia") }
        let n = RemotePath.name(p.path)
        return n.isEmpty ? "/" : n
    }

    /// Senza Thor: niente barre laterali, solo il logo e come collegarlo.
    /// L'avvio sta SOPRA la schermata vera (già pronta sotto): alla fine un'onda d'urto dalla fessura la rivela.
    var layout: some View {
        base
            .modifier(HideToolbarWhile(hidden: showSplash))
            .background(WindowReader { w in
                guard showSplash else { return }
                ExplorerView.splashPlayed = true
                SplashOverlay.show(over: w, device: device) {
                    showSplash = false
                    #if DEBUG
                    if CommandLine.arguments.contains("--prova-avviso") { NewGameArt.shared.preview() }
                    #endif
                    // Primo avvio: prima la scelta dell'icona del Thor, poi (se servono) gli account.
                    if ThorIconIntroView.shouldShow {
                        Task { try? await Task.sleep(for: .milliseconds(500)); showThorIntro = true }
                    } else if AccountsIntroView.shouldShow {
                        Task { try? await Task.sleep(for: .milliseconds(500)); showAccountsIntro = true }
                    }
                }
            })
    }

    @ViewBuilder var base: some View {
        if device.connectedDevice == nil, device.status != .starting {
            DisconnectedView()
        } else {
            main
        }
    }

    /// Foglio delle cartelle: chiaro (toni della C) o scuro, come l'aspetto di macOS (con «Automatico» segue l'orario).
    func folderArea<V: View>(_ v: V) -> some View {
        v.environment(\.colorScheme, systemLook.dark ? .dark : .light)
            .background { if systemLook.dark { LogoDarkBackdrop() } else { LogoWhiteBackdrop() } }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
    }

    /// Barra laterale appoggiata sullo sfondo (niente pannello galleggiante di macOS, come CleanMyMac).
    var main: some View {
        HStack(spacing: 0) {
            if showSidebar {
                SidebarView().fontDesign(.rounded)
                    .frame(width: 250)
                    .padding(.top, 6)
                    .background(Color.black.opacity(0.18).ignoresSafeArea())
                    .transition(.move(edge: .leading))
                Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1).ignoresSafeArea()
            }
            ZStack {
            // Le cartelle restano sempre caricate sotto (tornarci è istantaneo); sopra, le pagine del Thor e di Cartuccia.
            let onPage = model.thorPanel != nil
            Group {
            // Il pannello a destra sta SOTTO la barra degli strumenti (che resta su una sola riga).
            // Il pannello destro è una frazione della larghezza: ridimensionando la finestra le proporzioni restano.
            GeometryReader { g in
                let total = max(g.size.width, 1)
                let w = min(max(panelRatio * total, 260), max(260, total - 420))
                // Stessa veste delle pagine del Thor: cartelle e pannello destro in blocchi di vetro sullo sfondo indaco.
                HStack(spacing: 0) {
                    // «Spazio sul Thor»: pagina dentro il riquadro delle cartelle, con Indietro (niente popover)
                    folderArea(Group {
                        if model.showPatch { PatchPage(model: model).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)) }
                        else if model.showSpace { SpacePage(model: model).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous)) }
                        else { detail }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).fontDesign(.rounded))
                    if showSorting {
                        PanelDivider(width: Binding(get: { w }, set: { panelRatio = $0 / total }))
                        rightPanel.frame(width: w).frame(maxHeight: .infinity).fontDesign(.rounded).glassBlock()
                    }
                }
                // A destra 10 invece di 14: il pannello finisce esattamente dove finisce la ricerca nella barra in alto.
                .padding(.leading, 14).padding(.trailing, 10)
                .padding(.top, 4)
                .padding(.bottom, 14)
            }
            }
            .opacity(onPage ? 0 : 1)
            .allowsHitTesting(!onPage)
            .accessibilityHidden(onPage)
            if onPage {
                // Pagine del Thor nella stessa finestra (come CleanMyMac: niente fogli sopra).
                ThorPage(model: model)
            }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Lo sfondo indaco del Thor passa dietro tutta la finestra (barra laterale compresa): un solo blocco.
        .background { ThorBackdrop() }
        .toolbar { toolbar }
        // Con il Thor collegato la finestra è sempre scura (come CleanMyMac): un blocco solo.
        .preferredColorScheme(.dark)
        .modifier(HiddenToolbarSeparator())
        .modifier(FileSearch(model: model, enabled: false))
        // Titolo vuoto nella barra in alto: il nome della cartella si sovrapponeva al bordo tra barra laterale e contenuto
        // (c'è già il percorso). Vuoto e non tolto: così lo spazio flessibile resta e i pulsanti stanno a destra.
        .navigationTitle("")
        .background(WindowTitleSetter(title: title))
        // Nessuna barra di scorrimento in tutta la finestra (vale per ogni vista che scorre).
        .scrollIndicators(.never)
        .onChange(of: device.status) { _, _ in model.deviceChanged() }
        .onReceive(NotificationCenter.default.publisher(for: .cartucciaOpenTools)) { _ in
            instant { model.thorPanel = .cartuccia }
        }
        .onReceive(NotificationCenter.default.publisher(for: .cartucciaOpenArt)) { n in
            guard let path = n.object as? String, let s = model.serial else { return }
            model.artItem = FileItem(source: .device(s), name: RemotePath.name(path), path: path, isDirectory: false,
                                     size: 0, modified: Date())
        }
        .onChange(of: device.volumes) { _, _ in model.deviceChanged() }
        .onChange(of: model.viewMode) { _, m in if m == .columns { Task { await model.loadColumns() } } }
        .onChange(of: queue.activeCount) { old, new in if new > old { showTransfers = true } }
        .onAppear { model.deviceChanged() }
        .onChange(of: library.folders) { _, _ in
            model.reannotate()
            sorting.ensureDestination()
            sorting.refreshDecisions()
        }
    }

    func withAlerts<V: View>(_ v: V) -> some View {
        v.alert("Nuova cartella", isPresented: $model.newFolderRequested) {
            TextField("Nome", text: $newFolderName)
            Button("Crea") { model.createFolder(named: newFolderName); newFolderName = L("nuova cartella") }
            Button("Annulla", role: .cancel) {}
        }
        .confirmationDialog(deleteTitle, isPresented: Binding(get: { model.pendingDelete != nil },
                                                             set: { if !$0 { model.pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button(model.isDevicePlace ? "Elimina definitivamente" : "Sposta nel Cestino", role: .destructive) {
                model.confirmDelete()
            }
            Button("Annulla", role: .cancel) { model.pendingDelete = nil }
        } message: {
            Text(deleteMessage)
        }
        .alert("Alcuni elementi esistono già", isPresented: Binding(get: { model.pendingConflict != nil },
                                                                     set: { if !$0 { model.pendingConflict = nil } }),
               presenting: model.pendingConflict) { c in
            Button("Sostituisci", role: .destructive) { c.start(.replace) }
            Button("Salta quelli presenti") { c.start(.skip) }
            Button("Annulla", role: .cancel) {}
        } message: { c in
            Text(conflictMessage(c))
        }
    }

    func withSheets<V: View>(_ v: V) -> some View {
        v.alert("Errore", isPresented: Binding(get: { model.errorMessage != nil },
                                              set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .confirmationDialog(thorConvertTitle,
                            isPresented: Binding(get: { model.pendingThorConvert != nil },
                                                 set: { if !$0 { model.pendingThorConvert = nil } }),
                            titleVisibility: .visible) {
            Button("Converti ed elimina gli .nsz") { model.confirmThorConvert(deleteOriginals: true) }
            Button("Converti e tieni gli .nsz") { model.confirmThorConvert(deleteOriginals: false) }
            Button("Annulla", role: .cancel) { model.pendingThorConvert = nil }
        } message: {
            Text(L("La conversione avviene sul Thor, in /sdcard/CartucciaTmp, e ogni file viene verificato (SHA-256). ")
                 + L("La cartella temporanea viene sempre cancellata; gli .nsz si eliminano solo se la conversione è riuscita. ")
                 + L("Serve circa \(fmtSize(Int64(Double(model.pendingThorConvert?.reduce(0) { $0 + $1.size } ?? 0) * 1.3))) di spazio libero sul Thor."))
        }
        .sheet(isPresented: Binding(get: { model.renamePlan != nil }, set: { if !$0 { model.renamePlan = nil } })) {
            if let plan = model.renamePlan { CleanRenameSheet(model: model, plan: plan).cartucciaSheet() }
        }
        .alert("Rinomina", isPresented: Binding(get: { model.renameReport != nil },
                                                          set: { if !$0 { model.renameReport = nil } })) {
            Button("OK") { model.renameReport = nil }
        } message: {
            Text(model.renameReport ?? "")
        }
        .sheet(item: $model.artItem) { item in
            ArtPickerSheet(item: item) { model.artItem = nil }.cartucciaSheet()
        }
        .sheet(isPresented: $model.showPlaylists) {
            PlaylistSheet(model: model) { model.showPlaylists = false }.cartucciaSheet()
        }
        .sheet(item: $model.infoItem) { item in
            InfoView(item: item).cartucciaSheet()
        }
    }

    var thorConvertTitle: String {
        guard let l = model.pendingThorConvert else { return "" }
        return l.count == 1 ? L("Convertire «\(l[0].name)» in NSP?") : L("Convertire \(l.count) file NSZ in NSP?")
    }

    /// Cosa si perde davvero: cartelle con tutto il contenuto, giochi che spariscono da Cocoon.
    var deleteMessage: String {
        guard let l = model.pendingDelete else { return "" }
        guard model.isDevicePlace else { return L("Potrai recuperarli dal Cestino del Mac.") }
        var out = L("Sul Thor non c'è un Cestino: l'eliminazione non si può annullare.")
        let dirs = l.filter(\.isDirectory).count
        if dirs > 0 { out += dirs == 1 ? L(" La cartella viene eliminata con TUTTO il suo contenuto.") : L(" Le \(dirs) cartelle vengono eliminate con TUTTO il loro contenuto.") }
        if model.device.hasCocoon, l.contains(where: model.inROMFolder) {
            out += L(" I giochi eliminati spariranno anche da Cocoon.")
        }
        return out
    }

    var deleteTitle: String {
        guard let l = model.pendingDelete else { return "" }
        let what = l.count == 1 ? L("«\(l[0].name)»") : L("\(l.count) elementi")
        return model.isDevicePlace ? L("Eliminare \(what) dal Thor?") : L("Spostare \(what) nel Cestino?")
    }

    func conflictMessage(_ c: ExplorerModel.PendingConflict) -> String {
        let shown = c.names.prefix(5).map { "• \($0)" }.joined(separator: "\n")
        let more = c.names.count > 5 ? L("\n… e altri \(c.names.count - 5)") : ""
        return L("Nella cartella di destinazione ci sono già:\n\(shown)\(more)\n\nLe cartelle vengono unite; i file si possono sostituire o saltare.")
    }

    // MARK: area centrale

    @ViewBuilder var detail: some View {
        VStack(spacing: 0) {
            if model.place == nil || model.deviceUnavailable {
                ScrollView { DeviceStatusView().padding(24) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PathBar()
                ThinLine()
                if !model.filterText.isEmpty {
                    HStack(spacing: 12) {
                        Picker("Cerca in", selection: $model.searchScope) {
                            Text("Questa cartella").tag(ExplorerModel.SearchScope.folder)
                            Text("Globale").tag(ExplorerModel.SearchScope.global)
                            Text("Giochi").tag(ExplorerModel.SearchScope.games)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .modifier(BarKeyFocus(id: "scope.", prefix: true))
                        if model.searchScope == .folder && model.searchResults != nil {
                            // I due gruppi dei risultati, ognuno si apre e si chiude.
                            ResultGroupChip(title: L("In questa cartella"), count: model.localResults.count, open: $model.showLocalResults)
                                .modifier(BarKeyFocus(id: "res.local"))
                            ResultGroupChip(title: L("Nelle sottocartelle"), count: model.subfolderResults.count, open: $model.showSubfolderResults)
                                .modifier(BarKeyFocus(id: "res.sub"))
                        }
                        Spacer(minLength: 0)
                        if model.searching { ProgressView().controlSize(.small) }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    ThinLine()
                }
                if model.inConsoleFolder {
                    ContentFilterBar(model: model)
                    ThinLine()
                } else if model.isROMRoot && model.searchResults == nil {
                    // Console · ★ Preferiti · gruppi di giochi
                    CollectionFilterBar(model: model)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                    ThinLine()
                }
                ZStack {
                    switch model.viewMode {
                    case .list: FileListView()
                    case .icons: FileIconGridView()
                    case .columns: FileColumnsView()
                    }
                    overlay
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onCopyCommand { model.copySelection(); return [] }
                .onCutCommand { model.copySelection(cut: true); return [] }
                .onPasteCommand(of: [.fileURL, .plainText]) { _ in model.paste() }
                .onDeleteCommand { model.requestDelete() }
            }
            ThinLine()
            StatusBar(showTransfers: $showTransfers)
        }
    }

    /// Stati vuoti tutti uguali: icona tenue, titolo arrotondato, una frase su cosa fare, pulsante se serve.
    @ViewBuilder var overlay: some View {
        let empty = model.displayedItems.isEmpty && !model.loading
        if let err = model.listError {
            EmptyState(symbol: "exclamationmark.triangle", title: L("Impossibile aprire la cartella"), text: err)
        } else if model.searching {
            ProgressView("Cerco «\(model.filterText)»…")
        } else if empty, model.collection == ExplorerModel.favoritesCollection, model.filterText.isEmpty {
            EmptyState(symbol: "star", title: L("Nessun preferito"),
                       text: L("Tasto destro su un gioco → «Aggiungi ai preferiti ★»."))
        } else if empty, let c = model.collection, c != ExplorerModel.recentCollection, model.filterText.isEmpty {
            EmptyState(symbol: "folder", title: L("Il gruppo «\(c)» è vuoto"),
                       text: L("Tasto destro su un gioco → «Aggiungi al gruppo» → «\(c)»."))
        } else if empty && model.inConsoleFolder && model.hiddenNonGames > 0 && model.filterText.isEmpty {
            EmptyState(symbol: "gamecontroller", title: L("Nessun gioco"),
                       text: L("In questa cartella ci sono \(model.hiddenNonGames) altri file."),
                       action: (L("Mostra tutti i file"), { model.contentFilter = .all }))
        } else if empty && model.viewMode != .columns {
            if !model.filterText.isEmpty || model.quickFilter != .all || model.consoleFilter != nil {
                EmptyState(symbol: "magnifyingglass", title: model.filterText.isEmpty ? L("Nessun risultato") : L("Nessun risultato per «\(model.filterText)»"),
                           text: model.searchScope == .folder ? L("Prova un'altra parola, o l'ambito «Globale» per cercare in tutto il Thor.")
                                                              : L("Prova un'altra parola o meno parole."))
            } else {
                EmptyState(symbol: "folder", title: L("Cartella vuota"),
                           text: model.isDevicePlace ? L("Trascina qui file o cartelle dal Mac per copiarli sul Thor.") : "")
            }
        }
    }

    // MARK: barra strumenti

    @ToolbarContentBuilder var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { withAnimation(.smooth(duration: 0.3)) { showSidebar.toggle() } } label: {
                Label("Barra laterale", systemImage: "sidebar.left")
            }
            .iconHelp(showSidebar ? L("Nascondi la barra laterale") : L("Mostra la barra laterale"))
        }
        // Sempre gli stessi pulsanti (spenti nelle pagine del Thor e di Cartuccia): la barra non si ricompone ai cambi di pagina.
        fileToolbar
    }

    /// Nelle pagine del Thor e di Cartuccia i pulsanti dei file restano al loro posto (niente ricomposizione dei vetri)
    /// ma invisibili e spenti, vetro compreso.
    @ToolbarContentBuilder var fileToolbar: some ToolbarContent {
        fileToolbarItems
    }

    @ToolbarContentBuilder var fileToolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            // Indietro e avanti nella stessa pillola (la freccia su è inutile: c'è il percorso cliccabile e ⌘↑).
            HStack(spacing: 2) {
                Button { instant { model.goBack() } } label: { Label("Indietro", systemImage: "chevron.left") }
                    .disabled(!model.canGoBack)
                Button { instant { model.goForward() } } label: { Label("Avanti", systemImage: "chevron.right") }
                    .disabled(!model.canGoForward)
            }
            .labelStyle(.iconOnly)
            .disabled(model.thorPanel != nil)
            .toolbarPill(hidden: model.thorPanel != nil)
        }
        .pageHidden(true)
        // Tutto il resto a destra (la ricerca finisce dove finisce il pannello Smistamento).
        if #available(macOS 26.0, *) { ToolbarSpacer(.flexible) }
        ToolbarItemGroup(placement: .primaryAction) {
            Picker("Vista", selection: $model.viewMode) {
                ForEach(ExplorerModel.ViewMode.allCases) { m in
                    Label(m.label, systemImage: m.symbol).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.thorPanel != nil)
            .iconHelp(L("Vista: icone, elenco, colonne"))
            .toolbarPill(hidden: model.thorPanel != nil)

            Menu {
                Picker("Ordina per", selection: sortBinding) {
                    Text("Nome").tag("name")
                    Text("Dimensione").tag("size")
                    Text("Data modifica").tag("date")
                    Text("Tipo").tag("kind")
                    Text("Console").tag("console")
                }
                .pickerStyle(.inline)
                Divider()
                Picker("Mostra", selection: $model.quickFilter) {
                    ForEach(ExplorerModel.QuickFilter.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.inline)
                if !model.consolesInView.isEmpty {
                    Picker("Console", selection: $model.consoleFilter) {
                        Text("Tutte le console").tag(String?.none)
                        ForEach(model.consolesInView, id: \.id) { c in Text(c.name).tag(Optional(c.id)) }
                    }
                }
                Divider()
                Toggle("Mostra file nascosti", isOn: $model.showHidden)
            } label: {
                Label("Ordina e filtra", systemImage: filterActive
                      ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .disabled(model.thorPanel != nil)
            .iconHelp(L("Ordinamento e filtri rapidi"))
            .toolbarPill(hidden: model.thorPanel != nil)

            Button { model.newFolderRequested = true } label: { Label("Nuova cartella", systemImage: "folder.badge.plus") }
                .disabled(model.place == nil || model.deviceUnavailable || model.thorPanel != nil)
                    .iconHelp(L("Nuova cartella (⇧⌘N)"))
                .toolbarPill(hidden: model.thorPanel != nil)


            HStack(spacing: 4) {
                Button { showSorting.toggle() } label: {
                    Label("Smistamento", systemImage: "sidebar.right")
                }
                .iconHelp(L("Mostra o nascondi il pannello Smistamento"))
                Button { showTransfers.toggle() } label: {
                    Label("Trasferimenti", systemImage: queue.activeCount > 0 ? "arrow.up.arrow.down.circle.fill" : "arrow.up.arrow.down.circle")
                }
                .iconHelp(L("Coda dei trasferimenti"))
                .popover(isPresented: $showTransfers, arrowEdge: .bottom) {
                    TransferListView().environmentObject(queue)
                }
            }
            .labelStyle(.iconOnly)
            .disabled(model.thorPanel != nil)
            .toolbarPill(hidden: model.thorPanel != nil)

            // Ricerca di Cartuccia (non quella di sistema): nelle pagine del Thor e di Cartuccia sparisce ed è spenta.
            ToolbarSearchField(model: model)
                .disabled(model.thorPanel != nil)
                .toolbarPill(hidden: model.thorPanel != nil)
        }
        .pageHidden(true)
    }

    var filterActive: Bool { model.quickFilter != .all || model.consoleFilter != nil }

    /// Ordinamento dal menu (per le viste icone e colonne, che non hanno intestazioni cliccabili).
    var sortBinding: Binding<String> {
        Binding(get: {
            let k = model.sortOrder.first?.keyPath
            if k == \FileItem.sortSize { return "size" }
            if k == \FileItem.modified { return "date" }
            if k == \FileItem.kindLabel { return "kind" }
            if k == \FileItem.sortConsole { return "console" }
            return "name"
        }, set: { key in
            switch key {
            case "size": model.sortOrder = [KeyPathComparator(\.sortSize, order: .reverse)]
            case "date": model.sortOrder = [KeyPathComparator(\.modified, order: .reverse)]
            case "kind": model.sortOrder = [KeyPathComparator(\.kindLabel, comparator: .localizedStandard)]
            case "console": model.sortOrder = [KeyPathComparator(\.sortConsole, comparator: .localizedStandard)]
            default: model.sortOrder = [KeyPathComparator(\.name, comparator: .localizedStandard)]
            }
        })
    }
}

// MARK: - Barra del percorso

struct PathBar: View {
    @EnvironmentObject var model: ExplorerModel
    @EnvironmentObject var device: DeviceManager
    @State private var showROMPicker = false

    /// Stesse icone della barra laterale: cartuccia per la Cartella ROM e le console, memoria (o microSD) per il resto.
    @ViewBuilder var placeIcon: some View {
        if model.isROMRoot || model.inConsoleFolder {
            CartridgeSlotIcon()
        } else if model.isDevicePlace {
            let sd = device.volumes.contains { $0.volume.kind == .sdCard && (model.place?.path.hasPrefix($0.volume.path) ?? false) }
            SidebarTileIcon(symbol: sd ? "sdcard.fill" : "internaldrive.fill")
        } else {
            Image(systemName: "laptopcomputer").foregroundStyle(.secondary)
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            placeIcon.frame(width: 20, height: 20).padding(.trailing, 4)
            let crumbs = model.breadcrumb
            HStack(spacing: 2) {
            ForEach(Array(crumbs.enumerated()), id: \.offset) { i, c in
                if i > 0 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                Button(c.0) { model.navigate(to: c.1) }
                    .buttonStyle(.plain)
                    .fontWeight(i == crumbs.count - 1 ? .semibold : .regular)
                    .foregroundStyle(i == crumbs.count - 1 ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 3)
                    // Si può rilasciare sulle cartelle del percorso (es. riportare file da «switch» a «ROMs»).
                    .folderDropTarget(model, c.1)
            }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()
            if model.loading { ProgressView().controlSize(.small) }
            if model.isROMRoot {
                // Se Cartuccia ha preso la cartella sbagliata: si sceglie quella giusta.
                Button { showROMPicker = true } label: {
                    Label("Cartella ROM…", systemImage: "folder.badge.gearshape")
                }
                .buttonStyle(.borderless)
                .help("Scegli quale cartella del Thor contiene le ROM")
                .popover(isPresented: $showROMPicker, arrowEdge: .bottom) { ROMRootPicker(model: model) }
            } else if let p = model.place {
                Button("Copia percorso") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(p.path, forType: .string)
                }
                .buttonStyle(.borderless)
                .help(p.path)
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

/// La linea sotto la barra degli strumenti attraversava anche la barra laterale: la si nasconde
/// e se ne disegna una solo sopra l'area destra (vedi `detail`).
/// Durante l'avvio la barra degli strumenti resta nascosta (altrimenti comparirebbe sopra l'animazione).
struct HideToolbarWhile: ViewModifier {
    var hidden: Bool
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbar(hidden ? .hidden : .automatic, for: .windowToolbar)
        } else {
            content
        }
    }
}

struct HiddenToolbarSeparator: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            content
        }
    }
}

/// Divisore trascinabile del pannello destro (larghezza ricordata).
struct PanelDivider: View {
    @Binding var width: Double
    @State private var start: Double?

    var body: some View {
        Color.clear
            .frame(width: 12)
            .overlay {
                Color.clear
                    .frame(width: 12)
                    .contentShape(Rectangle())
                    .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { v in
                            if start == nil { start = width }
                            width = max(260, (start ?? width) - v.translation.width)
                        }
                        .onEnded { _ in start = nil })
            }
    }
}

// MARK: - Barra di stato

struct StatusBar: View {
    @EnvironmentObject var model: ExplorerModel
    @EnvironmentObject var queue: TransferQueue
    @EnvironmentObject var device: DeviceManager
    @ObservedObject var library = ConsoleLibrary.shared
    @Binding var showTransfers: Bool
    @State private var showWifi = false

    var body: some View {
        HStack(spacing: 12) {
            Text(countText).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                .layoutPriority(-1)
            Spacer(minLength: 4)
            if queue.activeCount > 0 {
                Button { showTransfers = true } label: {
                    HStack(spacing: 6) {
                        ProgressView(value: queue.overallFraction).frame(width: 90)
                        Text(queue.activeCount == 1 ? "1 trasferimento" : "\(queue.activeCount) trasferimenti")
                    }
                }
                .buttonStyle(.plain)
            }
            if let s = model.currentStorage {
                Button { if model.isDevicePlace { model.showSpace = true } } label: {
                    HStack(spacing: 6) {
                        ProgressView(value: s.usedFraction)
                            .tint(s.usedFraction > 0.9 ? .red : Color.cartuccia)
                            .frame(width: 70)
                        Text("\(fmtSize(s.free)) liberi").foregroundStyle(.secondary)
                            .lineLimit(1).fixedSize()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("\(fmtSize(s.free)) liberi su \(fmtSize(s.total))") + (model.isDevicePlace ? L(" · clic per lo spazio per console") : ""))
            }
            Divider().frame(height: 14)
            tools
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
    }

    /// Barra in basso: solo le immagini in attesa per Cocoon (il resto sta nel pannello Thor, in cima alla barra laterale).
    var tools: some View {
        HStack(spacing: 10) {
            CocoonSyncButton()
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
    }

    var countText: String {
        guard model.place != nil, !model.deviceUnavailable else { return "" }
        let n = model.displayedItems.count
        let label: (String, String) = {
            guard model.inConsoleFolder else { return (L("elemento"), L("elementi")) }
            switch model.contentFilter {
            case .games: return (L("gioco"), L("giochi"))
            case .updates: return (L("aggiornamento"), L("aggiornamenti"))
            case .dlc: return ("DLC", "DLC")
            case .all: return (L("elemento"), L("elementi"))
            }
        }()
        var s = n == 1 ? "1 \(label.0)" : "\(n) \(label.1)"
        if model.hiddenNonGames > 0 && model.searchResults == nil {
            s += L(" · \(model.hiddenNonGames) altri file nascosti")
        }
        if model.searchResults != nil { s += L(" trovati") }
        let sel = model.selection.count
        if sel > 0 {
            s += sel == 1 ? L(" · 1 selezionato") : L(" · \(sel) selezionati")
            let size = model.selectedSize
            if size > 0 { s += " (\(fmtSize(size)))" }
        }
        return s
    }
}

/// Filtro dei contenuti nelle cartelle console: Giochi · Update · DLC · Tutti, con i numeri piccoli e discreti.
struct ContentFilterBar: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject private var collections = GameCollections.shared
    @AppStorage("groupGamesInFolders") private var groupGames = false

    func count(_ f: ExplorerModel.ContentFilter) -> Int {
        switch f {
        case .games: return model.contentCount(.game)
        case .updates: return model.contentCount(.update)
        case .dlc: return model.contentCount(.dlc)
        case .all: return model.allVisibleCount
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                ForEach(ExplorerModel.ContentFilter.allCases) { f in
                    let selected = model.contentFilter == f
                    Button { model.contentFilter = f } label: {
                        HStack(spacing: 4) {
                            Text(f.label).fontWeight(selected ? .semibold : .regular)
                            Text("\(count(f))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .monospacedDigit()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(selected ? Color.cartuccia.opacity(0.22) : .clear, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .modifier(BarKeyFocus(id: "filter." + f.rawValue))
                }
            }
            .padding(2)
            .background(Color.secondary.opacity(0.12), in: Capsule())
            Spacer(minLength: 0)
            // Giochi divisi per gruppo (solo vista a icone).
            if model.viewMode == .icons && !collections.groups.isEmpty {
                Toggle(isOn: $groupGames) { Text("Gruppi") }
                    .toggleStyle(.cartucciaSwitch)
                    .controlSize(.mini)
                    .help("Mostra i giochi divisi per gruppo (con la tastiera: Invio o spazio)")
                    .padding(.horizontal, 4)
                    .modifier(BarKeyFocus(id: "toggle.groups"))
            }
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
    }
}

/// Ricerca dei file nella barra degli strumenti: solo nell'esplora file (nelle pagine del Thor non serve).
struct FileSearch: ViewModifier {
    @ObservedObject var model: ExplorerModel
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content
                .searchable(text: $model.filterText, isPresented: $model.searchPresented, placement: .toolbar,
                            prompt: "Filtra per nome")
                .searchScopes($model.searchScope) {
                    Text("Questa cartella").tag(ExplorerModel.SearchScope.folder)
                    Text("Globale").tag(ExplorerModel.SearchScope.global)
                }
                .onSubmit(of: .search) { model.runDeepSearch() }
        } else {
            content
        }
    }
}

/// Linea sottile tra le parti di un blocco di vetro.
struct ThinLine: View {
    var body: some View { Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1) }
}

/// Il foglio delle cartelle con la stessa struttura di `ThorBackdrop` (sfumatura verticale, luce in alto a sinistra,
/// ombra morbida in basso a destra) ma nei toni della C del logo (F5F4EF → D3D0C6), più bassi per non abbagliare.
struct LogoWhiteBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0xE3E1DA), Color(hex: 0xC4C0B5)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(hex: 0xF5F4EF).opacity(0.9), Color(hex: 0xF5F4EF).opacity(0.3), .clear],
                           center: .init(x: 0.12, y: 0.0), startRadius: 0, endRadius: 620)
            RadialGradient(colors: [Color(hex: 0xA9A498).opacity(0.45), .clear], center: .init(x: 0.95, y: 0.95), startRadius: 0, endRadius: 420)
        }
    }
}

extension View {
    /// Blocco di vetro come le schede del Thor (stessa trasparenza e bordo).
    func glassBlock(radius: CGFloat = 18) -> some View {
        self
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Color.white.opacity(0.05)))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(Color.white.opacity(0.09)))
    }
}

/// Foglio scuro delle cartelle: stessa struttura del chiaro (luce in alto a sinistra, ombra in basso a destra)
/// in un grafite caldo, distinto dall'indaco dello sfondo.
struct LogoDarkBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x34322E), Color(hex: 0x1E1D1B)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(hex: 0x57544D).opacity(0.7), Color(hex: 0x57544D).opacity(0.2), .clear],
                           center: .init(x: 0.12, y: 0.0), startRadius: 0, endRadius: 620)
            RadialGradient(colors: [Color.black.opacity(0.35), .clear], center: .init(x: 0.95, y: 0.95), startRadius: 0, endRadius: 420)
        }
    }
}

/// Aspetto di sistema (chiaro/scuro) anche se la finestra di Cartuccia è sempre scura: si aggiorna quando macOS cambia,
/// compreso il passaggio automatico in base all'orario.
@MainActor
final class SystemAppearance: ObservableObject {
    static let shared = SystemAppearance()
    @Published private(set) var dark: Bool = SystemAppearance.read()

    private init() {
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
                                                            object: nil, queue: .main) { _ in
            Task { @MainActor in SystemAppearance.shared.dark = SystemAppearance.read() }
        }
    }

    func update() { dark = Self.read() }

    nonisolated static func read() -> Bool {
        #if DEBUG
        if CommandLine.arguments.contains("--foglio-scuro") { return true }
        if CommandLine.arguments.contains("--foglio-chiaro") { return false }
        #endif
        switch UserDefaults.standard.string(forKey: "sheetTheme") {                // scelta in Aspetto
        case "light": return false
        case "dark": return true
        default: break
        }
        return UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String == "Dark"
    }
}

/// Scelta manuale della cartella ROM: cartelle in cima a ogni memoria del Thor, oppure di nuovo il rilevamento automatico.
struct ROMRootPicker: View {
    @ObservedObject var model: ExplorerModel
    @EnvironmentObject var device: DeviceManager
    @State private var candidates: [(volume: String, dirs: [String])] = []
    @State private var working = false

    var current: String? { model.romRoots.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Cartella ROM").font(.headline)
            Text("Quella con dentro le cartelle delle console (gba, psx, switch…).").font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(candidates, id: \.volume) { c in
                        Text(c.volume).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(c.dirs, id: \.self) { d in
                            Button { choose(d) } label: {
                                HStack {
                                    Image(systemName: d == current ? "checkmark.circle.fill" : "folder")
                                        .foregroundStyle(d == current ? Color.cartuccia : .secondary)
                                    Text(RemotePath.name(d))
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(working)
                        }
                    }
                }
            }
            .frame(height: 240)
            HStack {
                Button("Rileva automaticamente") { choose(nil) }.disabled(working)
                Spacer()
                if working { ProgressView().controlSize(.small) }
            }
        }
        .padding(14)
        .frame(width: 300)
        .task { await load() }
    }

    func load() async {
        guard let cl = device.client else { return }
        let vols = device.volumes.map { ($0.volume.kind == .sdCard ? "microSD" : L("Memoria interna"), $0.volume.path) }
        var out: [(volume: String, dirs: [String])] = []
        for (name, path) in vols {
            let dirs = ((try? await cl.background { try $0.list(path) }) ?? [])
                .filter { $0.isDirectory && !$0.isHidden }.map(\.path).sorted { $0.lowercased() < $1.lowercased() }
            out.append((name, dirs))
        }
        candidates = out
    }

    func choose(_ path: String?) {
        working = true
        Task {
            await device.setROMRoot(path)
            working = false
            if let root = model.romRoots.first, let p = model.devicePlace(root) { model.navigate(to: p) }
        }
    }
}

extension RemotePath {
    /// Percorso del Thor come lo legge una persona: «/sdcard» (nome storico di Android per la MEMORIA INTERNA) diventa
    /// «Memoria interna», «/storage/XXXX-XXXX» diventa «microSD»; le cartelle separate da ›.
    static func friendly(_ path: String) -> String {
        var rest = path
        var head = ""
        for internalRoot in ["/storage/emulated/0", "/sdcard"] where rest == internalRoot || rest.hasPrefix(internalRoot + "/") {
            head = L("Memoria interna"); rest = String(rest.dropFirst(internalRoot.count)); break
        }
        if head.isEmpty, rest.hasPrefix("/storage/") {
            let parts = rest.split(separator: "/", maxSplits: 2).map(String.init)   // ["storage", "XXXX-XXXX", resto]
            if parts.count >= 2, parts[1] != "self" { head = "microSD"; rest = parts.count > 2 ? "/" + parts[2] : "" }
        }
        let tail = rest.split(separator: "/").joined(separator: " › ")
        if head.isEmpty { return path }
        return tail.isEmpty ? head : head + " › " + tail
    }
}

extension ToolbarContent {
    /// Nelle pagine del Thor e di Cartuccia: niente vetro dietro i pulsanti dei file (che lì sono invisibili).
    @ToolbarContentBuilder func pageHidden(_ hidden: Bool) -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            self.sharedBackgroundVisibility(hidden ? .hidden : .visible)
        } else {
            self
        }
    }
}

extension View {
    /// Vetro dietro un gruppo della barra in alto, disegnato da Cartuccia (quello di sistema è spento): così nelle pagine
    /// del Thor e di Cartuccia sparisce insieme ai pulsanti, senza che la barra si ricomponga.
    @ViewBuilder func toolbarPill(hidden: Bool) -> some View {
        // Stessa altezza per tutte le pillole (ricerca compresa).
        let c = self.padding(.horizontal, 6).frame(height: 36)   // alta come la pillola della barra laterale (in alto a sinistra)
        if #available(macOS 26.0, *) {
            c.glassEffect(.regular, in: Capsule()).opacity(hidden ? 0 : 1).allowsHitTesting(!hidden)
        } else {
            // macOS 14–15: niente Liquid Glass → stessa capsula col materiale di sistema.
            c.background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.08)))
                .opacity(hidden ? 0 : 1).allowsHitTesting(!hidden)
        }
    }
}

/// Campo di ricerca nella barra in alto (al posto di quello di sistema, così si può nascondere senza far ricomporre la barra).
/// ⌘F lo attiva (`searchPresented`), Invio cerca anche nelle sottocartelle/tutti i giochi, Esc svuota.
struct ToolbarSearchField: View {
    @ObservedObject var model: ExplorerModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(KeyNav.searchPrompt, text: $model.filterText)
                .textFieldStyle(.plain)
                .focused($focused)
                .frame(width: 170)
                .onSubmit { model.runDeepSearch() }
                // Esc esce dal campo tenendo la ricerca (vedi `KeyNav`): la X la svuota
            Button { model.filterText = "" } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .opacity(model.filterText.isEmpty ? 0 : 1)
                .iconHelp(L("Svuota"))
        }
        .padding(.horizontal, 6)
        .onChange(of: model.searchPresented) { _, on in
            if on { focused = true; model.searchPresented = false; KeyNav.focusSearchField() }
        }
    }
}

struct HiddenWindowTitle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) { content.toolbar(removing: .title) } else { content }
    }
}

/// Il nome della finestra (menu Finestra, Mission Control) senza mostrarlo nella barra in alto.
struct WindowTitleSetter: NSViewRepresentable {
    let title: String
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            w.titleVisibility = .hidden
            if w.title != title { w.title = title }
        }
    }
}

/// Gruppo di risultati che si apre/chiude (freccetta + nome + quanti).
struct ResultGroupChip: View {
    let title: String
    let count: Int
    @Binding var open: Bool
    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(open ? 90 : 0))
                Text(title)
                Text("\(count)").foregroundStyle(.secondary)
            }
            .font(.callout)
            .opacity(open ? 1 : 0.6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: open)
    }
}

/// Stato vuoto nello stile di Cartuccia (icona tenue, titolo arrotondato, spiegazione breve, pulsante facoltativo).
struct EmptyState: View {
    let symbol: String
    let title: String
    var text: String = ""
    var action: (String, () -> Void)? = nil
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 38, weight: .light)).foregroundStyle(.secondary.opacity(0.7))
            Text(title).font(.system(.title3, design: .rounded).weight(.semibold)).multilineTextAlignment(.center)
            if !text.isEmpty {
                Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 360)
            }
            if let action {
                Button(action.0, action: action.1).controlSize(.regular).padding(.top, 4)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
