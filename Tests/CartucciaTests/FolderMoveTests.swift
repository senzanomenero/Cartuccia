import Testing
import Foundation
@testable import ADBKit
@testable import CartucciaCore

/// «Sposta sul Mac» di una cartella: con QUALSIASI difetto della copia il Thor (qui una cartella del Mac) resta intatto.
@Suite("Sposta sul Mac: cartelle")
struct FolderMoveTests {
    final class Fake {
        let base: URL, source: URL, local: URL
        var removed: [String] = []
        let fm = FileManager.default

        init() throws {
            base = fm.temporaryDirectory.appendingPathComponent("cartuccia-move-\(UUID().uuidString)")
            source = base.appendingPathComponent("Thor/com.esempio.app"); local = base.appendingPathComponent("Mac/com.esempio.app")
            try fm.createDirectory(at: source.appendingPathComponent("files/vuota"), withIntermediateDirectories: true)
            try fm.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
            for (n, t) in [("a.bin", String(repeating: "x", count: 5000)), ("files/b.txt", "ciao"), ("files/zero", ""),
                           ("files/$(touch x) 'q'.sav", "salvataggio"), ("files/Pokémon.sav", "dati"), ("files/riga\nnuova", "n")] {
                try Data(t.utf8).write(to: source.appendingPathComponent(n))
            }
        }
        deinit { try? fm.removeItem(at: base) }

        var device: FolderMove.Device {
            FolderMove.Device(
                list: { [fm] dir in
                    try fm.contentsOfDirectory(atPath: dir).map { n in
                        let a = try fm.attributesOfItem(atPath: dir + "/" + n)
                        let type = a[.type] as? FileAttributeType
                        let mode: UInt32 = type == .typeDirectory ? 0o040755 : type == .typeSymbolicLink ? 0o120777 : 0o100644
                        return RemoteEntry(name: n, path: dir + "/" + n, mode: mode, size: (a[.size] as? NSNumber)?.int64Value ?? 0,
                                           modified: a[.modificationDate] as? Date ?? .distantPast)
                    }
                },
                count: { [fm] dir in (fm.enumerator(atPath: dir)?.allObjects ?? []).count },
                pull: { [fm] p, u in try fm.copyItem(atPath: p, toPath: u.path) },
                sha1: { paths in
                    var r: [String: String] = [:]
                    for p in paths { r[p] = try FolderMove.sha1(URL(fileURLWithPath: p)) }
                    return r
                },
                removeFiles: { [unowned self] ps in for p in ps { removed.append(p); try fm.removeItem(atPath: p) } },
                removeEmptyFolders: { [unowned self] ps in
                    for p in ps {
                        guard rmdir(p) == 0 else { throw ADBError.failed("rmdir: \(p)") }
                        removed.append(p)
                    }
                })
        }

        func snapshot() -> [String: Data?] {
            var r: [String: Data?] = [:]
            for p in fm.enumerator(atPath: source.path)?.allObjects as? [String] ?? [] { r[p] = fm.contents(atPath: source.path + "/" + p) }
            return r
        }
        func edit(_ name: String, _ f: (inout Data) -> Void) throws {
            let u = local.appendingPathComponent(name)
            var d = try Data(contentsOf: u); f(&d); try d.write(to: u)
        }
    }

    /// Lo spostamento deve fallire e non eliminare niente.
    private func refuses(_ f: Fake, _ d: FolderMove.Device, _ why: Comment) {
        let before = f.snapshot()
        #expect(throws: (any Error).self, why) { try FolderMove.run(d, from: f.source.path, to: f.local) }
        #expect(f.removed.isEmpty, why)
        #expect(f.snapshot() == before, why)
    }

