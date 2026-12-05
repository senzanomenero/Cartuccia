import Testing
import Foundation
@testable import CartucciaCore

@Suite("Backup dei salvataggi")
struct SaveBackupTests {
    /// Thor finto (cartella) + storico, in una cartella temporanea che sparisce alla fine.
    final class Env {
        let base: URL
        let thor: URL
        let store: SaveBackupStore
        let io: LocalBackupIO
        init() throws {
            base = FileManager.default.temporaryDirectory.appendingPathComponent("SaveBackupTests-" + UUID().uuidString)
            thor = base.appendingPathComponent("thor")
            store = SaveBackupStore(root: base.appendingPathComponent("storico"))
            io = LocalBackupIO(root: thor)
            try FileManager.default.createDirectory(at: thor, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: base) }

        func put(_ remote: String, _ text: String, date: Date? = nil) throws {
            let u = io.url(remote)
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: u)
            if let date { try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: u.path) }
        }
        func read(_ remote: String) -> String? { (try? Data(contentsOf: io.url(remote))).map { String(decoding: $0, as: UTF8.self) } }
    }

    static let sources = [
        BackupSource(id: "retroarch", name: "RetroArch", paths: [
            BackupPath("/sdcard/RetroArch/saves", .saves),
            BackupPath("/sdcard/RetroArch/config", .settings),
        ]),
        BackupSource(id: "eden", name: "Eden", paths: [
            BackupPath("/sdcard/Android/data/dev.eden.eden_emulator/files/nand/user/save", .saves),
            BackupPath("/sdcard/Android/data/dev.eden.eden_emulator/files/config", .settings),
        ]),
        BackupSource(id: "romfolder", name: "Cartella ROM", paths: [
            BackupPath("/sdcard/ROMs", .saves, extensions: ["sav"], skipFolders: ["pokedaisy-backups"]),
        ]),
    ]

    func seed(_ env: Env) throws {
        try env.put("/sdcard/RetroArch/saves/mGBA/Pokemon Smeraldo.srm", "srm-1")
        try env.put("/sdcard/RetroArch/config/mGBA/mGBA.opt", "opt-1")
        try env.put("/sdcard/Android/data/dev.eden.eden_emulator/files/nand/user/save/0000/0100ABCD/slot", "eden-1")
        try env.put("/sdcard/Android/data/dev.eden.eden_emulator/files/config/config.ini", "ini-1")
        try env.put("/sdcard/ROMs/nds/Pokemon Platino.sav", "nds-1")
        try env.put("/sdcard/ROMs/nds/Pokemon Platino.nds", "ROM")                       // non è un salvataggio
        try env.put("/sdcard/ROMs/gba/pokedaisy-backups/x.sav", "vecchio")               // cartella saltata
        try env.put("/sdcard/RetroArch/saves/.1a2b3c4d.cartuccia-tmp", "temporaneo")    // mai copiato
    }

    @Test func createsSnapshotWithManifest() async throws {
        let env = try Env(); try seed(env)
        let s = try await env.store.create(io: env.io, sources: Self.sources, trigger: .manual)
        #expect(s.entries.count == 5)
        #expect(!s.entries.contains { $0.remote.hasSuffix(".nds") || $0.remote.contains("pokedaisy-backups") || $0.remote.contains("cartuccia-tmp") })
        #expect(Set(s.entries.filter { $0.kind == .settings }.map(\.source)) == ["retroarch", "eden"])
        let listed = env.store.list()
        #expect(listed.count == 1 && listed[0].id == s.id && listed[0].entries.map(\.sha1) == s.entries.map(\.sha1))
        for e in s.entries {
            #expect(FileManager.default.fileExists(atPath: env.store.folder(s).appendingPathComponent(e.local).path))
        }
    }

    @Test func missingPathsAreSkippedAndEmptyIsAnError() async throws {
        let env = try Env()
        await #expect(throws: SaveBackupError.nothingToBackUp) {
            try await env.store.create(io: env.io, sources: Self.sources, trigger: .manual)
        }
        #expect(env.store.list().isEmpty)
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: env.store.root.path)) ?? []
        #expect(leftovers.allSatisfy { !$0.hasSuffix(".partial") })
    }

    @Test func unchangedFilesAreHardLinked() async throws {
        let env = try Env(); try seed(env)
        let a = try await env.store.create(io: env.io, sources: Self.sources, trigger: .automatic, date: Date(timeIntervalSince1970: 1_000))
        try env.put("/sdcard/RetroArch/saves/mGBA/Pokemon Smeraldo.srm", "srm-2-più-lungo")
        let b = try await env.store.create(io: env.io, sources: Self.sources, trigger: .automatic, date: Date(timeIntervalSince1970: 2_000))
        func inode(_ s: BackupSnapshot, _ suffix: String) throws -> Int {
            let e = s.entries.first { $0.remote.hasSuffix(suffix) }!
            return try (FileManager.default.attributesOfItem(atPath: env.store.folder(s).appendingPathComponent(e.local).path)[.systemFileNumber] as! NSNumber).intValue
        }
        let (c1, c2, s1, s2) = (try inode(a, "config.ini"), try inode(b, "config.ini"), try inode(a, ".srm"), try inode(b, ".srm"))
        #expect(c1 == c2)
        #expect(s1 != s2)
        #expect(b.entries.first { $0.remote.hasSuffix(".srm") }!.sha1 != a.entries.first { $0.remote.hasSuffix(".srm") }!.sha1)
    }

    @Test func rotationKeepsPinned() async throws {
        let env = try Env(); try seed(env)
        var made: [BackupSnapshot] = []
        for i in 0..<6 {
            made.append(try await env.store.create(io: env.io, sources: Self.sources, trigger: .automatic,
                                                   date: Date(timeIntervalSince1970: Double(1_000 + i * 100))))
        }
        try env.store.setPinned(made[0].id, true)          // la più vecchia, fissata
        let gone = env.store.prune(keep: 3)
        #expect(gone.map(\.id) == [made[2].id, made[1].id])
        let left = env.store.list().map(\.id)
        #expect(left == [made[5].id, made[4].id, made[3].id, made[0].id])
        #expect(env.store.list().last?.pinned == true)
        // il file collegato resta leggibile anche dopo aver tolto la copia da cui era nato
        let e = env.store.list()[0].entries[0]
        #expect(FileManager.default.fileExists(atPath: env.store.folder(env.store.list()[0]).appendingPathComponent(e.local).path))
    }

    @Test func keepIsClamped() {
        #expect(BackupSettings(keep: 1).keep == 3)
        #expect(BackupSettings(keep: 99).keep == 50)
        var s = BackupSettings(keep: 10); s.keep = 0
        #expect(s.keep == 3)
    }

    @Test func automaticOncePerDay() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Rome")!
        let morning = cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 9))!
        let evening = cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 22))!
        let next = cal.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 0, minute: 5))!
        #expect(BackupSettings().automaticIsDue(now: morning, calendar: cal))
        let s = BackupSettings(lastAutomatic: morning)
        #expect(!s.automaticIsDue(now: evening, calendar: cal))
        #expect(s.automaticIsDue(now: next, calendar: cal))
        #expect(!BackupSettings(automatic: false).automaticIsDue(now: next, calendar: cal))
    }

    @Test func restoreSourceIsUndoable() async throws {
        let env = try Env(); try seed(env)
        let snap = try await env.store.create(io: env.io, sources: Self.sources, trigger: .manual, date: Date(timeIntervalSince1970: 1_000))
        // sul Thor la partita va avanti e si rovina la configurazione
        try env.put("/sdcard/RetroArch/saves/mGBA/Pokemon Smeraldo.srm", "srm-nuovo")
        try env.put("/sdcard/Android/data/dev.eden.eden_emulator/files/config/config.ini", "ini-nuovo")
        try FileManager.default.removeItem(at: env.io.url("/sdcard/RetroArch/config/mGBA/mGBA.opt"))
        try env.put("/sdcard/RetroArch/saves/mGBA/Altro.srm", "non nella copia")

        let r = try await env.store.restore(snap, scope: .source("retroarch"), io: env.io, sources: Self.sources,
                                            date: Date(timeIntervalSince1970: 2_000))
        #expect(r.restored == 2)
        #expect(env.read("/sdcard/RetroArch/saves/mGBA/Pokemon Smeraldo.srm") == "srm-1")
        #expect(env.read("/sdcard/RetroArch/config/mGBA/mGBA.opt") == "opt-1")
        #expect(r.created == ["/sdcard/RetroArch/config/mGBA/mGBA.opt"])
        #expect(env.read("/sdcard/Android/data/dev.eden.eden_emulator/files/config/config.ini") == "ini-nuovo")   // Eden non toccato
        #expect(env.read("/sdcard/RetroArch/saves/mGBA/Altro.srm") == "non nella copia")                         // niente cancellato
        // annulla: la copia di sicurezza rimette la partita andata avanti
        let undo = try #require(r.undo)
        #expect(undo.trigger == .beforeRestore && undo.entries.count == 1)
        _ = try await env.store.restore(undo, scope: .all, io: env.io, sources: Self.sources, date: Date(timeIntervalSince1970: 3_000))
        #expect(env.read("/sdcard/RetroArch/saves/mGBA/Pokemon Smeraldo.srm") == "srm-nuovo")
    }

    @Test func restoreSettingsOnly() async throws {
        let env = try Env(); try seed(env)
        let snap = try await env.store.create(io: env.io, sources: Self.sources, trigger: .manual)
        try env.put("/sdcard/RetroArch/saves/mGBA/Pokemon Smeraldo.srm", "srm-nuovo")
        try env.put("/sdcard/Android/data/dev.eden.eden_emulator/files/config/config.ini", "ini-nuovo")
        try env.put("/sdcard/RetroArch/config/mGBA/mGBA.opt", "opt-nuovo")
        #expect(env.store.plan(snap, scope: .settingsOnly(source: nil)).count == 2)
        #expect(env.store.plan(snap, scope: .settingsOnly(source: "eden")).count == 1)
        _ = try await env.store.restore(snap, scope: .settingsOnly(source: nil), io: env.io, sources: Self.sources)
        #expect(env.read("/sdcard/RetroArch/saves/mGBA/Pokemon Smeraldo.srm") == "srm-nuovo")
        #expect(env.read("/sdcard/Android/data/dev.eden.eden_emulator/files/config/config.ini") == "ini-1")
        #expect(env.read("/sdcard/RetroArch/config/mGBA/mGBA.opt") == "opt-1")
    }

    @Test func damagedSnapshotRestoresNothing() async throws {
        let env = try Env(); try seed(env)
        let snap = try await env.store.create(io: env.io, sources: Self.sources, trigger: .manual)
        let e = snap.entries.first { $0.remote.hasSuffix("config.ini") }!
        // rovina la copia (scrittura su un nuovo file: niente collegamenti toccati)
        let f = env.store.folder(snap).appendingPathComponent(e.local)
        try FileManager.default.removeItem(at: f)
        try Data("rovinato".utf8).write(to: f)
        try env.put("/sdcard/RetroArch/saves/mGBA/Pokemon Smeraldo.srm", "srm-nuovo")
        await #expect(throws: SaveBackupError.self) {
            _ = try await env.store.restore(snap, scope: .all, io: env.io, sources: Self.sources)
        }
        #expect(env.read("/sdcard/RetroArch/saves/mGBA/Pokemon Smeraldo.srm") == "srm-nuovo")
        #expect(env.store.list().count == 1)     // nessuna copia di sicurezza inutile
    }

    @Test func catalogHasTheThorEmulators() {
        let ids = SaveBackupCatalog.sources(romRoot: "/sdcard/ROMs").map(\.id)
        for id in ["retroarch", "eden", "aethersx2", "pokelock", "pokedaisy", "romfolder"] { #expect(ids.contains(id)) }
        let pokelock = SaveBackupCatalog.sources().first { $0.id == "pokelock" }!
        #expect(pokelock.paths[0].accepts("/sdcard/Android/data/com.pokelock.app/files/roms/Smeraldo.sav"))
        #expect(!pokelock.paths[0].accepts("/sdcard/Android/data/com.pokelock.app/files/roms/Smeraldo.gba"))
    }

    /// Conta i download: i file uguali alla copia precedente non devono passare da `fetch`.
    final class CountingIO: BackupIO, @unchecked Sendable {
        let inner: LocalBackupIO
        private let lock = NSLock()
        private var _fetched: [String] = []
        var fetched: [String] { lock.withLock { _fetched } }
        init(_ inner: LocalBackupIO) { self.inner = inner }
        func files(under path: String) async throws -> [BackupRemoteFile]? { try await inner.files(under: path) }
        func fetch(_ path: String, to local: URL) async throws {
            lock.withLock { _fetched.append(path) }
            try await inner.fetch(path, to: local)
        }
        func write(_ local: URL, to remote: String) async throws { try await inner.write(local, to: remote) }
    }

    @Test func incrementalBackupDownloadsOnlyChangedFiles() async throws {
        let env = try Env(); try seed(env)
        let io = CountingIO(env.io)
        let fixed = Date(timeIntervalSince1970: 1_700_000_000)
        for e in try await env.io.files(under: "/sdcard") ?? [] {
            try FileManager.default.setAttributes([.modificationDate: fixed], ofItemAtPath: env.io.url(e.path).path)
        }
        _ = try await env.store.create(io: io, sources: Self.sources, trigger: .automatic, date: Date(timeIntervalSince1970: 1_000))
        #expect(io.fetched.count == 5)

        // stessa dimensione ma data nuova: si riscarica; il resto no
        try env.put("/sdcard/RetroArch/saves/mGBA/Pokemon Smeraldo.srm", "srm-9", date: fixed.addingTimeInterval(60))
        // file nuovo
        try env.put("/sdcard/ROMs/gba/Nuovo.sav", "nuovo")
        let before = io.fetched.count
        let b = try await env.store.create(io: io, sources: Self.sources, trigger: .automatic, date: Date(timeIntervalSince1970: 2_000))
        let now = Set(io.fetched.dropFirst(before))
        #expect(now == ["/sdcard/RetroArch/saves/mGBA/Pokemon Smeraldo.srm", "/sdcard/ROMs/gba/Nuovo.sav"])
        #expect(b.entries.count == 6)

        // niente cambiato: nessun download, copia completa lo stesso
        let mid = io.fetched.count
        let c = try await env.store.create(io: io, sources: Self.sources, trigger: .automatic, date: Date(timeIntervalSince1970: 3_000))
        #expect(io.fetched.count == mid)
        #expect(c.entries.map(\.sha1) == b.entries.map(\.sha1))
        for e in c.entries {
            #expect(FileManager.default.fileExists(atPath: env.store.folder(c).appendingPathComponent(e.local).path))
        }
    }

    @Test func catalogCoversSaveStatesOfEveryEmulator() {
        let all = SaveBackupCatalog.sources()
        func states(_ id: String) -> [String] { all.first { $0.id == id }!.paths.filter { $0.kind == .states }.map(\.remote) }
        for id in ["retroarch", "aethersx2", "dolphin", "duckstation", "azahar", "melonds", "ppsspp"] {
            #expect(!states(id).isEmpty, "\(id) senza stati salvati")
        }
        #expect(states("dolphin").contains { $0.hasSuffix("/StateSaves") })
        #expect(states("duckstation").contains { $0.hasSuffix("/savestates") })
    }
}
