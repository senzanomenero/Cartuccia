import Foundation
import CryptoKit

/// Cartella unica dei dati di Cartuccia sul Mac (scheda «Backup»): storico dei salvataggi, backup dei salvataggi,
/// file spostati dal Thor, copie degli APK e, a scelta, la cache. Senza una cartella scelta ogni parte sta nel suo
/// posto predefinito (Libreria e Documenti), come sempre.
public enum BackupFolders {
    public enum Part: String, CaseIterable, Sendable, Identifiable {
        case history, saves, moved, apk, cache
        public var id: String { rawValue }
        /// Nome della sottocartella dentro la cartella scelta (uguale a quello predefinito).
        public var folderName: String {
            switch self {
            case .history: return "Storico salvataggi"
            case .saves: return "Backup salvataggi"
            case .moved: return "Spostati dal Thor"
            case .apk: return "Backup APK"
            case .cache: return "Cache"
            }
        }
    }

    /// Cartella scelta (percorso). Senza: posti predefiniti.
    public static let rootKey = "backupRoot"
    /// true = anche la cache sta nella cartella scelta.
    public static let cacheKey = "backupRootCache"
    /// Preferenza di prima: solo lo storico in `<cartella>/Storico salvataggi`.
    public static let legacyHistoryKey = "saveBackupFolder"

    /// Basi dei posti predefiniti (sostituibili nei test: mai i dati dell'utente).
    public struct Bases: Sendable {
        public var support: URL, documents: URL, caches: URL
        public init(support: URL, documents: URL, caches: URL) { self.support = support; self.documents = documents; self.caches = caches }
        public static var system: Bases {
            let fm = FileManager.default
            return Bases(support: AppFolders.supportBase.appendingPathComponent(AppFolders.name, isDirectory: true),
                         documents: AppFolders.documents,
                         caches: fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                            .appendingPathComponent("com.senzanomenero.cartuccia", isDirectory: true))
        }
    }
    nonisolated(unsafe) public static var testBases: Bases?
    nonisolated(unsafe) public static var defaults: UserDefaults = .standard
    static var bases: Bases { testBases ?? .system }

    public static func defaultLocation(_ p: Part) -> URL {
        let b = bases
        switch p {
        case .history: return b.support.appendingPathComponent(p.folderName, isDirectory: true)
        case .saves, .moved: return b.documents.appendingPathComponent(p.folderName, isDirectory: true)
        case .apk: return b.support.appendingPathComponent(p.folderName, isDirectory: true)
        case .cache: return b.caches
        }
    }

    public static var root: URL? {
        guard let p = defaults.string(forKey: rootKey), !p.isEmpty else { return nil }
        return URL(fileURLWithPath: p, isDirectory: true)
    }
    public static var cacheInRoot: Bool { root != nil && defaults.bool(forKey: cacheKey) }

    /// Dove sta ADESSO una parte.
    public static func location(_ p: Part) -> URL {
        if let r = root {
            if p != .cache || cacheInRoot { return r.appendingPathComponent(p.folderName, isDirectory: true) }
        } else if p == .history, let legacy = defaults.string(forKey: legacyHistoryKey), !legacy.isEmpty {
            return URL(fileURLWithPath: legacy, isDirectory: true).appendingPathComponent(p.folderName, isDirectory: true)
        }
        return defaultLocation(p)
    }

    /// Cache di Cartuccia (copertine, miniature, indice LaunchBox, download…).
    public static var cache: URL { location(.cache) }

    // MARK: disco interno o esterno

    public enum VolumeKind: Equatable, Sendable { case internalDisk, external }

    /// Disco del Mac solo se è interno, locale e non rimovibile; tutto il resto (USB, Thunderbolt, rete) è esterno.
    public static func classify(isInternal: Bool?, isRemovable: Bool?, isLocal: Bool?) -> VolumeKind {
        if isLocal == false || isRemovable == true { return .external }
        return isInternal == true ? .internalDisk : .external
    }

