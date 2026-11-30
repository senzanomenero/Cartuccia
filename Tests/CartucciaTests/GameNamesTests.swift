import Testing
@testable import CartucciaCore

@Suite("Giochi, update e DLC; nomi puliti")
struct GameNamesTests {
    // Nomi reali dalla cartella switch di un Thor.
    let mk = "Mario Kart 8 Deluxe [0100152000022000][v0] (6.77 GB).nsp"
    let mkUpd = "Mario Kart 8 Deluxe [0100152000022800][v1507328] (4.52 GB).nsp"
    let mkDlc = "Mario Kart 8 Deluxe [DLC Booster Course Pass] [0100152000023001][v65536].nsp"
    let mpUpd = "UPDATE Mario Party Superstars [01006FE013472800][v131072].nsp"
    let sword = "Pokemon Sword [0100ABF008968000][v0][US](example.com).nsp"

    @Test func kindsFromTitleID() {
        #expect(GameNames.kind(of: mk) == .game)
        #expect(GameNames.kind(of: mkUpd) == .update)
        #expect(GameNames.kind(of: mkDlc) == .dlc)
        #expect(GameNames.kind(of: mpUpd) == .update)
        #expect(GameNames.titleID(in: mkDlc) == "0100152000023001")
    }

    @Test func kindsFromWords() {
        #expect(GameNames.kind(of: "Mario Party Superstars.nsp") == .game)
        #expect(GameNames.kind(of: "Zelda (Update).cia") == .update)
        #expect(GameNames.kind(of: "Fire Emblem DLC Pack.cia") == .dlc)
        #expect(GameNames.kind(of: "Pokemon - Versione Smeraldo (Italy).gba") == .game)
        #expect(GameNames.kind(of: "Updater Tool.nds") == .game)
    }

    @Test func baseTitleIDs() {
        #expect(GameNames.baseTitleID(of: "0100152000022800") == "0100152000022000")
        #expect(GameNames.baseTitleID(of: "0100152000023001") == "0100152000022000")
        #expect(GameNames.baseTitleID(of: "0100152000022000") == "0100152000022000")
    }

    @Test func cleanNames() {
        #expect(GameNames.cleanName(mk) == "Mario Kart 8 Deluxe.nsp")
        #expect(GameNames.cleanName(mkUpd) == "Mario Kart 8 Deluxe (Update).nsp")
        #expect(GameNames.cleanName(mkDlc) == "Mario Kart 8 Deluxe (DLC Booster Course Pass).nsp")
        #expect(GameNames.cleanName(mpUpd) == "Mario Party Superstars (Update).nsp")
        #expect(GameNames.cleanName(sword) == "Pokemon Sword.nsp")
        #expect(GameNames.cleanName("Pokemon - Versione Smeraldo (Italy).gba") == "Pokemon - Versione Smeraldo.gba")
        #expect(GameNames.cleanName("Pokemon Ultra Sun (Europe) (En,Ja,Fr,De,Es,It,Zh,Ko) Decrypted.3ds") == "Pokemon Ultra Sun.3ds")
        #expect(GameNames.cleanName("Grand Theft Auto - San Andreas (Europe, Australia) (En,Fr,De,Es,It) (v2.01).iso") == "Grand Theft Auto - San Andreas.iso")
        #expect(GameNames.cleanName("Final Fantasy VII (Europe) (Disc 2).chd") == "Final Fantasy VII (Disc 2).chd")
        #expect(GameNames.cleanName("Gioco già pulito.gba") == "Gioco già pulito.gba")
        #expect(GameNames.version(in: mkUpd) == "v1507328")
        // Nomi reali della cartella nds del Thor
        #expect(GameNames.cleanName("4851 - Pokemon - Versione Oro HeartGold (Italy).nds") == "Pokemon - Versione Oro HeartGold.nds")
        #expect(GameNames.cleanName("z019 - Pokemon - Versione Bianca 2 (Italy) (NDSi Enhanced) [b].nds") == "Pokemon - Versione Bianca 2.nds")
        #expect(GameNames.cleanName("Pokemon Mystery Dungeon - Explorers of Sky (Europe) (En,Fr,De,Es,It).nds") == "Pokemon Mystery Dungeon - Explorers of Sky.nds")
        #expect(GameNames.cleanName("Pokemon - Versione Platino (Italy).nds") == "Pokemon - Versione Platino.nds")
    }

    /// Update Switch senza ID titolo né parola «update», riconosciuto dalla versione.
    @Test func switchVersionMeansUpdate() {
        #expect(GameNames.kind(of: "Mario Tennis Aces v786432.nsp") == .update)
        #expect(GameNames.kind(of: "Mario Tennis Aces [v131072].nsp") == .update)
        #expect(GameNames.kind(of: "Mario Tennis Aces v0.nsp") == .game)
        #expect(GameNames.kind(of: "Mario Tennis Aces.xci") == .game)
        #expect(GameNames.kind(of: "Gioco v1.2.gba") == .game)
        #expect(GameNames.cleanName("Mario Tennis Aces v786432.nsp") == "Mario Tennis Aces (Update).nsp")
    }
}
