import Testing
@testable import CartucciaCore

@Suite("Solo giochi")
struct GameFilterTests {
    // Contenuto reale della cartella switch di un Thor.
    let switchExts = ["nca", "nro", "nso", "nsp", "xci"]
    let switchConv = GameFilter.convertibleExtensions(for: "switch", config: .default)

    @Test func switchFolder() {
        #expect(GameFilter.isGame("Mario Kart 8 Deluxe [0100152000022000][v0].nsp", supported: switchExts, convertible: switchConv))
        #expect(GameFilter.isGame("Smash.nsz", supported: switchExts, convertible: switchConv))
        #expect(!GameFilter.isGame("prod.keys", supported: switchExts, convertible: switchConv))
        #expect(!GameFilter.isGame("Firmware.23.5.0.zip", supported: switchExts, convertible: switchConv))
        #expect(!GameFilter.isGame("systeminfo.txt", supported: switchExts, convertible: switchConv))
        #expect(!GameFilter.isGame("ProdKeys.NET-v22.5.0.zip", supported: switchExts, convertible: switchConv))
    }

    @Test func savesAndHiddenAreNotGames() {
        let nds = ["app", "bin", "nds", "7z", "zip"]
        #expect(GameFilter.isGame("Pokemon Platino.nds", supported: nds))
        #expect(!GameFilter.isGame("Pokemon Platino.sav", supported: nds))
        #expect(!GameFilter.isGame(".nomedia", supported: nds))
    }

    @Test func fallbackWhenFolderDeclaresNothing() {
        #expect(GameFilter.isGame("Gioco.gba", supported: [], fallback: ["gba"]))
        #expect(!GameFilter.isGame("leggimi.txt", supported: [], fallback: ["gba", "txt"]))
        #expect(!GameFilter.isGame("Gioco.gba", supported: ["nds"], fallback: ["gba"]))
    }
}
