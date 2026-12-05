import Testing
import Foundation
@testable import CartucciaCore

@Suite("Storico dei salvataggi: cambio di cartella")
struct SaveBackupMigrationTests {
    final class Env {
        let base: URL
        let thor: URL
        let io: LocalBackupIO
        let old: URL
        init() throws {
            base = FileManager.default.temporaryDirectory.appendingPathComponent("SaveBackupMigration-" + UUID().uuidString)
            thor = base.appendingPathComponent("thor")
            old = base.appendingPathComponent("vecchia/Storico salvataggi")
            io = LocalBackupIO(root: thor)
            try FileManager.default.createDirectory(at: thor, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: base) }

        func put(_ remote: String, _ text: String) throws {
            let u = io.url(remote)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: u)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 500)], ofItemAtPath: u.path)
        }

        /// Due copie consecutive: «a.sav» invariato (collegamento fisico), «b.sav» cambiato.
        func twoSnapshots() async throws -> [BackupSnapshot] {
            let src = [BackupSource(id: "ra", name: "RetroArch", paths: [BackupPath("/sdcard/RetroArch/saves", .saves)])]
            let store = SaveBackupStore(root: old)
            try put("/sdcard/RetroArch/saves/a.sav", "AAAA")
            try put("/sdcard/RetroArch/saves/b.sav", "B1")
            let s1 = try await store.create(io: io, sources: src, trigger: .manual, date: Date(timeIntervalSince1970: 1_000))
            try put("/sdcard/RetroArch/saves/b.sav", "B2-changed")
            let s2 = try await store.create(io: io, sources: src, trigger: .automatic, date: Date(timeIntervalSince1970: 2_000))
            try store.setPinned(s1.id, true)
            return [s1, s2]
        }
    }

    static func inode(_ u: URL) -> UInt64? {
        (try? FileManager.default.attributesOfItem(atPath: u.path)[.systemFileNumber] as? NSNumber)?.uint64Value
    }

    @Test func sameVolumeIsAMoveThatKeepsLinks() async throws {
        let env = try Env()
        let snaps = try await env.twoSnapshots()
        let dst = env.base.appendingPathComponent("nuova/Storico salvataggi")
        let r = try SaveBackupMigration.migrate(from: env.old, to: dst)
        #expect(r.mode == .moved && r.snapshots == 2)
        #expect(!FileManager.default.fileExists(atPath: env.old.path))
        let list = SaveBackupStore(root: dst).list()
        #expect(list.map(\.id) == snaps.reversed().map(\.id))
        #expect(list.last?.pinned == true)
        let a1 = dst.appendingPathComponent(snaps[0].id).appendingPathComponent(snaps[0].entries.first { $0.remote.hasSuffix("a.sav") }!.local)
        let a2 = dst.appendingPathComponent(snaps[1].id).appendingPathComponent(snaps[1].entries.first { $0.remote.hasSuffix("a.sav") }!.local)
        #expect(Self.inode(a1) != nil && Self.inode(a1) == Self.inode(a2))
    }

    @Test func otherVolumeCopiesVerifiesAndRebuildsLinks() async throws {
        let env = try Env()
        let snaps = try await env.twoSnapshots()
        let dst = env.base.appendingPathComponent("esterno/Storico salvataggi")
        let r = try SaveBackupMigration.migrate(from: env.old, to: dst, forceCopy: true)
        #expect(r.mode == .copied)
        #expect(r.snapshots == 2 && r.files == 4 && r.links == 1)     // solo a.sav invariato torna collegamento
        #expect(!FileManager.default.fileExists(atPath: env.old.path))
        let list = SaveBackupStore(root: dst).list()
        #expect(Set(list.map(\.id)) == Set(snaps.map(\.id)))
        func file(_ s: BackupSnapshot, _ n: String) -> URL {
            dst.appendingPathComponent(s.id).appendingPathComponent(s.entries.first { $0.remote.hasSuffix(n) }!.local)
        }
        #expect(Self.inode(file(snaps[0], "a.sav")) == Self.inode(file(snaps[1], "a.sav")))
        #expect(Self.inode(file(snaps[0], "b.sav")) != Self.inode(file(snaps[1], "b.sav")))
        #expect(String(decoding: try Data(contentsOf: file(snaps[1], "b.sav")), as: UTF8.self) == "B2-changed")
        // nessuna cartella nascosta lasciata indietro
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dst.deletingLastPathComponent().path)
        #expect(leftovers == ["Storico salvataggi"])
    }

    @Test func errorHalfwayRollsBackAndKeepsTheOldFolder() async throws {
        let env = try Env()
        _ = try await env.twoSnapshots()
        let before = SaveBackupStore(root: env.old).list()
        let dst = env.base.appendingPathComponent("esterno/Storico salvataggi")
        let counter = Counter()
        let failing = SaveBackupMigration.FileOps(copy: { a, b in
            if counter.next() == 3 { throw CocoaError(.fileWriteOutOfSpace) }
            try FileManager.default.copyItem(at: a, to: b)
        })
        #expect(throws: (any Error).self) { try SaveBackupMigration.migrate(from: env.old, to: dst, forceCopy: true, ops: failing) }
        #expect(SaveBackupStore(root: env.old).list() == before)          // vecchia intatta
        #expect(!FileManager.default.fileExists(atPath: dst.path))           // nuova mai creata
        let parent = (try? FileManager.default.contentsOfDirectory(atPath: dst.deletingLastPathComponent().path)) ?? []
        #expect(parent.isEmpty)                                              // niente .partial
    }

    @Test func damagedCopyIsCaught() async throws {
        let env = try Env()
        _ = try await env.twoSnapshots()
        let dst = env.base.appendingPathComponent("esterno/Storico salvataggi")
        let corrupt = SaveBackupMigration.FileOps(copy: { a, b in
            try FileManager.default.copyItem(at: a, to: b)
            if b.lastPathComponent == "b.sav" { try Data("XX".utf8).write(to: b) }
        })
        #expect(throws: SaveBackupMigration.MigrationError.self) {
            try SaveBackupMigration.migrate(from: env.old, to: dst, forceCopy: true, ops: corrupt)
        }
        #expect(SaveBackupStore(root: env.old).list().count == 2)
    }

    @Test func refusesNestedAndNonEmptyDestinations() async throws {
        let env = try Env()
        _ = try await env.twoSnapshots()
        #expect(throws: SaveBackupMigration.MigrationError.nested) {
            try SaveBackupMigration.migrate(from: env.old, to: env.old.appendingPathComponent("dentro"))
        }
        #expect(throws: SaveBackupMigration.MigrationError.sameFolder) { try SaveBackupMigration.migrate(from: env.old, to: env.old) }
        let busy = env.base.appendingPathComponent("occupata")
        try FileManager.default.createDirectory(at: busy, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: busy.appendingPathComponent("altro.txt"))
        #expect(throws: SaveBackupMigration.MigrationError.self) { try SaveBackupMigration.migrate(from: env.old, to: busy) }
        #expect(SaveBackupStore(root: env.old).list().count == 2)
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock(); private var n = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
}
