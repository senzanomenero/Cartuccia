import Foundation
import ADBKit
import CartucciaCore

/// Cosa fare se la destinazione esiste già.
enum ConflictPolicy: Sendable {
    case replace
    case skip
}

/// Stato condiviso tra il thread del trasferimento e l'interfaccia (aggiornata a intervalli).
final class TransferProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _done: Int64 = 0
    private var _fileDone: Int64 = 0
    private var _fileTotal: Int64 = 0
    private var _current = ""
    private var _cancelled = false
    private var _paused = false

    struct Snapshot { var done: Int64; var fileDone: Int64; var fileTotal: Int64; var current: String }

    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        return Snapshot(done: _done, fileDone: _fileDone, fileTotal: _fileTotal, current: _current)
    }

    func startFile(_ name: String, size: Int64) {
        lock.lock(); _current = name; _fileDone = 0; _fileTotal = size; lock.unlock()
    }

    func add(_ bytes: Int64) {
        lock.lock(); _done += bytes; lock.unlock()
    }

    /// Byte del file corrente trasferiti finora: aggiorna anche il totale con la differenza.
    func setFileProgress(_ d: Int64) {
        lock.lock(); _done += d - _fileDone; _fileDone = d; lock.unlock()
    }

    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    var paused: Bool { lock.lock(); defer { lock.unlock() }; return _paused }
    func cancel() { lock.lock(); _cancelled = true; lock.unlock() }
    func setPaused(_ p: Bool) { lock.lock(); _paused = p; lock.unlock() }
    func reset(done: Int64) { lock.lock(); _done = done; _cancelled = false; _paused = false; lock.unlock() }

    /// Callback per ADBKit: aggiorna i byte del file e si blocca finché il lavoro è in pausa.
    func callback() -> TransferProgress {
        return { [self] done, _ in
            self.setFileProgress(done)
            while self.paused && !self.cancelled { Thread.sleep(forTimeInterval: 0.1) }
            return !self.cancelled
        }
    }
}

/// Un passo elementare di un trasferimento.
struct TransferStep: Sendable {
    /// Prende il posto di un file che c'era già (scelto «Sostituisci»): non si può annullare.
    var replaces = false
    /// Se al momento di scrivere c'è già qualcosa (comparso nel frattempo): si salta invece di fermarsi con un errore.
    /// In nessun caso si sostituisce.
    var skipIfExists = false
    enum Action: Sendable {
        case makeDirectory(Place)
        case copyFile(from: Place, to: Place, size: Int64)
        /// Copia/spostamento interno al Thor (cp/mv via shell): niente avanzamento byte per byte.
        case remoteCopy(serial: String, from: String, to: String, size: Int64)
        case remoteMove(serial: String, from: String, to: String)
        /// Conversione NSZ → NSP eseguita sul Thor (ThorConverter). `size` = stima della dimensione finale.
        case thorConvert(serial: String, input: String, inputSize: Int64, destDir: String, deleteOriginal: Bool)
    }
    var action: Action
    var size: Int64 {
        switch action {
        case .copyFile(_, _, let s), .remoteCopy(_, _, _, let s): return s
        case .thorConvert(_, _, let s, _, _): return max(Int64(Double(s) * 1.3), 1)
        default: return 0
        }
    }
    var label: String {
        switch action {
        case .makeDirectory(let p): return RemotePath.name(p.path)
        case .copyFile(let f, _, _): return RemotePath.name(f.path)
        case .remoteCopy(_, let f, _, _), .remoteMove(_, let f, _): return RemotePath.name(f)
        case .thorConvert(_, let f, _, _, _): return RemotePath.name(f)
        }
    }
}

@MainActor
final class TransferJob: ObservableObject, Identifiable {
    /// `apkInstall`: installazione di un'app Android, eseguita da `ApkManager` e solo MOSTRATA nella coda (`track`).
    enum Kind { case upload, download, deviceCopy, deviceMove, localCopy, thorConvert, apkInstall }
    enum State: Equatable {
        case queued, preparing, running, paused, done, cancelled
        case failed(String)
    }

