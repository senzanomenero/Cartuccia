import SwiftUI
import AppKit
import ADBKit
import CartucciaCore

/// «Comprimi in CHD» (Pulizia): ISO PS2/PSP già sul Thor → CHD, UN gioco alla volta passando dal Mac
/// (Android non ha chdman): copia sul Mac → `chdman createdvd` → `chdman verify` → copia sul Thor con SHA‑1 →
/// il CHD prende il posto dell'ISO (che si elimina solo dopo tutte le verifiche). Le immagini fatte a mano in Cocoon
/// valgono per il PERCORSO del file: si copiano in ES-DE con lo stesso nome, così il gioco «nuovo» le ritrova.
/// Spazio: sul Mac (o nella cartella di lavoro scelta, anche un disco esterno) serve ISO + CHD del gioco più grande.
@MainActor final class ChdModel: ObservableObject {
    static let shared = ChdModel()

    struct Game: Identifiable, Hashable {
        let path: String
        let name: String
        let system: String
        let size: Int64
        var id: String { path }
        /// Spazio di lavoro: l'ISO copiata + il CHD (al massimo grande quanto l'ISO) + 1 GB di margine.
        var needed: Int64 { size * 2 + 1_000_000_000 }
    }
    enum Phase: Equatable { case list, confirming, running, done }

    @Published var pageOpen = false
    @Published var phase: Phase = .list
    @Published var picked = Set<String>()
    @Published private(set) var free: Int64 = 0
    @Published private(set) var step = ""
    @Published private(set) var fraction: Double = 0
    @Published private(set) var current = ""
    @Published private(set) var report: [String] = []
    /// Giochi compressi nell'ultima esecuzione: in Cocoon vanno tolti dalla Home e riaggiunti (vedi `cocoonBox`).
    @Published private(set) var converted: [String] = []
    private var progress = ConversionProgress()

    static let workKey = "chdWorkFolder"
    var workFolder: URL {
        get { UserDefaults.standard.string(forKey: Self.workKey).map { URL(fileURLWithPath: $0, isDirectory: true) }
              ?? ConversionCenter.workRoot.appendingPathComponent("chd", isDirectory: true) }
        set { UserDefaults.standard.set(newValue.path, forKey: Self.workKey); refreshFree() }
    }
    var customFolder: Bool { UserDefaults.standard.string(forKey: Self.workKey) != nil }

    static let rules = ["ps2": "ps2-chd", "psp": "psp-chd"]

    /// ISO delle cartelle PS2/PSP che accettano i CHD (systeminfo.txt della cartella).
    var games: [Game] {
        let lib = ConsoleLibrary.shared
        let ok = Set(lib.folders.filter { Self.rules[$0.name.lowercased()] != nil && $0.extensions.contains("chd") }.map { $0.name.lowercased() })
        return lib.gameFiles.filter { ok.contains($0.folder.lowercased()) && $0.ext.lowercased() == "iso" }
            .map { Game(path: $0.path, name: $0.name, system: $0.folder.lowercased(), size: $0.size) }
            .sorted { $0.size > $1.size }
    }
    var chosen: [Game] { games.filter { picked.contains($0.id) } }
    var chosenSize: Int64 { chosen.map(\.size).reduce(0, +) }
    /// Il lavoro è un gioco alla volta: conta il più grande scelto.
    var neededNow: Int64 { chosen.map(\.needed).max() ?? 0 }
    func fits(_ g: Game) -> Bool { g.needed <= free }

    func refreshFree() { free = ConversionCenter.freeSpace(at: workFolder) }

