import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CartucciaCore

/// Stato della pagina «Applica patch» (ROM base + patch → ROM nuova mandata allo Smistamento).
@MainActor
final class RomPatchModel: ObservableObject {
    static let shared = RomPatchModel()

    @Published var rom: URL? { didSet { if rom != oldValue { queue?.setROM(rom); romChanged() } } }
    @Published var patch: URL? { didSet { if patch != oldValue { patchChanged() } } }
    @Published private(set) var check: RomPatch.Check?
    @Published private(set) var checking = false
    @Published var displayName = ""
    @Published var copyFolder: URL?
    @Published private(set) var running = false
    @Published var error: String?
    /// Coda di patch (2 o più patch ricevute insieme): una alla volta sulla stessa ROM base.
    @Published private(set) var queue: PatchQueue?
    /// Patch appena applicata: spunta verde sul connettore prima di passare alla successiva o chiudere.
    @Published private(set) var finished = false
    /// ROM patchata pronta (file di lavoro): le due card sono fuse in una, in attesa di «Invia allo Smistamento».
    @Published private(set) var result: URL?
    /// Cresce quando cambiano le immagini scelte per la ROM patchata (anteprima nella card fusa).
    @Published private(set) var artVersion = 0
    /// Nome (senza estensione) con cui sono salvate le immagini scelte nella card fusa.
    private var artBase: String?
    /// Nome scritto a mano: non si rigenera cambiando i file.
    private var nameEdited = false
    private var checkTask: Task<Void, Never>?

    /// Estensioni ROM accettate nel riquadro di sinistra: quelle delle console conosciute, senza archivi né patch.
    static let romExtensions: Set<String> = {
        let all = RulesStore.load().systems.flatMap(\.extensions).map { $0.lowercased() }
        return Set(all).subtracting(["zip", "7z", "rar", "m3u", "cue", "gdi"]).subtracting(RomPatch.patchExtensions)
    }()
    static func isROM(_ u: URL) -> Bool { romExtensions.contains(u.pathExtension.lowercased()) }
    static func isPatch(_ u: URL) -> Bool { RomPatch.isPatchFile(u.lastPathComponent) }

    /// Le due card sono fuse: patch in corso o ROM patchata pronta.
    var fused: Bool { running || result != nil }

    var canApply: Bool {
        guard rom != nil, patch != nil, !running, !finished, result == nil, !cleanedName.isEmpty else { return false }
        if case .compatible? = check { return true }
        return false
    }

    /// Nome del file finale: quello scritto, con l'estensione della ROM.
    var cleanedName: String {
        let base = displayName.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        guard !base.isEmpty, let rom else { return "" }
        let ext = rom.pathExtension
        return ext.isEmpty || base.lowercased().hasSuffix("." + ext.lowercased()) ? base : base + "." + ext
    }

    func nameEditedByUser() { nameEdited = true }

    /// Apre la pagina (azzerando la sessione precedente) con eventuali file già scelti.
    func open(with urls: [URL] = [], explorer: ExplorerModel?) {
        if !running { reset() }
        if !startQueueIfNeeded(urls) { accept(urls, preferred: nil) }
        explorer?.selection = []
        explorer?.showPatch = true
    }

    func reset() {
        discardResult()
        queue = nil; finished = false
        rom = nil; patch = nil; check = nil; error = nil
        displayName = ""; nameEdited = false; copyFolder = nil
    }

    /// Smart drop: ogni file va nel suo posto (ROM o patch), da qualunque riquadro arrivi. Ritorna i file rifiutati.
    @discardableResult
    func accept(_ urls: [URL], preferred: Slot?) -> [URL] {
        if startQueueIfNeeded(urls) { return [] }
        var rejected: [URL] = []
        for u in urls {
            if Self.isPatch(u) { patch = u }
            else if Self.isROM(u) { rom = u }
            else { rejected.append(u) }
        }
        if !rejected.isEmpty {
            error = preferred == .patch
                ? L("Qui vanno solo patch .ips, .ups, .bps o .xdelta.")
                : L("Questo file non è una ROM che Cartuccia riconosce.")
        } else { error = nil }
        return rejected
    }

    enum Slot { case rom, patch }

    /// 2 o più patch insieme → coda: la ROM ricevuta (o quella già nel riquadro) resta la base per tutte.
    private func startQueueIfNeeded(_ urls: [URL]) -> Bool {
        var q = PatchQueue(files: urls, isROM: Self.isROM)
        guard q.isQueue, !running else { return false }
        if q.rom == nil { q.setROM(rom) }
        queue = q
        error = nil
        rom = q.rom
        showCurrentOfQueue()
        return true
    }

    private func showCurrentOfQueue() {
        nameEdited = false
        patch = queue?.current
        refreshName()
    }

    /// «Salta»: la patch in corso non si applica, si passa alla successiva (o si chiude a coda finita).
    func skip(explorer: ExplorerModel) {
        guard var q = queue, !running else { return }
        discardResult()
        q.skip()
        queue = q
        advanceOrClose(explorer: explorer)
    }

    private func advanceOrClose(explorer: ExplorerModel) {
        error = nil
        if let q = queue, !q.isFinished {
            withAnimation(.smooth(duration: 0.3)) { showCurrentOfQueue() }
        } else {
            withAnimation(.smooth(duration: 0.25)) { explorer.showPatch = false }
            reset()
        }
    }

    func choose(_ slot: Slot) {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = false
        p.prompt = L("Scegli")
        switch slot {
        case .rom:
            p.message = L("Scegli la ROM originale (non verrà modificata)")
            p.allowedContentTypes = Self.romExtensions.compactMap { UTType(filenameExtension: $0) }
        case .patch:
            p.message = L("Scegli la patch (.ips, .ups, .bps o .xdelta)")
            p.allowedContentTypes = RomPatch.extensions.compactMap { UTType(filenameExtension: $0) }
        }
        if p.runModal() == .OK, let u = p.url { accept([u], preferred: slot) }
    }

    func chooseCopyFolder() {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.prompt = L("Scegli")
        p.directoryURL = copyFolder ?? rom?.deletingLastPathComponent()
        if p.runModal() == .OK, let u = p.url { copyFolder = u }
    }

    private func romChanged() {
        if copyFolder == nil || copyFolder == oldROMFolder { copyFolder = rom?.deletingLastPathComponent() }
        oldROMFolder = rom?.deletingLastPathComponent()
        refreshName(); recheck()
    }
    private var oldROMFolder: URL?
    private func patchChanged() { refreshName(); recheck() }

    private func refreshName() {
        guard !nameEdited, let rom else { return }
        let raw = patch.map { RomPatch.outputName(rom: rom.lastPathComponent, patch: $0.lastPathComponent) } ?? rom.lastPathComponent
        displayName = CleanName(raw).title
    }

    /// Verifica istantanea (in sottofondo): CRC32 per UPS/BPS, struttura per IPS, xdelta3 per xdelta.
    func recheck() {
        checkTask?.cancel()
        check = nil
        guard let rom, let patch else { checking = false; return }
        checking = true
        checkTask = Task {
            let result: RomPatch.Check = await Task.detached(priority: .userInitiated) {
                Self.verify(rom: rom, patch: patch)
            }.value
            guard !Task.isCancelled, self.rom == rom, self.patch == patch else { return }
            self.check = result
            self.checking = false
        }
    }

