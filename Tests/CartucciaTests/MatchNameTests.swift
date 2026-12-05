import Testing
@testable import CartucciaCore

@Suite("Nomi per il confronto col database")
struct MatchNameTests {
    @Test(arguments: [
        // regioni, revisioni, opzioni GoodTools
        ("Pokemon - FireRed Version (USA, Europe) (Rev 1).gba", "Pokemon Fire Red (U) [!].gba"),
        ("Legend of Zelda, The - The Minish Cap (Europe) (En,Fr,De,Es,It).gba", "The Legend of Zelda - The Minish Cap.gba"),
        ("Super Mario 64 (USA).z64", "Super_Mario_64_(U)_[!].z64"),
        ("Castlevania - Symphony of the Night (USA) (Rev 1).chd", "Castlevania Symphony of the Night v1.1.chd"),
        // traduzioni dei fan
        ("Mother 3 (Japan).gba", "Mother 3 (Japan) [T-Eng v1.3].gba"),
        ("Pokemon - Versione Verde Foglia (Italy).gba", "Pokemon - Versione Verde Foglia [T+Ita].gba"),
        ("Final Fantasy V (Japan).sfc", "Final Fantasy 5 (Traduzione ITA).sfc"),
        ("Seiken Densetsu 3.sfc", "Seiken Densetsu 3 ITA patched.sfc"),
        // abbreviazioni, numeri romani, sigle della console
        ("Final Fantasy VII (Disc 1).chd", "FF7 (Disc 1).chd"),
        ("Final Fantasy Tactics Advance (Europe).gba", "FF Tactics Advance GBA.gba"),
        ("Grand Theft Auto - Vice City (Europe).iso", "GTA Vice City PS2.iso"),
        ("Pokemon - Emerald Version (USA, Europe).gba", "Pkmn Emerald.gba"),
        ("Pokémon Mystery Dungeon - Explorers of Sky (Europe).nds", "Pokemon Mystery Dungeon Explorers of Sky [NDS].nds"),
        ("Donkey Kong Country 2 (USA).sfc", "DKC 2.sfc"),
        ("Assassin's Creed II.iso", "Assassins Creed 2.iso"),
        ("Tom & Jerry (USA).nes", "Tom and Jerry.nes"),
    ])
    func sameGame(_ a: String, _ b: String) {
        #expect(MatchName(a).sameGame(as: MatchName(b)), "\(MatchName(a).key) ≠ \(MatchName(b).key)")
    }

    @Test(arguments: [
        ("Pokemon - Red Version (USA, Europe).gb", "Pokemon - Blue Version (USA, Europe).gb"),
        ("Mega Man X (USA).sfc", "Mega Man 10 (USA).wad"),
        ("Pokemon - Black Version (USA, Europe).nds", "Pokemon - Black Version 2 (USA, Europe).nds"),
        ("Pokemon Radical Red.gba", "Pokemon - FireRed Version (USA, Europe).gba"),
        ("Picross DS (Europe).nds", "Picross (Europe).gb"),
    ])
    func differentGames(_ a: String, _ b: String) {
        #expect(!MatchName(a).sameGame(as: MatchName(b)))
    }

    @Test func translationsAreRecognised() {
        #expect(MatchName("Mother 3 [T-Eng v1.3].gba").translation == "eng")
        #expect(MatchName("Final Fantasy V (Traduzione ITA).sfc").translation == "ita")
        #expect(MatchName("Seiken Densetsu 3 ITA patched.sfc").translation == "ita")
        #expect(MatchName("Tales of Phantasia [T+Ita v1.0 by Gruppo].sfc").translation == "ita")
        #expect(MatchName("Pokemon Fire Red (U) (patched).gba").translation == nil)
        #expect(MatchName("Pokemon - Emerald Version (USA, Europe).gba").translation == nil)
    }

    @Test func tagsAreRead() {
        let m = MatchName("Pokemon - FireRed Version (USA, Europe) (Rev 1).gba")
        #expect(m.regions == ["USA", "Europe"])
        #expect(m.revision == "rev 1")
        #expect(m.title == "Pokemon - FireRed Version")
    }

    @Test(arguments: [
        ("Pokemon Radical Red v4.1.gba", "Pokemon - FireRed Version (USA, Europe).gba"),
        ("Pokemon Unbound v2.1.1.gba", "Pokemon - FireRed Version (USA).gba"),
        ("Pokemon Renegade Platinum.nds", "Pokemon - Platinum Version (USA).nds"),
        ("pokemon_blaze_black_2_redux.nds", "Pokemon - Black Version 2 (USA, Europe).nds"),
        ("Pokemon Emerald Kaizo.gba", "Pokemon - Emerald Version (USA, Europe).gba"),
    ])
    func hacksPointToTheirBase(_ hack: String, _ base: String) {
        #expect(MatchName(hack).isHack(of: MatchName(base)), "\(MatchName(hack).baseKey ?? "nil") vs \(MatchName(base).key)")
    }

    @Test func thumbnailsUseTheNewKeys() {
        let online = ["Pokemon - FireRed Version (USA, Europe)", "Pokemon - Red Version (USA, Europe)",
                      "Final Fantasy VII (USA) (Disc 1)", "Mother 3 (Japan)"]
        // le hack non prendono MAI la copertina dell'originale (né di un Pokémon con parole in comune)
        #expect(Thumbnails.candidates(for: "Pokemon Radical Red", in: online, limit: 3).isEmpty)
        #expect(Thumbnails.candidates(for: "Pokemon Unbound v2.1.1", in: online, limit: 3).isEmpty)
        // …ma la copertina della hack stessa, se il database ce l'ha, sì
        #expect(Thumbnails.candidates(for: "Pokemon Radical Red v4.1", in: online + ["Pokemon Radical Red"], limit: 1) == ["Pokemon Radical Red"])
        #expect(Thumbnails.candidates(for: "Mother 3 [T-Eng v1.3]", in: online, limit: 1) == ["Mother 3 (Japan)"])
        #expect(Thumbnails.candidates(for: "Pkmn Fire Red", in: online, limit: 1) == ["Pokemon - FireRed Version (USA, Europe)"])
    }
}