    func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = L("Usa questa cartella")
        p.message = L("Cartella di lavoro per la conversione (anche su un disco esterno): ci passa un gioco alla volta.")
        if p.runModal() == .OK, let u = p.url { workFolder = u }
    }
    func resetFolder() { UserDefaults.standard.removeObject(forKey: Self.workKey); refreshFree() }

    func cancelRun() { progress.cancel() }

    func run(client c: ADBClient, root: String) async {
        let todo = chosen.filter(fits)
        guard !todo.isEmpty else { return }
        guard let chdman = ConversionCenter.shared.toolPath("chdman") else {
            report = [L("Manca chdman sul Mac: si installa da Cartuccia → Conversioni.")]
            phase = .done; return
        }
        phase = .running
        report = []
        converted = []
        progress = ConversionProgress()
        var ok = 0, saved: Int64 = 0, failed: [String] = []
        for (i, g) in todo.enumerated() {
            if progress.cancelled { break }
            current = L("\(i + 1) di \(todo.count) · \((GameNames.cleanName(g.name) as NSString).deletingPathExtension)")
            do {
                let chdSize = try await convert(g, client: c, chdman: chdman)
                ok += 1; saved += g.size - chdSize
                converted.append((GameNames.cleanName(g.name) as NSString).deletingPathExtension)
            } catch {
                failed.append("\(g.name): \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
            }
        }
        report = [L("Fatto: \(ok) \(ok == 1 ? L("gioco compresso") : L("giochi compressi")) · \(fmtSize(max(0, saved))) liberati sul Thor")] + failed
        if progress.cancelled { report.insert(L("Interrotto: il gioco in corso è rimasto com'era."), at: 1) }
        picked = []
        phase = .done
        if ok > 0 { SplashSound.play("sort-click", volume: 1.0, setting: "toolSounds") }
        refreshFree()
        await ConsoleLibrary.shared.load(client: c, root: root)
    }

    /// Un gioco: niente si tocca sul Thor finché il CHD non è verificato e copiato identico.
    private func convert(_ g: Game, client c: ADBClient, chdman: String) async throws -> Int64 {
        let fm = FileManager.default
        let work = workFolder.appendingPathComponent("lavoro-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        guard free >= g.needed || ConversionCenter.freeSpace(at: workFolder) >= g.needed else {
            throw ConversionExecutor.Failure(message: L("spazio insufficiente sul Mac"))
        }
        let iso = work.appendingPathComponent(g.name)
        // (ripasso della sicurezza) un .chd con lo stesso nome già nella cartella NON si sovrascrive: ci si ferma subito,
        // prima di copiare gigabyte
        let finalPath = RemotePath.join(RemotePath.parent(g.path), (g.name as NSString).deletingPathExtension + ".chd")
        if (try? c.exists(finalPath)) == true {
            throw ConversionExecutor.Failure(message: L("c'è già un file «\(RemotePath.name(finalPath))» nella cartella: ISO lasciata com'era"))
        }
        // 1. copia sul Mac
        step = L("Copio sul Mac"); fraction = 0
        let prog = progress
        try await c.background { client in
            try client.pull(g.path, to: iso) { done, total in
                if done == total || done % (32 << 20) < 65_536 {   // circa ogni 32 MB, non a ogni blocco
                    Task { @MainActor in ChdModel.shared.fraction = total > 0 ? Double(done) / Double(total) : 0 }
                }
                return !prog.cancelled
            }
        }
        if prog.cancelled { throw ADBError.cancelled }
        // L'ISO arrivata sul Mac dev'essere identica: `chdman verify` controlla il CHD, non da cosa è nato.
        step = L("Verifico la copia")
        let source = try await c.background { try Self.verifySource($0, remote: g.path, local: iso) }
        // 2. conversione + verifica (chdman)
        step = L("Comprimo in CHD"); fraction = 0
        guard let rule = ConversionCenter.shared.config.rules.first(where: { $0.id == Self.rules[g.system] }) else {
            throw ConversionExecutor.Failure(message: L("regola di conversione mancante"))
        }
        let conv = ConversionProgress()
        let watch = Task { @MainActor in
            while !Task.isCancelled { fraction = conv.fraction; if prog.cancelled { conv.cancel() }; try? await Task.sleep(for: .milliseconds(300)) }
        }
        defer { watch.cancel() }
        let out = try await Task.detached {
            try ConversionExecutor.run(rule: rule, tool: chdman, input: iso, workdir: work.appendingPathComponent("out"), keys: nil, progress: conv)
        }.value
        guard let chd = out.first else { throw ConversionExecutor.Failure(message: L("nessun CHD prodotto")) }
        try? fm.removeItem(at: iso)                  // libera subito lo spazio dell'ISO sul Mac
        let chdSize = (try? fm.attributesOfItem(atPath: chd.path)[.size] as? Int64) ?? 0
        // 3. copia sul Thor accanto all'ISO, con nome temporaneo
        step = L("Copio sul Thor"); fraction = 0
        let dir = RemotePath.parent(g.path)
        let finalName = (g.name as NSString).deletingPathExtension + ".chd"
        let final = RemotePath.join(dir, finalName), tmp = ADBClient.temporaryPath(for: RemotePath.join(dir, finalName))
        if (try? await c.background({ try $0.exists(final) })) == true {
            throw ConversionExecutor.Failure(message: L("sul Thor c'è già «\(finalName)»: niente toccato"))
        }
        try await c.background { client in
            try client.push(chd, to: tmp, existing: .replace) { done, total in
                if done == total || done % (32 << 20) < 65_536 {   // circa ogni 32 MB, non a ogni blocco
                    Task { @MainActor in ChdModel.shared.fraction = total > 0 ? Double(done) / Double(total) : 0 }
                }
                return !prog.cancelled
            }
        }
        // 4. verifica: impronta del file sul Thor = quella sul Mac
        step = L("Verifico la copia")
        let local = try await Task.detached { try CleanupModel.sha1(chd) }.value
        let remote = (try? await c.background { try $0.sha1(tmp) }) ?? ""
        guard remote == local else {
            _ = try? await c.background { try $0.run("rm -f \(AndroidShell.quote(tmp))") }
            throw ConversionExecutor.Failure(message: L("la copia sul Thor non coincide: ISO lasciata com'era"))
        }
        // 5. immagini fatte a mano in Cocoon → ES-DE con lo stesso nome (il CHD per Cocoon è un gioco nuovo)
        step = L("Conservo le immagini")
        _ = try? await c.background { try $0.run(Self.keepArtCommand(system: g.system, rom: (g.name as NSString).deletingPathExtension)) }
        // 6. scambio: il CHD prende il nome definitivo, l'ISO si elimina
        step = L("Sostituisco l'ISO")
        try await c.background { try Self.swap($0, tmp: tmp, final: final, iso: g.path, source: source) }
        return chdSize
    }

    /// Dimensione, data e SHA‑1 dell'ISO sul Thor: uguali alla copia sul Mac, o non si converte (e non si elimina) nulla.
    struct Source: Equatable, Sendable { var size: Int64; var modified: Date }
    nonisolated static func verifySource(_ c: ADBClient, remote: String, local: URL) throws -> Source {
        guard let e = try c.stat(remote), let size = (try? FileManager.default.attributesOfItem(atPath: local.path)[.size] as? NSNumber)?.int64Value,
              e.size == size else { throw ConversionExecutor.Failure(message: L("l'ISO arrivata sul Mac è incompleta: sul Thor niente è stato toccato")) }
        guard try c.sha1(remote) == CleanupModel.sha1(local) else {
            throw ConversionExecutor.Failure(message: L("l'ISO arrivata sul Mac non coincide (SHA-1): sul Thor niente è stato toccato"))
        }
        return Source(size: e.size, modified: e.modified)
    }

    /// Il CHD (già verificato) prende il suo nome e SOLO dopo si elimina l'ISO, se è ancora quella convertita.
    nonisolated static func swap(_ c: ADBClient, tmp: String, final: String, iso: String, source: Source) throws {
        guard let e = try c.stat(iso), Source(size: e.size, modified: e.modified) == source else {
            _ = try? c.run("rm -f -- \(AndroidShell.quote(tmp))")
            throw ADBError.failed(L("l'ISO sul Thor è cambiata durante la conversione"))
        }
        let chd = try c.stat(tmp)?.size
        do { try c.move(tmp, to: final, existing: .fail) } catch { _ = try? c.run("rm -f -- \(AndroidShell.quote(tmp))"); throw error }
        guard let chd, try c.stat(final)?.size == chd else { throw ADBError.failed(L("scambio non riuscito: controlla la cartella")) }
        try c.run("rm -f -- \(AndroidShell.quote(iso))", timeout: ADBClient.longTimeout)
    }

    /// Copia le immagini di Cocoon (icona, logo, sfondo) del gioco nelle cartelle ES-DE (covers, marquees, fanart).
    /// Non sovrascrive file già presenti in ES-DE.
    nonisolated static func keepArtCommand(system: String, rom: String) -> String {
        let pairs = [("icon", "covers"), ("logo", "marquees"), ("hero", "fanart")]
        var parts: [String] = []
        for (from, to) in pairs {
            let src = "/sdcard/Cocoon/downloaded_media/\(system)/\(from)/"
            let dst = "/sdcard/ES-DE/downloaded_media/\(system)/\(to)/"
            let pattern = AndroidShell.quote(src + rom) + "__cocoon_edit_*"
            parts.append("for f in \(pattern); do [ -f \"$f\" ] || continue; e=\"${f##*.}\"; mkdir -p \(AndroidShell.quote(dst)); "
                         + "[ -e \(AndroidShell.quote(dst + rom)).\"$e\" ] || cp \"$f\" \(AndroidShell.quote(dst + rom)).\"$e\"; done")
        }
        return "{ " + parts.joined(separator: "; ") + "; } ; true"
    }
}