    nonisolated static func verify(rom: URL, patch: URL) -> RomPatch.Check {
        let size = (try? rom.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= 512 << 20 else { return .incompatible(L("La ROM è troppo grande per le patch (oltre 512 MB).")) }
        guard let p = try? Data(contentsOf: patch) else { return .incompatible(L("Non riesco a leggere la patch.")) }
        if RomPatch.format(of: p, fileExtension: patch.pathExtension) == .xdelta {
            return RomPatch.check(p, rom: Data(), fileExtension: patch.pathExtension,
                                  hasXdelta: BundledTools.locate(RomPatch.xdeltaNames) != nil)
        }
        guard let r = try? Data(contentsOf: rom) else { return .incompatible(L("Non riesco a leggere la ROM.")) }
        return RomPatch.check(p, rom: r, fileExtension: patch.pathExtension, hasXdelta: false)
    }

    /// Clic 1: applica la patch su un file di lavoro (in sottofondo) mentre le due card si fondono in una.
    /// Il file resta lì finché non si sceglie «Invia allo Smistamento» (clic 2).
    func apply() {
        guard canApply, let rom, let patch else { return }
        let name = cleanedName
        error = nil
        withAnimation(.spring(response: 0.6, dampingFraction: 0.82)) { running = true }
        Task {
            let started = Date()
            let result: Result<URL, Error> = await Task.detached(priority: .userInitiated) {
                do {
                    let work = Self.workFolder.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                    let out = work.appendingPathComponent(name)
                    try RomPatcher.apply(rom: rom, patch: patch, out: out)
                    return .success(out)
                } catch { return .failure(error) }
            }.value
            // la fusione si vede tutta anche con le patch istantanee
            let elapsed = Date().timeIntervalSince(started)
            if elapsed < 0.75 { try? await Task.sleep(for: .milliseconds(Int((0.75 - elapsed) * 1000))) }
            switch result {
            case .success(let file):
                DiagnosticLog.shared.info("patch", "applied \(patch.pathExtension) patch")
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { self.result = file; running = false }
            case .failure(let e):
                withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { running = false }
                error = (e as? LocalizedError)?.errorDescription ?? e.localizedDescription
            }
        }
    }

    /// Clic 2: la ROM patchata (col nome scelto, ed eventualmente copiata sul Mac) va nello Smistamento con le
    /// immagini scelte già legate a lei; poi patch successiva o chiusura.
    func send(saveCopy: Bool, sorting: SortingModel, explorer: ExplorerModel) {
        guard let out = result, let rom, !cleanedName.isEmpty else { return }
        let fm = FileManager.default
        var file = out
        do {
            if out.lastPathComponent != cleanedName {
                let renamed = Self.freeName(out.deletingLastPathComponent().appendingPathComponent(cleanedName))
                try fm.moveItem(at: out, to: renamed)
                file = renamed
            }
            if saveCopy {
                let dest = Self.freeName((copyFolder ?? rom.deletingLastPathComponent()).appendingPathComponent(file.lastPathComponent))
                try fm.copyItem(at: file, to: dest)
                try? fm.removeItem(at: file.deletingLastPathComponent())       // si smista la copia del Mac
                file = dest
            }
        } catch {
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return
        }
        let base = file.deletingPathExtension().lastPathComponent
        moveArt(to: base)
        NewGameArt.shared.pin(fileName: file.lastPathComponent, system: artSystem, romBase: base)
        if let item = ExplorerModel.localItem(file) { sorting.add([item]) }
        result = nil; artBase = nil
        withAnimation(.spring(duration: 0.35, bounce: 0.3)) { finished = true }
        Task {
            try? await Task.sleep(for: .milliseconds(450))
            finished = false
            if var q = queue { q.completeCurrent(); queue = q }
            advanceOrClose(explorer: explorer)
        }
    }

    /// ROM patchata non inviata: si butta il file di lavoro (l'originale non è mai stato toccato).
    func discardResult() {
        if let r = result { try? FileManager.default.removeItem(at: r.deletingLastPathComponent()) }
        if let b = artBase { for role in ArtRole.allCases { GameArtStore.shared.setChoice(nil, system: artSystem, romBase: b, role: role) } }
        result = nil; artBase = nil
    }

    /// Torna alle due card (la ROM patchata si butta, i file scelti restano).
    func unfuse() {
        withAnimation(.spring(response: 0.55, dampingFraction: 0.82)) { discardResult() }
    }

    // MARK: immagini della ROM patchata

    /// Console della ROM base dall'estensione (solo se è di una console sola); altrimenti le immagini si scelgono dal Mac.
    var guessedSystem: String? {
        guard let ext = rom?.pathExtension.lowercased(), !ext.isEmpty else { return nil }
        let m = RulesStore.load().systems.filter { $0.extensions.contains { $0.lowercased() == ext } }
        return m.count == 1 ? m[0].id : nil
    }
    var artSystem: String { guessedSystem ?? "patch" }

    /// Nome con cui salvare le scelte ADESSO (le scelte già fatte con un altro nome lo seguono).
    func artKey() -> (system: String, romBase: String) {
        let base = (cleanedName as NSString).deletingPathExtension
        moveArt(to: base)
        return (artSystem, base)
    }

    func artChanged() { artVersion += 1 }

    /// Immagine trascinata (o scelta) dal Mac come icona/copertina della ROM patchata.
    func useImage(_ u: URL) {
        let k = artKey()
        guard NSImage(contentsOf: u) != nil,
              let src = GameArtStore.shared.importCustom(u, system: k.system, romBase: k.romBase, role: .icon) else {
            error = L("Questo file non è un'immagine.")
            return
        }
        GameArtStore.shared.setChoice(src, system: k.system, romBase: k.romBase, role: .icon)
        error = nil
        artChanged()
    }

    func chooseImage() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.prompt = L("Usa questa immagine")
        if p.runModal() == .OK, let u = p.url { useImage(u) }
    }

    func chosenArt(_ role: ArtRole) -> ArtSource? {
        guard let b = artBase else { return nil }
        return GameArtStore.shared.choice(system: artSystem, romBase: b, role: role)
    }

    private func moveArt(to base: String) {
        defer { artBase = base }
        guard let from = artBase, from != base else { return }
        let store = GameArtStore.shared
        for r in ArtRole.allCases {
            guard let c = store.choice(system: artSystem, romBase: from, role: r) else { continue }
            store.setChoice(c, system: artSystem, romBase: base, role: r)
            store.setChoice(nil, system: artSystem, romBase: from, role: r)
        }
    }

    nonisolated static var workFolder: URL {
        BackupFolders.cache.appendingPathComponent("patch", isDirectory: true)
    }

    /// «Nome.gba» già presente → «Nome 2.gba» (mai sovrascrivere).
    nonisolated static func freeName(_ u: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: u.path) else { return u }
        let dir = u.deletingLastPathComponent(), ext = u.pathExtension, base = u.deletingPathExtension().lastPathComponent
        for n in 2... {
            let c = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            if !fm.fileExists(atPath: c.path) { return c }
        }
        return u
    }
}

// MARK: - Palette

/// Colori della pagina «Applica patch» (vedi DESIGN.md): i 4 tasti veri del Thor Rainbow (`ThorABXY`).
/// Giallo = ROM base, Rosso = Patch, Blu = LED del vano al lavoro, Verde = cartuccia pronta.
enum PatchPalette {
    static let yellow = (Color(hex: 0xF6D02A), Color(hex: 0xDCB300))
    static let red = (Color(hex: 0xEA2236), Color(hex: 0xC80018))
    static let blue = (Color(hex: 0x1A6EAB), Color(hex: 0x004F87))
    static let green = (Color(hex: 0x14A251), Color(hex: 0x008338))
    /// Verde più chiaro per bagliori e spunte sul fondo scuro.
    static let glow = Color(hex: 0x3FD27F)
    /// Verde di stato: chiaro e luminoso sul fondo scuro, smeraldo scuro ad alto contrasto sul foglio chiaro.
    static func ok(_ light: Bool) -> Color { light ? Color(hex: 0x0E7A3D) : glow }

    static func pair(_ s: RomPatchModel.Slot) -> (Color, Color) { s == .rom ? yellow : red }
    static func symbol(_ s: RomPatchModel.Slot) -> String { s == .rom ? "memorychip.fill" : "bandage.fill" }
    static func style(_ s: RomPatchModel.Slot) -> ToolStyle {
        let p = pair(s)
        return ToolStyle(symbol: symbol(s), top: s == .rom ? Color(hex: 0xFFE57A) : Color(hex: 0xFF7A86), bottom: p.1, title: "")
    }
}

