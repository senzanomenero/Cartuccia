import Foundation
import ADBKit

/// ⌘Z dopo una copia dal Mac al Thor: si tolgono SOLO i file creati da quella copia e ancora identici all'originale, che
/// deve essere sul Mac. Android non ha il Cestino: nel dubbio il file resta.
public struct CopyUndo {
    public struct Item: Equatable, Sendable {
        public var local: String, remote: String, size: Int64
        public init(local: String, remote: String, size: Int64) { self.local = local; self.remote = remote; self.size = size }
    }
    /// Operazioni sul Thor (sostituite nei test).
    public struct Device {
        public var size: (String) throws -> Int64?
        public var sha1: ([String]) throws -> [String: String]
        public var removeFile: (String) throws -> Void
        public var removeEmptyFolder: (String) throws -> Void
        public init(size: @escaping (String) throws -> Int64?, sha1: @escaping ([String]) throws -> [String: String],
                    removeFile: @escaping (String) throws -> Void, removeEmptyFolder: @escaping (String) throws -> Void) {
            self.size = size; self.sha1 = sha1; self.removeFile = removeFile; self.removeEmptyFolder = removeEmptyFolder
        }
        public init(_ c: ADBClient) {
            let d = FolderMove.Device(c)
            size = { p in
                guard let e = try c.stat(p), e.kind == .file else { return nil }
                return e.size
            }
            sha1 = d.sha1
            removeFile = { try d.removeFiles([$0]) }
            removeEmptyFolder = { try d.removeEmptyFolders([$0]) }
        }
    }

    /// - Parameter folders: cartelle create dalla copia; si tolgono solo se restano vuote.
    /// - Returns: i file tolti e quelli lasciati (cambiati, senza originale o non verificabili).
    public static func run(_ d: Device, items: [Item], folders: [String]) throws -> (removed: [Item], kept: [Item]) {
        var removed: [Item] = [], kept: [Item] = []
        for it in items {
            // un file per volta: si verifica e si toglie subito, senza tempo in mezzo
            guard let there = try d.size(it.remote) else { continue }      // già tolto: niente da fare
            let u = URL(fileURLWithPath: it.local)
            let local = try? FileManager.default.attributesOfItem(atPath: it.local)
            guard !ADBClient.isProtected(it.remote),
                  local?[.type] as? FileAttributeType == .typeRegular, (local?[.size] as? NSNumber)?.int64Value == it.size,
                  there == it.size,
                  let h = try d.sha1([it.remote])[it.remote], h.count == 40, (try? FolderMove.sha1(u)) == h
            else { kept.append(it); continue }
            try d.removeFile(it.remote)
            removed.append(it)
        }
        for f in folders.sorted(by: { $0.split(separator: "/").count > $1.split(separator: "/").count }) where !ADBClient.isProtected(f) {
            try? d.removeEmptyFolder(f)      // `rmdir`: una cartella con qualcosa dentro resta
        }
        return (removed, kept)
    }
}