    let id = UUID()
    let kind: Kind
    let title: String
    let sources: [FileItem]
    let destination: Place
    let policy: ConflictPolicy
    /// Solo per `.thorConvert`: elimina gli .nsz dopo la conversione verificata.
    var deleteOriginals = false
    /// Nome con cui salvare un file nella destinazione (percorso sorgente → nome), per i nomi puliti.
    var renameMap: [String: String] = [:]
    /// Smistamento: i SOLI file che si possono sostituire (`RemotePath.key` del percorso), quelli mostrati nel riepilogo.
    /// nil = l'utente ha scelto «Sostituisci» per tutto.
    var approvedReplacements: Set<String>?

    @Published var state: State = .queued
    @Published var bytesDone: Int64 = 0
    @Published var bytesTotal: Int64 = 0
    @Published var currentName = ""
    @Published var fileDone: Int64 = 0
    @Published var fileTotal: Int64 = 0
    @Published var stepsDone = 0
    @Published var stepsTotal = 0
    @Published var speed: Double = 0          // byte/s
    @Published var skipped = 0
    @Published var finishedAt: Date?

    var steps: [TransferStep]? = nil
    var completed = Set<Int>()
    /// Passi conclusi senza scrivere nulla (il file c'era già).
    var notWritten = Set<Int>()
    let box = TransferProgressBox()
    var startedAt: Date?
    var activeSeconds: TimeInterval = 0       // tempo effettivo di trasferimento (esclude le pause)
    var bytesAtStart: Int64 = 0

    init(kind: Kind, title: String, sources: [FileItem], destination: Place, policy: ConflictPolicy) {
        self.kind = kind
        self.title = title
        self.sources = sources
        self.destination = destination
        self.policy = policy
    }

    var isActive: Bool { [.queued, .preparing, .running, .paused].contains(state) }
    var isFailed: Bool { if case .failed = state { return true } else { return false } }

    var fraction: Double { bytesTotal > 0 ? min(1, Double(bytesDone) / Double(bytesTotal)) : 0 }

    /// Tempo rimanente MOSTRATO («più stabile»): calcolato dalla velocità media mobile, cambia solo se si
    /// sposta di oltre il 15% o dopo 3 s, arrotondato (5 s sotto il minuto, 10 s sotto i 10 minuti, poi al minuto).
    @Published private(set) var eta: TimeInterval?
    private var etaShownAt = Date.distantPast
    var smoothSpeed: Double = 0

    func updateETA() {
        guard state == .running, smoothSpeed > 1, bytesTotal > bytesDone else { eta = nil; return }
        let raw = Double(bytesTotal - bytesDone) / smoothSpeed
        let step: Double = raw < 60 ? 5 : raw < 600 ? 10 : 60
        let rounded = max(step, (raw / step).rounded() * step)
        if let cur = eta, abs(rounded - cur) / max(cur, 1) < 0.15, Date().timeIntervalSince(etaShownAt) < 3 { return }
        if eta != rounded { eta = rounded; etaShownAt = Date() }
    }
}

/// Coda dei trasferimenti: un lavoro alla volta (adb è comunque seriale sul cavo).
@MainActor
final class TransferQueue: ObservableObject {
    @Published private(set) var jobs: [TransferJob] = []
    /// Chiamato a fine lavoro (per aggiornare le cartelle aperte).
    var onFinished: ((TransferJob) -> Void)?

    private var running: TransferJob?

    var activeCount: Int { jobs.filter(\.isActive).count }
    var hasFinished: Bool { jobs.contains { !$0.isActive } }

    /// Avanzamento complessivo dei lavori attivi.
    var overallFraction: Double {
        let active = jobs.filter(\.isActive)
        let total = active.reduce(Int64(0)) { $0 + $1.bytesTotal }
        let done = active.reduce(Int64(0)) { $0 + $1.bytesDone }
        return total > 0 ? Double(done) / Double(total) : 0
    }

    func enqueue(_ job: TransferJob) {
        jobs.append(job)
        objectWillChange.send()
        startNextIfIdle()
    }

    /// Lavoro eseguito da altri (installazione degli APK): compare nell'elenco dei trasferimenti con stato,
    /// avanzamento ed esito, ma la coda non lo esegue né lo riprova.
    func track(_ job: TransferJob) {
        job.state = .preparing
        job.startedAt = Date()
        jobs.append(job)
        objectWillChange.send()
    }

