import Foundation
import Testing
@testable import CartucciaCore

/// Cartella temporanea con file sintetici.
final class Fixtures {
    let dir: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cartuccia-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: dir) }

    @discardableResult
    func file(_ name: String, _ bytes: [UInt8]) throws -> URL {
        let u = dir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: u)
        return u
    }

    @discardableResult
    func text(_ name: String, _ s: String) throws -> URL { try file(name, Array(s.utf8)) }

    /// Buffer di `size` byte con `patch` scritti agli offset indicati.
    static func blob(_ size: Int, _ patches: [(Int, [UInt8])]) -> [UInt8] {
        var b = [UInt8](repeating: 0, count: size)
        for (o, p) in patches { b.replaceSubrange(o..<(o + p.count), with: p) }
        return b
    }

    /// ISO9660 minimale (settori da 2048) con un solo file nella radice.
    static func iso(fileName: String, content: String) -> [UInt8] {
        let ss = 2048
        var b = [UInt8](repeating: 0, count: ss * 24)
        func le32(_ v: Int, at o: Int) { for i in 0..<4 { b[o + i] = UInt8((v >> (8 * i)) & 0xFF) } }
        // Primary Volume Descriptor al settore 16
        let pvd = 16 * ss
        b[pvd] = 1
        b.replaceSubrange((pvd + 1)..<(pvd + 6), with: Array("CD001".utf8))
        // record della radice (offset 156): LBA 20, lunghezza 2048
        le32(20, at: pvd + 158)
        le32(ss, at: pvd + 166)
        // directory radice al settore 20
        let name = Array((fileName + ";1").utf8)
        let rec = 20 * ss
        b[rec] = UInt8(33 + name.count + (name.count % 2 == 0 ? 1 : 0))
        le32(21, at: rec + 2)
        le32(content.utf8.count, at: rec + 10)
        b[rec + 32] = UInt8(name.count)
        b.replaceSubrange((rec + 33)..<(rec + 33 + name.count), with: name)
        // contenuto del file al settore 21
        let c = Array(content.utf8)
        b.replaceSubrange((21 * ss)..<(21 * ss + c.count), with: c)
        return b
    }
}

@Suite("Riconoscimento console")
struct DetectorTests {
    let det = Detector(rules: .default)

    @Test(arguments: [
        ("Pokemon Smeraldo.gba", "gba"), ("Zelda.sfc", "snes"), ("Mario.Z64", "n64"),
        ("Sonic.md", "megadrive"), ("Game.nsz", "switch"), ("Game.3ds", "n3ds"), ("x.lnx", "atarilynx"),
        ("x.vpk", "psvita"), ("x.cso", "psp"), ("x.gdi", "dreamcast"),
    ])
    func uniqueExtension(name: String, expected: String) throws {
        let f = try Fixtures()
        let u = try f.file(name, [0])
        let d = det.detect(u)
        #expect(d.candidates == [expected])
        #expect(d.confidence == .certain)
    }

    @Test func ambiguousExtension() throws {
        let f = try Fixtures()
        #expect(det.detect(try f.file("x.pbp", [0])).candidates == ["psx", "psp"])
        #expect(det.detect(try f.file("x.ngc", [0])).candidates == ["ngp"])
    }

    @Test func unknownExtension() throws {
        let f = try Fixtures()
        let d = det.detect(try f.file("x.qqq", [0]))
        #expect(d.confidence == .unknown)
        #expect(d.note.contains(".qqq"))
    }

    @Test func wiiAndGameCubeMagic() throws {
        let f = try Fixtures()
        let wii = try f.file("w.iso", Fixtures.blob(8192, [(0x18, [0x5D, 0x1C, 0x9E, 0xA3])]))
        let gc = try f.file("g.iso", Fixtures.blob(8192, [(0x1C, [0xC2, 0x33, 0x9F, 0x3D])]))
        // RVZ: header del disco non all'offset 0 ma entro i primi 4 KB
        let rvz = try f.file("g.rvz", Fixtures.blob(8192, [(0x58 + 0x1C, [0xC2, 0x33, 0x9F, 0x3D])]))
        #expect(det.detect(wii).candidates == ["wii"])
        #expect(det.detect(gc).candidates == ["gc"])
        #expect(det.detect(rvz).candidates == ["gc"])
    }

    @Test func segaStrings() throws {
        let f = try Fixtures()
        let saturn = try f.file("s.bin", Fixtures.blob(4096, [(0x10, Array("SEGA SEGASATURN ".utf8))]))
        let dc = try f.file("d.iso", Fixtures.blob(4096, [(0x10, Array("SEGA SEGAKATANA ".utf8))]))
        let md = try f.file("m.bin", Fixtures.blob(1024, [(0x100, Array("SEGA MEGA DRIVE ".utf8))]))
        let cd = try f.file("c.bin", Fixtures.blob(4096, [(0x10, Array("SEGADISCSYSTEM  ".utf8))]))
        #expect(det.detect(saturn).candidates == ["saturn"])
        #expect(det.detect(dc).candidates == ["dreamcast"])
        #expect(det.detect(md).candidates == ["megadrive"])
        #expect(det.detect(cd).candidates == ["segacd"])
    }

    @Test func playStationFromSystemCnf() throws {
        let f = try Fixtures()
        let ps2 = try f.file("p2.iso", Fixtures.iso(fileName: "SYSTEM.CNF", content: "BOOT2 = cdrom0:\\SLES_123.45;1\r\n"))
        let ps1 = try f.file("p1.iso", Fixtures.iso(fileName: "SYSTEM.CNF", content: "BOOT = cdrom:\\SLES_001.23;1\r\n"))
        let psp = try f.file("pp.iso", Fixtures.iso(fileName: "UMD_DATA.BIN", content: "ULES-00000|"))
        #expect(det.detect(ps2).candidates == ["ps2"])
        #expect(det.detect(ps1).candidates == ["psx"])
        #expect(det.detect(psp).candidates == ["psp"])
    }

