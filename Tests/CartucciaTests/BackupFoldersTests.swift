import Testing
import Foundation
@testable import CartucciaCore

@Suite("Cartella unica dei backup", .serialized)
struct BackupFoldersTests {
    /// Posti predefiniti finti in una cartella temporanea, con preferenze tutte sue.
    final class Env {
        let base: URL
        let bases: BackupFolders.Bases
        let defaults: UserDefaults
        let suite = "BackupFoldersTests-" + UUID().uuidString
        let thor: URL
        let io: LocalBackupIO

        init() throws {
            base = FileManager.default.temporaryDirectory.appendingPathComponent("BackupFolders-" + UUID().uuidString)
            bases = .init(support: base.appendingPathComponent("Support/Cartuccia"),
                          documents: base.appendingPathComponent("Documents/Cartuccia"),
                          caches: base.appendingPathComponent("Caches/com.senzanomenero.cartuccia"))
            defaults = UserDefaults(suiteName: suite)!
            BackupFolders.testBases = bases
            BackupFolders.defaults = defaults
            thor = base.appendingPathComponent("thor")
            io = LocalBackupIO(root: thor)
            try FileManager.default.createDirectory(at: thor, withIntermediateDirectories: true)
        }
        deinit {
            BackupFolders.testBases = nil
            BackupFolders.defaults = .standard
            UserDefaults.standard.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: base)
        }