// MARK: - Pagina

/// Pagina «Applica patch» DENTRO il riquadro delle cartelle. In alto due icone libere (ROM base | Patch) sopra un
/// vano cartuccia; tutta la pagina accetta i file trascinati. «Applica patch» fa cadere le due icone nella fessura;
/// a patch pronta il vano espelle la cartuccia vera della console con l'etichetta da personalizzare; «Invia allo
/// Smistamento» la fa scivolare a destra e il vano si riarma (patch successiva della coda, o chiusura).
struct PatchPage: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject var patch = RomPatchModel.shared
    @EnvironmentObject var sorting: SortingModel
    @AppStorage("patchSaveCopy") private var saveCopy = false
    @AppStorage(PatchSoundEngine.key) private var sounds = true
    @State private var shown = false
    @State private var targeted = false
    @Environment(\.colorScheme) private var scheme

    // coreografia: drop -1 = sopra il riquadro (rientro), 0 = a riposo, 1 = dentro la fessura
    enum Phase { case idle, loading, working, ejected, sending }
    @State private var phase: Phase = .idle
    @State private var romDrop: CGFloat = 0
    @State private var patchDrop: CGFloat = 0
    @State private var rise: CGFloat = 0
    @State private var away = false
    @State private var loadStart = Date.distantPast

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header.modifier(ThorHome.Appear(index: 0, shown: shown))
            CartridgeStage(patch: patch, phase: phase, romDrop: romDrop, patchDrop: patchDrop, rise: rise, away: away)
                .frame(minHeight: 280, maxHeight: .infinity)
                .layoutPriority(1)
                .modifier(ThorHome.Appear(index: 1, shown: shown))
            details.modifier(ThorHome.Appear(index: 2, shown: shown))
            footer.modifier(ThorHome.Appear(index: 3, shown: shown))
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .fontDesign(.rounded)
        // tutta la pagina è una zona di rilascio: ogni file va da solo al suo posto
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.cartuccia, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.cartuccia.opacity(0.06)))
                .padding(4)
                .opacity(targeted ? 1 : 0)
                .allowsHitTesting(false)
        )
        .itemDrop(model, targeted: Binding(get: { targeted },
                                           set: { v in withAnimation(.smooth(duration: 0.2)) { targeted = v && phase == .idle } })) { drops in
            guard phase == .idle else { return }
            let urls = drops.compactMap { $0.url }.filter(\.isFileURL)
            if urls.isEmpty { patch.error = L("Qui vanno file del Mac (dal Finder).") }
            else { patch.accept(urls, preferred: nil) }
        }
        .onAppear {
            PatchSoundEngine.prepare()
            if patch.result != nil { phase = .ejected; rise = 1; romDrop = 1; patchDrop = 1 }
            withAnimation(.smooth(duration: 0.35)) { shown = true }
        }
        .onChange(of: patch.running) { _, running in if running { load() } }
        .onChange(of: patch.result) { _, r in
            if r != nil { eject() }
            else if !patch.running && !patch.finished { settle() }
        }
        .onChange(of: patch.finished) { _, done in done ? send() : rearm() }
        .onChange(of: patch.queue?.position) { old, new in
            // «Salta»: la patch successiva entra dall'alto
            if old != nil, new != nil, old != new, phase == .idle, !patch.finished { reenter(rom: false) }
        }
    }

    // MARK: coreografia

    /// Caduta con gravità: parte piano e accelera fino alla fessura.
    static let fall = Animation.timingCurve(0.55, 0, 0.95, 0.55, duration: 0.42)

    /// Clic 1: l'icona della ROM cade nella fessura, poi (0,18 s) quella della patch.
    func load() {
        loadStart = Date()
        phase = .loading
        withAnimation(Self.fall) { romDrop = 1 }
        PatchSoundEngine.play(.insertROM, after: 0.4)
        withAnimation(Self.fall.delay(0.18)) { patchDrop = 1 }
        PatchSoundEngine.play(.insertPatch, after: 0.58)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) { if phase == .loading { phase = .working } }
    }

    /// Patch pronta: dopo almeno 0,55 s di LED al lavoro la cartuccia vera schizza fuori con un rimbalzo.
    func eject() {
        let wait = max(0, loadStart.addingTimeInterval(0.62 + 0.55).timeIntervalSinceNow)
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            guard patch.result != nil else { return }
            withAnimation(.smooth(duration: 0.25)) { phase = .ejected }
            PatchSoundEngine.play(.eject)
            withAnimation(.spring(response: 0.42, dampingFraction: 0.58)) { rise = 1 }
        }
    }

    /// Errore o ↺: la cartuccia rientra nel vano e le due icone tornano dall'alto.
    func settle() {
        withAnimation(.spring(response: 0.45, dampingFraction: 0.9)) { rise = 0; phase = .idle }
        reenter(rom: true, delay: 0.18)
    }

    /// Clic 2: la cartuccia scivola verso lo Smistamento.
    func send() {
        phase = .sending
        PatchSoundEngine.play(.slide)
        withAnimation(.easeIn(duration: 0.36).delay(0.05)) { away = true }
    }

    /// Patch successiva della coda: LED e bagliore tornano a riposo, le icone rientrano dall'alto.
    func rearm() {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { rise = 0; away = false }
        withAnimation(.smooth(duration: 0.4)) { phase = .idle }
        reenter(rom: true, delay: 0.05)
    }

    /// Icone fuori dall'alto (senza animazione) e poi giù al loro posto con una spring pulita.
    func reenter(rom: Bool, delay: Double = 0) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { if rom { romDrop = -1 }; patchDrop = -1 }
        if rom { withAnimation(.spring(response: 0.5, dampingFraction: 0.78).delay(delay)) { romDrop = 0 } }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.78).delay(delay + (rom ? 0.08 : 0))) { patchDrop = 0 }
    }

    // MARK: intestazione

    var header: some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(.smooth(duration: 0.25)) { model.showPatch = false }
                patch.discardResult()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold))
                    Text("Torna ai file").font(.system(size: 14, weight: .semibold))
                }
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .disabled(patch.running)
            Text("Applica patch").font(.system(size: 20, weight: .bold)).lineLimit(1).fixedSize()
            Spacer(minLength: 12)
            if let q = patch.queue {
                Text("Patch \(q.position) di \(q.count)")
                    .font(.system(.callout, design: .rounded).weight(.semibold)).monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.smooth(duration: 0.3), value: q.position)
                    .padding(.horizontal, 11).padding(.vertical, 5)
                    .background(Capsule().fill(PatchPalette.red.0.opacity(0.16)))
                    .overlay(Capsule().strokeBorder(PatchPalette.red.0.opacity(0.45)))
                    .fixedSize()
                Button { patch.skip(explorer: model) } label: {
                    HStack(spacing: 4) {
                        Text("Salta")
                        Image(systemName: "forward.end.fill").font(.system(size: 10, weight: .bold))
                    }
                    .font(.system(.callout, design: .rounded).weight(.semibold))
                    .padding(.horizontal, 11).padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(patch.running || patch.finished)
                .help(L("Non applicare questa patch e passa alla successiva"))
            }
            if phase == .ejected {
                Button { patch.unfuse() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.primary.opacity(0.75))
                        .frame(width: 30, height: 28)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .iconHelp(L("Rimetti i file nelle pillole (la ROM patchata non viene salvata)"))
                .transition(.opacity)
            }
            Button { sounds.toggle(); if sounds { PatchSoundEngine.play(.tick) } } label: {
                Image(systemName: sounds ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(sounds ? Color.primary.opacity(0.75) : Color.secondary)
                    .frame(width: 30, height: 28)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .iconHelp(L("Suoni della pagina Patch"))
        }
        .frame(height: 32)
        .animation(.smooth(duration: 0.25), value: phase == .ejected)
    }

    // MARK: nome, dettagli e copia sul Mac (sempre nello stesso posto: niente salti di layout)

    var details: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("Nome visualizzato").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(chips, id: \.self) { c in
                    Text(verbatim: c).font(.caption2.weight(.semibold)).monospacedDigit().lineLimit(1)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
                        .fixedSize()
                }
                Spacer(minLength: 8)
                PatchCopyRow(patch: patch, saveCopy: $saveCopy)
            }
            TextField(L("Nome del gioco"), text: Binding(get: { patch.rom == nil && patch.patch == nil ? "" : patch.displayName },
                                                        set: { patch.displayName = $0; patch.nameEditedByUser() }))
                .modifier(SheetFieldBox())
                .disabled(patch.rom == nil || patch.running)
            HStack(spacing: 12) {
                fileLine("ROM:", patch.rom)
                Spacer(minLength: 8)
                fileLine("Patch:", patch.patch)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(scheme == .light
                  ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xC9C3B5), Color(hex: 0xBEB8A9)], startPoint: .top, endPoint: .bottom))
                  : AnyShapeStyle(LinearGradient(colors: [Color.primary.opacity(0.06), Color.primary.opacity(0.03)], startPoint: .top, endPoint: .bottom))))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(scheme == .light ? Color.black.opacity(0.17) : Color.primary.opacity(0.09), lineWidth: 1))
    }

    /// «ROM: nome» / «Patch: nome» (uguali in italiano e inglese), troncati al centro.
    func fileLine(_ label: String, _ url: URL?) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: label).fontWeight(.semibold)
            Text(verbatim: url?.lastPathComponent ?? "—").lineLimit(1).truncationMode(.middle)
        }
        .font(.caption2).foregroundStyle(.secondary)
        .help(url?.path ?? "")
    }

    /// Formato e dimensione: della ROM patchata quando c'è, altrimenti della ROM base.
    var chips: [String] {
        guard let f = patch.result ?? patch.rom else { return [] }
        return [f.pathExtension.uppercased(),
                fmtSize(Int64((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0))].filter { !$0.isEmpty }
    }

    // MARK: piè di pagina

    var footer: some View {
        HStack(alignment: .center, spacing: 14) {
            Label("La ROM originale non viene mai modificata", systemImage: "lock.fill")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 8)
            if patch.result != nil || patch.finished {
                PatchActionButton(title: L("Invia allo Smistamento"), symbol: "tray.and.arrow.down.fill",
                                  enabled: patch.result != nil && !patch.cleanedName.isEmpty && phase == .ejected) {
                    patch.send(saveCopy: saveCopy, sorting: sorting, explorer: model)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            } else {
                PatchActionButton(title: L("Applica patch"), symbol: "wand.and.stars", enabled: patch.canApply && phase == .idle,
                                  busy: patch.running) { patch.apply() }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .frame(minHeight: 50)
        .animation(.smooth(duration: 0.25), value: patch.result != nil)
    }
}

// MARK: - Palco: icone libere + vano a tre livelli

/// Tre livelli in profondità: 1) gola scura dello slot, visibile solo attraverso il ritaglio, 2) icone che cadono,
/// cartuccia che sale e il suo bagliore, 3) parete frontale della scocca (un solo tracciato con il ritaglio concavo
/// a semicerchio sul bordo superiore, LED e scritta incisa) che copre la base della cartuccia e il basso del bagliore.
/// Gli oggetti solidi sono tagliati al bordo superiore della parete più il disco del ritaglio; il bagliore no.
struct CartridgeStage: View {
    @ObservedObject var patch: RomPatchModel
    let phase: PatchPage.Phase
    let romDrop: CGFloat
    let patchDrop: CGFloat
    let rise: CGFloat
    let away: Bool
    @Environment(\.colorScheme) private var scheme
    @State private var cartridge: NSImage?
    @State private var real = false
    @State private var picker: PickerKey?
    @State private var cartHover = false
    @State private var dropTargeted = false
    @State private var blink = false
    @State private var burst = 0
    @State private var peekUp = false
    @State private var peekIndex = 0
    @State private var peekFrames: [NSImage] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    struct PickerKey: Identifiable {
        let system: String, fileName: String, title: String
        var id: String { system + "/" + fileName }
    }

    /// Misure del vano, calcolate una volta per disegno.
    struct Geo {
        let W: CGFloat, H: CGFloat
        /// Altezza della parete frontale (dal bordo dello slot in giù).
        var wallH: CGFloat { min(max(H * 0.2, 64), 84) }
        var wallW: CGFloat { min(W * 0.72, 480) }
        /// Bordo superiore della parete = bocca dello slot.
        var slitY: CGFloat { H - wallH }
        var midX: CGFloat { W / 2 }
        /// Raggio del ritaglio concavo al centro del bordo.
        var notch: CGFloat { min(15, wallW * 0.035) }
        /// Fessura dell'imboccatura: poco più larga della cartuccia (alette scure ai lati), profonda `slitDepth`.
        var slitW: CGFloat { min(wallW - 44, cart * 0.92 + 16) }
        var slitDepth: CGFloat { 9 }
        /// Spazio riservato in alto per lo stato della cartuccia pronta (fisso: niente salti di misura).
        /// Fascia di stato in alto: centro della riga a riposo e (più vicina alla cartuccia) a cartuccia pronta.
        var bannerY: CGFloat { 30 }
        var bannerReadyY: CGFloat { 52 }
        /// La cartuccia pronta lascia libera la fascia di stato (cima a 84 pt dall'alto).
        var cart: CGFloat { max(90, min(slitY + slitDepth + notch + 4 - 84, 210, W * 0.34)) }
        /// Cartuccia che fa capolino a vuoto: ne spunta solo la cima.
        var peekY: CGFloat { slitY - 25 + cart / 2 }
        var slotW: CGFloat { cart * 0.9 }
        /// Fondo della cartuccia pronta: appena sotto il fondo del ritaglio (la si vede passare attraverso).
        var cartBottom: CGFloat { slitY + slitDepth + notch + 4 }
        var cartRestY: CGFloat { cartBottom - cart / 2 }
        var cartHiddenY: CGFloat { cartBottom + cart / 2 + 4 }
        /// Riga delle icone a riposo: a metà dello spazio sopra il vano.
        var iconY: CGFloat { max(CartridgeStage.litSize / 2 + 60, (slitY - 34) * 0.47 + 18) }
        func iconX(_ s: RomPatchModel.Slot) -> CGFloat { s == .rom ? W * 0.3 : W * 0.7 }
    }

    var light: Bool { scheme == .light }

    var body: some View {
        GeometryReader { g in
            let geo = Geo(W: g.size.width, H: g.size.height)
            ZStack(alignment: .topLeading) {
                // 1. gola interna dello slot (dietro a tutto, si vede solo attraverso il ritaglio)
                SlotCut(depth: geo.slitDepth, notch: geo.notch)
                    .fill(LinearGradient(colors: [Color(hex: 0x020203), Color(hex: 0x0B0B0E), Color(hex: 0x17161B)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay {
                        // filo di luce verde confinato nella gola, a cartuccia pronta
                        SlotCut(depth: geo.slitDepth, notch: geo.notch)
                            .fill(LinearGradient(colors: [.clear, PatchPalette.glow.opacity(0.75)],
                                                 startPoint: .top, endPoint: .bottom))
                            .opacity(phase == .ejected && !away ? 1 : 0)
                            .animation(.smooth(duration: 0.45), value: phase)
                            .animation(.smooth(duration: 0.3), value: away)
                    }
                    .frame(width: geo.slitW, height: geo.slitDepth + geo.notch)
                    .position(x: geo.midX, y: geo.slitY + (geo.slitDepth + geo.notch) / 2)

                // 2b. oggetti solidi, tagliati al bordo dello slot (e al ritaglio)
                ZStack(alignment: .topLeading) {
                    peekImage
                        .frame(width: geo.cart, height: geo.cart)
                        .position(x: geo.midX, y: peekUp ? geo.peekY : geo.cartHiddenY)
                        .opacity(peekUp ? 1 : 0.999)
                        .allowsHitTesting(false)
                    icon(.rom, geo: geo, drop: romDrop)
                    icon(.patch, geo: geo, drop: patchDrop)
                    ejected(side: geo.cart)
                        .shadow(color: .black.opacity(light ? 0.18 : 0), radius: 10, y: 6)
                        .position(x: geo.midX, y: lerp(geo.cartHiddenY, geo.cartRestY, rise))
                        .offset(x: away ? geo.W * 0.6 : 0)
                        .opacity(rise > 0 && !away ? 1 : 0)
                }
                .frame(width: geo.W, height: geo.H, alignment: .topLeading)
                .mask(SlotMask(geo: geo))

                // 2c. coriandoli geometrici all'espulsione
                ConfettiBurst(trigger: burst, origin: CGPoint(x: geo.midX, y: geo.slitY), spread: geo.slitW * 0.42)
                    .frame(width: geo.W, height: geo.H)
                    .allowsHitTesting(false)

                // 2d. micro-etichette delle icone vuote (fuori dalla maschera)
                caption(.rom, geo: geo, drop: romDrop)
                caption(.patch, geo: geo, drop: patchDrop)

                // 3. parete frontale
                FrontWall(geo: geo, light: light, led: AnyView(led))
                    .frame(width: geo.wallW, height: geo.wallH)
                    .position(x: geo.midX, y: geo.slitY + geo.wallH / 2)
                    .allowsHitTesting(false)

                // fascia di stato unica, in alto al centro (stessa posizione in tutti gli stati)
                ZStack {
                    if let b = banner {
                        BannerLine(icon: b.icon, color: b.color, title: b.title, detail: b.detail)
                            .id(b.title)
                            .transition(.opacity)
                    }
                }
                .frame(width: min(geo.W - 40, 460), height: 56)
                .position(x: geo.midX, y: phase == .ejected ? geo.bannerReadyY : geo.bannerY)
                .animation(.smooth(duration: 0.3), value: banner?.title)
            }
            .frame(width: geo.W, height: geo.H)
            .animation(.smooth(duration: 0.3), value: phase == .ejected)
        }
        .task(id: peekActive) { await peekLoop() }
        .task { await loadPeekFrames() }
        .task(id: "\(patch.artVersion)|\(patch.guessedSystem ?? "")|\(patch.result?.path ?? "")") { await loadCartridge() }
        .onAppear { withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) { blink = true } }
        .onChange(of: phase) { _, now in if now == .ejected { burst += 1 } }
        .sheet(item: $picker) { k in
            ArtPickerSheet(system: k.system, fileName: k.fileName, title: k.title, deferCocoon: true) {
                picker = nil
                patch.artChanged()
            }
            .cartucciaSheet()
        }
    }

    func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    // MARK: icone libere

    static let emptySize: CGFloat = 106
    static let litSize: CGFloat = 142

    func file(_ s: RomPatchModel.Slot) -> URL? { s == .rom ? patch.rom : patch.patch }

    /// Posizione di un'icona: sopra il riquadro (drop -1), a riposo (0), dentro la fessura (1).
    func center(_ s: RomPatchModel.Slot, geo: Geo, drop: CGFloat, size: CGFloat) -> CGPoint {
        let rest = CGPoint(x: geo.iconX(s), y: geo.iconY)
        if drop < 0 { return CGPoint(x: rest.x, y: rest.y + drop * (rest.y + size)) }
        let inside = CGPoint(x: geo.midX + (s == .rom ? -geo.slotW * 0.14 : geo.slotW * 0.14), y: geo.slitY + size * 0.75)
        return CGPoint(x: lerp(rest.x, inside.x, drop), y: lerp(rest.y, inside.y, drop))
    }

    func icon(_ s: RomPatchModel.Slot, geo: Geo, drop: CGFloat) -> some View {
        let f = file(s)
        let size = f != nil ? Self.litSize : Self.emptySize
        let p = center(s, geo: geo, drop: drop, size: size)
        return FreeIcon(slot: s, file: f, idle: phase == .idle && drop == 0, light: light,
                        choose: { patch.choose(s) },
                        remove: {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                                if s == .rom { patch.rom = nil } else { patch.patch = nil }
                            }
                        })
            .position(p)
            .opacity(rise > 0 ? 0 : drop < 0 ? Double(1 + drop) : 1)
    }

    /// Sotto l'icona vuota: solo «+ ROM» / «+ Patch» (uguali in italiano e inglese). Da carica, niente testo.
    func caption(_ s: RomPatchModel.Slot, geo: Geo, drop: CGFloat) -> some View {
        let empty = file(s) == nil
        let p = center(s, geo: geo, drop: drop, size: Self.emptySize)
        let visible = empty && drop == 0 && rise == 0
        return Text(verbatim: s == .rom ? "+ ROM" : "+ Patch")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .fixedSize()
            .position(x: p.x, y: p.y + Self.emptySize / 2 + 13)
            .opacity(visible ? 1 : 0)
            .animation(visible ? .smooth(duration: 0.25).delay(0.3) : .smooth(duration: 0.12), value: visible)
            .allowsHitTesting(false)
    }

    // MARK: LED

    /// LED incassato: spento a riposo, blu che pulsa al lavoro, verde fisso a cartuccia pronta.
    var led: some View {
        let (c, on): (Color, Bool) = {
            switch phase {
            case .idle: return (Color.white, false)
            case .loading, .working: return (Color(hex: 0x3A9BE8), true)
            case .ejected, .sending: return (PatchPalette.glow, true)
            }
        }()
        let pulsing = phase == .loading || phase == .working
        return ZStack {
            Circle().fill(.black.opacity(0.55)).frame(width: 11, height: 11)
            Circle().fill(on ? c : Color.white.opacity(0.12)).frame(width: 7, height: 7)
                .opacity(pulsing ? (blink ? 1 : 0.3) : 1)
                .shadow(color: on ? c.opacity(0.9) : .clear, radius: on ? 5 : 0)
            Circle().fill(.white.opacity(0.5)).frame(width: 2.2, height: 2.2).offset(x: -1.2, y: -1.2)
        }
        .animation(.smooth(duration: 0.4), value: phase)
    }

    // MARK: cartuccia pronta

    struct Banner { let icon: String, color: Color, title: String, detail: String }

    /// Cosa dice la fascia in alto: invito, verifica della patch, errori o cartuccia pronta. Sparisce durante la
    /// caduta e lo scivolamento.
    var banner: Banner? {
        let ok = PatchPalette.ok(light)
        switch phase {
        case .loading, .working, .sending: return nil
        case .ejected: return Banner(icon: "checkmark.seal.fill", color: ok, title: L("ROM patchata pronta"), detail: artSummary)
        case .idle: break
        }
        if patch.running || patch.finished { return nil }
        if let e = patch.error {
            return Banner(icon: "exclamationmark.triangle.fill", color: PatchPalette.red.0, title: L("Non si può applicare"), detail: e)
        }
        if patch.rom == nil || patch.patch == nil {
            return Banner(icon: "arrow.down.doc.fill", color: .secondary, title: L("Aggiungi la ROM e la patch"),
                          detail: L("Trascina i file qui dentro: vanno da soli al loro posto."))
        }
        guard !patch.checking, let check = patch.check else {
            return Banner(icon: "hourglass", color: .secondary, title: L("Verifica in corso…"), detail: "")
        }
        switch check {
        case .compatible(_, let d):
            return Banner(icon: "checkmark.seal.fill", color: ok, title: L("Compatibile"),
                          detail: d.isEmpty ? L("Prima si fondono ROM e patch, poi scegli nome e immagini.") : d)
        case .incompatible(let m): return Banner(icon: "xmark.octagon.fill", color: PatchPalette.red.0, title: L("Non compatibile"), detail: m)
        case .needsTool: return Banner(icon: "wrench.and.screwdriver.fill", color: PatchPalette.red.0, title: L("Serve xdelta3"),
                                       detail: RomPatch.PatchError.needsTool.errorDescription ?? "")
        }
    }

    // MARK: cartuccia che fa capolino

    /// Console con una cornice vera (Cocoon) da far affacciare a turno quando il vano è vuoto.
    static let peekSystems = ["gba", "nds", "n3ds", "switch", "psp", "ps2", "gb", "gbc", "snes", "nes", "n64",
                              "megadrive", "psx", "gc", "wii", "mastersystem", "gamegear", "pcengine"]

    var peekActive: Bool { patch.rom == nil && patch.patch == nil && phase == .idle && rise == 0 && !reduceMotion }

    func loadPeekFrames() async {
        guard peekFrames.isEmpty else { return }
        let flat = blankLabelImage()
        var found: [NSImage] = []
        for sys in Self.peekSystems {
            let framed = await GameArtStore.shared.framed(flat, system: sys)
            if framed !== flat { found.append(framed) }
        }
        peekFrames = found
    }

    /// Ciclo calmo e muto: sale, resta ~2,8 s, rientra, pausa 0,8 s, cambia console. Fermato (e rientrato) appena
    /// arriva un file o parte la patch.
    func peekLoop() async {
        guard peekActive else {
            withAnimation(.easeIn(duration: 0.22)) { peekUp = false }
            return
        }
        try? await Task.sleep(for: .seconds(0.9))
        while !Task.isCancelled {
            withAnimation(.spring(response: 0.75, dampingFraction: 0.82)) { peekUp = true }
            try? await Task.sleep(for: .seconds(3.4))
            if Task.isCancelled { break }
            withAnimation(.easeIn(duration: 0.45)) { peekUp = false }
            try? await Task.sleep(for: .seconds(1.25))
            if Task.isCancelled { break }
            peekIndex += 1
        }
    }

    var peekImage: some View {
        Group {
            if !peekFrames.isEmpty {
                Image(nsImage: peekFrames[peekIndex % peekFrames.count]).resizable().scaledToFit()
            } else {
                FinalCartridge().overlay {
                    BlankLabel(glyph: 20)
                        .frame(width: 60, height: 54)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .offset(y: -9)
                }
            }
        }
    }

    func openPicker() {
        let k = patch.artKey()
        picker = PickerKey(system: k.system, fileName: patch.cleanedName, title: patch.displayName)
    }

    /// La cartuccia vera della console (cornice di Cocoon) con l'etichetta: clic = selettore immagini di Cartuccia,
    /// rilascio di un'immagine dal Mac. Senza cornice per quella console: la cartuccia di Cartuccia con l'etichetta sopra.
    func ejected(side: CGFloat) -> some View {
        Button { openPicker() } label: {
            ZStack {
                if real, let cartridge {
                    Image(nsImage: cartridge).resizable().scaledToFit()
                } else {
                    FinalCartridge()
                        .overlay {
                            Group {
                                if let cartridge { Image(nsImage: cartridge).resizable().scaledToFill() }
                                else { BlankLabel(glyph: side * 0.14) }
                            }
                            .frame(width: side * 0.56, height: side * 0.5)
                            .clipShape(RoundedRectangle(cornerRadius: side * 0.04, style: .continuous))
                            .offset(y: -side * 0.08)
                        }
                }
            }
            .frame(width: side, height: side)
            .overlay(RoundedRectangle(cornerRadius: side * 0.08, style: .continuous)
                .strokeBorder(Color.cartuccia, style: StrokeStyle(lineWidth: 2.2, dash: [7, 5]))
                .opacity(dropTargeted ? 1 : 0))
            .rotationEffect(.degrees(cartHover || dropTargeted ? -3 : 0))
            .scaleEffect(dropTargeted ? 1.04 : cartHover ? 1.03 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(phase != .ejected)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { cartHover = h && phase == .ejected } }
        .help(L("Trascina qui un'immagine dal Mac o fai clic per sceglierla"))
        .dropDestination(for: URL.self) { urls, _ in
            guard let u = urls.first(where: { NSImage(contentsOf: $0) != nil }) else { return false }
            patch.useImage(u)
            return true
        } isTargeted: { v in withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { dropTargeted = v } }
    }

    var artSummary: String {
        let chosen = ArtRole.allCases.filter { patch.chosenArt($0) != nil }.map(\.label)
        return chosen.isEmpty ? L("Nessuna immagine scelta: valgono le grafiche automatiche.")
                              : L("Immagini scelte: \(chosen.joined(separator: ", ")). Le grafiche automatiche non le sostituiscono.")
    }

    /// Cartuccia vera: copertina scelta (o l'etichetta bianca) dentro la cornice della console. `real` = cornice trovata.
    func loadCartridge() async {
        var cover: NSImage?
        if let s = patch.chosenArt(.icon) { cover = await GameArtStore.shared.image(for: s, system: patch.artSystem) }
        guard let system = patch.guessedSystem else { cartridge = cover; real = false; return }
        let flat = cover ?? blankLabelImage()
        let framed = await GameArtStore.shared.framed(flat, system: system)
        if framed !== flat { cartridge = framed; real = true }
        else { cartridge = cover; real = false }
    }

    func blankLabelImage() -> NSImage {
        let r = ImageRenderer(content: BlankLabel(glyph: 150).frame(width: 512, height: 512))
        r.scale = 1
        return r.nsImage ?? NSImage(size: NSSize(width: 512, height: 512))
    }
}

/// Etichetta vuota della cartuccia: adesivo bianco con l'icona di aggiunta nell'indaco dell'app.
struct BlankLabel: View {
    let glyph: CGFloat
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0xFBFAF6), Color(hex: 0xEDEBE4)], startPoint: .top, endPoint: .bottom)
            Image(systemName: "photo.badge.plus")
                .font(.system(size: glyph, weight: .semibold))
                .foregroundStyle(Color(hex: 0x5C5294))
        }
    }
}

