import SwiftUI
import ADBKit
import CartucciaCore

/// Schede funzionanti della panoramica del Thor: tutto si fa da qui, niente pagine separate.
struct ThorCard<Content: View, Accessory: View>: View {
    let title: String
    let symbol: String
    let color: Color
    let summary: String
    /// Logo disegnato al posto del cerchio colorato (es. Salvataggi).
    var icon: AnyView?
    @ViewBuilder var accessory: Accessory
    @ViewBuilder var content: Content

    init(_ title: String, symbol: String, color: Color, summary: String, icon: AnyView? = nil,
         @ViewBuilder accessory: () -> Accessory = { EmptyView() }, @ViewBuilder content: () -> Content) {
        self.title = title; self.symbol = symbol; self.color = color; self.summary = summary; self.icon = icon
        self.accessory = accessory(); self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                if let icon {
                    icon.frame(width: 34, height: 34)
                } else {
                    CreamGlyph(symbol: symbol)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(.headline, design: .rounded)).foregroundStyle(.white)
                    Text(summary).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                Spacer(minLength: 6)
                accessory
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 230, maxHeight: 230, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.1)))
    }
}

/// Riga compatta dentro una scheda.
struct ThorRow<Trailing: View>: View {
    let dot: Color
    let text: String
    var detail: String? = nil
    var tag: String? = nil
    var detailLines = 4
    @ViewBuilder var trailing: Trailing

    init(dot: Color, _ text: String, detail: String? = nil, tag: String? = nil, detailLines: Int = 4,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.dot = dot; self.text = text; self.detail = detail; self.tag = tag; self.detailLines = detailLines
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Circle().fill(dot).frame(width: 7, height: 7)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(text).font(.callout).foregroundStyle(.white).lineLimit(1)
                    if let tag {
                        Text(tag).font(.system(size: 9, weight: .semibold)).textCase(.uppercase)
                            .foregroundStyle(tag == L("da sistemare") ? Color(hex: 0xFFD27A) : .white.opacity(0.6))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().stroke(.white.opacity(0.25)))
                    }
                }
                if let detail { Text(detail).font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(detailLines) }
            }
            Spacer(minLength: 4)
            trailing
        }
    }
}

/// Lista che scorre DENTRO la scheda (il layout resta fisso): niente barra di scorrimento,
/// bordi sfumati dove c'è altro e una freccetta in basso finché resta qualcosa da vedere.
struct ThorScroll<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var space = UUID()
    @State private var top: CGFloat = 0
    @State private var contentH: CGFloat = 0
    @State private var viewH: CGFloat = 0

    var above: Bool { top < -2 }
    var below: Bool { contentH + top > viewH + 2 }

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 6)
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { measure(g.frame(in: .named(space))) }
                        .onChange(of: g.frame(in: .named(space))) { _, f in measure(f) }
                })
        }
        .coordinateSpace(name: space)
        .scrollIndicators(.never)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { viewH = g.size.height }
                .onChange(of: g.size.height) { _, h in viewH = h }
        })
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [above ? .clear : .black, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                Rectangle()
                LinearGradient(colors: [.black, below ? .clear : .black], startPoint: .top, endPoint: .bottom).frame(height: 22)
            }
        }
        .overlay(alignment: .bottom) {
            if below {
                Image(systemName: "chevron.compact.down")
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                    .offset(y: 4)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: below)
    }

    private func measure(_ f: CGRect) { top = f.minY; contentH = f.height }
}

// MARK: - Salute

/// Resoconto della Salute (pagina intera, come la Pulizia): una pillola per voce, con le sue azioni.
struct HealthReport: View {
    @ObservedObject var model: ExplorerModel
    let close: () -> Void
    @State private var managing: String?
    @ObservedObject var integrity = IntegrityModel.shared
    @ObservedObject var health = HealthModel.shared
    @ObservedObject var library = ConsoleLibrary.shared
    @EnvironmentObject var device: DeviceManager
    @State private var confirmMove: ([FileItem], String)?
    @State private var confirmDelete: [FileItem]?
    @State private var newFolderItems: [FileItem]?
    @State private var newFolderName = "updates"
    @State private var note: String?

