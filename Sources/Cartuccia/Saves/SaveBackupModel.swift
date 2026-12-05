import SwiftUI
import AppKit
import ADBKit
import CartucciaCore

/// Storico dei salvataggi e delle impostazioni degli emulatori, sul Mac (`Application Support/Cartuccia/Storico salvataggi`:
/// mai Documenti, che all'avvio farebbe comparire la richiesta di permesso di macOS).
/// Copia automatica una volta al giorno al collegamento del Thor (si può spegnere); ripristino solo dopo conferma.
@MainActor
final class SaveBackupModel: ObservableObject {
    static let shared = SaveBackupModel()
    static let settingsKey = "saveBackupSettings"

    enum Phase: Equatable { case idle, backingUp, restoring, migrating }

    @Published private(set) var snapshots: [BackupSnapshot] = []
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: Double = 0
    @Published private(set) var currentFile = ""
    @Published var message: String?
    /// Ultimo ripristino: si può annullare finché c'è la sua copia di sicurezza.
    @Published private(set) var lastRestore: (snapshot: String, undo: BackupSnapshot)?
    @Published var settings: BackupSettings { didSet { saveSettings() } }

    /// Lo storico sta nella cartella dei backup scelta nella scheda Backup (`BackupFolders`), anche su disco esterno.
    static var configuredRoot: URL { BackupFolders.location(.history) }

    @Published private(set) var store = SaveBackupStore(root: SaveBackupModel.configuredRoot)
    /// Cartella scelta su un disco che ora non c'è (es. SSD scollegato): niente copie finché non torna.
    var folderMissing: Bool {
        !FileManager.default.fileExists(atPath: store.root.deletingLastPathComponent().path)
    }

    private init() {
        if let d = UserDefaults.standard.data(forKey: Self.settingsKey), let s = try? JSONDecoder().decode(BackupSettings.self, from: d) {
            settings = s
        } else {
            settings = BackupSettings()
        }
        reload()
    }

    private func saveSettings() {
        if let d = try? JSONEncoder().encode(settings) { UserDefaults.standard.set(d, forKey: Self.settingsKey) }
    }

    func reload() {
        let store = self.store
        Task.detached(priority: .utility) {
            let list = store.list()
            await MainActor.run { self.snapshots = list }
        }
    }

    var busy: Bool { phase != .idle }
    var totalSize: Int64 { snapshots.reduce(0) { $0 + $1.totalSize } }

    func sources(romRoot: String?) -> [BackupSource] { SaveBackupCatalog.sources(romRoot: romRoot ?? "/sdcard/ROMs") }

    static func sourceName(_ id: String) -> String {
        SaveBackupCatalog.sources().first { $0.id == id }?.name ?? id
    }

    static func triggerLabel(_ t: BackupSnapshot.Trigger) -> String {
        switch t {
        case .manual: return L("A mano")
        case .automatic: return L("Automatica")
        case .beforeRestore: return L("Prima del ripristino")
        }
    }

    // MARK: copie

    /// Al collegamento: una volta al giorno, se acceso. In silenzio (si vede solo nello storico).
    func autoBackupIfDue(serial: String, romRoot: String?) async {
        guard settings.automaticIsDue(), !busy else { return }
        if await backup(serial: serial, romRoot: romRoot, trigger: .automatic) {
            settings.lastAutomatic = Date()
        }
    }

    @discardableResult
    func backup(serial: String, romRoot: String?, trigger: BackupSnapshot.Trigger = .manual) async -> Bool {
        guard !busy else { return false }
        guard !folderMissing else {
            message = L("La cartella dello storico non è raggiungibile (disco scollegato?): \(store.root.deletingLastPathComponent().path)")
            return false
        }
        phase = .backingUp; progress = 0; currentFile = ""; message = nil
        defer { phase = .idle; reload() }
        let store = self.store, sources = sources(romRoot: romRoot), keep = settings.keep
        do {
            let snap = try await Task.detached(priority: .utility) {
                let s = try await store.create(io: ADBBackupIO(serial: serial), sources: sources, trigger: trigger) { p, f in
                    Task { @MainActor in SaveBackupModel.shared.progress = p; SaveBackupModel.shared.currentFile = f }
                }
                store.prune(keep: keep)
                return s
            }.value
            message = L("Copia fatta: \(snap.entries.count) file di \(snap.sources.count) emulatori.")
            DiagnosticLog.shared.info("backup", "\(trigger.rawValue) backup: \(snap.entries.count) files")
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            DiagnosticLog.shared.warning("backup", "backup failed: \(error)")
            return false
        }
    }

    func setPinned(_ s: BackupSnapshot, _ on: Bool) {
        try? store.setPinned(s.id, on)
        reload()
    }

    /// Nel Cestino del Mac (recuperabile), anche se fissata: è una scelta esplicita.
    func trash(_ s: BackupSnapshot) {
        try? FileManager.default.trashItem(at: store.folder(s), resultingItemURL: nil)
        if lastRestore?.undo.id == s.id { lastRestore = nil }
        reload()
    }

    // MARK: cartella dello storico

    /// La cartella dei backup è cambiata (scheda Backup): lo storico si rilegge dal posto nuovo.
    func rootChanged() {
        store = SaveBackupStore(root: Self.configuredRoot)
        lastRestore = nil
        reload()
    }

    func reveal(_ s: BackupSnapshot? = nil) {
        let u = s.map(store.folder) ?? store.root
        try? FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([u])
    }

    // MARK: ripristino

    func plan(_ s: BackupSnapshot, _ scope: RestoreScope) -> [BackupSnapshot.Entry] { store.plan(s, scope: scope) }

    @discardableResult
    func restore(_ s: BackupSnapshot, scope: RestoreScope, serial: String, romRoot: String?) async -> Bool {
        guard !busy else { return false }
        phase = .restoring; progress = 0; currentFile = ""; message = nil
        defer { phase = .idle; reload() }
        let store = self.store, sources = sources(romRoot: romRoot)
        do {
            let r = try await Task.detached(priority: .userInitiated) {
                try await store.restore(s, scope: scope, io: ADBBackupIO(serial: serial), sources: sources) { p, f in
                    Task { @MainActor in SaveBackupModel.shared.progress = p; SaveBackupModel.shared.currentFile = f }
                }
            }.value
            if let u = r.undo { lastRestore = (s.id, u) } else { lastRestore = nil }
            message = L("Ripristinati \(r.restored) file sul Thor.")
            SplashSound.play("confirm", volume: 0.5, setting: "toolSounds")
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return false
        }
    }

    /// Rimette i file com'erano prima dell'ultimo ripristino (dalla copia di sicurezza).
    func undoLastRestore(serial: String, romRoot: String?) async {
        guard let u = lastRestore?.undo else { return }
        lastRestore = nil
        if await restore(u, scope: .all, serial: serial, romRoot: romRoot) {
            message = L("Ripristino annullato: i file sono tornati com'erano.")
        }
        lastRestore = nil
    }
}