// MARK: - Icona libera

/// Tessera quadrata (squircle) di un file sopra il vano. Spenta: neutra in contrasto col tema, bordo tratteggiato
/// («clicca o trascina»). Accesa: cresce con una spring secca nel suo colore pieno, con l'hover della Pulizia e una ×
/// discreta per togliere il file (nome del file nel suggerimento). Niente bagliori né ombre. È la tessera intera a
/// cadere nella fessura.
struct FreeIcon: View {
    let slot: RomPatchModel.Slot
    let file: URL?
    /// A riposo sopra il vano: cliccabile e reattiva al passaggio del mouse.
    let idle: Bool
    let light: Bool
    let choose: () -> Void
    let remove: () -> Void
    @State private var hover = false
    @State private var pop = 0

    var lit: Bool { file != nil }

    /// Riempimento della tessera. Spenta: neutro in contrasto inverso col tema (grafite sul chiaro, avorio attenuato
    /// sullo scuro). Accesa: giallo (ROM) o rosso (Patch) pieni del Thor Rainbow. Niente bagliori né ombre.
    var fill: [Color] {
        if !lit {
            return light ? [Color(hex: 0x55535C), Color(hex: 0x323137)] : [Color(hex: 0xE4E1D9), Color(hex: 0xBFBBB1)]
        }
        if slot == .rom { return [Color(hex: 0xFFE27A), Color(hex: 0xF6D02A), Color(hex: 0xDDB100)] }
        return [Color(hex: 0xFF7D88), Color(hex: 0xEA2236), Color(hex: 0xC80018)]
    }

