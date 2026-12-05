import SwiftUI
import ADBKit
import AppKit
import CartucciaCore

/// Barra laterale destra "Smistamento".
struct SortingPanel: View {
    @ObservedObject var model: SortingModel
    @ObservedObject var recent = GameCollections.shared
    /// Nel pannello della barra dei menu la conferma compare dentro il pannello, non al centro dello schermo.
    var inlineConfirm = false
    @State private var targeted = false
    @State private var pickerFor: Set<UUID>?

    var body: some View {
        VStack(spacing: 0) {
            header
            ApkStatusLine()
            Divider()
            ZStack {
                if model.items.isEmpty { dropZone } else { list }
                if targeted {
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.cartuccia, style: StrokeStyle(lineWidth: 3, dash: [8, 5]))
                        .background(Color.cartuccia.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        .padding(6)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxHeight: .infinity)
            .itemDrop(model.explorer, targeted: $targeted) { receive($0) }
            Divider()
            footer
        }
        .onAppear { model.ensureDestination() }
        .onChange(of: ConversionCenter.shared.revision) { _, _ in
            model.computeConversions()
            model.scheduleCheck()
        }
        .confirmationDialog(confirmTitle, isPresented: inlineConfirm ? .constant(false) : $model.confirmTransfer, titleVisibility: .visible) {
            Button("Trasferisci") { model.transfer() }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text(confirmMessage)
        }
        .popover(isPresented: Binding(get: { pickerFor != nil }, set: { if !$0 { pickerFor = nil } }),
                 arrowEdge: .leading) {
            if let ids = pickerFor {
                ConsolePicker(model: model, ids: ids) { pickerFor = nil }
            }
        }
    }

    // MARK: intestazione

    var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Smistamento").font(.headline)
                Spacer()
                if model.analyzing > 0 { ProgressView().controlSize(.small) }
                Menu {
                    if let roots = Optional(model.device.volumes.compactMap(\.romRoot)), !roots.isEmpty {
                        ForEach(roots, id: \.self) { r in
                            Button("Thor · \(RemotePath.friendly(r))") { model.destination = .thor(root: r); model.refreshDecisions() }
                        }
                    }
                    Button("Cartella sul Mac (es. microSD nel lettore)…") { model.chooseLocalDestination() }
                    Divider()
                    Button("Dimentica le scelte ricordate") { model.forgetMemory() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .iconHelp(L("Destinazione e opzioni"))
            }
            Text(model.destination?.label ?? L("Collega il Thor o scegli una cartella"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(12)
    }

    var dropZone: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text("Trascina qui le ROM").font(.title3)
            Text("Dal Finder o dall'esplora file: riconosco la console di ogni file e ti mostro dove finirà. Le app Android (.apk, .apks, .xapk, .apkm) si installano sul Thor.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .font(.callout)
            // due pulsanti gemelli: stessa pillola, stessa larghezza
            VStack(spacing: 8) {
                Button { chooseFiles() } label: {
                    Label("Scegli file…", systemImage: "folder").frame(minWidth: 140)
                }
                Button { RomPatchModel.shared.open(explorer: model.explorer) } label: {
                    Label("Applica patch…", systemImage: "bandage").frame(minWidth: 140)
                }
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.regular)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Rilascio nello Smistamento: le patch (con l'eventuale ROM) aprono la pagina «Applica patch», il resto si smista.
    /// Anche le app Android si installano da qui (un solo punto per tutto ciò che va sul Thor).
    func receive(_ drops: [DropItem]) {
        let urls = drops.compactMap(\.url).filter(\.isFileURL)
        let keep = Set(SortingRouter.route(urls, model: model))
        let rest = drops.filter { d in d.url.map { !$0.isFileURL || keep.contains($0) } ?? true }
        if !rest.isEmpty { model.add(rest) }
    }

    func chooseFiles() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = true
        p.allowsMultipleSelection = true
        p.prompt = L("Aggiungi")
        if p.runModal() == .OK { model.add(SortingRouter.route(p.urls, model: model).compactMap(ExplorerModel.localItem)) }
    }

    // MARK: elenco a gruppi

    var list: some View {
        List(selection: $model.selection) {
            ForEach(model.groups) { g in
                Section {
                    ForEach(g.items) { it in
                        SortRow(model: model, item: it)
                            .tag(it.id)
                            .contextMenu {
                                let ids = model.selection.contains(it.id) ? model.selection : [it.id]
                                Button("Cambia console…") { pickerFor = ids }
                                if let c = it.conversion, it.source.source == .local {
                                    if it.willConvert {
                                        Button("Non convertire") { model.setConversion(false, for: ids) }
                                    } else {
                                        Button("Converti in .\(c.rule.output.isEmpty ? L("file estratti") : c.rule.output)") {
                                            model.setConversion(true, for: ids)
                                        }
                                    }
                                }
                                Button("Rimuovi dallo smistamento") { model.remove(ids) }
                            }
                    }
                } header: {
                    GroupHeader(model: model, group: g) { pickerFor = Set(g.items.map(\.id)) }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .listStyle(.inset)
        .onDeleteCommand { model.remove(model.selection) }
    }

    // MARK: piede

    /// Riepilogo prima del trasferimento, dentro il pannello (barra dei menu).
    var inlineConfirmBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(confirmTitle).font(.headline)
            ScrollView { Text(confirmMessage).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
                .frame(maxHeight: 140)
            HStack {
                Button("Annulla") { model.confirmTransfer = false }
                Spacer()
                Button("Trasferisci") { model.confirmTransfer = false; model.transfer() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cartuccia.opacity(0.15)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cartuccia.opacity(0.5)))
    }

    var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if inlineConfirm && model.confirmTransfer { inlineConfirmBox }
            if let r = model.report {
                Text(r).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.showSupport {
                SupportNudge(close: { withAnimation(.smooth) { model.showSupport = false } })
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            let s = model.summary
            if !model.items.isEmpty {
                Text(summaryLine(s)).font(.caption).foregroundStyle(.secondary)
                if let c = model.spaceCheck { spaceRow(c, s) }
            }
            if model.convertingCount > 0 {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("\(model.convertingCount) conversioni in corso").font(.caption)
                    Spacer()
                    Button("Annulla conversioni") { model.cancelConversions() }.font(.caption)
                }
            }
            if !s.missingTools.isEmpty || s.needsKeys {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(s.missingTools, id: \.name) { t in
                        HStack {
                            Label("Manca \(t.name)", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Spacer()
                            if let tool = OptionalTool(rawValue: t.name) {
                                Button("Installa…") { ToolInstaller.shared.open(tool) }
                            }
                        }
                    }
                    if s.needsKeys {
                        HStack {
                            Label("Serve prod.keys per le conversioni Switch", systemImage: "key.fill")
                                .foregroundStyle(.orange)
                            Spacer()
                            Button("Impostazioni…") { AppSettings.open() }
                        }
                    }
                }
                .font(.caption)
            }
            if !model.items.isEmpty && model.unreadableFolders.isEmpty && (model.checks > 0 || model.analyzing > 0) {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Controllo cosa c'è già nella destinazione…").font(.caption).foregroundStyle(.secondary)
                }
            }
            if !model.unreadableFolders.isEmpty {
                HStack {
                    Label("Non riesco a leggere la destinazione: finché non la leggo non trasferisco nulla.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.red).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Riprova") { model.retryCheck() }
                }
                .font(.caption)
            }
            if s.thorConversions > 0 {
                Toggle("Dopo la conversione elimina per sempre gli NSZ dal Thor", isOn: $model.deleteThorNSZ)
                    .toggleStyle(.cartucciaCheckbox).font(.callout)
                    .help("Spento: gli NSZ restano sul Thor accanto agli NSP. Android non ha il cestino.")
            }
            NewGameArtRow()
            HStack {
                Toggle("Nomi puliti", isOn: $model.cleanNames)
                    .toggleStyle(.cartucciaCheckbox)
                    .font(.callout)
                    .help("I giochi che arrivano dal Mac vengono salvati con un nome semplice (es. «Mario Kart 8 Deluxe.nsp»). I file già sul Thor non vengono rinominati.")
                Toggle("Salta già presenti", isOn: $model.skipExisting)
                    .toggleStyle(.cartucciaCheckbox)
                    .font(.callout)
                Toggle(".m3u", isOn: $model.autoPlaylists)
                    .toggleStyle(.cartucciaCheckbox)
                    .font(.callout)
                    .help("Per i giochi a più dischi («Gioco (Disc 1)», «(Disc 2)»…) crea da sola la playlist .m3u nella cartella di destinazione.")
                Spacer()
            }
            HStack {
                if model.items.isEmpty && !recent.recent.isEmpty {
                    // Finché non arrivano file nuovi: il pulsante per vedere i giochi dell'ultimo caricamento
                    // (al posto di Cambia console / Svuota, in un colore diverso per farsi notare).
                    Button { model.showRecent() } label: {
                        Label("Appena caricati (\(recent.recent.count))", systemImage: "tray.and.arrow.down.fill")
                    }
                    .buttonStyle(YellowPill())
                    .help("Mostra solo i giochi dell'ultimo Smistamento: comodo per sceglierne le immagini")
                    Spacer()
                } else {
                    Button("Cambia console…") { pickerFor = model.selection }
                        .disabled(model.selection.isEmpty)
                    Spacer()
                    Button("Svuota") { model.clear() }
                        .disabled(model.items.isEmpty)
                }
                Button {
                    model.confirmTransfer = true
                } label: {
                    Label("Trasferisci", systemImage: "arrow.right.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.canTransfer)
                .keyboardShortcut(.return, modifiers: [.command])
            }
        }
        .padding(12)
    }

    /// Stima dello spazio: quanto occupano i file e quanto resta nella destinazione, PRIMA di trasferire.
    @ViewBuilder func spaceRow(_ c: SortingModel.SpaceCheck, _ s: SortingModel.Summary) -> some View {
        let place = model.destinationRoot?.source.isDevice == true ? L("sul Thor") : L("sul Mac")
        let need = (s.estimated ? L("circa ") : "") + fmtSize(s.needed)
        if c.fits {
            Label("Occupano \(need) · \(place) ne restano \(fmtSize(c.after))", systemImage: "internaldrive")
                .font(.caption).foregroundStyle(.secondary)
                .help("Spazio libero ora \(place): \(fmtSize(c.free)). Cartuccia lascia sempre 500 MB di margine.")
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Label(c.sureFails ? "Non c'entra: servono \(need), \(place) liberi \(fmtSize(c.free))"
                                  : "Potrebbe non entrare: servono \(need), \(place) liberi \(fmtSize(c.free))",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(c.sureFails ? Color.red : ThorHome.yellow)
                Text(c.sureFails
                     ? "Togli qualche gioco dall'elenco o libera spazio (Spazio sul Thor, Pulizia). Cartuccia lascia sempre 500 MB di margine."
                     : "Le conversioni si possono solo stimare. Se lo spazio finisce, il trasferimento si ferma prima di copiare.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func summaryLine(_ s: SortingModel.Summary) -> String {
        var parts = [model.items.count == 1 ? L("1 file") : L("\(model.items.count) file")]
        if s.files > 0 { parts.append(L("\(s.files) da trasferire (\(fmtSize(s.bytes)))")) }
        if s.unassigned > 0 { parts.append(L("\(s.unassigned) da assegnare")) }
        if s.skipped > 0 { parts.append(L("\(s.skipped) già presenti")) }
        if s.conversions > 0 { parts.append(L("\(s.conversions) da convertire")) }
        return parts.joined(separator: " · ")
    }

    var confirmTitle: String {
        let s = model.summary
        return L("Trasferire \(s.files) file (\(fmtSize(s.bytes)))?")
    }

    var confirmMessage: String {
        let s = model.summary
        var lines: [String] = []
        let byFolder = Dictionary(grouping: model.toTransfer, by: \.folder)
        for (f, list) in byFolder.sorted(by: { model.displayName($0.key) < model.displayName($1.key) }) {
            lines.append(L("• \(model.displayName(f)) → \(f)/ : \(list.count) file"))
        }
        if !s.newFolders.isEmpty { lines.append(L("\nCartelle nuove da creare: ") + s.newFolders.joined(separator: ", ")) }
        if s.skipped > 0 { lines.append(L("Saltati perché già presenti: \(s.skipped)")) }
        if !s.overwrites.isEmpty {
            lines.append(L("Verranno SOSTITUITI (c'è già un file con lo stesso nome): ") + s.overwrites.prefix(20).joined(separator: ", ")
                         + (s.overwrites.count > 20 ? L(" e altri \(s.overwrites.count - 20)") : ""))
        }
        if s.unassigned > 0 { lines.append(L("Non trasferiti perché senza console: \(s.unassigned)")) }
        if s.conversions > 0 {
            let conv = model.toTransfer.filter { $0.willConvert && !$0.convertsOnThor }
            lines += SortingModel.conversionNotices(onMac: conv.count, onThor: s.thorConversions, deleteThorNSZ: model.deleteThorNSZ)
            for (name, n) in Dictionary(grouping: conv, by: { $0.conversion?.rule.name ?? "" }).map({ ($0.key, $0.value.count) }).sorted(by: { $0.0 < $1.0 }) {
                lines.append("• \(name): \(n)")
            }
            if !conv.isEmpty { lines.append(L("Spazio temporaneo necessario: circa \(fmtSize(s.tempSpace))")) }
            if !s.missingTools.isEmpty {
                lines.append(L("⚠️ Mancano: ") + s.missingTools.map(\.name).joined(separator: ", ") + L(" — quei file non verranno trasferiti"))
            }
            if s.needsKeys { lines.append(L("⚠️ Manca prod.keys — i file Switch da convertire non verranno trasferiti")) }
            if !conv.isEmpty, ConversionCenter.shared.settings.deleteOriginals {
                lines.append(L("Gli originali convertiti finiranno nel Cestino del Mac a trasferimento riuscito."))
            }
        }
        if let c = model.spaceCheck {
            let place = model.destinationRoot?.source.isDevice == true ? L("sul Thor") : L("sul Mac")
            lines.append(L("\nSpazio: occupano \(s.estimated ? L("circa ") : "")\(fmtSize(s.needed)) · \(place) ne restano \(fmtSize(max(0, c.after)))")
                         + (c.fits ? "" : L(" ⚠️ potrebbe non bastare")))
        }
        if model.toTransfer.contains(where: { $0.source.source.isDevice && !$0.convertsOnThor }) {
            lines.append(L("I file già sul Thor vengono spostati, non copiati."))
        }
        return lines.joined(separator: "\n")
    }
}

/// Intestazione di un gruppo: icona e nome della console, numero di file, cartella nuova.
struct GroupHeader: View {
    @ObservedObject var model: SortingModel
    let group: SortingModel.Group
    let change: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            if group.folder.isEmpty {
                Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange)
            } else {
                ConsoleIcon(folderName: group.folder, size: 20)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(model.displayName(group.folder)).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                if !group.folder.isEmpty {
                    Text(model.isNewFolder(group.folder) ? "\(group.folder)/ — cartella nuova" : "\(group.folder)/")
                        .font(.caption2)
                        .foregroundStyle(model.isNewFolder(group.folder) ? .orange : .secondary)
                }
            }
            Spacer()
            Text("\(group.items.count)")
                .font(.caption)
                .padding(.horizontal, 6)
                .background(.quaternary, in: Capsule())
            Button(group.folder.isEmpty ? L("Assegna…") : L("Cambia…"), action: change)
                .buttonStyle(.borderless)
                .font(.caption)
        }
        .padding(.vertical, 2)
    }
}

/// Una riga: stato, nome, dimensione, nota.
struct SortRow: View {
    static func presentLabel(_ other: String?) -> String {
        other.map { L("Già presente come «\($0)»") } ?? L("Già presente sul Thor")
    }
    @ObservedObject var model: SortingModel
    let item: SortingModel.Item

    var body: some View {
        HStack(spacing: 8) {
            statusIcon.frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(item.absorbed ? .secondary : .primary)
                    if let c = item.conversion, item.source.source == .local || item.convertsOnThor, !item.absorbed {
                        ConversionBadge(choice: c, active: item.willConvert)
                    }
                }
                // «Già presente» subito sotto il titolo, in colore: è l'informazione che conta di più
                if item.state == .pending, item.status == .present {
                    // rosso, con l'icona dei Doppioni della Pulizia
                    Label(Self.presentLabel(item.presentAs),
                          systemImage: ToolStyle.section("dup").symbol)
                        .font(.caption.weight(.semibold)).foregroundStyle(ThorHome.red).lineLimit(1).truncationMode(.middle)
                }
                Text(detail).font(.caption2).foregroundStyle(detailColor).lineLimit(3).help(detail)
                if item.state == .converting {
                    ProgressView(value: item.convertProgress ?? 0).controlSize(.mini)
                }
            }
            Spacer(minLength: 4)
            Text(fmtSize(item.source.size)).font(.caption2).foregroundStyle(.secondary).monospacedDigit()
        }
        .help(item.source.path)
    }

    @ViewBuilder var statusIcon: some View {
        switch item.state {
        case .converting: Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.purple)
        case .queued: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .skipped: Image(systemName: "equal.circle.fill").foregroundStyle(Color.cartuccia)
        case .failed: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .pending:
            switch item.status {
            case .certain: Image(systemName: "checkmark.circle").foregroundStyle(.green)
            case .check: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            case .unknown: Image(systemName: "questionmark.circle.fill").foregroundStyle(.orange)
            case .present: Image(systemName: "equal.circle").foregroundStyle(Color.cartuccia)
            }
        }
    }

    var detailColor: Color {
        if case .failed = item.state { return .red }
        return .secondary
    }

    var detail: String {
        switch item.state {
        case .failed(let m): return L("Errore: \(m)")
        case .done: return L("Trasferito")
        case .skipped: return L("Già presente, saltato")
        case .queued: return item.willConvert ? L("Convertito, in coda…") : L("In coda…")
        case .converting:
            return L("Conversione in \(item.conversion?.rule.output.uppercased() ?? "")… \(Int((item.convertProgress ?? 0) * 100))%")
        case .pending: break
        }
        if item.absorbed { return L("traccia: viaggia dentro il CHD") }
        var parts: [String] = []
        if item.source.source.isDevice { parts.append(L("già sul Thor")) }
        if let t = item.cleanTarget { parts.append("→ \(t)") }
        switch item.status {
        case .present:
            // la riga gialla sopra lo dice già: qui solo il dettaglio
            parts.append(item.presentAs != nil ? L("stesso contenuto, nome diverso: non serve copiarlo") : L("stesso nome e dimensione nella destinazione"))
        case .unknown:
            if item.decision.alternatives.count > 1 {
                parts.append(L("Possibili: ") + item.decision.alternatives.map(model.displayName).joined(separator: ", "))
            } else {
                parts.append(item.note.isEmpty ? L("console non riconosciuta") : item.note)
            }
        case .check:
            let why: String
            switch item.decision.reason {
            case .sourceFolder: why = L("dedotta dalla cartella di origine")
            case .onlyFolder: why = L("unica cartella compatibile")
            case .destinationCatalog: why = L("dalle estensioni della cartella")
            default: why = L("da controllare")
            }
            parts.append(why)
            if item.decision.alternatives.count > 1 {
                parts.append(L("altre: ") + item.decision.alternatives.filter { $0 != item.folder }.map(model.displayName).joined(separator: ", "))
            }
        case .certain:
            if item.manual { parts.append(L("scelta a mano")) }
            else if item.decision.reason == .remembered { parts.append(L("scelta ricordata")) }
            else if !item.note.isEmpty { parts.append(item.note) }
        }
        return parts.joined(separator: " · ")
    }
}

/// Griglia di console per correggere la destinazione (si sceglie la console, non la cartella).
struct ConsolePicker: View {
    @ObservedObject var model: SortingModel
    let ids: Set<UUID>
    let done: () -> Void
    @State private var query = ""
    @State private var rememberExt = false
    @State private var rememberSource = false

    var exts: [String] {
        Array(Set(model.items.filter { ids.contains($0.id) }.map(\.ext).filter { !$0.isEmpty })).sorted()
    }

    var choices: [(folder: String, name: String, exists: Bool)] {
        let q = query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        guard !q.isEmpty else { return model.pickerChoices }
        return model.pickerChoices.filter {
            $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).contains(q)
                || $0.folder.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(ids.count == 1 ? "Scegli la console" : "Scegli la console per \(ids.count) file").font(.headline)
            TextField("Cerca console", text: $query).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 8) {
                    ForEach(choices, id: \.folder) { c in
                        Button {
                            model.assign(c.folder, to: ids, rememberExtension: rememberExt, rememberSource: rememberSource)
                            done()
                        } label: {
                            VStack(spacing: 4) {
                                ConsoleIcon(folderName: c.folder, size: 44)
                                Text(c.name).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
                                if !c.exists { Text("nuova").font(.caption2).foregroundStyle(.orange) }
                            }
                            .frame(width: 92, height: 92)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("\(c.name) → \(c.folder)/")
                    }
                }
            }
            .frame(height: 300)
            if !exts.isEmpty {
                Toggle("Ricorda per i file .\(exts.joined(separator: ", ."))", isOn: $rememberExt)
                    .toggleStyle(.cartucciaCheckbox)
            }
            Toggle("Ricorda per la cartella di origine", isOn: $rememberSource)
                .toggleStyle(.cartucciaCheckbox)
        }
        .padding(14)
        .frame(width: 420)
    }
}

/// Etichetta 🔄 per un file da convertire.
struct ConversionBadge: View {
    let choice: ConversionChoice
    let active: Bool

    var body: some View {
        let target = choice.rule.output.isEmpty ? L("estrai") : choice.rule.output.uppercased()
        Text("🔄 \(target)")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background((active ? Color.purple : Color.gray).opacity(active ? 0.2 : 0.12), in: Capsule())
            .foregroundStyle(active ? Color.purple : Color.secondary)
            .strikethrough(!active)
            .help("\(choice.rule.name) — \(choice.necessary ? L("necessaria: il formato non è tra quelli supportati dalla cartella") : L("consigliata"))"
                  + (active ? "" : L(" (disattivata)")) + (choice.rule.note.map { "\n\($0)" } ?? ""))
    }
}

/// Pulsante giallo dei tasti del logo, disegnato da Cartuccia: i pulsanti «in evidenza» di sistema diventano grigi quando la
/// finestra non è attiva (il giallo si spegneva).
struct YellowPill: ButtonStyle {
    var small = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font((small ? Font.caption : .callout).weight(.semibold))
            .foregroundStyle(Color(hex: 0x2A2400))
            .padding(.horizontal, small ? 10 : 12).frame(height: small ? 24 : 28)
            .background(Capsule().fill(ThorHome.yellow.opacity(configuration.isPressed ? 0.8 : 1)))
            .contentShape(Capsule())
    }
}

/// Avanzamento ed esito dell'installazione di app Android avviata dallo Smistamento.
struct ApkStatusLine: View {
    @ObservedObject var apk = ApkManager.shared

    var body: some View {
        if apk.busy || apk.message != nil {
            HStack(spacing: 8) {
                if apk.busy { ProgressView().controlSize(.small) }
                else { Image(systemName: "shippingbox.fill").foregroundStyle(Color.cartuccia) }
                Text(apk.busy ? apk.step : apk.message ?? "").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if !apk.busy {
                    Button { apk.message = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.borderless).foregroundStyle(.secondary).iconHelp(L("Chiudi"))
                }
            }
            .padding(.horizontal, 12).padding(.bottom, 8)
        }
    }
}