    var summary: String {
        if health.running { return L("controllo in corso…") }
        if health.lastRun == nil { return L("non ancora controllato") }
        let p = health.problemCount, h = health.issues.count - p
        if p > 0 { return "\(p) \(p == 1 ? L("cosa da sistemare") : L("cose da sistemare"))" }
        return h > 0 ? L("nessun problema · \(h) \(h == 1 ? L("suggerimento") : L("suggerimenti")) qui sotto") : L("nessun problema")
    }

    var moveTargets: [String] { library.folders.filter { $0.extensions.isEmpty && $0.fullName.isEmpty }.map(\.name).sorted() }
    /// Cartelle dei contenuti aggiuntivi di Eden sotto la cartella ROM (relative): spostandoci update e DLC, Cocoon non
    /// li mostra più come giochi ed Eden continua a leggerli.
    @ObservedObject private var edenContent = EdenContent.shared
    var edenTarget: String { EdenContent.shared.target(romRoot: device.volumes.compactMap(\.romRoot).first ?? "/sdcard/ROMs").rel }
    func loadEdenTargets() async { if let c = device.client { await EdenContent.shared.refresh(c) } }

    var body: some View {
        content.task { await loadEdenTargets() }
    }

    var content: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Button(action: close) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: 15, weight: .bold))
                        Text("AYN Thor").font(.system(.title3, design: .rounded).weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(.white.opacity(0.1)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)   // Esc torna ad Ayn Thor
                VStack(alignment: .leading, spacing: 0) {
                    Text("Salute").font(.system(.title3, design: .rounded).weight(.bold)).foregroundStyle(.white)
                    Text(summary).font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                Button { Task { await health.runAll(device: device) } } label: {
                    Label("Ricontrolla", systemImage: "arrow.clockwise").font(.callout.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(.white.opacity(0.1))).contentShape(Capsule())
                }
                .buttonStyle(.plain).foregroundStyle(.white).disabled(health.fullRunning)
            }
            // Composizione fissa come la Pulizia: ogni sezione al suo posto, anche quando è tutto a posto.
            let sections = HealthSection.all()
            GeometryReader { geo in
                let gap: CGFloat = 14
                let W = geo.size.width + gap, H = geo.size.height + gap
                ZStack(alignment: .topLeading) {
                    ForEach(sections) { sec in
                        let r = CleanupPage.healthSlot(HealthSection.slotKey[sec.id] ?? "unplayed")
                        HealthSectionCard(section: sec) { withAnimation(.smooth(duration: 0.35)) { managing = sec.id } }
                            .frame(width: r.width * W - gap, height: r.height * H - gap)
                            .offset(x: r.minX * W, y: r.minY * H)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
            HStack {
                Button { withAnimation(.smooth(duration: 0.35)) { managing = HealthSection.order[0] } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.cartuccia).frame(width: 32, height: 32).background(Circle().fill(.white))
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Approfondisci").font(.system(.title3, design: .rounded).weight(.bold))
                            Text("il resoconto voce per voce").font(.caption).opacity(0.75)
                        }
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).opacity(0.7)
                    }
                    .foregroundStyle(.white)
                    .padding(.leading, 10).padding(.trailing, 20).padding(.vertical, 9)
                    .background(Capsule().fill(.white.opacity(0.18)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 1.2))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                Spacer()
                if let note { Text(note).font(.caption).foregroundStyle(Color(hex: 0xB4ADDC)) }
            }
        }
        .padding(.horizontal, 28).padding(.top, 6).padding(.bottom, 18)
        .fontDesign(.rounded)
        .overlay {
            if let m = managing {
                HealthManager(current: m,
                              back: { withAnimation(.smooth(duration: 0.35)) { managing = nil } }) { i in action(i) }
                    .padding(.horizontal, 28).padding(.bottom, 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .confirmationDialog("Spostare \(confirmMove?.0.count ?? 0) file in «\(confirmMove?.1 ?? "")»?", isPresented: Binding(
            get: { confirmMove != nil }, set: { if !$0 { confirmMove = nil } })) {
            Button("Sposta") { if let m = confirmMove { move(m.0, to: m.1) }; confirmMove = nil }
            Button("Annulla", role: .cancel) { confirmMove = nil }
        } message: {
            device.hasCocoon
                ? Text("Restano sul Thor, solo in un'altra cartella. Cocoon non li mostrerà più come giochi.")
                : Text("Restano sul Thor, solo in un'altra cartella.")
        }
        .confirmationDialog("Eliminare \(confirmDelete?.count ?? 0) file dal Thor per sempre?", isPresented: Binding(
            get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Elimina per sempre", role: .destructive) { if let d = confirmDelete { delete(d) }; confirmDelete = nil }
            Button("Annulla", role: .cancel) { confirmDelete = nil }
        } message: {
            Text((confirmDelete ?? []).prefix(6).map(\.name).joined(separator: "\n")
                 + L("\n\nAndroid non ha il cestino: Eden non li avrà più."))
        }
        .alert("Nuova cartella nella cartella ROM", isPresented: Binding(
            get: { newFolderItems != nil }, set: { if !$0 { newFolderItems = nil } })) {
            TextField("Nome", text: $newFolderName)
            Button("Continua") {
                let n = newFolderName.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
                if let items = newFolderItems, !n.isEmpty { confirmMove = (items, n) }
                newFolderItems = nil
            }
            Button("Annulla", role: .cancel) { newFolderItems = nil }
        }
    }

    /// Pillola di una voce: pallino di stato, titolo, numero, etichetta, contenuto e azione.
    /// Pillole tutte della STESSA altezza (geometria regolare), icona del set a sinistra, contenuto che scorre.
    func pill<C: View, T: View>(icon: String, color: Color, title: String, count: Int?, tag: String?,
                                @ViewBuilder content: () -> C, @ViewBuilder trailing: () -> T) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                CreamGlyph(symbol: icon, size: 34)
                Circle().fill(color).frame(width: 10, height: 10).overlay(Circle().stroke(Color(hex: 0x231C52), lineWidth: 2))
            }
        VStack(alignment: .leading, spacing: 8) {
            // titolo vuoto: la voce ha già la sua riga (BIOS, Integrità)
            if !title.isEmpty { HStack(spacing: 8) {
                Text(title + (count.map { " (\($0))" } ?? "")).font(.headline).foregroundStyle(.white).lineLimit(1)
                if let tag {
                    Text(tag.uppercased()).font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Capsule().stroke(.white.opacity(0.3)))
                }
                Spacer()
                trailing()
            } }
            ThorScroll { content() }
        }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 210, maxHeight: 210, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(LinearGradient(colors: [color.opacity(0.14), .white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.1)))
    }

    @ViewBuilder func action(_ i: HealthModel.Issue) -> some View {
        switch i.action {
        case .moveToUpdates(let items)?:
            // Azione principale: la cartella di update e DLC di Eden (creata se manca); le altre nel menu accanto
            let eden = edenTarget
            Button("Sposta in «\(RemotePath.name(eden))»") { confirmMove = (items, eden) }
                .controlSize(.small)
                .help("Eden legge update e DLC da questa cartella; Cocoon non li mostra più come giochi")
            Menu("Altro") {
                ForEach(moveTargets, id: \.self) { n in Button(n) { confirmMove = (items, n) } }
                if !moveTargets.isEmpty { Divider() }
                Button("Nuova cartella…") { newFolderItems = items; newFolderName = "updates" }
            }
            .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
            Button("Elimina…", role: .destructive) { confirmDelete = items }
                .controlSize(.small)
                .help("Toglie questi update/DLC dal Thor (per sempre): Eden li legge dalle cartelle, eliminandoli non li avrà più")
        case .convertOnThor(let items)?:
            Button("Converti") { model.thorPanel = nil; model.selection = Set(items.map(\.id)); model.pendingThorConvert = items }
                .controlSize(.small)
        case .createPlaylists(let list)?:
            Button("Crea") { Task { await createPlaylists(list) } }.controlSize(.small)
        case .reveal(let it)?:
            Button("Mostra") { model.navigate(to: it.parentPlace, select: it.id) }.controlSize(.small)
        default:
            EmptyView()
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
        note = L("Create \(made) playlist .m3u.")
        await health.run(device: device)
    }

    func delete(_ items: [FileItem]) {
        Task {
            var ok = 0
            for it in items where (try? await FileOps.run({ try FileOps.delete(it) })) != nil { ok += 1 }
            note = L("Eliminati \(ok) di \(items.count) file.")
            if let c = device.client, let root = device.volumes.compactMap(\.romRoot).first {
                await ConsoleLibrary.shared.load(client: c, root: root)
            }
            await health.run(device: device)
        }
    }

    func move(_ items: [FileItem], to folder: String) {
        guard let serial = device.connectedDevice?.serial, let root = device.volumes.compactMap(\.romRoot).first else { return }
        let dest = Place(source: .device(serial), path: RemotePath.join(root, folder))
        Task {
            try? await FileOps.run { try FileOps.makeDirectory(dest) }
            model.transfer(items, to: dest, cut: true)
            note = L("Spostamento avviato: lo trovi nella coda dei trasferimenti.")
            // cartella nuova di update e DLC che Eden ancora non conosce: si spiega come aggiungerla
            let eden = EdenContent.shared.target(romRoot: root)
            if folder == eden.rel, !eden.active, EdenContent.shared.hasEden {
                EdenContent.showSetupGuide(folder: dest.path, oldDirs: EdenContent.shared.otherContentDirs(romRoot: root))
            }
        }
    }
}