    /// Fine di un lavoro seguito con `track`.
    func finishTracked(_ job: TransferJob, _ state: TransferJob.State) {
        job.state = state
        job.finishedAt = Date()
        if state == .done { job.bytesDone = job.bytesTotal }
        objectWillChange.send()
    }

    func pause(_ job: TransferJob) {
        guard job.state == .running else { return }
        job.box.setPaused(true)
        job.state = .paused
    }

    func resume(_ job: TransferJob) {
        guard job.state == .paused else { return }
        job.box.setPaused(false)
        job.state = .running
    }

    func cancel(_ job: TransferJob) {
        switch job.state {
        case .queued:
            job.state = .cancelled
            objectWillChange.send()
        case .preparing, .running, .paused:
            job.box.cancel()
        default: break
        }
    }

    func cancelAll() { for j in jobs.reversed() where j.isActive { cancel(j) } }

    /// Riprende un lavoro fallito o annullato dal primo file non completato.
    func retry(_ job: TransferJob) {
        guard job.isFailed || job.state == .cancelled, job.kind != .apkInstall else { return }
        job.state = .queued
        job.finishedAt = nil
        objectWillChange.send()
        startNextIfIdle()
    }

    func clearFinished() {
        jobs.removeAll { !$0.isActive }
    }

    private func startNextIfIdle() {
        guard running == nil, let next = jobs.first(where: { $0.state == .queued }) else { return }
        running = next
        Task { await run(next) }
    }

    // MARK: esecuzione

    private func run(_ job: TransferJob) async {
        job.state = .preparing
        TransferNotifier.prepare()
        job.box.reset(done: job.bytesDone)
        objectWillChange.send()

        do {
            if job.steps == nil {
                let kind = job.kind, sources = job.sources, dest = job.destination, policy = job.policy
                let del = job.deleteOriginals, renames = job.renameMap, approved = job.approvedReplacements
                let steps = try await FileOps.run {
                    try TransferPlanner.plan(kind: kind, sources: sources, destination: dest, policy: policy,
                                             deleteOriginals: del, renameMap: renames, approved: approved)
                }
                job.steps = steps.steps
                job.skipped = steps.skipped
                job.stepsTotal = steps.steps.count
                job.bytesTotal = steps.steps.reduce(Int64(0)) { $0 + $1.size }
            }
            // Spazio: controllato PRIMA di scrivere qualsiasi byte.
            if let steps = job.steps {
                let pending = steps.indices.filter { !job.completed.contains($0) }
                let need = pending.reduce(Int64(0)) { $0 + Self.bytesWritten(steps[$1], on: job.destination.source) }
                if need > 0, let free = await Self.freeSpace(job.destination), need + Self.spaceMargin > free {
                    throw ADBError.failed(Self.spaceMessage(need: need, free: free, device: job.destination.source.isDevice))
                }
                // Batteria del Thor quasi scarica e un trasferimento lungo: meglio non rischiare che si spenga a metà.
                let st = ThorStatus.shared
                if job.destination.source.isDevice, need > 1_000_000_000, let b = st.battery, b < 15, !st.charging {
                    throw ADBError.failed(L("Batteria del Thor al \(b)%: collegalo alla corrente prima di un trasferimento così lungo, poi premi Riprova."))
                }
            }
            job.state = .running
            job.startedAt = Date()
            job.bytesAtStart = job.bytesDone

            let steps = job.steps ?? []
            let box = job.box
            let completedBefore = job.completed
            let poll = Task { [weak job] in
                var last = Date()
                while !Task.isCancelled, let job {
                    try? await Task.sleep(for: .milliseconds(200))
                    // annullato durante l'attesa: un altro giro rimetterebbe la barra sul Dock dopo la fine del lavoro
                    if Task.isCancelled { break }
                    let s = box.snapshot()
                    let now = Date()
                    if job.state == .running { job.activeSeconds += now.timeIntervalSince(last) }
                    last = now
                    job.bytesDone = s.done
                    if job.bytesTotal > 0 { DockProgress.shared.show(Double(s.done) / Double(job.bytesTotal)) }
                    job.currentName = s.current
                    job.fileDone = s.fileDone
                    job.fileTotal = s.fileTotal
                    if job.activeSeconds > 0.5 {
                        job.speed = Double(s.done - job.bytesAtStart) / job.activeSeconds
                        // media mobile sulla velocità degli ultimi secondi (segue i cambi senza saltare a ogni file)
                        job.smoothSpeed = job.smoothSpeed == 0 ? job.speed : job.smoothSpeed * 0.9 + job.speed * 0.1
                        job.updateETA()
                    }
                }
            }
            defer { poll.cancel() }

            // I passi vengono eseguiti in background; ogni passo completato viene registrato per la ripresa.
            for (i, step) in steps.enumerated() where !completedBefore.contains(i) {
                if box.cancelled { throw ADBError.cancelled }
                if try await !FileOps.run({ try TransferExecutor.execute(step, box: box) }) {
                    job.notWritten.insert(i)
                    job.skipped += 1
                }
                job.completed.insert(i)
                job.stepsDone = job.completed.count
            }
            let s = box.snapshot()
            job.bytesDone = s.done
            job.state = .done
        } catch {
            if job.box.cancelled || (error as? ADBError) == .cancelled {
                job.state = .cancelled
            } else {
                job.state = .failed((error as? LocalizedError)?.errorDescription ?? "\(error)")
                DiagnosticLog.shared.error("transfer", "\(error)")
            }
            // I byte del file interrotto non contano: si riparte dal file intero.
            job.bytesDone = job.steps.map { st in job.completed.reduce(Int64(0)) { $0 + st[$1].size } } ?? 0
        }
        job.finishedAt = Date()
        running = nil
        DockProgress.shared.hide()
        TransferNotifier.finished(job)
        // Clic dello Smistamento a fine lavoro riuscito verso il Thor (non per i file scaricati sul Mac o trascinati nel Finder)
        if job.state == .done, [.upload, .deviceMove, .thorConvert].contains(job.kind) {
            SplashSound.play("sort-click", volume: 1.0, setting: "toolSounds")
        }
        objectWillChange.send()
        onFinished?(job)
        startNextIfIdle()
    }
}