    /// Simbolo: grafite sul giallo (come «Appena caricati»), bianco sul rosso, tenue sulle tessere spente.
    var glyph: Color {
        if !lit { return light ? Color.white.opacity(0.72) : Color(hex: 0x3A3940).opacity(0.62) }
        return slot == .rom ? Color(hex: 0x2A2930) : .white
    }

    var body: some View {
        let size = lit ? CartridgeStage.litSize : CartridgeStage.emptySize
        let tile = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        Button(action: choose) {
            ZStack {
                tile.fill(LinearGradient(colors: fill, startPoint: .top, endPoint: .bottom))
                    .opacity(lit || hover ? 1 : 0.9)
                // filo di luce interno sul bordo superiore (niente bagliori esterni)
                tile.strokeBorder(LinearGradient(colors: [.white.opacity(lit ? 0.35 : 0.18), .clear],
                                                 startPoint: .top, endPoint: .center), lineWidth: 1)
                tile.strokeBorder(light ? Color.white.opacity(0.4) : Color.black.opacity(0.32),
                                  style: StrokeStyle(lineWidth: 1.3, dash: [5, 4]))
                    .padding(5)
                    .opacity(lit ? 0 : 1)
                Image(systemName: PatchPalette.symbol(slot))
                    .resizable().scaledToFit()
                    .foregroundStyle(glyph)
                    .frame(width: size * 0.48, height: size * 0.48)
            }
            .frame(width: size, height: size)
            .rotationEffect(.degrees(hover ? -6 : 0))
            .scaleEffect(hover ? 1.08 : 1)
            .keyframeAnimator(initialValue: 1.0, trigger: pop) { v, s in v.scaleEffect(s) } keyframes: { _ in
                SpringKeyframe(1.08, duration: 0.14, spring: .snappy)
                SpringKeyframe(1.0, duration: 0.4, spring: .bouncy)
            }
            .contentShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!idle)
        .help(file?.lastPathComponent ?? (slot == .rom ? L("Clicca per scegliere la ROM") : L("Clicca per scegliere la patch")))
        .overlay(alignment: .topTrailing) {
            if lit {
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 17))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.black.opacity(0.55))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .opacity(hover && idle ? 1 : 0)
                .disabled(!idle)
                .iconHelp(L("Togli questo file"))
                .offset(x: 7, y: -7)
            }
        }
        .frame(width: size, height: size)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h && idle } }
        .animation(.spring(response: 0.34, dampingFraction: 0.62), value: lit)
        .onChange(of: lit) { _, now in
            guard now else { return }
            pop += 1
            PatchSoundEngine.play(.tick)
        }
    }
}

