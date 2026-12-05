import Testing
import Foundation
@testable import CartucciaCore

@Suite("Coda delle patch")
struct PatchQueueTests {
    static func f(_ n: String) -> URL { URL(fileURLWithPath: "/tmp/patch-test/" + n) }
    static let isROM: @Sendable (URL) -> Bool = { ["gba", "sfc", "nds"].contains($0.pathExtension.lowercased()) }

    @Test func oneROMOnePatchIsNotAQueue() {
        let q = PatchQueue(files: [Self.f("Gioco.gba"), Self.f("Traduzione.ips")], isROM: Self.isROM)
        #expect(!q.isQueue)
        #expect(q.rom == Self.f("Gioco.gba"))
        #expect(q.current == Self.f("Traduzione.ips"))
    }

    @Test func manyPatchesBecomeAQueueInOrder() {
        let q = PatchQueue(files: [Self.f("B.ups"), Self.f("Gioco.gba"), Self.f("A.bps"), Self.f("C.ips")], isROM: Self.isROM)
        #expect(q.isQueue)
        #expect(q.count == 3)
        #expect(q.patches.map(\.lastPathComponent) == ["B.ups", "A.bps", "C.ips"])
        #expect(q.rom?.lastPathComponent == "Gioco.gba")
        #expect(q.position == 1)
    }

    @Test func applyAndSkipAdvanceUntilFinished() {
        var q = PatchQueue(files: [Self.f("A.ips"), Self.f("B.ips"), Self.f("C.ips")], isROM: Self.isROM)
        #expect(q.rom == nil)
        q.setROM(Self.f("Base.sfc"))
        q.completeCurrent()
        #expect(q.position == 2 && q.current == Self.f("B.ips"))
        q.skip()
        #expect(q.current == Self.f("C.ips"))
        q.completeCurrent()
        #expect(q.isFinished && q.current == nil)
        #expect(q.applied == [Self.f("A.ips"), Self.f("C.ips")])
        #expect(q.skipped == [Self.f("B.ips")])
        #expect(q.rom == Self.f("Base.sfc"))   // la ROM base resta la stessa per tutta la coda
        q.skip()                                 // a coda finita non succede nulla
        #expect(q.skipped.count == 1 && q.position == 3)
    }

    @Test func duplicatesAndNonROMsAreIgnored() {
        let q = PatchQueue(files: [Self.f("A.ips"), Self.f("A.ips"), Self.f("leggimi.txt"), Self.f("B.xdelta")], isROM: Self.isROM)
        #expect(q.count == 2)
        #expect(q.rom == nil)
    }
}
