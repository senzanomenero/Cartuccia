import Foundation
import CryptoKit
import ADBKit

/// «Sposta sul Mac» di una cartella intera: si copia, si verifica OGNI file (percorso, dimensione esatta, SHA‑1, nessuna
/// tolleranza) e solo allora si toglie dal Thor. Si toglie un file verificato alla volta e le cartelle solo se vuote: ciò
/// che non è stato verificato non può essere eliminato, nemmeno se compare all'ultimo momento.
public struct FolderMove {
    /// Operazioni sul dispositivo (sostituite nei test).
    public struct Device {
        /// Contenuto di una cartella; deve lanciare un errore se anche una sola voce non è leggibile.
        public var list: (String) throws -> [RemoteEntry]
        /// Numero di voci sotto la cartella contate in un altro modo; lancia un errore se qualcosa non è leggibile.
        public var count: (String) throws -> Int
        public var pull: (String, URL) throws -> Void
        /// Percorso → SHA‑1 (minuscolo). I file che mancano dal risultato valgono come non verificati.
        public var sha1: ([String]) throws -> [String: String]
        public var removeFiles: ([String]) throws -> Void
        /// Toglie le cartelle, solo se vuote, nell'ordine dato.
        public var removeEmptyFolders: ([String]) throws -> Void

        public init(list: @escaping (String) throws -> [RemoteEntry], count: @escaping (String) throws -> Int,
                    pull: @escaping (String, URL) throws -> Void, sha1: @escaping ([String]) throws -> [String: String],
                    removeFiles: @escaping ([String]) throws -> Void, removeEmptyFolders: @escaping ([String]) throws -> Void) {
            self.list = list; self.count = count; self.pull = pull; self.sha1 = sha1
            self.removeFiles = removeFiles; self.removeEmptyFolders = removeEmptyFolders
        }

        public init(_ c: ADBClient) {
            list = { p in
                let s = try c.session()
                defer { s.close() }
                return try s.list(p, strict: true)
            }
            count = { p in
                // un `find` che incontra errori scrive su stderr o esce con un codice diverso da zero
                let r = try c.shell(FolderMove.countCommand(p), timeout: ADBClient.longTimeout)
                guard r.exitCode == 0, r.stderr.isEmpty else { throw ADBError.failed(r.output) }
                return try FolderMove.parseCount(r.stdout)
            }
            pull = { try c.pull($0, to: $1) }
            sha1 = { paths in
                var out: [String: String] = [:]
                for s in FolderMove.sha1Scripts(paths) { out.merge(FolderMove.parseSHA1(try c.shell(s, timeout: ADBClient.longTimeout).stdout, paths: paths)) { $1 } }
                return out
            }
            removeFiles = { paths in
                for chunk in FolderMove.removeScripts(paths) { try c.run(chunk, timeout: ADBClient.longTimeout) }
            }
            removeEmptyFolders = { paths in
                for p in paths { try c.run("rmdir -- \(AndroidShell.quote(p))") }
            }
        }
    }

    // MARK: comandi

    /// Il numero di voci, non i nomi: un a capo in un nome non può falsare il conto.
    static func countCommand(_ p: String) -> String {
        "find \(AndroidShell.quote(p)) -mindepth 1 -exec sh -c 'echo $#' sh {} +"
    }
    static func parseCount(_ out: String) throws -> Int {
        let n = out.split(separator: "\n").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard !n.contains(nil) else { throw ADBError.failed(L("Conteggio dei file non leggibile.")) }
        return n.compactMap { $0 }.reduce(0, +)
    }
    static func sha1Scripts(_ paths: [String]) -> [String] {
        AndroidShell.batches(paths.enumerated().map { i, p in "echo \"S|\(i)|$(sha1sum < \(AndroidShell.quote(p)) | cut -d' ' -f1)\"" }, maxCount: 20)
    }
    static func parseSHA1(_ out: String, paths: [String]) -> [String: String] {
        var r: [String: String] = [:]
        for l in out.split(separator: "\n") {
            let f = l.split(separator: "|", omittingEmptySubsequences: false)
            guard f.count == 3, f[0] == "S", let i = Int(f[1]), paths.indices.contains(i), f[2].count == 40 else { continue }
            r[paths[i]] = f[2].lowercased()
        }
        return r
    }
    /// Un `rm` per volta: al primo che non riesce ci si ferma (`&&`).
    static func removeScripts(_ paths: [String]) -> [String] {
        stride(from: 0, to: paths.count, by: 50).map { k in
            paths[k..<min(k + 50, paths.count)].map { "rm -f -- \(AndroidShell.quote($0))" }.joined(separator: " && ")
        }
    }

    // MARK: elenchi

    struct Item: Equatable { var isDirectory: Bool; var size: Int64; var modified: Date }

    /// Percorso relativo → voce. Un collegamento o un tipo strano non si può verificare: errore.
    static func remoteTree(_ d: Device, _ root: String) throws -> [String: Item] {
        var out: [String: Item] = [:]
        func walk(_ dir: String, _ rel: String) throws {
            for e in try d.list(dir) where e.name != "." && e.name != ".." {
                let r = rel.isEmpty ? e.name : rel + "/" + e.name
                guard e.name.unicodeScalars.allSatisfy({ $0.value != 0xFFFD }), !e.name.contains("/") else {
                    throw ADBError.failed(L("«\(r)»: nome non leggibile."))
                }
                switch e.kind {
                case .directory:
                    out[r] = Item(isDirectory: true, size: 0, modified: .distantPast)
                    try walk(RemotePath.join(dir, e.name), r)
                case .file: out[r] = Item(isDirectory: false, size: e.size, modified: e.modified)
                case .symlink, .other: throw ADBError.failed(L("«\(r)» non è un file normale: non si può verificare."))
                }
            }
        }
        try walk(root, "")
        return out
    }

