import Testing
import Foundation
@testable import CartucciaCore

@Suite("Patch delle ROM e ZIP delle cartucce")
struct RomPatchTests {
    // MARK: costruttori minimi di patch (per i test)

    static func varint(_ v: Int) -> [UInt8] {
        var data = v, out: [UInt8] = []
        while true {
            let x = UInt8(data & 0x7F)
            data >>= 7
            if data == 0 { out.append(0x80 | x); break }
            out.append(x)
            data -= 1
        }
        return out
    }
    static func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)] }
    static func withFooter(_ body: [UInt8], _ src: [UInt8], _ dst: [UInt8]) -> Data {
        var b = body + le32(CRC32.checksum(src[...])) + le32(CRC32.checksum(dst[...]))
        b += le32(CRC32.checksum(b[...]))
        return Data(b)
    }

    /// UPS: un solo blocco XOR che copre tutto il file.
    static func ups(_ src: [UInt8], _ dst: [UInt8]) -> Data {
        var b = Array("UPS1".utf8) + varint(src.count) + varint(dst.count)
        var pos = 0
        while pos < dst.count {
            var start = pos
            while start < dst.count, (start < src.count ? src[start] : 0) == dst[start] { start += 1 }
            if start >= dst.count { break }
            b += varint(start - pos)
            var k = start
            while k < dst.count, (k < src.count ? src[k] : 0) != dst[k] { b.append((k < src.count ? src[k] : 0) ^ dst[k]); k += 1 }
            b.append(0)
            pos = k + 1
        }
        return withFooter(b, src, dst)
    }

    /// BPS: SourceRead per i byte uguali, TargetRead per gli altri, più un TargetCopy finale (ripete il primo byte).
    static func bps(_ src: [UInt8], _ dst: [UInt8]) -> Data {
        var b = Array("BPS1".utf8) + varint(src.count) + varint(dst.count) + varint(0)
        var i = 0
        while i < dst.count {
            var j = i
            if i < src.count && src[i] == dst[i] {
                while j < dst.count, j < src.count, src[j] == dst[j] { j += 1 }
                b += varint(((j - i - 1) << 2) | 0)
            } else {
                while j < dst.count, !(j < src.count && src[j] == dst[j]) { j += 1 }
                b += varint(((j - i - 1) << 2) | 1) + dst[i..<j]
            }
            i = j
        }
        return withFooter(b, src, dst)
    }

    let rom: [UInt8] = Array("Una ROM di prova con qualche byte.".utf8)
    var hacked: [UInt8] { var h = rom; h[4] = UInt8(ascii: "r"); h[5] = UInt8(ascii: "o"); h += Array(" Tradotta!".utf8); return h }

    @Test func crc32KnownValue() {
        #expect(CRC32.checksum(Data("123456789".utf8)) == 0xCBF43926)
    }

    @Test func ips() throws {
        var p = Array("PATCH".utf8)
        p += [0, 0, 4, 0, 2] + Array("ro".utf8)                     // scrittura
        p += [0, 0, 0, 0, 0, 0, 3, UInt8(ascii: "X")]               // RLE: 3 volte X all'inizio
        p += Array("EOF".utf8)
        let out = try RomPatch.apply(Data(p), to: Data(rom))
        #expect(String(decoding: out, as: UTF8.self) == "XXX roM di prova con qualche byte.")
        // estensione con troncamento
        let t = try RomPatch.apply(Data(Array("PATCH".utf8) + Array("EOF".utf8) + [0, 0, 3]), to: Data(rom))
        #expect(t.count == 3)
        #expect(throws: RomPatch.PatchError.corrupt) { try RomPatch.apply(Data(Array("PATCH".utf8) + [0, 0]), to: Data(rom)) }
    }

    @Test func ups() throws {
        let p = Self.ups(rom, hacked)
        #expect(try RomPatch.apply(p, to: Data(rom)) == Data(hacked))
        var other = rom; other[0] = 0
        #expect(throws: RomPatch.PatchError.self) { try RomPatch.apply(p, to: Data(other)) }
    }

    @Test func bps() throws {
        let p = Self.bps(rom, hacked)
        #expect(RomPatch.format(of: p) == .bps)
        #expect(try RomPatch.apply(p, to: Data(rom)) == Data(hacked))
    }

    @Test func bpsWrongSourceSaysWhy() throws {
        let p = Self.bps(rom, hacked)
        var other = rom; other[1] ^= 0xFF
        do { _ = try RomPatch.apply(p, to: Data(other)); Issue.record("doveva fermarsi") }
        catch RomPatch.PatchError.sourceMismatch(let e, let a) {
            #expect(e == CRC32.checksum(rom[...]) && a == CRC32.checksum(other[...]))
        }
    }

    @Test func corruptPatchIsRefused() {
        var p = [UInt8](Self.bps(rom, hacked)); p[6] ^= 0x55
        #expect(throws: RomPatch.PatchError.corrupt) { try RomPatch.apply(Data(p), to: Data(rom)) }
    }

    @Test func snesHeaderIsRetried() throws {
        let p = Self.ups(rom, hacked)
        let headered = [UInt8](repeating: 0, count: 512) + rom + [UInt8](repeating: 0xFF, count: 1024 - rom.count)
        let src = Array(headered[512...])
        let p2 = Self.ups(src, hacked)
        #expect(try RomPatch.apply(p2, to: Data(headered)) == Data(hacked))
        #expect(try RomPatch.apply(p, to: Data(rom)) == Data(hacked))
    }

    @Test func formatsAndNames() {
        #expect(RomPatch.format(of: Data([0xD6, 0xC3, 0xC4, 0])) == .xdelta)
        #expect(RomPatch.format(of: Data("ciao".utf8)) == nil)
        #expect(throws: RomPatch.PatchError.needsTool) { try RomPatch.apply(Data([0xD6, 0xC3, 0xC4, 0]), to: Data(rom)) }
        #expect(RomPatch.outputName(rom: "Pokemon - FireRed (USA).gba", patch: "Pokemon Radical Red.ups") == "Pokemon Radical Red.gba")
        #expect(RomPatch.outputName(rom: "Gioco.sfc", patch: "Gioco.ips") == "Gioco (patched).sfc")
        #expect(RomPatch.xdeltaArguments(patch: "/p.xdelta", rom: "/r.nds", output: "/o.nds") == ["-d", "-f", "-s", "/r.nds", "/p.xdelta", "/o.nds"])
    }

    // MARK: verifica istantanea

    @Test func checkBeforeApplying() {
        let p = Self.ups(rom, hacked)
        if case .compatible(.ups, _) = RomPatch.check(p, rom: Data(rom), hasXdelta: false) {} else { Issue.record("UPS compatibile") }
        var other = rom; other[0] ^= 1
        if case .incompatible = RomPatch.check(p, rom: Data(other), hasXdelta: false) {} else { Issue.record("CRC32 diverso") }
        let b = Self.bps(rom, hacked)
        if case .compatible(.bps, _) = RomPatch.check(b, rom: Data(rom), hasXdelta: false) {} else { Issue.record("BPS compatibile") }
        // intestazione SNES da 512 byte
        let headered = [UInt8](repeating: 0, count: 512) + rom + [UInt8](repeating: 0xFF, count: 1024 - rom.count)
        let p2 = Self.ups(Array(headered[512...]), hacked)
        if case .compatible = RomPatch.check(p2, rom: Data(headered), hasXdelta: false) {} else { Issue.record("senza intestazione") }
        // patch rovinata
        var bad = [UInt8](b); bad[6] ^= 0x55
        if case .incompatible = RomPatch.check(Data(bad), rom: Data(rom), hasXdelta: false) {} else { Issue.record("rovinata") }
        // IPS: struttura
        let ips = Data(Array("PATCH".utf8) + [0, 0, 4, 0, 2] + Array("ro".utf8) + Array("EOF".utf8))
        if case .compatible(.ips, _) = RomPatch.check(ips, rom: Data(rom), hasXdelta: false) {} else { Issue.record("IPS") }
        if case .incompatible = RomPatch.check(Data(Array("PATCH".utf8) + [0, 0]), rom: Data(rom), hasXdelta: false) {} else { Issue.record("IPS rotta") }
        // xdelta: dipende dallo strumento
        let x = Data([0xD6, 0xC3, 0xC4, 0])
        #expect(RomPatch.check(x, rom: Data(rom), hasXdelta: false) == .needsTool)
        if case .compatible(.xdelta, _) = RomPatch.check(x, rom: Data(rom), hasXdelta: true) {} else { Issue.record("xdelta") }
        #expect(RomPatch.isPatchFile("Hack.BPS") && !RomPatch.isPatchFile("Gioco.gba"))
    }

    // MARK: ZIP delle cartucce

    func choice(_ ext: String, _ folder: String, supported: [String], enabled: Bool) -> ConversionChoice? {
        var s = ConversionSettings()
        if enabled, let r = ConversionConfig.default.rules.first(where: { $0.id == "cart-zip" }) { s.set(r, folder: folder, enabled: true) }
        return ConversionPlanner.choice(for: ext, folder: folder, supported: supported, config: .default, settings: s)
    }

    @Test func cartZipIsOptionalAndNeedsZipSupport() {
        let c = choice("sfc", "snes", supported: ["sfc", "zip"], enabled: false)
        #expect(c?.rule.id == "cart-zip" && c?.necessary == false && c?.enabled == false)    // spenta di base
        #expect(choice("sfc", "snes", supported: ["sfc", "zip"], enabled: true)?.enabled == true)
        // la cartella non accetta .zip: nessuna proposta
        #expect(choice("sfc", "snes", supported: ["sfc"], enabled: true) == nil)
        // mai per i dischi
        #expect(choice("iso", "psx", supported: ["iso", "zip"], enabled: true)?.rule.id != "cart-zip")
        // mai per GBA e DS (melonDS standalone, PokeDaisy), nemmeno accesa a mano
        #expect(choice("gba", "gba", supported: ["gba", "zip"], enabled: true) == nil)
        #expect(choice("nds", "nds", supported: ["nds", "zip"], enabled: true) == nil)
        #expect(!ConversionConfig.default.rules.first { $0.id == "cart-zip" }!.applies(toSystem: "gba"))
    }

    @Test func zipsStayZippedWhenCartZipIsOn() {
        #expect(choice("zip", "snes", supported: ["sfc", "zip"], enabled: false)?.rule.id == "extract-archives")
        #expect(choice("zip", "snes", supported: ["sfc", "zip"], enabled: true) == nil)
        // GBA: gli zip si estraggono sempre (la regola ZIP non vale lì)
        #expect(choice("zip", "gba", supported: ["gba", "zip"], enabled: true)?.rule.id == "extract-archives")
        #expect(choice("zip", "mame", supported: ["zip"], enabled: false) == nil)
    }
}