/// Pagina «Comprimi in CHD»: in cima lo spazio sul Mac (o nella cartella scelta), poi i giochi con la casella.
struct ChdPage: View {
    @ObservedObject var model = ChdModel.shared
    @ObservedObject var library = ConsoleLibrary.shared
    @EnvironmentObject var device: DeviceManager
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Button { model.picked = []; model.phase = .list; close() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: 15, weight: .bold))
                        Text("Pulizia").font(.system(.title3, design: .rounded).weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(.white.opacity(0.08))).contentShape(Capsule())
                }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction).disabled(model.phase == .running)
                Text("Comprimi in CHD · ISO PS2 e PSP").font(.callout).foregroundStyle(.white.opacity(0.5))
                Spacer()
            }
            spaceBox
            if model.phase == .done {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(model.report.enumerated()), id: \.offset) { i, r in
                        Text(r).font(i == 0 ? .callout.weight(.semibold) : .caption)
                            .foregroundStyle(i == 0 ? Color(hex: 0x9BE7B4) : Color(hex: 0xFF8A8A))
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.06)))
            }
            if model.phase == .done && !model.converted.isEmpty && !chdHintOff && device.hasCocoon { cocoonBox }
            if model.phase == .running { runningBox }
            ScrollView {
                if model.games.isEmpty {
                    Text("Nessuna ISO PS2 o PSP da comprimere sul Thor.").font(.callout).foregroundStyle(.white.opacity(0.5))
                        .frame(maxWidth: .infinity).padding(.top, 40)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 380), spacing: 10, alignment: .top)], spacing: 10) {
                    ForEach(model.games) { g in row(g) }
                }
            }
            .scrollIndicators(.never)
            .disabled(model.phase == .running || model.phase == .confirming)
            if model.phase == .confirming { confirmPanel.transition(.move(edge: .bottom).combined(with: .opacity)) }
            else if model.phase != .running {
                HStack {
                    Text("Un gioco alla volta: copia sul Mac, compressione, verifica, copia sul Thor. Lento ma sicuro.")
                        .font(.caption).foregroundStyle(.white.opacity(0.45))
                    Spacer()
                    ConfirmButton(count: model.picked.count, size: model.chosenSize, enabled: !model.picked.isEmpty, unit: L("giochi"), unitOne: L("gioco"),
                                  icon: AnyView(Image(systemName: "opticaldisc.fill").font(.system(size: 20)).foregroundStyle(SavesLogo.cream))) {
                        model.refreshFree()
                        withAnimation(.smooth(duration: 0.3)) { model.phase = .confirming }
                    }
                }
            }
        }
        .padding(.horizontal, 28).padding(.bottom, 18)
        .fontDesign(.rounded)
        .onAppear { model.refreshFree() }
    }

    /// Spazio disponibile per lavorare, sempre in vista: è il limite vero di questo strumento.
    var spaceBox: some View {
        let biggest = model.games.map(\.needed).max() ?? 0
        let enough = model.free >= biggest
        return HStack(spacing: 14) {
            Image(systemName: model.customFolder ? "externaldrive.fill" : "laptopcomputer")
                .font(.system(size: 22, weight: .semibold)).foregroundStyle(enough ? ThorHome.green : ThorHome.yellow)
                .frame(width: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(fmtSize(model.free)) liberi \(model.customFolder ? L("in «\(model.workFolder.lastPathComponent)»") : L("sul Mac"))")
                    .font(.headline).foregroundStyle(.white)
                Text(enough ? "Bastano per tutti i giochi: serve ISO + CHD del gioco in corso (al massimo \(fmtSize(biggest)))."
                            : "Il gioco più grande vuole \(fmtSize(biggest)) liberi: quelli che non entrano restano spenti. Libera spazio o scegli un disco esterno.")
                    .font(.caption).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            folderInfo
            if model.customFolder {
                Button("Torna al Mac") { model.resetFolder() }.controlSize(.small)
            }
            Button("Cartella di lavoro…") { model.chooseFolder() }.controlSize(.small)
                .help("Una cartella su un disco esterno se sul Mac c'è poco spazio. Il Thor no: Android non si può usare come disco dal Mac.")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill((enough ? ThorHome.green : ThorHome.yellow).opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke((enough ? ThorHome.green : ThorHome.yellow).opacity(0.4)))
        .disabled(model.phase == .running)
    }

    @State private var folderHelp = false
    @State private var chdHintOff = Hints.isOff(.chdCocoon)
    /// Trafiletto: a cosa serve la cartella di lavoro.
    var folderInfo: some View {
        Button { folderHelp.toggle() } label: {
            Image(systemName: "info.circle").font(.system(size: 15)).foregroundStyle(.white.opacity(0.7))
        }
        .buttonStyle(.plain)
        .iconHelp(L("A cosa serve la cartella di lavoro"))
        .popover(isPresented: $folderHelp, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Cartella di lavoro").font(.headline)
                Text("Il Thor non sa creare i CHD: ogni gioco viene copiato qui, compresso e verificato, poi rimandato sul Thor. Finito un gioco, i suoi file vengono cancellati da questa cartella e si passa al successivo.")
                Text("Serve spazio per la ISO e il CHD di un gioco alla volta (circa il doppio della ISO). Se il Mac ne ha poco, scegli una cartella su un disco esterno: più è veloce il disco, prima si finisce.")
                Text("Il Thor non può fare da disco d'appoggio: Android, collegato via ADB, non si monta come disco sul Mac.")
                    .foregroundStyle(.secondary)
            }
            .font(.callout).fixedSize(horizontal: false, vertical: true)
            .frame(width: 340).padding(16)
        }
    }

    /// A fine lavoro: Cocoon vede i CHD come giochi nuovi e la vecchia icona sulla Home punta a un file che non c'è più.
    /// Non si automatizza: il database di Cocoon è privato (Android non lo lascia leggere né scrivere da fuori).
    var cocoonBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "hand.point.up.left.fill").foregroundStyle(ThorHome.yellow)
                Text("Ultimo passo, in Cocoon sul Thor").font(.headline).foregroundStyle(.white)
            }
            Text("Cocoon ricorda i giochi per nome del file: per lui \(model.converted.count == 1 ? L("questo è un gioco nuovo") : L("questi sono giochi nuovi")). Sulla Home la vecchia icona non parte più (la ISO non c'è più):")
                .font(.callout).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 3) {
                Text("1. Togli dalla Home la vecchia icona del gioco.")
                Text("2. Aggiungi dalla libreria di Cocoon il gioco nuovo (.chd): le tue immagini ci sono già.")
            }
            .font(.callout).foregroundStyle(.white.opacity(0.8))
            Text(model.converted.joined(separator: " · ")).font(.caption).foregroundStyle(.white.opacity(0.5)).lineLimit(2)
            HStack {
                Text("Cartuccia non può farlo al posto tuo: la Home di Cocoon è salvata nei suoi dati privati.")
                    .font(.caption).foregroundStyle(.white.opacity(0.45))
                Spacer()
                Button("Non mostrare più") { Hints.turnOff(.chdCocoon); chdHintOff = true }
                    .buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.cartuccia.opacity(0.85)))
    }

    func row(_ g: ChdModel.Game) -> some View {
        let on = model.picked.contains(g.id), fits = model.fits(g)
        return Button {
            if on { model.picked.remove(g.id) } else if fits { model.picked.insert(g.id) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17)).foregroundStyle(on ? Color.cartuccia : .white.opacity(fits ? 0.4 : 0.15))
                VStack(alignment: .leading, spacing: 1) {
                    Text((GameNames.cleanName(g.name) as NSString).deletingPathExtension).font(.callout.weight(.semibold))
                        .foregroundStyle(.white.opacity(fits ? 1 : 0.45)).lineLimit(1)
                    Text(L("\(g.system.uppercased()) · ISO \(fmtSize(g.size))") + (fits ? "" : L(" · servono \(fmtSize(g.needed)) liberi")))
                        .font(.caption).foregroundStyle(fits ? .white.opacity(0.5) : ThorHome.yellow.opacity(0.85)).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? Color.cartuccia.opacity(0.16) : .white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(on ? Color.cartuccia.opacity(0.7) : .white.opacity(0.08)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .help(g.path)
        }
        .buttonStyle(.plain)
    }

    var runningBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(model.current).font(.headline).foregroundStyle(.white).lineLimit(1)
                Spacer()
                Button("Interrompi") { model.cancelRun() }.controlSize(.small)
            }
            Text(model.step).font(.caption).foregroundStyle(.white.opacity(0.65))
            ProgressView(value: model.fraction).tint(Color.cartuccia)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.07)))
    }

    /// Riepilogo: le ISO si eliminano dal Thor dopo la verifica; Cocoon vede i CHD come giochi nuovi.
    var confirmPanel: some View {
        let list = model.chosen
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ThorHome.yellow)
                Text("\(list.count) \(list.count == 1 ? L("ISO verrà sostituita") : L("ISO verranno sostituite")) dal CHD")
                    .font(.headline).foregroundStyle(.white)
            }
            Text("Sul Mac servono \(fmtSize(model.neededNow)) liberi (ne hai \(fmtSize(model.free))). Ogni ISO si elimina dal Thor SOLO dopo che il CHD è verificato e copiato identico.")
                .font(.caption).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
            (device.hasCocoon
                ? Text("In Cocoon il gioco ricompare come nuovo (Cocoon ricorda i giochi per nome del file): le immagini fatte a mano vengono copiate in ES-DE con lo stesso nome; il tempo di gioco di Cocoon per quel gioco riparte. Salvataggi, memory card e stati degli emulatori non cambiano.")
                : Text("Salvataggi, memory card e stati degli emulatori non cambiano."))
                .font(.caption).foregroundStyle(Color(hex: 0xFFD27A)).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Torna indietro") { withAnimation { model.phase = .list } }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
                Spacer()
                Button {
                    guard let c = device.client, let root = device.volumes.compactMap(\.romRoot).first else { return }
                    Task { await model.run(client: c, root: root) }
                } label: {
                    Text("Comprimi e sostituisci").font(.callout.weight(.semibold))
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background(Capsule().fill(ThorHome.red)).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .disabled(model.free < model.neededNow)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(ThorHome.red.opacity(0.6)))
    }
}
