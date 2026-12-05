import Foundation
import CryptoKit
import ADBKit

// Backup dei salvataggi e delle impostazioni degli emulatori: copie sul Mac in uno STORICO (una cartella per copia con il
// suo `manifest.json`), rotazione che non tocca le copie fissate, ripristino sul Thor sempre preceduto da una copia di
// sicurezza dei file che verranno sostituiti (così il ripristino si annulla). Il ripristino non cancella mai nulla sul Thor:
// scrive solo i file della copia, attraverso le scritture sicure (temporaneo + mv).

// MARK: - Catalogo

public enum BackupKind: String, Codable, Sendable, CaseIterable {
    case saves, states, settings
}

/// Una cartella (o un file) da copiare per un emulatore.
public struct BackupPath: Sendable, Equatable {
    public let remote: String
    public let kind: BackupKind
    /// Solo i file con queste estensioni (nil = tutti).
    public let extensions: Set<String>?
    /// Cartelle da saltare (nomi, es. backup interni o cache).
    public let skipFolders: Set<String>

    public init(_ remote: String, _ kind: BackupKind, extensions: Set<String>? = nil, skipFolders: Set<String> = []) {
        self.remote = remote; self.kind = kind; self.extensions = extensions; self.skipFolders = skipFolders
    }

    public func accepts(_ path: String) -> Bool {
        let rel = path.hasPrefix(remote + "/") ? String(path.dropFirst(remote.count + 1)) : RemotePath.name(path)
        let parts = rel.split(separator: "/").map(String.init)
        if parts.dropLast().contains(where: { skipFolders.contains($0) }) { return false }
        if parts.last.map(ADBClient.isTemporary) == true || parts.last?.hasSuffix(ADBClient.temporarySuffix) == true { return false }
        guard let ext = extensions else { return true }
        return ext.contains((path as NSString).pathExtension.lowercased())
    }
}

/// Emulatore (o posto) di cui si fa il backup.
public struct BackupSource: Sendable, Identifiable, Equatable {
    public let id: String
    public let name: String
    public let paths: [BackupPath]
    public init(id: String, name: String, paths: [BackupPath]) { self.id = id; self.name = name; self.paths = paths }
}

public enum SaveBackupCatalog {
    static let saveExtensions: Set<String> = ["sav", "srm", "dsv", "sa1", "sa2", "sa3", "sa4", "eep", "fla", "mpk", "sra", "mcr", "mcd", "rtc"]