/// Riga della fascia di stato: icona + titolo, sotto il dettaglio centrato (al massimo due righe).
struct BannerLine: View {
    let icon: String, color: Color, title: String, detail: String
    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(color).font(.system(size: 14, weight: .bold))
                Text(title).font(.system(.headline, design: .rounded).weight(.bold))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            if !detail.isEmpty {
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Coriandoli

/// Scarica di coriandoli geometrici (quadratini, rombi, crocette) nei 4 colori del Thor Rainbow: partono dalla
/// fessura verso l'alto ad arco e svaniscono in 0,8 s. Niente resta dopo.
struct ConfettiBurst: View {
    let trigger: Int
    let origin: CGPoint
    let spread: CGFloat
    @State private var start: Date?

    static let life = 0.8
    static let colors: [Color] = [PatchPalette.red.0, PatchPalette.yellow.0, PatchPalette.green.0, Color(hex: 0x2F86CF)]

    struct Piece {
        let x0: CGFloat, vx: CGFloat, vy: CGFloat, spin: Double, size: CGFloat, kind: Int, color: Int, delay: Double
    }

    static func pieces(seed: Int) -> [Piece] {
        var g = UInt64(truncatingIfNeeded: seed &* 2_654_435_761 &+ 97)
        func rnd() -> CGFloat {
            g = g &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(g >> 33) / CGFloat(UInt64(1) << 31)
        }
        return (0..<26).map { i in
            let side: CGFloat = rnd() * 2 - 1
            return Piece(x0: side, vx: side * 120 + (rnd() - 0.5) * 90, vy: -(330 + rnd() * 210),
                         spin: Double(rnd() * 2 - 1) * 540, size: 5 + rnd() * 4, kind: i % 3, color: i % 4,
                         delay: Double(rnd()) * 0.06)
        }
    }

    var body: some View {
        TimelineView(.animation(paused: start == nil)) { tl in
            Canvas { ctx, _ in
                guard let start else { return }
                let t0 = tl.date.timeIntervalSince(start)
                for p in Self.pieces(seed: trigger) {
                    let t = t0 - p.delay
                    guard t > 0, t < Self.life else { continue }
                    let x = origin.x + p.x0 * spread + p.vx * t
                    let y = origin.y + p.vy * t + 520 * t * t
                    let fade = t < Self.life * 0.55 ? 1 : max(0, 1 - (t - Self.life * 0.55) / (Self.life * 0.45))
                    var c = ctx
                    c.opacity = fade
                    c.translateBy(x: x, y: y)
                    c.rotate(by: .degrees(p.spin * t))
                    let s = p.size
                    let shape: Path
                    switch p.kind {
                    case 0: shape = Path(CGRect(x: -s / 2, y: -s / 2, width: s, height: s))
                    case 1:
                        var d = Path()
                        d.move(to: CGPoint(x: 0, y: -s * 0.7)); d.addLine(to: CGPoint(x: s * 0.5, y: 0))
                        d.addLine(to: CGPoint(x: 0, y: s * 0.7)); d.addLine(to: CGPoint(x: -s * 0.5, y: 0))
                        d.closeSubpath(); shape = d
                    default:
                        var d = Path()
                        let w = s * 0.34
                        d.addRect(CGRect(x: -s * 0.6, y: -w / 2, width: s * 1.2, height: w))
                        d.addRect(CGRect(x: -w / 2, y: -s * 0.6, width: w, height: s * 1.2))
                        shape = d
                    }
                    c.fill(shape, with: .color(Self.colors[p.color]))
                }
            }
        }
        .onChange(of: trigger) { _, _ in
            let now = Date()
            start = now
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.life + 0.15) { if start == now { start = nil } }
        }
    }
}

// MARK: - Pareti del vano

/// Colori della scocca: grafite opaca in entrambi i temi (antracite più morbida e calda sul foglio chiaro).
enum BayShell {
    static func colors(light: Bool) -> [Color] {
        light ? [Color(hex: 0x4B4950), Color(hex: 0x2B2A2F)] : [Color(hex: 0x3B3A41), Color(hex: 0x1E1D22)]
    }
}

/// Imboccatura dello slot: fessura rettangolare larga quanto il rettangolo, profonda `depth`, con al centro un piccolo
/// incavo semicircolare (invito per il pollice) che scende sul labbro. Usata per la gola scura e per la maschera.
struct SlotCut: Shape {
    let depth: CGFloat
    let notch: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        let cx = r.midX
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + depth))
        p.addLine(to: CGPoint(x: cx + notch, y: r.minY + depth))
        for i in 1...24 {                                   // semicerchio verso il basso, da destra a sinistra
            let a = Double.pi * Double(i) / 24
            p.addLine(to: CGPoint(x: cx + notch * CGFloat(cos(a)), y: r.minY + depth + notch * CGFloat(sin(a))))
        }
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + depth))
        p.closeSubpath()
        return p
    }
}