// MARK: - Spazio libero

extension TransferQueue {
    /// Margine lasciato libero (Android rallenta e le app falliscono con la memoria piena).
    nonisolated static let spaceMargin: Int64 = 500_000_000

    /// Byte che un passo scrive sulla memoria di destinazione (spostamenti sullo stesso disco: zero).
    nonisolated static func bytesWritten(_ step: TransferStep, on dest: FileSource) -> Int64 {
        switch step.action {
        case .copyFile(_, let to, let size): return to.source == dest ? size : 0
        case .remoteCopy(_, _, _, let size): return size
        case .thorConvert(_, _, let size, _, _): return Int64(Double(size) * 1.6)   // .nsp più grande + temporanei
        default: return 0
        }
    }

    static func freeSpace(_ p: Place) async -> Int64? {
        switch p.source {
        case .device(let s):
            let path = p.path
            return try? await FileOps.run { try ADBClient(serial: s).storageInfo(path).free }
        case .local:
            return FileOps.localStorage(p.path)?.free
        }
    }

    nonisolated static func spaceMessage(need: Int64, free: Int64, device: Bool) -> String {
        let f = ByteCountFormatter.string(fromByteCount: free, countStyle: .file)
        let n = ByteCountFormatter.string(fromByteCount: need, countStyle: .file)
        return device
            ? L("Sul Thor non c'è abbastanza spazio: servono \(n), liberi \(f) (Cartuccia lascia sempre 500 MB di margine). Libera spazio (Vai → Spazio per console) o trasferisci meno file. Non è stato copiato nulla.")
            : L("Sul Mac non c'è abbastanza spazio: servono \(n), liberi \(f). Non è stato copiato nulla.")
    }
}

// MARK: - Pianificazione (espande cartelle e risolve i conflitti)

/// SOLO LETTURA: decide cosa fare senza toccare nulla. Ciò che si sostituisce si sostituisce nel passo, dopo il controllo
/// dello spazio e con la copia già verificata accanto.
enum TransferPlanner {
    struct Plan: Sendable { var steps: [TransferStep]; var skipped: Int }