    /// Emulatori supportati. Percorsi mancanti sul Thor si saltano (l'emulatore non è installato o non ha ancora salvato).
    public static func sources(romRoot: String = "/sdcard/ROMs") -> [BackupSource] {
        let data = "/sdcard/Android/data"
        return [
            BackupSource(id: "retroarch", name: "RetroArch", paths: [
                BackupPath("/sdcard/RetroArch/saves", .saves),
                BackupPath("/sdcard/RetroArch/states", .states),
                BackupPath("/sdcard/RetroArch/config", .settings),
                BackupPath("\(data)/com.retroarch.aarch64/files/retroarch.cfg", .settings),
                BackupPath("\(data)/com.retroarch/files/retroarch.cfg", .settings),
            ]),
            BackupSource(id: "eden", name: "Eden", paths: [
                BackupPath("\(data)/dev.eden.eden_emulator/files/nand/user/save", .saves),
                BackupPath("\(data)/dev.eden.eden_emulator/files/config", .settings),
            ]),
            BackupSource(id: "aethersx2", name: "NetherSX2 / AetherSX2", paths: [
                BackupPath("\(data)/xyz.aethersx2.android/files/memcards", .saves),
                BackupPath("\(data)/xyz.aethersx2.android/files/sstates", .states),
                BackupPath("\(data)/xyz.aethersx2.android/files/inis", .settings),
            ]),
            BackupSource(id: "pokelock", name: "PokeLock", paths: [
                BackupPath("\(data)/com.pokelock.app/files", .saves, extensions: saveExtensions),
            ]),
            BackupSource(id: "pokedaisy", name: "PokeDaisy", paths: [
                BackupPath("\(data)/com.pokedaisy.app/files", .saves, extensions: saveExtensions),
            ]),
            BackupSource(id: "azahar", name: "Azahar", paths: [
                BackupPath("\(data)/org.azahar_emu.azahar/files/sdmc", .saves),
                BackupPath("\(data)/org.azahar_emu.azahar/files/states", .states),
                BackupPath("\(data)/org.azahar_emu.azahar/files/config", .settings),
            ]),
            BackupSource(id: "melonds", name: "melonDS", paths: [
                BackupPath("\(data)/me.magnum.melonds/files/config", .settings),
                BackupPath("\(data)/me.magnum.melonds/files/states", .states),
                BackupPath("\(data)/me.magnum.melondualds/files/states", .states),
                BackupPath("\(data)/me.magnum.melondualds/files/config", .settings),
            ]),
            BackupSource(id: "dolphin", name: "Dolphin", paths: [
                BackupPath("\(data)/org.dolphinemu.dolphinemu/files/GC", .saves),
                BackupPath("\(data)/org.dolphinemu.dolphinemu/files/Wii/title", .saves),
                BackupPath("\(data)/org.dolphinemu.dolphinemu/files/StateSaves", .states),
                BackupPath("\(data)/org.dolphinemu.dolphinemu/files/Config", .settings),
            ]),
            BackupSource(id: "duckstation", name: "DuckStation", paths: [
                BackupPath("\(data)/com.github.stenzek.duckstation/files/memcards", .saves),
                BackupPath("\(data)/com.github.stenzek.duckstation/files/savestates", .states),
                BackupPath("\(data)/com.github.stenzek.duckstation/files/settings.ini", .settings),
            ]),
            BackupSource(id: "ppsspp", name: "PPSSPP", paths: [
                BackupPath("/sdcard/PSP/SAVEDATA", .saves),
                BackupPath("/sdcard/PSP/PPSSPP_STATE", .states),
                BackupPath("/sdcard/PSP/SYSTEM", .settings, extensions: ["ini"]),
            ]),
            // salvataggi accanto alle ROM (melonDS, Watermelon, RetroArch con «salva accanto al contenuto»)
            BackupSource(id: "romfolder", name: L("Cartella ROM"), paths: [
                BackupPath(romRoot, .saves, extensions: saveExtensions, skipFolders: ["pokedaisy-backups", "media", "images", "videos"]),
            ]),
        ]
    }
}

// MARK: - Accesso ai file del Thor (astratto: nei test una cartella del Mac)

public struct BackupRemoteFile: Sendable, Equatable {
    public let path: String
    public let size: Int64
    public let modified: Date
    public init(path: String, size: Int64, modified: Date) { self.path = path; self.size = size; self.modified = modified }
}

public protocol BackupIO: Sendable {
    /// File sotto un percorso (cartella: ricorsivo; file: lui solo). nil = il percorso non c'è.
    func files(under path: String) async throws -> [BackupRemoteFile]?
    func fetch(_ path: String, to local: URL) async throws
    /// Scrittura sicura (temporaneo accanto + mv), creando le cartelle che mancano.
    func write(_ local: URL, to remote: String) async throws
}

/// Thor vero via ADB: elenchi con il sync (LIS2), scritture con `ADBClient.push(existing: .replace)`.
public struct ADBBackupIO: BackupIO {
    public let serial: String
    public init(serial: String) { self.serial = serial }

    public func files(under path: String) async throws -> [BackupRemoteFile]? {
        let c = ADBClient(serial: serial)
        guard let top = try c.stat(path) else { return nil }
        if !top.isDirectory { return [BackupRemoteFile(path: path, size: top.size, modified: top.modified)] }
        var out: [BackupRemoteFile] = [], stack = [path], seen = 0
        while let dir = stack.popLast() {
            seen += 1
            if seen > 20_000 { break }      // mai un giro infinito su collegamenti strani
            for e in try c.list(dir) where e.name != "." && e.name != ".." {
                switch e.kind {
                case .directory: stack.append(e.path)
                case .file: out.append(BackupRemoteFile(path: e.path, size: e.size, modified: e.modified))
                default: break
                }
            }
        }
        return out
    }

    public func fetch(_ path: String, to local: URL) async throws {
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ADBClient(serial: serial).pull(path, to: local)
    }

    public func write(_ local: URL, to remote: String) async throws {
        let c = ADBClient(serial: serial)
        try c.makeDirectory(RemotePath.parent(remote))
        try c.push(local, to: remote, existing: .replace)
    }
}