        func write(_ u: URL, _ text: String) throws {
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: u)
        }

        /// Un po' di tutto in ogni parte; nelle copie APK due nomi per lo stesso file (collegamento fisico).
        func fill() async throws {
            let src = [BackupSource(id: "ra", name: "RetroArch", paths: [BackupPath("/sdcard/RetroArch/saves", .saves)])]
            let store = SaveBackupStore(root: BackupFolders.location(.history))
            try write(io.url("/sdcard/RetroArch/saves/a.sav"), "AAAA")
            _ = try await store.create(io: io, sources: src, trigger: .manual, date: Date(timeIntervalSince1970: 1_000))
            try write(io.url("/sdcard/RetroArch/saves/a.sav"), "AAAA-2")
            _ = try await store.create(io: io, sources: src, trigger: .manual, date: Date(timeIntervalSince1970: 2_000))
            try write(BackupFolders.location(.saves).appendingPathComponent("2026-01-01/x.sav"), "save")
            try write(BackupFolders.location(.moved).appendingPathComponent("2026-01-01/gioco.gba"), "rom")
            let apk = BackupFolders.location(.apk).appendingPathComponent("com.example/1.0 (1)/base.apk")
            try write(apk, "PK-apk")
            let link = BackupFolders.location(.apk).appendingPathComponent("com.example/1.0 (1) copia/base.apk")
            try FileManager.default.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.linkItem(at: apk, to: link)
            try write(BackupFolders.cache.appendingPathComponent("miniature/a.png"), "png")
        }

        func text(_ u: URL) -> String? { (try? Data(contentsOf: u)).map { String(decoding: $0, as: UTF8.self) } }
    }

    static func inode(_ u: URL) -> UInt64? {
        (try? FileManager.default.attributesOfItem(atPath: u.path)[.systemFileNumber] as? NSNumber)?.uint64Value
    }

    @Test func volumeClassification() {
        #expect(BackupFolders.classify(isInternal: true, isRemovable: false, isLocal: true) == .internalDisk)
        #expect(BackupFolders.classify(isInternal: false, isRemovable: false, isLocal: true) == .external)   // SSD Thunderbolt
        #expect(BackupFolders.classify(isInternal: false, isRemovable: true, isLocal: true) == .external)    // chiavetta
        #expect(BackupFolders.classify(isInternal: true, isRemovable: true, isLocal: true) == .external)     // lettore SD
        #expect(BackupFolders.classify(isInternal: nil, isRemovable: nil, isLocal: false) == .external)      // rete
        #expect(BackupFolders.classify(isInternal: nil, isRemovable: nil, isLocal: nil) == .external)        // non si sa
        #expect(BackupFolders.volumeKind(FileManager.default.temporaryDirectory) == .internalDisk)
    }

    @Test func locationsFollowTheChosenRoot() throws {
        let env = try Env()
        #expect(BackupFolders.location(.saves) == env.bases.documents.appendingPathComponent("Backup salvataggi", isDirectory: true))
        #expect(BackupFolders.cache == env.bases.caches)
        // preferenza di prima: solo lo storico
        env.defaults.set("/Volumes/SSD/Vecchia", forKey: BackupFolders.legacyHistoryKey)
        #expect(BackupFolders.location(.history).path == "/Volumes/SSD/Vecchia/Storico salvataggi")
        BackupFolders.commit(newRoot: URL(fileURLWithPath: "/Volumes/SSD/Cartuccia"), includeCache: false)
        #expect(env.defaults.string(forKey: BackupFolders.legacyHistoryKey) == nil)
        #expect(BackupFolders.location(.apk).path == "/Volumes/SSD/Cartuccia/Backup APK")
        #expect(BackupFolders.location(.history).path == "/Volumes/SSD/Cartuccia/Storico salvataggi")
        #expect(BackupFolders.cache == env.bases.caches)                       // la cache resta sul Mac
        BackupFolders.commit(newRoot: URL(fileURLWithPath: "/Volumes/SSD/Cartuccia"), includeCache: true)
        #expect(BackupFolders.cache.path == "/Volumes/SSD/Cartuccia/Cache")
    }

    @Test func allPartsMoveToAnotherDiskWithLinksKept() async throws {
        let env = try Env()
        try await env.fill()
        let old = Dictionary(uniqueKeysWithValues: BackupFolders.Part.allCases.map { ($0, BackupFolders.location($0)) })
        let snapshots = SaveBackupStore(root: old[.history]!).list().count
        let root = env.base.appendingPathComponent("SSD/Cartuccia")
        let plan = BackupFolders.plan(newRoot: root, includeCache: true)
        #expect(Set(plan.map(\.part)) == Set(BackupFolders.Part.allCases))
        let modes = try BackupFolders.migrate(plan, forceCopy: true)
        #expect(modes.values.allSatisfy { $0 == .copied })
        BackupFolders.commit(newRoot: root, includeCache: true)

        for p in BackupFolders.Part.allCases {
            #expect(BackupFolders.location(p) == root.appendingPathComponent(p.folderName, isDirectory: true))
            #expect(!FileManager.default.fileExists(atPath: old[p]!.path))      // le vecchie tolte solo alla fine
        }
        #expect(SaveBackupStore(root: BackupFolders.location(.history)).list().count == snapshots)
        #expect(env.text(BackupFolders.location(.saves).appendingPathComponent("2026-01-01/x.sav")) == "save")
        #expect(env.text(BackupFolders.location(.moved).appendingPathComponent("2026-01-01/gioco.gba")) == "rom")
        #expect(env.text(BackupFolders.cache.appendingPathComponent("miniature/a.png")) == "png")
        let a = BackupFolders.location(.apk).appendingPathComponent("com.example/1.0 (1)/base.apk")
        let b = BackupFolders.location(.apk).appendingPathComponent("com.example/1.0 (1) copia/base.apk")
        #expect(env.text(a) == "PK-apk")
        #expect(Self.inode(a) != nil && Self.inode(a) == Self.inode(b))            // ancora un collegamento fisico
        // niente cartelle .partial rimaste
        let left = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        #expect(!left.contains { $0.hasSuffix(".partial") })
    }

    @Test func cacheCanStayOnTheMac() async throws {
        let env = try Env()
        try await env.fill()
        let cache = BackupFolders.cache
        let root = env.base.appendingPathComponent("SSD/Cartuccia")
        let plan = BackupFolders.plan(newRoot: root, includeCache: false)
        #expect(!plan.contains { $0.part == .cache })
        try BackupFolders.migrate(plan, forceCopy: true)
        BackupFolders.commit(newRoot: root, includeCache: false)
        #expect(BackupFolders.cache == cache)
        #expect(env.text(cache.appendingPathComponent("miniature/a.png")) == "png")
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Cache").path))
        #expect(env.text(BackupFolders.location(.saves).appendingPathComponent("2026-01-01/x.sav")) == "save")
        // e si torna indietro: con la cache già sul Mac non si sposta nulla per lei
        let back = BackupFolders.plan(newRoot: nil, includeCache: true)
        #expect(!back.contains { $0.part == .cache })
        try BackupFolders.migrate(back, forceCopy: true)
        BackupFolders.commit(newRoot: nil, includeCache: true)
        #expect(env.text(BackupFolders.location(.saves).appendingPathComponent("2026-01-01/x.sav")) == "save")
        #expect(BackupFolders.location(.saves).path.hasPrefix(env.bases.documents.path))
    }

    @Test func sameDiskIsARename() async throws {
        let env = try Env()
        try await env.fill()
        let root = env.base.appendingPathComponent("Altrove")
        let modes = try BackupFolders.migrate(BackupFolders.plan(newRoot: root, includeCache: true))
        #expect(modes[.saves] == .moved && modes[.cache] == .moved && modes[.history] == .moved)
    }

    @Test func failureRestoresEverything() async throws {
        let env = try Env()
        try await env.fill()
        let old = BackupFolders.Part.allCases.map { BackupFolders.location($0) }
        let root = env.base.appendingPathComponent("SSD/Cartuccia")
        let counter = Counter()
        let failing = SaveBackupMigration.FileOps(copy: { a, b in
            if counter.next() == 2 { throw CocoaError(.fileWriteOutOfSpace) }      // «Spostati dal Thor», dopo «Backup salvataggi»
            try FileManager.default.copyItem(at: a, to: b)
        })
        #expect(throws: (any Error).self) {
            try BackupFolders.migrate(BackupFolders.plan(newRoot: root, includeCache: true), forceCopy: true, ops: failing)
        }
        for u in old { #expect(FileManager.default.fileExists(atPath: u.path)) }
        #expect(env.text(BackupFolders.location(.moved).appendingPathComponent("2026-01-01/gioco.gba")) == "rom")
        let left = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        #expect(left.isEmpty)
    }

    @Test func historyFailureUndoesTheOtherParts() async throws {
        let env = try Env()
        try await env.fill()
        let old = BackupFolders.Part.allCases.map { BackupFolders.location($0) }
        let root = env.base.appendingPathComponent("SSD/Cartuccia")
        // lo storico passa per ultimo: se fallisce lui, anche le parti già copiate tornano indietro
        let failing = SaveBackupMigration.FileOps(copy: { a, b in
            if a.path.contains("Storico salvataggi") { throw CocoaError(.fileWriteOutOfSpace) }
            try FileManager.default.copyItem(at: a, to: b)
        })
        #expect(throws: (any Error).self) {
            try BackupFolders.migrate(BackupFolders.plan(newRoot: root, includeCache: true), forceCopy: true, ops: failing)
        }
        for u in old { #expect(FileManager.default.fileExists(atPath: u.path)) }
        #expect(SaveBackupStore(root: BackupFolders.location(.history)).list().count == 2)
        let left = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        #expect(left.isEmpty)
    }

    @Test func refusesABusyDestination() async throws {
        let env = try Env()
        try await env.fill()
        let root = env.base.appendingPathComponent("SSD/Cartuccia")
        try env.write(root.appendingPathComponent("Backup APK/altro.txt"), "x")
        #expect(throws: BackupFolders.MoveError.self) {
            try BackupFolders.migrate(BackupFolders.plan(newRoot: root, includeCache: true), forceCopy: true)
        }
        #expect(env.text(BackupFolders.location(.saves).appendingPathComponent("2026-01-01/x.sav")) == "save")
    }
}