    /// Stesso posto (nomi senza maiuscole; `/storage/emulated/0` è `/sdcard`).
    static func key(_ p: Place) -> String { p.source.isDevice ? RemotePath.key(p.path) : NameKey.fold(p.path) }
    static func samePlace(_ a: Place, _ b: Place) -> Bool { a.source == b.source && key(a) == key(b) }
    /// L'elemento, spostato o copiato in `dir`, finirebbe esattamente dov'è.
    static func alreadyIn(_ dir: Place, _ item: FileItem) -> Bool {
        samePlace(item.place, Place(source: dir.source, path: RemotePath.join(dir.path, item.name)))
    }
    static func contains(_ item: FileItem, _ dir: Place) -> Bool {
        item.source == dir.source && (key(dir) == key(item.place) || key(dir).hasPrefix(key(item.place) + "/"))
    }

    static func plan(kind: TransferJob.Kind, sources: [FileItem], destination: Place,
                     policy: ConflictPolicy, deleteOriginals: Bool = false,
                     renameMap: [String: String] = [:], approved: Set<String>? = nil) throws -> Plan {
        var steps: [TransferStep] = []
        var skipped = 0
        var planned = Set<String>()         // destinazioni già prese da questo lavoro

        /// Conflitto non mostrato nel riepilogo: ci si ferma prima di scrivere qualsiasi cosa.
        func unexpected(_ p: Place) -> Error {
            ADBError.failed(L("«\(RemotePath.name(p.path))» c'è già nella destinazione e non era nel riepilogo: non ho copiato nulla. Ricontrolla e riprova."))
        }
        /// Si può sostituire il file che c'è? Con un riepilogo approvato, solo quelli elencati.
        func mayReplace(_ p: Place) throws -> Bool {
            guard policy == .replace else { return false }
            guard let approved else { return true }
            if approved.contains(key(p)) { return true }
            throw unexpected(p)
        }
        /// Non si può scrivere lì (cartella contro file, o un altro file di questo lavoro): mai in silenzio nello Smistamento.
        func skip(_ p: Place) throws {
            if approved != nil { throw unexpected(p) }
            skipped += 1
        }

        switch kind {
        case .apkInstall:
            return Plan(steps: [], skipped: 0)      // eseguita da ApkManager, mai pianificata qui
        case .thorConvert:
            guard case .device(let serial) = destination.source else { return Plan(steps: [], skipped: 0) }
            return Plan(steps: sources.filter { !$0.isDirectory }.map {
                TransferStep(action: .thorConvert(serial: serial, input: $0.path, inputSize: $0.size,
                                                  destDir: destination.path, deleteOriginal: deleteOriginals))
            }, skipped: 0)

        case .deviceCopy, .deviceMove:
            guard case .device(let serial) = destination.source else { return Plan(steps: [], skipped: 0) }
            let c = ADBClient(serial: serial)
            // Cartella su cartella = si uniscono (si scende nel contenuto), file su file = sostituito solo con «Sostituisci»,
            // cartella contro file (o il contrario) = saltato, mai sostituito.
            func add(_ item: FileItem, into dir: String) throws {
                let here = Place(source: destination.source, path: dir)
                var target = RemotePath.join(dir, item.name)
                var replaces = false
                if alreadyIn(here, item) {
                    // già lì: spostarlo non cambia nulla, MAI trattarlo come un conflitto con sé stesso
                    guard kind == .deviceCopy else { skipped += 1; return }
                    target = RemotePath.join(dir, try FileOps.freeName(for: item.name, in: here))
                } else if contains(item, here) {
                    throw ADBError.failed(L("Non puoi copiare una cartella dentro sé stessa."))
                } else if let existing = try c.stat(target) {
                    let there = Place(source: destination.source, path: target)
                    if item.isDirectory && existing.isDirectory {
                        for child in try FileOps.list(item.place) where !child.isHidden { try add(child, into: target) }
                        return
                    }
                    if item.isDirectory || existing.isDirectory { try skip(there); return }
                    guard try mayReplace(there) else { skipped += 1; return }
                    replaces = true
                }
                let there = Place(source: destination.source, path: target)
                guard planned.insert(key(there)).inserted else { try skip(there); return }
                let size = item.isDirectory ? (try? FileOps.folderSize(item)) ?? 0 : item.size
                var step = TransferStep(action: kind == .deviceCopy
                    ? .remoteCopy(serial: serial, from: item.path, to: target, size: size)
                    : .remoteMove(serial: serial, from: item.path, to: target))
                step.replaces = replaces
                step.skipIfExists = policy == .skip
                steps.append(step)
            }
            for item in sources { try add(item, into: destination.path) }
            return Plan(steps: steps, skipped: skipped)

        case .upload, .download, .localCopy:
            // Elenco esistente nella destinazione, per i conflitti (una sola lettura per cartella). Un elenco che non si
            // legge ferma tutto: non vale come «cartella vuota».
            var existingCache: [String: [String: FileItem]] = [:]
            var created: Set<String> = []       // cartelle che nascono con questo lavoro: vuote di sicuro
            func existing(_ dir: String) throws -> [String: FileItem] {
                let place = Place(source: destination.source, path: dir)
                if let c = existingCache[key(place)] { return c }
                var items: [FileItem] = []
                if !created.contains(key(place)), try place.source.isDevice || FileOps.exists(place) {
                    items = try FileOps.list(place)
                }
                let m = Dictionary(items.map { (NameKey.fold($0.name), $0) }, uniquingKeysWith: { a, _ in a })
                existingCache[key(place)] = m
                return m
            }

            func addFile(_ src: FileItem, destDir: String) throws {
                let name = renameMap[src.path] ?? src.name
                let to = Place(source: destination.source, path: RemotePath.join(destDir, name))
                if samePlace(src.place, to) { skipped += 1; return }
                var step = TransferStep(action: .copyFile(from: src.place, to: to, size: src.size))
                if let e = try existing(destDir)[NameKey.fold(name)] {
                    if e.isDirectory { try skip(to); return }      // mai sostituire una cartella con un file
                    guard try mayReplace(to) else { skipped += 1; return }
                    step.replaces = true
                }
                guard planned.insert(key(to)).inserted else { try skip(to); return }
                step.skipIfExists = policy == .skip
                steps.append(step)
            }

            func addDir(_ src: FileItem, destDir: String) throws {
                let target = Place(source: destination.source, path: RemotePath.join(destDir, src.name))
                if contains(src, target) { throw ADBError.failed(L("Non puoi copiare una cartella dentro sé stessa.")) }
                if let e = try existing(destDir)[NameKey.fold(src.name)] {
                    if !e.isDirectory { try skip(target); return }
                } else if created.insert(key(target)).inserted {
                    steps.append(TransferStep(action: .makeDirectory(target)))
                }
                for child in try FileOps.list(src.place) where !child.isHidden {
                    if child.isDirectory { try addDir(child, destDir: target.path) }
                    else { try addFile(child, destDir: target.path) }
                }
            }

            for item in sources {
                if item.isDirectory { try addDir(item, destDir: destination.path) }
                else { try addFile(item, destDir: destination.path) }
            }
            return Plan(steps: steps, skipped: skipped)
        }
    }
}

