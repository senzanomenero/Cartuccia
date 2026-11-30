import Testing
@testable import CartucciaCore

@Suite("BIOS")
struct BIOSTests {
    let psx = BIOSCatalog.consoles.first { $0.id == "psx" }!.items[0]

    @Test func recognizedByHash() {
        let f = BIOSCatalog.Found(path: "/sdcard/ROMs/bin/scph5502.bin", size: 524288, md5: "32736f17079d0b2b7024407c39bd3050")
        #expect(BIOSCatalog.evaluate(psx, files: ["scph5502.bin": f]).status == .ok("Europa (SCPH-5502)"))
    }

    @Test func unknownAndWrongSize() {
        let a = BIOSCatalog.Found(path: "x/scph1001.bin", size: 524288, md5: "00000000000000000000000000000000")
        #expect(BIOSCatalog.evaluate(psx, files: ["scph1001.bin": a]).status == .unknownVersion)
        let b = BIOSCatalog.Found(path: "x/scph1001.bin", size: 1000, md5: nil)
        #expect(BIOSCatalog.evaluate(psx, files: ["scph1001.bin": b]).status == .wrongSize(1000))
        #expect(BIOSCatalog.evaluate(psx, files: [:]).status == .missing)
    }

    @Test func differentNameSameHash() {
        let f = BIOSCatalog.Found(path: "x/SCPH1001.BIN", size: 524288, md5: "924e392ed05558ffdb115408c263dccf")
        #expect(BIOSCatalog.evaluateByHash(psx, all: [f]) != nil)
    }
}
