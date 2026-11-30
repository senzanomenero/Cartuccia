import Testing
@testable import CartucciaCore

@Suite("Versione e nome originale")
struct GameDetailsTests {
    @Test func versions() {
        #expect(GameDetails("pokemon_ruby_destiny_reign_of_legends_2016_4.1.gba").versionText == "4.1 · 2016")
        #expect(GameDetails("Pokemon Unbound v2.1.1.gba").versionText == "2.1.1")
        #expect(GameDetails("Grand Theft Auto - San Andreas (Europe, Australia) (En,Fr,De,Es,It) (v2.01).iso").versionText == "2.01")
        #expect(GameDetails("Castlevania - Symphony of the Night Rev 1.chd").versionText == "Rev 1")
        #expect(GameDetails("Jojos Bizarre Adventure Golden Wind (English v3.005).iso").versionText == "3.005")
        #expect(GameDetails("Zelda (Beta 2).gba").versionText == "Beta 2")
        #expect(GameDetails("Pokemon - Versione Platino (Italy).nds").versionText == nil)
        #expect(GameDetails("Super Smash Bros Ultimate [01006A800016E000][v0] (13.63 GB).nsp").versionText == nil)
    }
    @Test func regions() {
        #expect(GameDetails("Gioco (Europe, Australia) (En,It).iso").regions == ["Europe", "Australia"])
        #expect(GameDetails("1636 - Pokemon Fire Red (U)(Squirrels).gba").regions == ["USA"])
        #expect(GameDetails("Pokemon - Versione Platino (Italy).nds").regions == ["Italy"])
    }
    @Test func originsFollowTheFile() {
        var o = GameOrigins()
        o.note(path: "/r/gba/Hack.gba", original: "hack_v2.0.gba", size: 5)
        #expect(o.original(path: "/r/gba/Hack.gba", size: 5) == "hack_v2.0.gba")
        #expect(o.original(path: "/r/gba/Hack.gba", size: 6) == nil)          // un altro file allo stesso posto
        let a = o.moved(from: "/r/gba/Hack.gba", to: "/r/gba/Altro.gba")
        #expect(a)
        #expect(o.original(path: "/r/gba/Altro.gba", size: 5) == "hack_v2.0.gba" && o.original(path: "/r/gba/Hack.gba", size: 5) == nil)
        _ = o.moved(from: "/r/gba", to: "/s/gba")
        #expect(o.original(path: "/s/gba/Altro.gba", size: 5) == "hack_v2.0.gba")
        let b = o.moved(from: "/s/gb", to: "/x")
        #expect(!b)                            // prefisso simile, altra cartella
        o.note(path: "/s/gba/Altro.gba", original: "Altro.gba", size: 9)      // arrivato col suo nome
        #expect(o.entries.isEmpty)
    }
}