// MARK: - Duplicati

struct DuplicatesCard: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject var library = ConsoleLibrary.shared
    @EnvironmentObject var device: DeviceManager
    @State private var toDelete = Set<String>()
    @State private var confirm = false
    @State private var working = false
    @State private var note: String?

    var groups: [Duplicates.Group] { Duplicates.find(library.gameFiles) }

    var summary: String {
        let g = groups
        if g.isEmpty { return L("nessuno") }
        return L("\(g.count) \(g.count == 1 ? L("gioco") : L("giochi")) · \(ByteCountFormatter.string(fromByteCount: g.map(\.reclaimable).reduce(0, +), countStyle: .file)) liberabili")
    }

    var body: some View {
        ThorCard(L("Duplicati"), symbol: "square.on.square", color: ThorHome.blue, summary: summary) {
            if !toDelete.isEmpty {
                Button("Elimina \(toDelete.count)…") { confirm = true }.controlSize(.small).disabled(working)
            }
        } content: {
            if groups.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill").font(.system(size: 30)).foregroundStyle(Color(hex: 0x7FB6F0))
                    Text("Nessun duplicato").font(.system(.callout, design: .rounded).weight(.semibold)).foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ThorScroll {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(groups) { g in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(g.title).font(.callout.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                ForEach(g.files) { f in
                                    let kept = g.files.count - g.files.filter { toDelete.contains($0.path) }.count
                                    Toggle(isOn: Binding(get: { toDelete.contains(f.path) }, set: { on in
                                        if on { toDelete.insert(f.path) } else { toDelete.remove(f.path) }
                                    })) {
                                        Text("\(f.name) · \(fmtSize(f.size))").font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                                    }
                                    .toggleStyle(.cartucciaCheckbox)
                                    .disabled(!toDelete.contains(f.path) && kept <= 1)   // almeno una copia resta
                                }
                            }
                        }
                        if let note { Text(note).font(.caption).foregroundStyle(Color(hex: 0xB4ADDC)) }
                    }
                }
            }
        }
        .confirmationDialog("Eliminare definitivamente \(toDelete.count) file dal Thor?", isPresented: $confirm) {
            Button("Elimina", role: .destructive) { Task { await delete() } }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Non si possono recuperare. Di ogni gioco resta almeno una copia.")
        }
    }

    func delete() async {
        guard let c = device.client, let root = library.root else { return }
        working = true
        let paths = Array(toDelete)
        var failed: [String] = []
        for p in paths {
            do { try await c.background { try $0.remove(p) } } catch { failed.append((p as NSString).lastPathComponent) }
        }
        toDelete = []
        await library.load(client: c, root: root)
        await model.reload()
        working = false
        note = failed.isEmpty ? L("Eliminati \(paths.count) file.") : L("Non sono riuscito a eliminare: \(failed.joined(separator: ", "))")
    }
}