    @Test func identicalCopyMovesEverything() throws {
        let f = try Fake(); let before = f.snapshot()
        try FolderMove.run(f.device, from: f.source.path, to: f.local)
        #expect(!f.fm.fileExists(atPath: f.source.path))
        for (p, d) in before { #expect(f.fm.contents(atPath: f.local.path + "/" + p) == d, "\(p)") }
        #expect(f.fm.fileExists(atPath: f.local.path + "/files/vuota"))
    }

    @Test func oneMissingFile() throws {
        for name in ["a.bin", "files/zero", "files/b.txt"] {
            let f = try Fake(); var d = f.device
            let pull = d.pull
            d.pull = { p, u in if !p.hasSuffix(name) { try pull(p, u) } }
            refuses(f, d, "manca \(name)")
        }
    }

    @Test func aFewBytesMissing() throws {
        for cut in [1, 3, 4999] {
            let f = try Fake(); var d = f.device
            let pull = d.pull
            d.pull = { p, u in
                try pull(p, u)
                if p.hasSuffix("a.bin") { try f.edit("a.bin") { $0.removeLast(cut) } }
            }
            refuses(f, d, "tagliati \(cut) byte")
        }
    }

    @Test func sameSizeButOneByteDifferent() throws {
        let f = try Fake(); var d = f.device
        let pull = d.pull
        d.pull = { p, u in
            try pull(p, u)
            if p.hasSuffix("a.bin") { try f.edit("a.bin") { $0[2500] = 0x79 } }
        }
        refuses(f, d, "un byte diverso")
    }

    @Test func extraBytesOrExtraFile() throws {
        let f = try Fake(); var d = f.device
        let pull = d.pull
        d.pull = { p, u in try pull(p, u); if p.hasSuffix("b.txt") { try f.edit("files/b.txt") { $0.append(0) } } }
        refuses(f, d, "un byte in più")
        let g = try Fake(); var e = g.device
        let pull2 = e.pull
        e.pull = { p, u in try pull2(p, u); try Data().write(to: g.local.appendingPathComponent("intruso")) }
        refuses(g, e, "un file in più")
    }

    @Test func hashMissingWrongOrUnreadable() throws {
        let f = try Fake(); var d = f.device
        let sha = d.sha1
        d.sha1 = { var r = try sha($0); r.removeValue(forKey: f.source.path + "/files/b.txt"); return r }
        refuses(f, d, "impronta mancante")
        let g = try Fake(); var e = g.device
        e.sha1 = { _ in [:] }
        refuses(g, e, "nessuna impronta")
        let h = try Fake(); var k = h.device
        k.sha1 = { ps in Dictionary(uniqueKeysWithValues: ps.map { ($0, "") }) }
        refuses(h, k, "impronte vuote")
        let i = try Fake(); var j = i.device
        j.sha1 = { _ in throw ADBError.connectionClosed }
        refuses(i, j, "Thor scollegato durante la verifica")
    }

    @Test func unreadableOrIncompleteListing() throws {
        let f = try Fake(); var d = f.device
        let list = d.list
        d.list = { try list($0).filter { $0.name != "b.txt" } }       // una voce saltata dall'elenco
        refuses(f, d, "elenco incompleto")
        let g = try Fake(); var e = g.device
        e.list = { p in if p.hasSuffix("/files") { throw ADBError.remote(path: p, errno: 13) }; return try g.device.list(p) }
        refuses(g, e, "cartella non leggibile")
        let h = try Fake(); var k = h.device
        k.count = { _ in throw ADBError.failed("Permission denied") }
        refuses(h, k, "conteggio non riuscito")
        // una cartella illeggibile che risponde «vuota»
        let i = try Fake(); var j = i.device
        let list3 = j.list
        j.list = { $0.hasSuffix("/files") ? [] : try list3($0) }
        refuses(i, j, "cartella che sembra vuota")
    }

    @Test func linksAndUnreadableNames() throws {
        let f = try Fake()
        try f.fm.createSymbolicLink(atPath: f.source.path + "/link", withDestinationPath: "/etc/hosts")
        refuses(f, f.device, "collegamento")
        let g = try Fake(); var d = g.device
        let list = d.list
        d.list = { try list($0).map { var e = $0; if e.name == "b.txt" { e.name = "b\u{FFFD}.txt" }; return e } }
        refuses(g, d, "nome illeggibile")
    }

    @Test func pullFailsHalfway() throws {
        let f = try Fake(); var d = f.device
        let pull = d.pull; var n = 0
        d.pull = { p, u in n += 1; if n == 3 { throw ADBError.connectionClosed }; try pull(p, u) }
        refuses(f, d, "copia interrotta")
    }

    @Test func sourceChangesDuringTheCopy() throws {
        let f = try Fake(); var d = f.device
        let sha = d.sha1
        d.sha1 = { ps in
            let r = try sha(ps)
            try Data("nuovo".utf8).write(to: f.source.appendingPathComponent("files/arrivato-dopo"))
            return r
        }
        #expect(throws: (any Error).self) { try FolderMove.run(d, from: f.source.path, to: f.local) }
        #expect(f.removed.isEmpty)
    }

    /// Un file comparso dopo l'ultima verifica non viene toccato: la sua cartella non è vuota e resta.
    @Test func lastMinuteFileSurvives() throws {
        let f = try Fake(); var d = f.device
        let rm = d.removeFiles
        d.removeFiles = { ps in
            try Data("nuovo".utf8).write(to: f.source.appendingPathComponent("files/ultimo-minuto"))
            try rm(ps)
        }
        #expect(throws: (any Error).self) { try FolderMove.run(d, from: f.source.path, to: f.local) }
        #expect(f.fm.contents(atPath: f.source.path + "/files/ultimo-minuto") == Data("nuovo".utf8))
    }

    @Test func neverOverwritesOnTheMacNorTouchesProtectedFolders() throws {
        let f = try Fake()
        try f.fm.createDirectory(at: f.local, withIntermediateDirectories: true)
        refuses(f, f.device, "già sul Mac")
        let g = try Fake()
        #expect(throws: (any Error).self) { try FolderMove.run(g.device, from: "/sdcard/./ROMs", to: g.local) }
    }

    @Test func commandsAreSafe() throws {
        let p = "/sdcard/Android/data/a'b; rm -rf /"
        #expect(FolderMove.countCommand(p).contains(AndroidShell.quote(p)))
        #expect(try FolderMove.parseCount("100\n23\n") == 123)
        #expect(try FolderMove.parseCount("") == 0)
        #expect(throws: (any Error).self) { try FolderMove.parseCount("find: permesso negato") }
        #expect(FolderMove.removeScripts(["/a b", "/c'd"]) == ["rm -f -- '/a b' && rm -f -- '/c'\\''d'"])
        #expect(FolderMove.parseSHA1("S|0|\(String(repeating: "A", count: 40))\nS|1|\nS|9|x", paths: ["/a", "/b"])
                == ["/a": String(repeating: "a", count: 40)])
    }
}
