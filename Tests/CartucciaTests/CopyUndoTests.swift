import Testing
import Foundation
@testable import ADBKit
@testable import CartucciaCore

@Suite("Annulla copia")
struct CopyUndoTests {
    final class Fake {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-undo-\(UUID().uuidString)")
        let fm = FileManager.default
        var items: [CopyUndo.Item] = []
        init() throws {
            for d in ["mac", "thor/nuova"] { try fm.createDirectory(at: base.appendingPathComponent(d), withIntermediateDirectories: true) }
            for n in ["a.gba", "nuova/Link's $(x).gba", "nuova/c.gba"] {
                let l = base.appendingPathComponent("mac/" + (n as NSString).lastPathComponent).path, r = base.appendingPathComponent("thor/" + n).path
                let d = Data("contenuto di \(n)".utf8)
                fm.createFile(atPath: l, contents: d); fm.createFile(atPath: r, contents: d)
                items.append(.init(local: l, remote: r, size: Int64(d.count)))
            }
        }
        deinit { try? fm.removeItem(at: base) }
        var folder: String { base.appendingPathComponent("thor/nuova").path }
        var device: CopyUndo.Device {
            .init(size: { [fm] p in (try? fm.attributesOfItem(atPath: p)[.size] as? NSNumber)?.int64Value },
                  sha1: { ps in Dictionary(uniqueKeysWithValues: try ps.map { ($0, try FolderMove.sha1(URL(fileURLWithPath: $0))) }) },
                  removeFile: { [fm] in try fm.removeItem(atPath: $0) },
                  removeEmptyFolder: { if rmdir($0) != 0 { throw ADBError.failed("non vuota") } })
        }
    }

    @Test func removesOnlyWhatWasCopied() throws {
        let f = try Fake()
        let other = f.folder + "/già lì.gba"; f.fm.createFile(atPath: other, contents: Data("x".utf8))
        let r = try CopyUndo.run(f.device, items: f.items, folders: [f.folder])
        #expect(r.removed.count == 3 && r.kept.isEmpty)
        #expect(f.fm.fileExists(atPath: other))          // la cartella non era vuota: resta
        for i in f.items { #expect(f.fm.fileExists(atPath: i.local)); #expect(!f.fm.fileExists(atPath: i.remote)) }
    }

    @Test func emptyCreatedFolderIsRemoved() throws {
        let f = try Fake()
        _ = try CopyUndo.run(f.device, items: f.items, folders: [f.folder])
        #expect(!f.fm.fileExists(atPath: f.folder))
    }

    @Test func keepsWhatChangedOrCannotBeVerified() throws {
        // cambiato sul Thor (stessa dimensione)
        var f = try Fake()
        var d = try Data(contentsOf: URL(fileURLWithPath: f.items[0].remote)); d[0] ^= 1; try d.write(to: URL(fileURLWithPath: f.items[0].remote))
        var r = try CopyUndo.run(f.device, items: f.items, folders: [])
        #expect(r.kept == [f.items[0]] && f.fm.fileExists(atPath: f.items[0].remote))
        // cresciuto sul Thor (un salvataggio, per esempio)
        f = try Fake(); d = try Data(contentsOf: URL(fileURLWithPath: f.items[1].remote)) + [0]; try d.write(to: URL(fileURLWithPath: f.items[1].remote))
        r = try CopyUndo.run(f.device, items: f.items, folders: [])
        #expect(r.kept == [f.items[1]])
        // originale sparito dal Mac
        f = try Fake(); try f.fm.removeItem(atPath: f.items[2].local)
        r = try CopyUndo.run(f.device, items: f.items, folders: [f.folder])
        #expect(r.kept == [f.items[2]] && f.fm.fileExists(atPath: f.items[2].remote))
        // originale cambiato sul Mac
        f = try Fake(); try Data("altro".utf8).write(to: URL(fileURLWithPath: f.items[0].local))
        #expect(try CopyUndo.run(f.device, items: f.items, folders: []).kept == [f.items[0]])
        // impronta assente
        f = try Fake(); var dev = f.device; dev.sha1 = { _ in [:] }
        r = try CopyUndo.run(dev, items: f.items, folders: [f.folder])
        #expect(r.removed.isEmpty && f.fm.fileExists(atPath: f.items[0].remote))
    }

    @Test func stopsIfTheThorDisconnects() throws {
        let f = try Fake(); var dev = f.device
        dev.sha1 = { _ in throw ADBError.connectionClosed }
        #expect(throws: (any Error).self) { try CopyUndo.run(dev, items: f.items, folders: [f.folder]) }
        for i in f.items { #expect(f.fm.fileExists(atPath: i.remote)) }
    }
}
