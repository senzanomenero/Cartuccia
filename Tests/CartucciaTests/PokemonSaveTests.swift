import Testing
import Foundation
@testable import CartucciaCore

@Suite("Salvataggi Pokémon")
struct PokemonSaveTests {
    /// Salvataggio Gen 3 finto: sezione 0 con nome «ASH» e 12 h 34 min, sezione 1 con squadra di 3 (Rosso Fuoco).
    func gen3(index: UInt32 = 5) -> Data {
        var d = [UInt8](repeating: 0, count: 0x20000)
        func put32(_ o: Int, _ v: UInt32) { for i in 0..<4 { d[o + i] = UInt8((v >> (8 * UInt32(i))) & 0xFF) } }
        for sec in 0..<14 {
            let o = sec * 0x1000
            d[o + 0xFF4] = UInt8(sec)
            put32(o + 0xFF8, 0x0801_2025)
            put32(o + 0xFFC, index)
        }
        d[0] = 0xBB; d[1] = 0xCD; d[2] = 0xC2; d[3] = 0xFF            // A S H
        d[0x0E] = 12; d[0x10] = 34; d[0x11] = 5
        put32(0xAC, 1)                                                // FRLG
        put32(0x1000 + 0x34, 3)                                       // squadra
        return Data(d)
    }

    @Test func readsGen3() {
        let s = PokemonSave.summary(gen3())
        #expect(s?.generation == 3)
        #expect(s?.trainer == "ASH")
        #expect(s?.hours == 12 && s?.minutes == 34)
        #expect(s?.team == 3)
        #expect(s?.badges == nil)        // medaglie solo per i titoli ufficiali
    }

    @Test func stripsDeSmuMEFooter() {
        let raw = Data([1, 2, 3]) + Data("|<--Snip above here to create a raw sav".utf8)
        #expect(PokemonSave.rawSave(raw) == Data([1, 2, 3]))
    }

    @Test func emptySaveIsNotRecognised() {
        #expect(PokemonSave.summary(Data(repeating: 0xFF, count: 0x80000)) == nil)
    }
}