    public static func volumeKind(_ url: URL) -> VolumeKind {
        var probe = url
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 { probe.deleteLastPathComponent() }
        let v = try? probe.resourceValues(forKeys: [.volumeIsInternalKey, .volumeIsRemovableKey, .volumeIsLocalKey])
        return classify(isInternal: v?.volumeIsInternal, isRemovable: v?.volumeIsRemovable, isLocal: v?.volumeIsLocal)
    }

    // MARK: spostamento

    public struct Move: Equatable, Sendable {
        public let part: Part
        public let from: URL
        public let to: URL
        public init(part: Part, from: URL, to: URL) { self.part = part; self.from = from; self.to = to }
    }

    /// Cosa si sposta per usare `newRoot` (nil = posti predefiniti). Senza `includeCache` la cache va (o resta) sul Mac.
    public static func plan(newRoot: URL?, includeCache: Bool) -> [Move] {
        Part.allCases.compactMap { p in
            let to: URL
            if let r = newRoot, p != .cache || includeCache { to = r.appendingPathComponent(p.folderName, isDirectory: true) }
            else { to = defaultLocation(p) }
            let from = location(p)
            return same(from, to) ? nil : Move(part: p, from: from, to: to)
        }
    }

    /// Dopo uno spostamento riuscito: le preferenze puntano ai posti nuovi.
    public static func commit(newRoot: URL?, includeCache: Bool) {
        if let r = newRoot {
            defaults.set(r.path, forKey: rootKey)
            defaults.set(includeCache, forKey: cacheKey)
        } else {
            defaults.removeObject(forKey: rootKey)
            defaults.removeObject(forKey: cacheKey)
        }
        defaults.removeObject(forKey: legacyHistoryKey)
    }

    public enum Mode: Equatable, Sendable { case moved, copied, empty }

    public enum MoveError: LocalizedError, Equatable {
        case nested(String), destinationNotEmpty(String), damaged(String)
        public var errorDescription: String? {
            switch self {
            case .nested(let p): return L("«\(p)» non può stare dentro la cartella di prima (né viceversa).")
            case .destinationNotEmpty(let p): return L("Nella cartella scelta c'è già «\(p)» con altri file: scegline un'altra.")
            case .damaged(let f): return L("Copia non riuscita (\(f)): tutto resta nella cartella di prima.")
            }
        }
    }

    /// Sposta tutte le parti. Stesso disco = `rename` (atomico); altro disco = copia verificata (dimensione + SHA‑1,
    /// collegamenti fisici ricostruiti) in una cartella nascosta che prende il suo nome solo alla fine. Lo storico
    /// passa da `SaveBackupMigration` (collegamenti dai manifest). Qualunque errore = tutto torna com'era; le
    /// cartelle di prima si tolgono solo quando TUTTE le parti sono arrivate. La cache tollera i file che spariscono
    /// durante la copia (si rifà da sola).
    @discardableResult
    public static func migrate(_ moves: [Move], forceCopy: Bool = false, ops: SaveBackupMigration.FileOps = .init(),
                               progress: (@Sendable (Part, Double, String) -> Void)? = nil) throws -> [Part: Mode] {
        let fm = FileManager.default
        // controlli prima di toccare qualsiasi cosa
        for m in moves {
            let a = canonical(m.from), b = canonical(m.to)
            if b.hasPrefix(a + "/") || a.hasPrefix(b + "/") { throw MoveError.nested(m.part.folderName) }
            if fm.fileExists(atPath: m.to.path), SaveBackupMigration.hasContent(m.to) {
                throw MoveError.destinationNotEmpty(m.to.lastPathComponent)
            }
        }
        var result: [Part: Mode] = [:]
        var renamed: [Move] = [], copied: [Move] = []
        func rollback() {
            for m in renamed.reversed() { try? fm.moveItem(at: m.to, to: m.from) }
            for m in copied { try? fm.removeItem(at: m.to) }
        }
        do {
            for m in moves where m.part != .history {
                progress?(m.part, 0, "")
                guard fm.fileExists(atPath: m.from.path) else { result[m.part] = .empty; continue }
                try fm.createDirectory(at: m.to.deletingLastPathComponent(), withIntermediateDirectories: true)
                if !forceCopy && SaveBackupMigration.sameVolume(m.from, m.to.deletingLastPathComponent()) {
                    if fm.fileExists(atPath: m.to.path) { try fm.removeItem(at: m.to) }      // vuota (controllato sopra)
                    try fm.moveItem(at: m.from, to: m.to)
                    renamed.append(m); result[m.part] = .moved
                } else {
                    try copyTree(m, tolerant: m.part == .cache, ops: ops) { p, f in progress?(m.part, p, f) }
                    copied.append(m); result[m.part] = .copied
                }
            }
            if let h = moves.first(where: { $0.part == .history }) {
                progress?(.history, 0, "")
                let r = try SaveBackupMigration.migrate(from: h.from, to: h.to, forceCopy: forceCopy, ops: ops) { p, f in
                    progress?(.history, p, f)
                }
                result[.history] = r.snapshots == 0 && r.files == 0 ? .empty : (r.mode == .moved ? .moved : .copied)
            }
        } catch {
            rollback()
            throw error
        }
        for m in copied { try? fm.removeItem(at: m.from) }
        return result
    }

