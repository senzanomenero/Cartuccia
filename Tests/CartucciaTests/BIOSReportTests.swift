import Testing
import Foundation
@testable import CartucciaCore

@Suite("BIOS: elenco completo per console")
struct BIOSReportTests {
    static var ds: BIOSCatalog.Console { BIOSCatalog.consoles.first { $0.id == "nds" }! }

    @Test func partialDSShowsPresentAndMissing() {
        let bios9 = BIOSCatalog.Found(path: "/sdcard/ROMs/bin/bios9.bin", size: 4096, md5: "a392174eb3e572fed6447e956bde4b25")
        let r = BIOSCatalog.report(Self.ds, files: ["bios9.bin": bios9], all: [bios9])
        #expect(r.map(\.name) == ["bios7.bin", "bios9.bin", "firmware.bin"])
        #expect(r[0].state == .missing(optional: true))
        #expect(r[1].state.isPresent)
        #expect(r[2].state == .missing(optional: true))
        #expect(r.filter(\.state.isPresent).count == 1)
    }

    @Test func renamedBIOSIsFoundByHash() {
        let odd = BIOSCatalog.Found(path: "/sdcard/ROMs/bin/ARM7.BIN", size: 16384, md5: "df692a80a5b1bc90728bc3dfc76cd948")
        let r = BIOSCatalog.report(Self.ds, files: ["arm7.bin": odd], all: [odd])
        #expect(r[0].state == .foundAs("ARM7.BIN"))
    }

    @Test func nothingPresentListsEveryFile() {
        let r = BIOSCatalog.report(Self.ds, files: [:], all: [])
        #expect(r.count == 3 && r.allSatisfy { !$0.state.isPresent })
    }
}
