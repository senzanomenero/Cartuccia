import Testing
@testable import CartucciaCore

@Suite("Duplicati")
struct DuplicatesTests {
    func f(_ p: String, _ s: Int64) -> Duplicates.File {
        Duplicates.File(path: "/sdcard/ROMs/" + p, folder: String(p.split(separator: "/")[0]), size: s)
    }

    @Test func sameGameDifferentFormats() {
        let g = Duplicates.find([f("ps2/God of War (Europe).iso", 4_000), f("ps2/God of War (Europe).chd", 2_500),
                                 f("ps2/Altro gioco.iso", 100)])
        #expect(g.count == 1)
        #expect(g[0].kind == .sameGame)
        #expect(g[0].reclaimable == 2_500)
    }

    @Test func sameNameOnAnotherConsoleIsAnotherGame() {
        #expect(Duplicates.find([f("gba/Pokemon - Versione Smeraldo (Italy).gba", 16), f("gbc/Pokemon - Versione Smeraldo (Italy).gba", 16)]).isEmpty)
    }

    @Test func discsAndTracksAreNotDuplicates() {
        let g = Duplicates.find([f("psx/FF7 (Disc 1).cue", 1), f("psx/FF7 (Disc 1).bin", 600),
                                 f("psx/FF7 (Disc 2).cue", 1), f("psx/FF7 (Disc 2).bin", 600),
                                 f("psx/Gioco.cue", 1), f("psx/Gioco (Track 1).bin", 10), f("psx/Gioco (Track 2).bin", 5),
                                 f("psx/FF7.m3u", 1)])
        #expect(g.isEmpty)
    }

    @Test func switchByTitleID() {
        let g = Duplicates.find([
            f("switch/Mario Kart 8 Deluxe [0100152000022000][v0] (6.77 GB).nsp", 7),
            f("switch/MK8D [0100152000022000][v0].xci", 8),
            f("switch/Mario Kart 8 Deluxe [0100152000022800][v1507328].nsp", 4),
        ])
        #expect(g.count == 1)
        #expect(g[0].files.count == 2)
    }
}

@Suite("ID titolo")
struct TitleIDTests {
    @Test func missingLeadingZero() {
        #expect(GameNames.titleID(in: "Pokemon Sword [100ABF008968800] [v458752].nsp") == "0100ABF008968800")
        #expect(GameNames.kind(of: "Pokemon Sword [100ABF008968800] [v458752].nsp") == .update)
    }
}