    static func localTree(_ root: URL) throws -> [String: (isDirectory: Bool, size: Int64)] {
        var out: [String: (isDirectory: Bool, size: Int64)] = [:]
        let fm = FileManager.default
        func walk(_ dir: String, _ rel: String) throws {
            for n in try fm.contentsOfDirectory(atPath: dir) {
                let p = dir + "/" + n, r = rel.isEmpty ? n : rel + "/" + n
                let a = try fm.attributesOfItem(atPath: p)
                switch a[.type] as? FileAttributeType {
                case .typeDirectory?: out[r] = (true, 0); try walk(p, r)
                case .typeRegular?: out[r] = (false, (a[.size] as? NSNumber)?.int64Value ?? -1)
                default: throw ADBError.failed(L("«\(r)» non è un file normale: non si può verificare."))
                }
            }
        }
        try walk(root.path, "")
        return out
    }

    /// Copia e originale identici: stessi percorsi, stesse dimensioni, stessa impronta per ogni file.
    static func verify(_ remote: [String: Item], hashes: [String: String], local: URL) throws {
        let copy = try localTree(local)
        // macOS può salvare gli accenti in un'altra forma Unicode: String li confronta come uguali
        let missing = Set(remote.keys).subtracting(copy.keys), extra = Set(copy.keys).subtracting(remote.keys)
        if let m = missing.sorted().first { throw ADBError.failed(L("«\(m)» manca nella copia sul Mac.")) }
        if let e = extra.sorted().first { throw ADBError.failed(L("«\(e)» è nella copia ma non sul Thor.")) }
        for (rel, it) in remote.sorted(by: { $0.key < $1.key }) {
            guard let c = copy[rel], c.isDirectory == it.isDirectory else { throw ADBError.failed(L("«\(rel)» non coincide.")) }
            if it.isDirectory { continue }
            guard c.size == it.size else { throw ADBError.failed(L("«\(rel)»: dimensione diversa (\(c.size) byte invece di \(it.size)).")) }
            guard let want = hashes[rel], want.count == 40 else { throw ADBError.failed(L("«\(rel)»: impronta non verificabile.")) }
            guard try sha1(local.appendingPathComponent(rel)) == want else { throw ADBError.failed(L("«\(rel)»: l'impronta SHA‑1 non coincide.")) }
        }
    }

    public static func sha1(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = Insecure.SHA1()
        while let d = try h.read(upToCount: 8 << 20), !d.isEmpty { hasher.update(data: d) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: spostamento

    /// Lancia un errore (e non elimina NULLA) se la copia non è identica in tutto.
    public static func run(_ d: Device, from source: String, to local: URL) throws {
        guard !ADBClient.isProtected(source) else { throw ADBError.failed(L("Per sicurezza Cartuccia non elimina «\(source)».")) }
        let fm = FileManager.default
        guard !fm.fileExists(atPath: local.path) else { throw ADBError.failed(L("Sul Mac esiste già «\(local.lastPathComponent)».")) }

        // 1. elenco, con un secondo conteggio indipendente
        let before = try remoteTree(d, source)
        guard try d.count(source) == before.count else { throw ADBError.failed(L("L'elenco dei file sul Thor non è completo.")) }

        // 2. copia
        try fm.createDirectory(at: local, withIntermediateDirectories: true)
        for (rel, it) in before.sorted(by: { $0.key < $1.key }) {
            let dest = local.appendingPathComponent(rel)
            if it.isDirectory { try fm.createDirectory(at: dest, withIntermediateDirectories: true); continue }
            // due nomi che sul Mac diventano lo stesso file: il secondo coprirebbe il primo
            guard !fm.fileExists(atPath: dest.path) else { throw ADBError.failed(L("«\(rel)»: sul Mac c'è già un file con questo nome.")) }
            try d.pull(source + "/" + rel, dest)
        }

        // 3. verifica: file per file, e il Thor non deve essere cambiato nel frattempo
        let files = before.filter { !$0.value.isDirectory }.keys.sorted()
        let byPath = try d.sha1(files.map { source + "/" + $0 })
        var hashes: [String: String] = [:]
        for rel in files { hashes[rel] = byPath[source + "/" + rel] }
        try verify(before, hashes: hashes, local: local)
        guard try remoteTree(d, source) == before else { throw ADBError.failed(L("La cartella sul Thor è cambiata durante la copia.")) }

        // 4. solo adesso: i file verificati uno per uno, poi le cartelle se sono vuote (dalle più interne)
        try d.removeFiles(files.map { source + "/" + $0 })
        let folders = before.filter { $0.value.isDirectory }.keys.sorted { a, b in
            let x = a.split(separator: "/").count, y = b.split(separator: "/").count
            return x == y ? a > b : x > y
        }
        try d.removeEmptyFolders(folders.map { source + "/" + $0 } + [source])
    }
}
