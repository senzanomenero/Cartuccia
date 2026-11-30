import Foundation
import Testing
@testable import CartucciaCore

@Suite("Integrità delle ROM")
struct RomIntegrityTests {
    func gbaHeader() -> [UInt8] {
        var h = [UInt8](repeating: 0, count: 0x200)
        for (i, c) in "POKEMON".utf8.enumerated() { h[0xA0 + i] = c }
        h[0xB2] = 0x96
        var sum = 0
        for i in 0xA0...0xBC { sum -= Int(h[i]) }
        h[0xBD] = UInt8(truncatingIfNeeded: sum - 0x19)
        return h
    }

    @Test func gbaChecksum() {
        let h = gbaHeader()
        #expect(RomIntegrity.check(ext: "gba", head: Data(h), fileSize: 16_777_216) == .ok("intestazione e somma di controllo corrette"))
        var bad = h; bad[0xA3] ^= 0xFF
        if case .broken = RomIntegrity.check(ext: "gba", head: Data(bad), fileSize: 16_777_216) {} else { Issue.record("doveva essere rovinata") }
    }

    @Test func ndsTruncated() {
        var h = [UInt8](repeating: 0, count: 0x200)
        let used: UInt32 = 64 * 1_048_576
        withUnsafeBytes(of: used.littleEndian) { for (i, b) in $0.enumerated() { h[0x80 + i] = b } }
        let crc = RomIntegrity.crc16(Array(h[0..<0x15E]))
        h[0x15E] = UInt8(crc & 0xFF); h[0x15F] = UInt8(crc >> 8)
        #expect(RomIntegrity.check(ext: "nds", head: Data(h), fileSize: Int64(used)) == .ok("intestazione corretta, file completo"))
        if case .broken(let m) = RomIntegrity.check(ext: "nds", head: Data(h), fileSize: Int64(used) - 10_000_000) {
            #expect(m.hasPrefix("file troncato"))
        } else { Issue.record("doveva risultare troncato") }
    }

    @Test func nspIndex() {
        var h = [UInt8](repeating: 0, count: 0x200)
        for (i, c) in "PFS0".utf8.enumerated() { h[i] = c }
        h[4] = 1                 // un file
        h[8] = 0x10              // tabella dei nomi
        let len: UInt64 = 1_000_000
        withUnsafeBytes(of: len.littleEndian) { for (i, b) in $0.enumerated() { h[0x10 + 8 + i] = b } }
        let full = Int64(0x10 + 24 + 0x10) + Int64(len)
        if case .ok = RomIntegrity.check(ext: "nsp", head: Data(h), fileSize: full) {} else { Issue.record("NSP completo") }
        if case .broken = RomIntegrity.check(ext: "nsp", head: Data(h), fileSize: full - 1) {} else { Issue.record("NSP troncato") }
    }

    @Test func zipTail() {
        let tail = Data([0, 0, 0x50, 0x4B, 5, 6] + [UInt8](repeating: 0, count: 18))
        if case .ok = RomIntegrity.check(ext: "zip", head: Data(), tail: tail, fileSize: 100) {} else { Issue.record("zip valido") }
        if case .broken = RomIntegrity.check(ext: "zip", head: Data(), tail: Data(repeating: 1, count: 100), fileSize: 100) {} else { Issue.record("zip rotto") }
    }

    @Test func unknownFormat() {
        if case .unknown = RomIntegrity.check(ext: "pbp", head: Data([1, 2, 3]), fileSize: 3) {} else { Issue.record("non controllabile") }
        if case .broken = RomIntegrity.check(ext: "gba", head: Data(), fileSize: 0) {} else { Issue.record("vuoto") }
    }
}