/// Parete frontale della scocca: un solo tracciato con l'imboccatura trasparente sul bordo superiore (fessura poco più
/// larga della cartuccia + piccolo incavo semicircolare al centro). Copre la base della cartuccia e il basso del
/// bagliore; nell'imboccatura si vede la gola scura o la cartuccia che passa.
struct FrontWall: View {
    let geo: CartridgeStage.Geo
    let light: Bool
    let led: AnyView

    /// Profilo del bordo superiore: piano, giù nella fessura, incavo, su dall'altra parte, piano.
    static func topEdge(_ p: inout Path, _ r: CGRect, from x0: CGFloat, to x1: CGFloat, slitW: CGFloat, depth: CGFloat, notch: CGFloat) {
        let cx = r.midX, y = r.minY
        p.addLine(to: CGPoint(x: x0, y: y))
        p.addLine(to: CGPoint(x: cx - slitW / 2, y: y))
        p.addLine(to: CGPoint(x: cx - slitW / 2, y: y + depth))
        p.addLine(to: CGPoint(x: cx - notch, y: y + depth))
        for i in 1...24 {                                   // semicerchio verso il basso, da sinistra a destra
            let a = Double.pi - Double.pi * Double(i) / 24
            p.addLine(to: CGPoint(x: cx + notch * CGFloat(cos(a)), y: y + depth + notch * CGFloat(sin(a))))
        }
        p.addLine(to: CGPoint(x: cx + slitW / 2, y: y + depth))
        p.addLine(to: CGPoint(x: cx + slitW / 2, y: y))
        p.addLine(to: CGPoint(x: x1, y: y))
    }

