import Foundation
import CryptoKit

/// Spostamento dello storico dei salvataggi in un'altra cartella (anche su un disco esterno) senza perdere nulla.
/// - stesso volume: un solo `rename` della cartella (atomico, i collegamenti fisici restano tali);
/// - altro volume: copia in una cartella nascosta `.<nome>.partial` accanto alla destinazione, copia dalla più vecchia
///   alla più recente seguendo i `manifest.json`: un file che nella vecchia cartella era un collegamento fisico al file
///   della copia precedente torna collegamento anche nella nuova (niente spazio in più); ogni file copiato è controllato
///   (dimensione + SHA‑1 del manifest). Solo a verifica completata la cartella nuova prende il suo nome e la vecchia
///   si toglie. Qualsiasi errore = cartella parziale tolta, la vecchia resta com'era (rollback).
public enum SaveBackupMigration {
    public enum MigrationError: LocalizedError, Equatable {
        case sameFolder, nested, destinationNotEmpty(String), damaged(String)
        public var errorDescription: String? {
            switch self {
            case .sameFolder: return L("È già questa la cartella dello storico.")
            case .nested: return L("La nuova cartella non può stare dentro lo storico attuale (né viceversa).")
            case .destinationNotEmpty(let p): return L("Nella cartella scelta c'è già «\(p)» con altri file: scegline un'altra.")
            case .damaged(let f): return L("Copia non riuscita (\(f)): lo storico resta nella cartella di prima.")
            }
        }
    }

    public enum Mode: Equatable, Sendable { case moved, copied }

    public struct Result: Equatable, Sendable {
        public let mode: Mode
        public let snapshots: Int
        public let files: Int
        /// File ricreati come collegamenti fisici (solo `copied`).
        public let links: Int
    }

    /// Operazioni sul disco sostituibili nei test (per provare il rollback a metà copia).
    public struct FileOps: Sendable {
        public var copy: @Sendable (URL, URL) throws -> Void
        public var link: @Sendable (URL, URL) throws -> Void
        public init(copy: @escaping @Sendable (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) },
                    link: @escaping @Sendable (URL, URL) throws -> Void = { try FileManager.default.linkItem(at: $0, to: $1) }) {
            self.copy = copy; self.link = link
        }
    }

    /// true se lo storico c'è e contiene almeno una copia (o un file qualsiasi).
    public static func hasContent(_ root: URL) -> Bool {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return items.contains { $0 != ".DS_Store" }
    }

    static func volumeID(_ u: URL) -> NSObject? {
        var probe = u
        while !FileManager.default.fileExists(atPath: probe.path), probe.pathComponents.count > 1 { probe.deleteLastPathComponent() }
        return (try? probe.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
    }

    public static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        guard let x = volumeID(a), let y = volumeID(b) else { return false }
        return x.isEqual(y)
    }

    static func inode(_ u: URL) -> UInt64? {
        (try? FileManager.default.attributesOfItem(atPath: u.path)[.systemFileNumber] as? NSNumber)?.uint64Value
    }

    static func sha1(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = Insecure.SHA1()
        while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Sposta lo storico da `source` a `destination` (la cartella finale, che non deve esistere o deve essere vuota).
    /// `forceCopy` = comportamento da «altro volume» anche sullo stesso disco (per i test).
    @discardableResult
    public static func migrate(from source: URL, to destination: URL, forceCopy: Bool = false, ops: FileOps = FileOps(),
                               progress: (@Sendable (Double, String) -> Void)? = nil) throws -> Result {
        let fm = FileManager.default
        let src = source.standardizedFileURL.resolvingSymlinksInPath()
        let dst = destination.standardizedFileURL.resolvingSymlinksInPath()
        guard src.path != dst.path else { throw MigrationError.sameFolder }
        guard !dst.path.hasPrefix(src.path + "/"), !src.path.hasPrefix(dst.path + "/") else { throw MigrationError.nested }
        if fm.fileExists(atPath: dst.path) {
            guard !hasContent(dst) else { throw MigrationError.destinationNotEmpty(dst.lastPathComponent) }
        }
        let store = SaveBackupStore(root: src)
        let snaps = store.list()

        // nulla da spostare: basta la cartella nuova
        guard fm.fileExists(atPath: src.path) else {
            try fm.createDirectory(at: dst, withIntermediateDirectories: true)
            return Result(mode: .moved, snapshots: 0, files: 0, links: 0)
        }

        if !forceCopy && sameVolume(src, dst.deletingLastPathComponent()) {
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }      // vuota (controllato sopra)
            try fm.moveItem(at: src, to: dst)
            return Result(mode: .moved, snapshots: snaps.count, files: snaps.reduce(0) { $0 + $1.entries.count }, links: 0)
        }

        let parent = dst.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true)
        let partial = parent.appendingPathComponent("." + dst.lastPathComponent + ".partial", isDirectory: true)
        try? fm.removeItem(at: partial)
        try fm.createDirectory(at: partial, withIntermediateDirectories: true)
        var files = 0, links = 0
        do {
            let total = max(1, snaps.reduce(0) { $0 + $1.entries.count })
            var done = 0
            // dalla più vecchia: ogni copia può collegarsi alla precedente già copiata
            let ordered = snaps.sorted { $0.date < $1.date }
            var previous: BackupSnapshot?
            for snap in ordered {
                let oldDir = src.appendingPathComponent(snap.id, isDirectory: true)
                let newDir = partial.appendingPathComponent(snap.id, isDirectory: true)
                try fm.createDirectory(at: newDir, withIntermediateDirectories: true)
                var prevByLocal: [String: BackupSnapshot.Entry] = [:]
                for e in previous?.entries ?? [] { prevByLocal[e.local] = e }
                for e in snap.entries {
                    progress?(Double(done) / Double(total), (e.remote as NSString).lastPathComponent)
                    let from = oldDir.appendingPathComponent(e.local)
                    let to = newDir.appendingPathComponent(e.local)
                    try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                    var linked = false
                    if let prev = previous, let pe = prevByLocal[e.local], pe.sha1 == e.sha1 {
                        let oldPrev = src.appendingPathComponent(prev.id).appendingPathComponent(pe.local)
                        if let a = inode(from), a == inode(oldPrev) {
                            let newPrev = partial.appendingPathComponent(prev.id).appendingPathComponent(pe.local)
                            if (try? ops.link(newPrev, to)) != nil { linked = true; links += 1 }
                        }
                    }
                    if !linked {
                        try ops.copy(from, to)
                        let size = (try fm.attributesOfItem(atPath: to.path)[.size] as? NSNumber)?.int64Value
                        guard size == e.size, try sha1(to) == e.sha1 else { throw MigrationError.damaged((e.remote as NSString).lastPathComponent) }
                    }
                    files += 1; done += 1
                }
                // il manifest per ultimo: senza, la copia non conta (come per le copie interrotte)
                try ops.copy(oldDir.appendingPathComponent(SaveBackupStore.manifestName), newDir.appendingPathComponent(SaveBackupStore.manifestName))
                previous = snap
            }
            // controllo finale: le stesse copie, file per file
            let check = SaveBackupStore(root: partial).list()
            guard check.map(\.id).sorted() == snaps.map(\.id).sorted() else { throw MigrationError.damaged("manifest.json") }
            if fm.fileExists(atPath: dst.path) { try fm.removeItem(at: dst) }
            try fm.moveItem(at: partial, to: dst)
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
        progress?(1, "")
        // solo ora, con la nuova verificata al suo posto, si toglie la vecchia
        try? fm.removeItem(at: src)
        return Result(mode: .copied, snapshots: snaps.count, files: files, links: links)
    }
}
