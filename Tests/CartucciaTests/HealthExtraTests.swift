import Foundation
import Testing
@testable import CartucciaCore

@Suite("Salute: controlli aggiunti")
struct HealthExtraTests {
    let folders = [
        LibraryHealth.Folder(name: "gba", extensions: ["gba", "zip"], convertible: []),
        LibraryHealth.Folder(name: "nds", extensions: ["nds", "zip"], convertible: []),
        LibraryHealth.Folder(name: "switch", extensions: ["nsp", "xci"], convertible: ["nsz"]),
        LibraryHealth.Folder(name: "updates", extensions: [], convertible: []),
    ]

    @Test func misplacedFiles() {
        let r = LibraryHealth.misplaced([("gba", "Pokemon Bianca.nds"), ("gba", "Pokemon Rubino.gba"), ("gba", "leggimi.txt"),
                                         ("switch", "Gioco.nsz"), ("nds", "Strano.xyz"), ("updates", "Pokemon Sword.nsp")], folders: folders)
        #expect(r.count == 1)
        #expect(r.first?.name == "Pokemon Bianca.nds" && r.first?.belongs == "nds")
    }

    @Test func missingEmulators() {
        let installed: Set<String> = ["dev.eden.eden_emulator", "com.retroarch.aarch64"]
        let m = EmulatorMap.missing(consolesWithGames: ["switch", "gba", "ps2", "sconosciuta"], installed: installed)
        #expect(m == ["ps2"])
    }
}

@Test func edenConfigTellsWhatEdenReads() {
    let ini = """
    ext_content_from_game_dirs=true
    Paths\\gamedirs\\size=1
    Paths\\gamedirs\\1\\path="content://com.android.externalstorage.documents/tree/primary%3AROMs%2Fswitch"
    Paths\\gamedirs\\1\\deep_scan=false
    Paths\\external_content_dirs\\1\\path="content://com.android.externalstorage.documents/tree/primary%3AROMs%2Fswitch%2F99%20DLCs"
    """
    let c = EdenConfig.parse(ini)
    #expect(c.gameDirs == [.init(path: "/sdcard/ROMs/switch", deep: false)])
    #expect(c.contentDirs.first?.path == "/sdcard/ROMs/switch/99 DLCs")
    #expect(c.reads("/sdcard/ROMs/switch/Gioco [0100AAAA00000800][v65536].nsp"))
    #expect(c.reads("/sdcard/ROMs/switch/99 DLCs/Gioco DLC.nsp"))
    #expect(c.reads("/sdcard/roms/switch/99 dlcs/sotto/altro.nsp"))
    #expect(!c.reads("/sdcard/ROMs/updates/Gioco update.nsp"))
    #expect(!c.reads("/sdcard/ROMs/switch/altra/Gioco update.nsp"))     // la cartella dei giochi non è «deep»
    #expect(EdenConfig.path(fromURI: "content://x/tree/1A2B-3C4D%3AGiochi") == "/storage/1A2B-3C4D/Giochi")
}