    /// Parete intera: bordo superiore con l'imboccatura + fianchi + fondo arrotondati.
    struct Face: Shape {
        let slitW: CGFloat, depth: CGFloat, notch: CGFloat
        let top: CGFloat = 14
        let bottom: CGFloat = 20
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: r.minY + top))
            p.addQuadCurve(to: CGPoint(x: r.minX + top, y: r.minY), control: CGPoint(x: r.minX, y: r.minY))
            FrontWall.topEdge(&p, r, from: r.minX + top, to: r.maxX - top, slitW: slitW, depth: depth, notch: notch)
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + top), control: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - bottom))
            p.addQuadCurve(to: CGPoint(x: r.maxX - bottom, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + bottom, y: r.maxY))
            p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - bottom), control: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
            return p
        }
    }

    /// Solo il bordo superiore, per la luce radente.
    struct Lip: Shape {
        let slitW: CGFloat, depth: CGFloat, notch: CGFloat
        let inset: CGFloat = 14
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.minX + inset, y: r.minY))
            FrontWall.topEdge(&p, r, from: r.minX + inset, to: r.maxX - inset, slitW: slitW, depth: depth, notch: notch)
            return p
        }
    }

    /// «CARTUCCIA» stampata sulla scocca nei 4 colori dei tasti del Thor Rainbow, lettera per lettera, opaca.
    var printedLogo: some View {
        let palette: [Color] = [PatchPalette.red.0, light ? Color(hex: 0xF2C41A) : PatchPalette.yellow.0,
                                PatchPalette.green.0, Color(hex: 0x3A8FD0)]
        return HStack(spacing: 2.4) {
            ForEach(Array("CARTUCCIA".enumerated()), id: \.offset) { i, ch in
                Text(verbatim: String(ch)).foregroundStyle(palette[i % 4])
            }
        }
        .font(.system(size: 11, weight: .heavy, design: .rounded))
        .opacity(0.8)
    }

    var body: some View {
        let face = Face(slitW: geo.slitW, depth: geo.slitDepth, notch: geo.notch)
        ZStack {
            face.fill(LinearGradient(colors: BayShell.colors(light: light), startPoint: .top, endPoint: .bottom))
            face.fill(LinearGradient(colors: [.white.opacity(light ? 0.08 : 0.06), .clear, .black.opacity(0.2)],
                                     startPoint: .top, endPoint: .bottom))
            face.stroke(LinearGradient(colors: [.white.opacity(light ? 0.36 : 0.28), .white.opacity(0.04)],
                                       startPoint: .top, endPoint: .bottom), lineWidth: 1)
            // luce radente sul labbro e dentro il ritaglio
            Lip(slitW: geo.slitW, depth: geo.slitDepth, notch: geo.notch)
                .stroke(.white.opacity(light ? 0.4 : 0.3), lineWidth: 1.2)
                .offset(y: 0.8)
            HStack {
                led
                Spacer()
                printedLogo
            }
            .padding(.horizontal, 22)
            .padding(.top, geo.slitDepth + geo.notch * 0.5)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(light ? 0.22 : 0.4), radius: light ? 12 : 14, y: light ? 6 : 8)
    }
}

/// Maschera degli oggetti solidi: tutto sopra il bordo dello slot più l'imboccatura (fessura e incavo).
struct SlotMask: View {
    let geo: CartridgeStage.Geo
    var body: some View {
        Canvas { ctx, size in
            ctx.fill(Path(CGRect(x: -400, y: -2000, width: size.width + 800, height: geo.slitY + 2000)), with: .color(.black))
            let cut = CGRect(x: geo.midX - geo.slitW / 2 + 0.5, y: geo.slitY - 1,
                             width: geo.slitW - 1, height: geo.slitDepth + geo.notch + 0.5)
            ctx.fill(SlotCut(depth: geo.slitDepth + 1, notch: geo.notch - 0.5).path(in: cut), with: .color(.black))
        }
    }
}

// MARK: - Pezzi comuni

/// «Salva anche una copia sul Mac» con la cartella scelta.
struct PatchCopyRow: View {
    @ObservedObject var patch: RomPatchModel
    @Binding var saveCopy: Bool
    var body: some View {
        HStack(spacing: 10) {
            if saveCopy {
                Button { patch.chooseCopyFolder() } label: {
                    Label(patch.copyFolder?.lastPathComponent ?? L("Cartella della ROM"), systemImage: "folder.fill")
                        .font(.caption.weight(.semibold)).lineLimit(1)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(Capsule().fill(Color.cartuccia.opacity(0.14)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.cartuccia)
                .help(patch.copyFolder?.path ?? "")
                .transition(.opacity)
            }
            Toggle("Salva anche una copia sul Mac", isOn: $saveCopy.animation(.smooth(duration: 0.2)))
                .toggleStyle(.cartucciaSwitch).controlSize(.small)
        }
        .fixedSize()
    }
}

/// Azione principale nello stile di `ConfirmButton` della Pulizia: capsula indaco con riflesso al passaggio.
struct PatchActionButton: View {
    let title: String
    let symbol: String
    let enabled: Bool
    var busy = false
    let action: () -> Void
    @State private var hover = false
    @State private var shine: CGFloat = -1

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 16, weight: .bold))
                    .symbolEffect(.pulse, isActive: busy)
                Text(title).font(.system(.title3, design: .rounded).weight(.bold)).lineLimit(1).fixedSize()
                Image(systemName: "arrow.right").font(.system(size: 14, weight: .bold))
                    .offset(x: hover && enabled ? 4 : 0)
                    .opacity(busy ? 0 : 1)
            }
            .foregroundStyle(.white.opacity(enabled || busy ? 1 : 0.6))
            .padding(.leading, 18).padding(.trailing, 20).padding(.vertical, 11)
            .background(
                Capsule().fill(enabled || busy
                    ? LinearGradient(colors: [Color(hex: 0x8A80D8), Color(hex: 0x5C5294), Color(hex: 0x3B3473)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
                    : LinearGradient(colors: [Color(hex: 0x8A80D8).opacity(0.45), Color(hex: 0x5C5294).opacity(0.45)],
                                     startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                GeometryReader { g in
                    LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 0.35)
                        .offset(x: shine * g.size.width)
                }
                .clipShape(Capsule())
                .allowsHitTesting(false)
                .opacity(enabled ? 1 : 0)
            )
            .overlay(Capsule().strokeBorder(.white.opacity(0.25)))
            .shadow(color: Color(hex: 0x5C5294).opacity(enabled ? (hover ? 0.6 : 0.4) : 0), radius: hover ? 16 : 10, y: 4)
            .scaleEffect(hover && enabled ? 1.03 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .keyboardShortcut(.defaultAction)
        .onHover { h in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h }
            if h && enabled { shine = -0.4; withAnimation(.easeInOut(duration: 0.7)) { shine = 1.1 } }
        }
    }
}

/// Campo di testo sul foglio delle cartelle (chiaro o scuro): stessa geometria di `thorField`, colori `.primary`.
struct SheetFieldBox: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let light = scheme == .light
        return content
            .textFieldStyle(.plain)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(light ? Color.white : Color.primary.opacity(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(light ? 0.12 : 0.14), lineWidth: light ? 0.75 : 1))
    }
}