/// Una cartella del Mac che fa finta di essere il Thor (`/sdcard/…` → `<root>/sdcard/…`). Per i test e le prove.
public struct LocalBackupIO: BackupIO {
    public let root: URL
    public init(root: URL) { self.root = root }
    func url(_ remote: String) -> URL { root.appendingPathComponent(String(remote.drop { $0 == "/" })) }

    public func files(under path: String) async throws -> [BackupRemoteFile]? {
        let u = url(path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir) else { return nil }
        func info(_ f: URL, _ remote: String) -> BackupRemoteFile? {
            guard let a = try? FileManager.default.attributesOfItem(atPath: f.path) else { return nil }
            return BackupRemoteFile(path: remote, size: (a[.size] as? NSNumber)?.int64Value ?? 0, modified: a[.modificationDate] as? Date ?? .distantPast)
        }
        if !isDir.boolValue { return info(u, path).map { [$0] } ?? [] }
        let base = u.standardizedFileURL.path
        var out: [BackupRemoteFile] = []
        let all = (FileManager.default.enumerator(at: u, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL]) ?? []
        for f in all {
            guard (try? f.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let rel = String(f.standardizedFileURL.path.dropFirst(base.count + 1))
            if let i = info(f, path + "/" + rel) { out.append(i) }
        }
        return out
    }

    public func fetch(_ path: String, to local: URL) async throws {
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: local.path) { try FileManager.default.removeItem(at: local) }
        try FileManager.default.copyItem(at: url(path), to: local)
    }

    public func write(_ local: URL, to remote: String) async throws {
        let dst = url(remote)
        try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
        let tmp = dst.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString.prefix(8).lowercased() + ".tmp")
        try FileManager.default.copyItem(at: local, to: tmp)
        _ = try FileManager.default.replaceItemAt(dst, withItemAt: tmp)
    }
}

// MARK: - Storico

public struct BackupSnapshot: Codable, Sendable, Identifiable, Equatable {
    public enum Trigger: String, Codable, Sendable { case manual, automatic, beforeRestore }

    public struct Entry: Codable, Sendable, Equatable {
        public let source: String
        public let kind: BackupKind
        public let remote: String
        /// Percorso dentro la cartella della copia.
        public let local: String
        public let size: Int64
        public let modified: Date
        public let sha1: String
    }

    public let id: String
    public let date: Date
    public let trigger: Trigger
    public var pinned: Bool
    public var note: String?
    public var entries: [Entry]

    public var totalSize: Int64 { entries.reduce(0) { $0 + $1.size } }
    public var sources: [String] { Array(Set(entries.map(\.source))).sorted() }
}

public struct BackupSettings: Codable, Sendable, Equatable {
    public static let keepRange = 3...50
    public var keep: Int { didSet { keep = Self.clamp(keep) } }
    public var automatic: Bool
    public var lastAutomatic: Date?

    public init(keep: Int = 10, automatic: Bool = true, lastAutomatic: Date? = nil) {
        self.keep = Self.clamp(keep); self.automatic = automatic; self.lastAutomatic = lastAutomatic
    }
    public static func clamp(_ n: Int) -> Int { min(keepRange.upperBound, max(keepRange.lowerBound, n)) }

    /// Il backup automatico tocca? Una volta per giorno di calendario.
    public func automaticIsDue(now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard automatic else { return false }
        guard let last = lastAutomatic else { return true }
        return !calendar.isDate(last, inSameDayAs: now) && last < now
    }
}

/// Cosa ripristinare.
public enum RestoreScope: Sendable, Equatable {
    case all
    case source(String)
    case settingsOnly(source: String?)

    public func includes(_ e: BackupSnapshot.Entry) -> Bool {
        switch self {
        case .all: return true
        case .source(let s): return e.source == s
        case .settingsOnly(let s): return e.kind == .settings && (s == nil || e.source == s)
        }
    }
}

public enum SaveBackupError: Error, LocalizedError, Equatable {
    case nothingToBackUp, unknownSnapshot, damaged(String)
    public var errorDescription: String? {
        switch self {
        case .nothingToBackUp: return L("Sul Thor non c'è niente da copiare per gli emulatori scelti.")
        case .unknownSnapshot: return L("Questa copia non esiste più.")
        case .damaged(let f): return L("La copia è rovinata (\(f)): niente è stato ripristinato.")
        }
    }
}

