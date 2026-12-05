import Testing
import Foundation
@testable import CartucciaCore

@Suite("Copia dei BIOS e file senza gioco")
struct BIOSCopyOrphanTests {
    let sys = "/sdcard/ROMs/bin"

    @Test func byHashUsesTheNameTheEmulatorWants() {
        let t = BIOSCatalog.copyTarget(fileName: "PSX-BIOS-EU.BIN", size: 524_288, md5: "32736F17079D0B2B7024407C39BD3050", systemDir: sys)
        #expect(t == .init(console: "psx", label: "Europa (SCPH-5502)", remote: "/sdcard/ROMs/bin/scph5502.bin"))
        let dc = BIOSCatalog.copyTarget(fileName: "boot.bin", size: 2_097_152, md5: "e10c53c2f8b90bab96ead2d368858623", systemDir: sys)
        #expect(dc?.remote == "/sdcard/ROMs/bin/dc/dc_boot.bin")
    }

    @Test func byNameAndSize() {
        let t = BIOSCatalog.copyTarget(fileName: "GBA_BIOS.bin", size: 16_384, md5: "00", systemDir: sys)
        #expect(t == .init(console: "gba", label: nil, remote: "/sdcard/ROMs/bin/gba_bios.bin"))
        #expect(BIOSCatalog.copyTarget(fileName: "gba_bios.bin", size: 100, md5: "00", systemDir: sys) == nil)
    }

    @Test func ps2NeedsAHintInTheName() {
        #expect(BIOSCatalog.copyTarget(fileName: "SCPH-70012.bin", size: 4_194_304, md5: "00", systemDir: sys)?.remote
                == BIOSCatalog.ps2Folder + "/SCPH-70012.bin")
        // ROM Mega Drive da 4 MB: non è un BIOS
        #expect(BIOSCatalog.copyTarget(fileName: "Sonic 3D Blast.bin", size: 4_194_304, md5: "00", systemDir: sys) == nil)
        #expect(BIOSCatalog.copyTarget(fileName: "foto.jpg", size: 1234, md5: "00", systemDir: sys) == nil)
    }

    @Test func decisions() {
        let t = BIOSCatalog.CopyTarget(console: "gba", label: "GBA", remote: "/x/gba_bios.bin")
        #expect(BIOSCatalog.decide(t, md5: "ab", existing: nil) == .copy(t))
        #expect(BIOSCatalog.decide(t, md5: "AB", existing: .init(path: "/x/gba_bios.bin", size: 1, md5: "ab")) == .alreadyThere(t))
        #expect(BIOSCatalog.decide(t, md5: "ab", existing: .init(path: "/x/gba_bios.bin", size: 1, md5: "cd")) == .replace(t))
        #expect(BIOSCatalog.decide(nil, md5: "ab", existing: nil) == .unknown)
    }

    @Test func md5OfLocalFile() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("bios-\(UUID().uuidString).bin")
        try Data("abc".utf8).write(to: u); defer { try? FileManager.default.removeItem(at: u) }
        #expect(try BIOSCatalog.md5(of: u) == "900150983cd24fb0d6963f7d28e17f72")
    }

    @Test func groupsByEmulator() {
        let g = BIOSCatalog.groupedByEmulator(BIOSCatalog.consoles)
        #expect(g.first?.emulator == "RetroArch")
        #expect(g.contains { $0.emulator == "NetherSX2" && $0.consoles.map(\.id) == ["ps2"] })
        #expect(g.contains { $0.emulator == "Eden" })
        #expect(g.flatMap(\.consoles).count == BIOSCatalog.consoles.count)
    }

    @Test(arguments: [
        ("Pokemon Smeraldo.state", "Pokemon Smeraldo"), ("Pokemon Smeraldo.state3", "Pokemon Smeraldo"),
        ("Gioco (Europe).state.auto", "Gioco (Europe)"), ("Gioco.state12.png", "Gioco"), ("Gioco.STATE.auto.png", "Gioco"),
    ])
    func stateBases(_ name: String, _ base: String) { #expect(OrphanFiles.stateBase(name) == base) }

    @Test func notStates() {
        #expect(OrphanFiles.stateBase("Gioco.srm") == nil)
        #expect(OrphanFiles.stateBase(".state") == nil)
        #expect(OrphanFiles.stateBase("statement.txt") == nil)
    }

    @Test func orphanStates() {
        func key(_ s: String) -> String { (s as NSString).deletingPathExtension.lowercased() }
        let games = Set(["pokemon smeraldo"])
        let paths = ["/sdcard/RetroArch/states/mGBA/Pokemon Smeraldo.state", "/sdcard/RetroArch/states/mGBA/Golden Sun.state1",
                     "/sdcard/RetroArch/states/mGBA/Golden Sun.state1.png", "/sdcard/RetroArch/states/mGBA/note.txt"]
        #expect(OrphanFiles.orphanStates(paths, gameKeys: games, key: key)
                == ["/sdcard/RetroArch/states/mGBA/Golden Sun.state1", "/sdcard/RetroArch/states/mGBA/Golden Sun.state1.png"])
        #expect(OrphanFiles.orphanStates(paths, gameKeys: [], key: key).isEmpty)
    }

    @Test func orphanShaders() {
        let games = ["Mario Kart 8 Deluxe [0100152000022000][v0].nsp", "Mario Kart 8 Deluxe [0100152000022800][v786432].nsp"]
        let folders = ["0100152000022000", "01006A800016E000", "notes"]
        #expect(OrphanFiles.orphanShaderIDs(folders: folders, switchGames: games) == ["01006a800016e000"])
        // un gioco senza ID nel nome: non si può sapere, nessuna cartella è orfana
        #expect(OrphanFiles.orphanShaderIDs(folders: folders, switchGames: games + ["Zelda.nsp"]).isEmpty)
    }
}
