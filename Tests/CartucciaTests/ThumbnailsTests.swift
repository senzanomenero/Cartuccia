import Testing
@testable import CartucciaCore

@Suite("Immagini online")
struct ThumbnailsTests {
    // Estratti reali degli elenchi libretro-thumbnails.
    let nds = ["Pocket Monsters - HeartGold (Japan)", "Pokemon - HeartGold Version (USA)",
               "Pokemon - Versione Oro HeartGold (Italy)", "Pokemon - Versione Bianca (Italy) (NDSi Enhanced)",
               "Pokemon - Versione Bianca 2 (Italy) (NDSi Enhanced)", "Pokemon - Edicion Platino (Spain)",
               "Pokemon - Versione Platino (Italy)",
               "Pokemon Mystery Dungeon - Explorers of Sky (Europe) (En,Fr,De,Es,It) (Demo) (Kiosk)",
               "Pokemon Mystery Dungeon - Explorers of Sky (Europe) (En,Fr,De,Es,It)"]
    let ps2 = ["Grand Theft Auto - San Andreas (Europe, Australia) (En,Fr,De,Es,It) (v1.03)",
               "Grand Theft Auto - San Andreas (Europe, Australia) (En,Fr,De,Es,It) (v2.01)",
               "Grand Theft Auto - Vice City (Australia)", "Grand Theft Auto - Vice City (Europe) (En,Fr,De,Es,It) (v1.50)"]

    @Test func exactName() {
        #expect(Thumbnails.candidates(for: "Pokemon - Versione Platino (Italy)", in: nds).first == "Pokemon - Versione Platino (Italy)")
        #expect(Thumbnails.candidates(for: "Grand Theft Auto - San Andreas (Europe, Australia) (En,Fr,De,Es,It) (v2.01)", in: ps2).first
                == "Grand Theft Auto - San Andreas (Europe, Australia) (En,Fr,De,Es,It) (v2.01)")
    }

    @Test func releaseNumberAndTags() {
        #expect(Thumbnails.candidates(for: "4851 - Pokemon - Versione Oro HeartGold (Italy)", in: nds).first
                == "Pokemon - Versione Oro HeartGold (Italy)")
        #expect(Thumbnails.candidates(for: "5598 - Pokemon - Versione Bianca (Italy) (NDSi Enhanced) [b]", in: nds).first
                == "Pokemon - Versione Bianca (Italy) (NDSi Enhanced)")
        #expect(Thumbnails.candidates(for: "z019 - Pokemon - Versione Bianca 2 (Italy) (NDSi Enhanced) [b]", in: nds).first
                == "Pokemon - Versione Bianca 2 (Italy) (NDSi Enhanced)")
    }

    @Test func demoIsNotPreferred() {
        #expect(Thumbnails.candidates(for: "Pokemon Mystery Dungeon - Explorers of Sky (Europe) (En,Fr,De,Es,It)", in: nds).first
                == "Pokemon Mystery Dungeon - Explorers of Sky (Europe) (En,Fr,De,Es,It)")
        #expect(Thumbnails.candidates(for: "Grand Theft Auto - Vice City (Europe) (En,Fr,De,Es,It) (v3.00)", in: ps2).first
                == "Grand Theft Auto - Vice City (Europe) (En,Fr,De,Es,It) (v1.50)")
    }

    @Test func noMatch() {
        #expect(Thumbnails.candidates(for: "Gioco Inesistente", in: nds).isEmpty)
    }

    @Test func urls() {
        #expect(Thumbnails.fileName(for: "Ratchet & Clank") == "Ratchet _ Clank.png")
        let u = Thumbnails.url(repo: "Sony_-_PlayStation_2", kind: .boxart, name: "God of War (Europe, Australia) (En,Fr,De,Es,It)")
        #expect(u?.absoluteString == "https://raw.githubusercontent.com/libretro-thumbnails/Sony_-_PlayStation_2/master/Named_Boxarts/God%20of%20War%20(Europe,%20Australia)%20(En,Fr,De,Es,It).png")
    }
}