// MARK: - BIOS

/// Voce «BIOS» dentro la scheda Salute.
struct BIOSSection: View {
    @ObservedObject var health = HealthModel.shared
    @ObservedObject var library = ConsoleLibrary.shared

    var mine: [BIOSCatalog.Console] {
        let have = Set(library.nonEmpty.map { $0.system })
        return BIOSCatalog.consoles.filter { have.contains($0.id) }
    }

    var body: some View {
        let missing = health.biosMissing
        VStack(alignment: .leading, spacing: 4) {
            ThorRow(dot: missing == nil ? .gray : (missing!.isEmpty ? ThorHome.green : ThorHome.yellow),
                    missing == nil ? L("BIOS · controllo…") : missing!.isEmpty
                        ? (health.biosNeeded.isEmpty ? L("BIOS · non servono") : L("BIOS · tutti presenti"))
                        : L("BIOS · \(missing!.count) \(missing!.count == 1 ? L("console senza") : L("console senza"))"),
                    tag: (missing?.isEmpty ?? true) ? nil : L("da sistemare"))
            if let scan = health.biosScan, !mine.isEmpty {
                ThorScroll {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(mine) { c in
                            let lines = ConsoleBIOSRow(console: c, scan: scan).lines
                            Text("\(library.folder(named: c.id)?.displayName ?? c.id) · \(c.emulator) · \(lines.first?.text ?? c.note)")
                                .font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                        }
                        Text("Cartuccia controlla i BIOS che hai già sul Thor: non li scarica né li fornisce.")
                            .font(.caption2).foregroundStyle(.white.opacity(0.38)).padding(.top, 3)
                    }
                    .padding(.leading, 15)
                }
            }
        }
    }
}