    @Test func cueFollowsFirstTrack() throws {
        let f = try Fixtures()
        try f.file("Game (Track 1).bin", Fixtures.blob(4096, [(0x10, Array("SEGASATURN".utf8))]))
        let cue = try f.text("Game.cue", "FILE \"Game (Track 1).bin\" BINARY\n  TRACK 01 MODE1/2352\n")
        #expect(Detector.cueFiles(cue) == ["Game (Track 1).bin"])
        #expect(det.detect(cue).candidates == ["saturn"])
    }

    @Test func gdiAndM3uParsing() throws {
        let f = try Fixtures()
        let gdi = try f.text("g.gdi", "3\n1 0 4 2352 track01.bin 0\n2 600 0 2352 \"track 02.raw\" 0\n")
        #expect(Detector.gdiFiles(gdi) == ["track01.bin", "track 02.raw"])
        let m3u = try f.text("FF7.m3u", "#EXTM3U\nFF7 (Disc 1).chd\n\nFF7 (Disc 2).chd\n")
        #expect(Detector.m3uFiles(m3u) == ["FF7 (Disc 1).chd", "FF7 (Disc 2).chd"])
    }

    @Test func chdMetadata() throws {
        // header v5: "MComprHD", versione a 12, metaoffset a 0x30 → voce "CHGD"
        let f = try Fixtures()
        var b = Fixtures.blob(0x200, [(0, Array("MComprHD".utf8)), (12, [0, 0, 0, 5]), (0x30 + 6, [0x01])])
        b.replaceSubrange(0x100..<0x104, with: Array("CHGD".utf8))
        #expect(det.detect(try f.file("dc.chd", b)).candidates == ["dreamcast"])
        b.replaceSubrange(0x100..<0x104, with: Array("DVD ".utf8))
        #expect(det.detect(try f.file("p.chd", b)).candidates == ["ps2", "psp"])
    }

    @Test func expandSkipsIgnored() throws {
        let f = try Fixtures()
        try f.file("roms/a.gba", [0])
        try f.file("roms/readme.txt", [0])
        try f.file("roms/a.sav", [0])
        try f.file("roms/.hidden.gba", [0])
        let found = Detector.expand([f.dir.appendingPathComponent("roms")]).map { $0.url.lastPathComponent }
        #expect(found == ["a.gba"])
    }
}

@Suite("Scelta della cartella")
struct FolderResolverTests {
    // Nomi reali presi dal Thor dell'utente (struttura ES-DE).
    let thor = ["3do", "gba", "gb", "gbc", "megadrive", "genesis", "megadrivejp", "n3ds", "nds", "psx", "ps2",
                "psp", "snes", "sfc", "snesna", "switch", "tg16", "pcengine", "atarilynx", "arcade", "mame", "fbneo"]

    @Test func exactIdWins() {
        let r = FolderResolver(rules: .default, existingFolders: thor)
        #expect(r.existingFolder(for: "snes") == "snes")
        #expect(r.existingFolder(for: "megadrive") == "megadrive")
        #expect(r.existingFolder(for: "n3ds") == "n3ds")
        #expect(r.existingFolder(for: "pcengine") == "pcengine")
    }

    @Test func aliasMatching() {
        let r = FolderResolver(rules: .default, existingFolders: ["Game Boy Advance", "PS1", "Genesis"])
        #expect(r.existingFolder(for: "gba") == "Game Boy Advance")
        #expect(r.existingFolder(for: "psx") == "PS1")
        #expect(r.existingFolder(for: "megadrive") == "Genesis")
        #expect(r.existingFolder(for: "n64") == nil)
    }

    @Test func destinationRules() {
        let r = FolderResolver(rules: .default, existingFolders: thor)
        #expect(r.destination(candidates: ["gba"], sourceFolderName: nil) == "gba")
        // Nessuna cartella: si crea con l'id
        #expect(r.destination(candidates: ["n64"], sourceFolderName: nil) == "n64")
        // Ambiguo psx/psp, entrambe presenti → decide la cartella di origine sul Mac
        #expect(r.destination(candidates: ["psx", "psp"], sourceFolderName: "PSP giochi") == "")
        #expect(r.destination(candidates: ["psx", "psp"], sourceFolderName: "psp") == "psp")
        // Ambiguo gc/wii ma sul Thor c'è solo... nessuna delle due → nessuna scelta
        #expect(r.destination(candidates: ["gc", "wii"], sourceFolderName: nil) == "")
        // Sconosciuto ma arriva da una cartella "Game Boy Advance"
        #expect(r.destination(candidates: [], sourceFolderName: "Game Boy Advance") == "gba")
        // La cartella di origine non deve contraddire i candidati
        #expect(r.destination(candidates: ["psx", "psp"], sourceFolderName: "gba") == "")
    }

    @Test func onlyOneCompatibleFolder() {
        let r = FolderResolver(rules: .default, existingFolders: ["wii", "gba"])
        #expect(r.destination(candidates: ["gc", "wii"], sourceFolderName: nil) == "wii")
    }

    @Test func normalize() {
        #expect(normalizeName("Pokémon Mini") == "pokemonmini")
        #expect(normalizeName("TG-16") == "tg16")
    }
}