// MARK: - Verifica di integrità

/// Dopo ogni file copiato: la dimensione deve coincidere; con "Verifica impronta" anche lo SHA-1.
enum Integrity {
    static let hashKey = "transferVerifyHash"
    static var hashEnabled: Bool { UserDefaults.standard.bool(forKey: hashKey) }

    static func size(of p: Place) throws -> Int64? {
        switch p.source {
        case .device(let s): return try ADBClient(serial: s).stat(p.path)?.size
        case .local:
            return (try? FileManager.default.attributesOfItem(atPath: p.path)[.size] as? NSNumber)?.int64Value
        }
    }

    static func verify(from: Place, to: Place, size: Int64) throws {
        let name = RemotePath.name(from.path)
        guard let got = try Integrity.size(of: to) else {
            throw ADBError.failed(L("«\(name)» non risulta nella destinazione dopo la copia. Riprova il trasferimento."))
        }
        guard got == size else {
            throw ADBError.failed(L("«\(name)» è arrivato incompleto (\(got) byte invece di \(size)). Riprova il trasferimento."))
        }
        guard hashEnabled else { return }
        func item(_ p: Place) -> FileItem {
            FileItem(source: p.source, name: RemotePath.name(p.path), path: p.path, isDirectory: false, size: size, modified: Date())
        }
        let a = try FileOps.sha1(item(from)), b = try FileOps.sha1(item(to))
        guard !a.isEmpty, a == b else {
            throw ADBError.failed(L("«\(name)» è arrivato diverso dall'originale (impronta SHA-1 diversa). Riprova il trasferimento."))
        }
    }
}