    /// Copia una cartella in `.<nome>.partial` accanto alla destinazione, file per file con verifica, poi la rinomina.
    static func copyTree(_ m: Move, tolerant: Bool, ops: SaveBackupMigration.FileOps,
                         progress: (Double, String) -> Void) throws {
        let fm = FileManager.default
        let partial = m.to.deletingLastPathComponent().appendingPathComponent("." + m.to.lastPathComponent + ".partial", isDirectory: true)
        try? fm.removeItem(at: partial)
        try fm.createDirectory(at: partial, withIntermediateDirectories: true)
        do {
            let src = m.from.standardizedFileURL
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]
            // percorsi relativi: l'elenco non segue i collegamenti simbolici
            let all = (fm.enumerator(atPath: src.path)?.allObjects as? [String]) ?? []
            var byInode: [UInt64: URL] = [:]
            for (i, rel) in all.enumerated() {
                guard !rel.isEmpty else { continue }
                let u = src.appendingPathComponent(rel)
                let to = partial.appendingPathComponent(rel)
                progress(Double(i) / Double(max(1, all.count)), u.lastPathComponent)
                let v = try? u.resourceValues(forKeys: keys)
                if v?.isSymbolicLink == true {
                    if let dest = try? fm.destinationOfSymbolicLink(atPath: u.path) {
                        try fm.createSymbolicLink(atPath: to.path, withDestinationPath: dest)
                    }
                } else if v?.isDirectory == true {
                    try fm.createDirectory(at: to, withIntermediateDirectories: true)
                } else if v?.isRegularFile == true || v == nil {
                    do {
                        try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                        // collegamento fisico: si ricrea verso la copia già fatta (niente spazio in più)
                        if let n = SaveBackupMigration.inode(u), let first = byInode[n], (try? ops.link(first, to)) != nil { continue }
                        try ops.copy(u, to)
                        let a = (try fm.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.int64Value
                        let b = (try fm.attributesOfItem(atPath: to.path)[.size] as? NSNumber)?.int64Value
                        guard a == b, try SaveBackupMigration.sha1(u) == SaveBackupMigration.sha1(to) else {
                            throw MoveError.damaged(u.lastPathComponent)
                        }
                        if let n = SaveBackupMigration.inode(u) { byInode[n] = to }
                    } catch {
                        if tolerant { try? fm.removeItem(at: to); continue }
                        throw (error as? MoveError) ?? MoveError.damaged(u.lastPathComponent)
                    }
                }
            }
            if fm.fileExists(atPath: m.to.path) { try fm.removeItem(at: m.to) }
            try fm.moveItem(at: partial, to: m.to)
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
    }

    static func canonical(_ u: URL) -> String { u.standardizedFileURL.resolvingSymlinksInPath().path }
    static func same(_ a: URL, _ b: URL) -> Bool { canonical(a) == canonical(b) }
}