struct BIOSCard: View {
    @ObservedObject var health = HealthModel.shared
    @ObservedObject var library = ConsoleLibrary.shared

    var mine: [BIOSCatalog.Console] {
        let have = Set(library.nonEmpty.map { $0.system })
        return BIOSCatalog.consoles.filter { have.contains($0.id) }
    }

    var summary: String {
        guard let m = health.biosMissing else { return L("controllo in corso…") }
        if !m.isEmpty { return "\(m.count) \(m.count == 1 ? L("console senza BIOS") : L("console senza BIOS"))" }
        return health.biosNeeded.isEmpty ? L("le tue console non ne hanno bisogno") : L("tutti presenti")
    }

    var body: some View {
        ThorCard("BIOS", symbol: "memorychip", color: ThorHome.yellow, summary: summary) {
            ThorScroll {
                VStack(alignment: .leading, spacing: 10) {
                    if let scan = health.biosScan {
                        ForEach(mine) { c in
                            let lines = ConsoleBIOSRow(console: c, scan: scan).lines
                            let worst = lines.map(\.mark)
                            let color: Color = worst.contains(.bad) ? ThorHome.red : (worst.contains(.warn) ? ThorHome.yellow : ThorHome.green)
                            ThorRow(dot: color, library.folder(named: c.id)?.displayName ?? c.id,
                                    detail: "\(c.emulator) · \(lines.first?.text ?? c.note)")
                        }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                    Text("Cartuccia controlla i BIOS che hai già sul Thor: non li scarica né li fornisce.")
                        .font(.caption2).foregroundStyle(.white.opacity(0.4))
                }
            }
        }
    }
}

// MARK: - Wi‑Fi

struct WifiCard: View {
    @EnvironmentObject var device: DeviceManager
    @EnvironmentObject var queue: TransferQueue
    /// Attivare o spegnere il Wi‑Fi riavvia adb: mai durante un trasferimento.
    private var busy: Bool { queue.activeCount > 0 }
    @ObservedObject private var finder = ThorFinder.shared
    @State private var code = ""
    @State private var working = false
    @State private var note: String?
    /// «Abbina…» premuto: si cerca il Thor in rete (qui macOS può chiedere la rete locale).
    @State private var searching = false

    var pairing: MDNSService? { finder.services.first(where: \.isPairing) }
    var wireless: Bool { device.connectedDevice?.isWireless == true }
    var ready: Bool { device.wirelessDevices.contains(where: \.isReady) }


    var summary: String {
        if wireless { return L("senza cavo") }
        if ready { return L("pronto") }
        return L("non attivo")
    }