/// Le copie sul Mac. Ogni copia è una cartella `<id>` con `manifest.json` e i file in `files/<emulatore>/<percorso>`.
public struct SaveBackupStore: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    static let manifestName = "manifest.json"

    static func newID(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone.current
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f.string(from: date)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .secondsSince1970; return e
    }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }()

    public func folder(_ s: BackupSnapshot) -> URL { root.appendingPathComponent(s.id, isDirectory: true) }

    /// Copie dalla più recente. Le cartelle senza manifest (copie interrotte) non contano.
    public func list() -> [BackupSnapshot] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { d in
            guard let data = try? Data(contentsOf: d.appendingPathComponent(Self.manifestName)) else { return nil }
            return try? Self.decoder.decode(BackupSnapshot.self, from: data)
        }.sorted { $0.date > $1.date }
    }

    func save(_ s: BackupSnapshot) throws {
        try FileManager.default.createDirectory(at: folder(s), withIntermediateDirectories: true)
        try Self.encoder.encode(s).write(to: folder(s).appendingPathComponent(Self.manifestName), options: .atomic)
    }

    static func sha1(_ url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = Insecure.SHA1()
        while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func localPath(source: String, remote: String) -> String {
        "files/\(source)/" + remote.split(separator: "/").filter { $0 != ".." && $0 != "." }.joined(separator: "/")
    }

    /// Nuova copia. I file uguali (stessa dimensione e data) a quelli della copia precedente non si riscaricano: diventano
    /// collegamenti fisici allo stesso file (niente spazio in più).
    @discardableResult
    public func create(io: BackupIO, sources: [BackupSource], trigger: BackupSnapshot.Trigger, date: Date = Date(),
                       note: String? = nil, only: Set<String>? = nil,
                       progress: (@Sendable (Double, String) -> Void)? = nil) async throws -> BackupSnapshot {
        // elenco
        var wanted: [(BackupSource, BackupPath, BackupRemoteFile)] = []
        for s in sources {
            for p in s.paths {
                guard let files = try await io.files(under: p.remote) else { continue }
                for f in files where p.accepts(f.path) && (only == nil || only!.contains(RemotePath.key(f.path))) {
                    wanted.append((s, p, f))
                }
            }
        }
        // lo stesso file in due voci (es. cartella ROM e PokeDaisy): una volta sola, la prima
        var seenPaths = Set<String>()
        wanted = wanted.filter { seenPaths.insert(RemotePath.key($0.2.path)).inserted }
        guard !wanted.isEmpty else { throw SaveBackupError.nothingToBackUp }

        var id = Self.newID(date)
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(id).path) { id += "+" }
        var snap = BackupSnapshot(id: id, date: date, trigger: trigger, pinned: false, note: note, entries: [])
        let dir = folder(snap)
        let partial = root.appendingPathComponent("." + id + ".partial", isDirectory: true)
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
        // copia precedente per i collegamenti
        let previous = list().first
        var previousByRemote: [String: BackupSnapshot.Entry] = [:]
        for e in previous?.entries ?? [] { previousByRemote[RemotePath.key(e.remote)] = e }

        do {
            for (i, (s, p, f)) in wanted.enumerated() {
                try Task.checkCancellation()
                progress?(Double(i) / Double(wanted.count), RemotePath.name(f.path))
                let rel = Self.localPath(source: s.id, remote: f.path)
                let dst = partial.appendingPathComponent(rel)
                try FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                var sha: String?
                if let prev = previous, let old = previousByRemote[RemotePath.key(f.path)],
                   old.size == f.size, abs(old.modified.timeIntervalSince(f.modified)) < 1 {
                    let src = folder(prev).appendingPathComponent(old.local)
                    if (try? FileManager.default.linkItem(at: src, to: dst)) != nil
                        || (try? FileManager.default.copyItem(at: src, to: dst)) != nil {
                        sha = old.sha1
                    }
                }
                if sha == nil {
                    try await io.fetch(f.path, to: dst)
                    let size = (try FileManager.default.attributesOfItem(atPath: dst.path)[.size] as? NSNumber)?.int64Value
                    guard size == f.size else { throw SaveBackupError.damaged(RemotePath.name(f.path)) }
                    sha = try Self.sha1(dst)
                }
                snap.entries.append(.init(source: s.id, kind: p.kind, remote: f.path, local: rel, size: f.size, modified: f.modified, sha1: sha!))
            }
            try Self.encoder.encode(snap).write(to: partial.appendingPathComponent(Self.manifestName), options: .atomic)
            try FileManager.default.moveItem(at: partial, to: dir)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            throw error
        }
        progress?(1, "")
        return snap
    }

    /// Toglie le copie più vecchie oltre `keep`. Le copie fissate non contano e non si toccano mai.
    @discardableResult
    public func prune(keep: Int) -> [BackupSnapshot] {
        let n = BackupSettings.clamp(keep)
        let loose = list().filter { !$0.pinned }
        guard loose.count > n else { return [] }
        let gone = Array(loose.dropFirst(n))
        for s in gone { try? FileManager.default.removeItem(at: folder(s)) }
        return gone
    }

    public func setPinned(_ id: String, _ pinned: Bool) throws {
        guard var s = list().first(where: { $0.id == id }) else { throw SaveBackupError.unknownSnapshot }
        s.pinned = pinned
        try save(s)
    }

    /// Elimina una copia (anche fissata: è una scelta esplicita).
    public func delete(_ id: String) throws {
        guard let s = list().first(where: { $0.id == id }) else { throw SaveBackupError.unknownSnapshot }
        try FileManager.default.removeItem(at: folder(s))
    }

    /// File che un ripristino scriverebbe.
    public func plan(_ snapshot: BackupSnapshot, scope: RestoreScope) -> [BackupSnapshot.Entry] {
        snapshot.entries.filter(scope.includes)
    }

    public struct RestoreResult: Sendable, Equatable {
        public let restored: Int
        /// Copia fatta PRIMA di sostituire (nil se sul Thor non c'era ancora nessuno di quei file): serve ad annullare.
        public let undo: BackupSnapshot?
        /// File che il ripristino ha creato da zero (prima non c'erano): annullando restano, non si cancella mai nulla.
        public let created: [String]
    }

    /// Ripristino: 1) controlla le impronte della copia; 2) copia di sicurezza dei file del Thor che verranno sostituiti;
    /// 3) scrive i file uno per uno con le scritture sicure. Non cancella nulla sul Thor.
    public func restore(_ snapshot: BackupSnapshot, scope: RestoreScope, io: BackupIO, sources: [BackupSource],
                        date: Date = Date(), progress: (@Sendable (Double, String) -> Void)? = nil) async throws -> RestoreResult {
        let entries = plan(snapshot, scope: scope)
        guard !entries.isEmpty else { return RestoreResult(restored: 0, undo: nil, created: []) }
        let dir = folder(snapshot)
        for e in entries {
            let f = dir.appendingPathComponent(e.local)
            guard FileManager.default.fileExists(atPath: f.path), try Self.sha1(f) == e.sha1 else {
                throw SaveBackupError.damaged(RemotePath.name(e.remote))
            }
        }
        // copia di sicurezza: solo i file che esistono già sul Thor
        var existing = Set<String>(), created: [String] = []
        for e in entries {
            if let f = try await io.files(under: e.remote), !f.isEmpty { existing.insert(RemotePath.key(e.remote)) }
            else { created.append(e.remote) }
        }
        var undo: BackupSnapshot?
        if !existing.isEmpty {
            // le voci del catalogo devono coprire i file della copia: si usa una sorgente per percorso esatto
            let exact = Dictionary(grouping: entries.filter { existing.contains(RemotePath.key($0.remote)) }, by: \.source)
                .map { src, es in
                    BackupSource(id: src, name: sources.first { $0.id == src }?.name ?? src,
                                 paths: es.map { BackupPath($0.remote, $0.kind) })
                }
            undo = try await create(io: io, sources: exact, trigger: .beforeRestore, date: date,
                                    note: L("Prima del ripristino della copia del \(snapshot.id)"))
        }
        for (i, e) in entries.enumerated() {
            try Task.checkCancellation()
            progress?(Double(i) / Double(entries.count), RemotePath.name(e.remote))
            try await io.write(dir.appendingPathComponent(e.local), to: e.remote)
        }
        progress?(1, "")
        return RestoreResult(restored: entries.count, undo: undo, created: created)
    }
}