// MARK: - Esecuzione di un passo

enum TransferExecutor {
    /// - Returns: false se non si è scritto nulla perché nel frattempo lì è comparso qualcosa (`skipIfExists`).
    static func execute(_ step: TransferStep, box: TransferProgressBox) throws -> Bool {
        do { try write(step, box: box); return true }
        catch let e as ADBError {
            if case .remote(_, 17) = e, step.skipIfExists { return false }
            if case .remote(let p, 17) = e {
                throw ADBError.failed(L("«\(RemotePath.name(p))» è comparso nella destinazione nel frattempo: non l'ho sostituito. Ricontrolla e riprova."))
            }
            throw e
        }
    }

    private static func write(_ step: TransferStep, box: TransferProgressBox) throws {
        let existing: OnExisting = step.replaces ? .replace : .fail
        switch step.action {
        case .makeDirectory(let p):
            box.startFile(RemotePath.name(p.path), size: 0)
            switch p.source {
            case .device(let s): try ADBClient(serial: s).makeDirectory(p.path)
            case .local:
                do { try FileManager.default.createDirectory(atPath: p.path, withIntermediateDirectories: true) }
                catch { throw ADBError.localFile(error.localizedDescription) }
            }

        case .copyFile(let from, let to, let size):
            box.startFile(RemotePath.name(from.path), size: size)
            switch (from.source, to.source) {
            case (.local, .device(let s)):
                try ADBClient(serial: s).push(URL(fileURLWithPath: from.path), to: to.path, existing: existing, progress: box.callback())
            case (.device(let s), .local):
                try writeLocal(to, size: size, existing: existing) { tmp in
                    try ADBClient(serial: s).pull(from.path, to: tmp, progress: box.callback())
                }
            case (.local, .local):
                try writeLocal(to, size: size, existing: existing) { tmp in
                    do { try FileManager.default.copyItem(atPath: from.path, toPath: tmp.path) }
                    catch { throw ADBError.localFile(error.localizedDescription) }
                }
                box.add(size)
            case (.device, .device):
                throw ADBError.failed(L("Trasferimento tra due dispositivi non supportato."))
            }
            try Integrity.verify(from: from, to: to, size: size)

        case .remoteCopy(let serial, let from, let to, let size):
            box.startFile(RemotePath.name(from), size: size)
            try ADBClient(serial: serial).copy(from, to: to, existing: existing)
            box.add(size)

        case .remoteMove(let serial, let from, let to):
            box.startFile(RemotePath.name(from), size: 0)
            try ADBClient(serial: serial).move(from, to: to, existing: existing)
            GameCollections.noteMove(from: from, to: to)

        case .thorConvert(let serial, let input, let inputSize, let destDir, let deleteOriginal):
            box.startFile(RemotePath.name(input), size: step.size)
            try ThorConverter.convertNSZ(ADBClient(serial: serial), input: input, inputSize: inputSize,
                                         destDir: destDir, deleteOriginal: deleteOriginal, progress: box.callback())
        }
    }

    /// Verso il Mac, stessa regola: temporaneo accanto, dimensione giusta, poi lo scambio (il vecchio va nel Cestino).
    private static func writeLocal(_ to: Place, size: Int64, existing: OnExisting, fill: (URL) throws -> Void) throws {
        let fm = FileManager.default, dest = URL(fileURLWithPath: to.path)
        if existing == .fail, fm.fileExists(atPath: dest.path) { throw ADBError.remote(path: to.path, errno: 17) }
        let tmp = dest.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString.prefix(8) + ADBClient.temporarySuffix)
        defer { try? fm.removeItem(at: tmp) }
        try fill(tmp)
        guard try Integrity.size(of: Place(source: .local, path: tmp.path)) == size else {
            throw ADBError.failed(L("«\(dest.lastPathComponent)» è arrivato incompleto: niente è stato sostituito."))
        }
        do {
            if fm.fileExists(atPath: dest.path) {
                guard existing == .replace else { throw ADBError.remote(path: to.path, errno: 17) }
                try fm.trashItem(at: dest, resultingItemURL: nil)
            }
            try fm.moveItem(at: tmp, to: dest)
        } catch let e as ADBError { throw e }
        catch { throw ADBError.localFile(error.localizedDescription) }
    }
}
