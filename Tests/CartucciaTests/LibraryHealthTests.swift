import Testing
import Foundation
@testable import CartucciaCore

@Suite("Salute della libreria")
struct LibraryHealthTests {
    let files = [
        Duplicates.File(path: "/r/switch/Mario [0100152000022000][v0].nsz", folder: "switch", size: 100),
        Duplicates.File(path: "/r/switch/Mario [0100152000022800][v655360].nsp", folder: "switch", size: 50),
        Duplicates.File(path: "/r/switch/Zelda [01007EF00011E000][v0].nsp", folder: "switch", size: 100),
        Duplicates.File(path: "/r/gba/Vuoto.gba", folder: "gba", size: 0),
    ]
    let folders = [LibraryHealth.Folder(name: "switch", extensions: ["nsp", "xci"], convertible: ["nsz", "xcz"]),
                   LibraryHealth.Folder(name: "gba", extensions: ["gba", "zip"], convertible: [])]

    @Test func formats() {
        #expect(LibraryHealth.unsupportedFormat(files, folders: folders).map(\.name) == ["Mario [0100152000022000][v0].nsz"])
    }

    @Test func emptyAndSwitch() {
        #expect(LibraryHealth.emptyFiles(files).map(\.name) == ["Vuoto.gba"])
        #expect(LibraryHealth.switchExtras(files).count == 1)
    }

    @Test func playlists() {
        let m = LibraryHealth.missingPlaylists(["psx": ["FF7 (Disc 1).chd", "FF7 (Disc 2).chd", "Crash.chd"],
                                                "ps2": ["A (Disc 1).iso", "A (Disc 2).iso", "A.m3u"]])
        #expect(m.map(\.playlist.name) == ["FF7.m3u"])
    }

    @Test func raHashing() {
        #expect(RetroAchievements.hashMethod(forFolder: "gba") == .plain)
        #expect(RetroAchievements.hashMethod(forFolder: "nes") == .nesHeader)
        #expect(RetroAchievements.hashMethod(forFolder: "psx") == nil)
        let json = #"[{"ID":1,"Title":"A","Hashes":["ABC","def"]},{"ID":2,"Title":"B","Hashes":[]}]"#
        #expect(RetroAchievements.parseGameHashes(Data(json.utf8)) == ["abc", "def"])
    }

    @Test func updateEDLCPerGioco() {
        let r = LibraryHealth.switchExtrasByGame([
            "Mario Kart 8 Deluxe [0100152000022800][v1376256].nsp",
            "Mario Kart 8 Deluxe [0100152000023001][v0].nsp",
            "Mario Kart 8 Deluxe [0100152000023002][v0].nsp",
            "Attack on Titan 2 [01000E5009B67001][v0].nsp",
        ])
        #expect(r.count == 2)
        #expect(r.first?.hasSuffix("— update + 2 DLC") == true)
        #expect(r.last?.hasSuffix("— DLC") == true)
    }
}