    /// Cosa mostrare: UNA cosa per volta, così la scheda (di altezza fissa) è sempre impaginata allo stesso modo.
    enum Phase { case waiting, refused, working, pairing(MDNSService), on(cable: Bool), failed(String), searching, off }
    var phase: Phase {
        #if DEBUG   // `--prova-wifi attesa|rifiutato|lavoro|abbina|pronto|senza|errore|cerca|spento`
        if let i = CommandLine.arguments.firstIndex(of: "--prova-wifi"), i + 1 < CommandLine.arguments.count {
            switch CommandLine.arguments[i + 1] {
            case "attesa": return .waiting
            case "rifiutato": return .refused
            case "lavoro": return .working
            case "abbina": return .pairing(MDNSService(name: "x", type: "_adb-tls-pairing._tcp", address: "1.2.3.4:1"))
            case "pronto": return .on(cable: true)
            case "senza": return .on(cable: false)
            case "errore": return .failed(DeviceManager.wifiError("no route"))
            case "cerca": return .searching
            default: return .off
            }
        }
        #endif
        if device.localNetworkRefused { return .refused }
        if device.localNetworkWaiting { return .waiting }
        if working { return .working }
        if let p = pairing { return .pairing(p) }
        if wireless || ready { return .on(cable: !wireless) }
        if let note { return .failed(note) }
        return searching ? .searching : .off
    }

    private func line(_ t: String, strong: Bool = false) -> some View {
        Text(t).font(strong ? .callout : .caption).foregroundStyle(.white.opacity(strong ? 0.88 : 0.6))
            .minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        ThorCard(L("Wi‑Fi"), symbol: "wifi", color: ThorHome.red, summary: summary) {
            VStack(alignment: .leading, spacing: 8) {
                switch phase {
                case .waiting, .refused: LocalNetworkNotice(refused: { if case .refused = phase { return true }; return false }())
                case .working:
                    HStack(spacing: 8) { ProgressView().controlSize(.small); line(L("Collego il Thor…"), strong: true) }
                case .pairing(let p):
                    line(L("Scrivi il codice a 6 cifre che vedi sul Thor."))
                    TextField("Codice", text: $code).textFieldStyle(.roundedBorder)
                    Button("Abbina") { run { await device.pair(address: p.address, code: code) } }.disabled(code.count < 6)
                case .on(let cable):
                    line(cable ? L("Collegato: puoi staccare il cavo.") : L("Collegato senza cavo."), strong: true)
                    if let a = device.wifiAddress { line(a) }
                    Button("Spegni Wi‑Fi") { run { await device.disableWifi() } }.disabled(busy)
                        .help(cable ? "Il Thor smette di ascoltare in rete" : "Senza cavo Cartuccia si scollega")
                case .failed(let t):
                    line(t).lineLimit(6).help(t)
                    Button("Riprova") { note = nil; if device.usbDevice != nil { run { await device.enableWifiFromUSB() } } }
                case .searching:
                    HStack(spacing: 8) { ProgressView().controlSize(.small); line(L("Cerco il Thor in rete…"), strong: true) }
                    line(L("Sul Thor: Opzioni sviluppatore → «Debug wireless» → «Abbina dispositivo con codice»."))
                    Button("Annulla") { searching = false; finder.stop() }.controlSize(.small)
                case .off:
                    if device.usbDevice != nil {
                        Button("Attiva dal cavo") { run { await device.enableWifiFromUSB() } }.disabled(busy)
                            .help(busy ? L("Aspetta la fine dei trasferimenti") : WifiSettingsView.tcpipNotice)
                    }
                    Button("Abbina senza cavo…") { searching = true; device.expectRestart(); finder.start() }.disabled(busy)
                        .help("Sul Thor: Opzioni sviluppatore → «Debug wireless» → «Abbina dispositivo con codice»")
                    line(L("Dal cavo dura fino al riavvio del Thor; abbinandolo basta poi il riquadro «Debug wireless»."))
                }
                Spacer(minLength: 0)
                Toggle("Ricollegati da solo", isOn: $device.wifiAutoReconnect).toggleStyle(.cartucciaSwitch).controlSize(.mini)
                    .font(.caption).foregroundStyle(.white.opacity(0.8)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .onDisappear { if searching { searching = false; finder.stop() } }
    }

    func run(_ op: @escaping () async -> String) {
        working = true
        note = nil
        Task { let m = await op(); note = device.wifiOK ? nil : m; working = false }
    }
}
