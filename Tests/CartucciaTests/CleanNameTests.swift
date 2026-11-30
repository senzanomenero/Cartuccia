import Testing
import Foundation
import CryptoKit
@testable import CartucciaCore

@Suite("Nomi puliti")
struct CleanNameTests {
    @Test(arguments: [
        // hack e nomi «da scena»
        ("pokemon_ruby_destiny_reign_of_legends_2016_4.1.gba", "Pokemon Ruby Destiny Reign of Legends.gba"),
        ("pokemon_gaia_v3.2.gba", "Pokemon Gaia.gba"),
        ("Pokemon Unbound v2.1.1.gba", "Pokemon Unbound.gba"),
        ("Pokemon Paleophan Version.nds", "Pokemon Paleophan Version.nds"),
        ("god.of.war.ii.PAL.DVD9.PS2-GROUP.iso", "God of War II.iso"),
        ("Grand_Theft_Auto_Vice_City_USA_PS2DVD-DVSN.iso", "Grand Theft Auto Vice City.iso"),
        ("Super_Mario_64_(U)_[!].z64", "Super Mario 64.z64"),
        ("super-mario-world.sfc", "Super Mario World.sfc"),
        ("yu-gi-oh-forbidden-memories.bin", "Yu-Gi-Oh Forbidden Memories.bin"),
        ("Metroid+Prime+Hunters.nds", "Metroid Prime Hunters.nds"),
        ("Metal%20Slug%203.gba", "Metal Slug 3.gba"),
        // collezioni
        ("1636 - Pokemon Fire Red (U)(Squirrels) (patched).gba", "Pokemon Fire Red.gba"),
        ("Legend of Zelda, The - The Minish Cap (Europe).gba", "The Legend of Zelda - The Minish Cap.gba"),
        ("Tom _ Jerry (USA).nes", "Tom & Jerry.nes"),
        ("Castlevania - Symphony of the Night Rev 1.chd", "Castlevania - Symphony of the Night.chd"),
        ("Pokemon - Versione Verde Foglia (Italy) copia.gba", "Pokemon - Versione Verde Foglia.gba"),
        ("Game: Sub?.iso", "Game - Sub.iso"),
        // dischi: il numero non si perde mai
        ("Final Fantasy VII (Disc1).chd", "Final Fantasy VII (Disc 1).chd"),
        ("Final Fantasy VII (Europe) (CD2).chd", "Final Fantasy VII (CD 2).chd"),
        ("final_fantasy_vii_disc_3.chd", "Final Fantasy VII (Disc 3).chd"),
        ("Gioco (Disc 1 of 2) (USA).chd", "Gioco (Disc 1 of 2).chd"),
        // hack: mai il nome dell'originale
        ("Pokemon Platinum (USA).nds", "Pokemon Platinum.nds"),
        ("Pokemon Renegade Platinum.nds", "Pokemon Renegade Platinum.nds"),
        ("pokemon_renegade_platinum_v1.3.0.nds", "Pokemon Renegade Platinum.nds"),
        ("Pokemon Platinum (Renegade Platinum v1.3).nds", "Pokemon Platinum (Renegade Platinum).nds"),
        ("Pokemon Platinum [Hack by Drayano].nds", "Pokemon Platinum (Hack by Drayano).nds"),
        ("Pokemon - Emerald Version (USA) (Emerald Kaizo).gba", "Pokemon - Emerald Version (Emerald Kaizo).gba"),
        ("Super Mario World (USA) (Randomized).sfc", "Super Mario World (Randomized).sfc"),
        ("3794 - Pokemon - Versione Platino (IT)(EXiMiUS).nds", "Pokemon - Versione Platino.nds"),
        ("5598 - Pokemon - Versione Bianca (Italy) (NDSi Enhanced) [b].nds", "Pokemon - Versione Bianca.nds"),
        // numeri e parole che SONO il titolo
        ("1943 - The Battle of Midway (USA).nes", "1943 - The Battle of Midway.nes"),
        ("007 - Everything or Nothing (Europe).gba", "007 - Everything or Nothing.gba"),
        ("300 - March to Glory (Europe).iso", "300 - March to Glory.iso"),
        ("FIFA_2005_v1.1.iso", "FIFA 2005.iso"),
        ("Kingdom Hearts HD 1.5 ReMIX.iso", "Kingdom Hearts HD 1.5 ReMIX.iso"),
        ("Street Fighter Alpha 3.gba", "Street Fighter Alpha 3.gba"),
        ("Daytona USA.chd", "Daytona USA.chd"),
        ("Mega Man X.sfc", "Mega Man X.sfc"), ("F-Zero.sfc", "F-Zero.sfc"), ("Dr. Mario.gb", "Dr. Mario.gb"),
        ("mslug.gba", "mslug.gba"), ("aaaaa.nds", "aaaaa.nds"), ("pokemon emerald.gba", "Pokemon Emerald.gba"),
    ]) func cleans(_ a: String, _ b: String) {
        #expect(GameNames.cleanName(a) == b)
    }

    /// Pulire due volte non cambia più nulla (i nomi mostrati e quelli salvati coincidono).
    @Test(arguments: ["pokemon_ruby_destiny_reign_of_legends_2016_4.1.gba", "Final Fantasy VII (CD2).chd", "Mario Kart 8 Deluxe [DLC Booster Course Pass] [0100152000023001][v65536].nsp",
                      "Mario Tennis Aces v786432.nsp", "Legend of Zelda, The - The Minish Cap (Europe).gba"])
    func stable(_ n: String) {
        let once = GameNames.cleanName(n)
        #expect(GameNames.cleanName(once) == once)
    }

    @Test func hackIsNotTheOriginal() {
        #expect(CleanName.sameTitle("Pokemon Platinum", "Pokemon - Platinum Version (USA) (Rev 1)"))
        #expect(CleanName.sameTitle("The Legend of Zelda - The Minish Cap", "Legend of Zelda, The - The Minish Cap (Europe)"))
        #expect(CleanName.sameTitle("Pokémon Versione Bianca", "Pokemon - Versione Bianca (Italy) (NDSi Enhanced)"))
        for hack in ["Pokemon Renegade Platinum", "Pokemon Platinum (Renegade Platinum v1.3)", "Pokemon Platinum [Hack by Drayano]", "Pokemon Platinum 2"] {
            #expect(!CleanName.sameTitle(hack, "Pokemon - Platinum Version (USA)"))
        }
        #expect(GameDetails("Pokemon Platinum (Renegade Platinum v1.3).nds").versionText == "1.3")
        let games = [LaunchBoxDB.Game(id: "1", name: "Pokémon Platinum Version", alternates: ["Pokemon Versione Platino"], images: [])]
        #expect(LaunchBoxDB.exact("Pokemon Platinum", in: games)?.id == "1" && LaunchBoxDB.exact("Pokemon - Versione Platino", in: games)?.id == "1")
        #expect(LaunchBoxDB.exact("Pokemon Renegade Platinum", in: games) == nil)
    }

    @Test func officialSpellingOnlyIfIdentical() {
        let list = ["Grand Theft Auto - Vice City (Europe)", "Pokemon - Ruby Version (USA)", "Legend of Zelda, The - The Minish Cap (USA)"]
        #expect(CleanName("grand_theft_auto_vice_city_v1.4.iso").spelled(with: list).fileName == "Grand Theft Auto - Vice City.iso")
        #expect(CleanName("the_legend_of_zelda_the_minish_cap.gba").spelled(with: list).fileName == "The Legend of Zelda - The Minish Cap.gba")
        #expect(CleanName("pokemon_ruby_destiny.gba").spelled(with: list).fileName == "Pokemon Ruby Destiny.gba")      // hack: nessun titolo identico
        #expect(CleanName("Pokemon Ruby Version.gba").spelled(with: list).fileName == "Pokemon Ruby Version.gba")      // già scritto bene: non si tocca
    }

    /// Il nome non può mai diventare un percorso né contenere caratteri di controllo.
    @Test(arguments: ["..%2F..%2Fetc%2Fpasswd.gba", "a%0Ab%20c.gba", "Gioco (v1%2F2).gba", "Gioco [DLC ../x] [0100152000023001].nsp"])
    func neverAPath(_ n: String) {
        let c = CleanName(n)
        for x in [c.fileName, c.detailedFileName ?? ""] {
            #expect(!x.contains("/") && !x.contains("\n") && !x.hasPrefix("."))
        }
        #expect(!CleanName("fate_extra_test.iso").spelled(with: ["Fate/Extra Test"]).fileName.contains("/"))
    }

    func plan(_ names: [(String, Int64?)], _ existing: [String: Int64] = [:]) -> [String] {
        NamePlan.assign(names.map { .init(original: $0.0, size: $0.1, clean: CleanName($0.0)) }, existing: existing)
    }

    @Test func neverTwoEqualNames() {
        #expect(plan([("Pokemon Emerald (USA).gba", 1), ("Pokemon Emerald (Europe).gba", 1)]) == ["Pokemon Emerald (USA).gba", "Pokemon Emerald (Europe).gba"])
        #expect(plan([("Hack v1.0.gba", 1), ("Hack v2.0.gba", 1)]) == ["Hack (v1.0).gba", "Hack (v2.0).gba"])
        #expect(plan([("Final Fantasy VII (CD1).chd", 1), ("Final Fantasy VII (CD2).chd", 1)]) == ["Final Fantasy VII (CD 1).chd", "Final Fantasy VII (CD 2).chd"])
        #expect(plan([("uguale.gba", 1), ("uguale.gba", 2)]) == ["uguale.gba", "uguale (2).gba"])
        #expect(plan([("hack_v2.0_x.gba", 1), ("hack_v2.0_x.gba", 1)]) == ["Hack v2.0 X.gba", "Hack v2.0 X (2).gba"])
        let dlc = (0..<3).map { ("Smash [DLC Spirit Board] [01006A800016F06\($0)][v0].nsp", Int64?.some(1)) }
        #expect(Set(plan(dlc)).count == 3)
    }

    @Test func neverTakesAnotherFilesPlace() {
        // altro file con quel nome pulito (dimensione o contenuto diversi): si tengono tutti e due
        #expect(plan([("Hack v2.0.gba", 5)], ["hack.gba": 4]) == ["Hack (v2.0).gba"])
        #expect(plan([("Hack v2.0.gba", 5)], ["Hack.gba": -1]) == ["Hack (v2.0).gba"])
        #expect(plan([("Hack v2.0.gba", 5)], ["Hack.gba": 4, "Hack (v2.0).gba": 4]) == ["Hack v2.0.gba"])
        // lo stesso file: è già presente, stesso nome
        #expect(plan([("Hack v2.0.gba", 5)], ["Hack.gba": 5]) == ["Hack.gba"])
        // il nome vero del file: vale la domanda normale sulla sostituzione
        #expect(plan([("Hack.gba", 5)], ["Hack.gba": 4]) == ["Hack.gba"])
    }

    @Test func archiveIndexAndHash() throws {
        guard Detector.sevenZip != nil else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-arc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let data = Data((0..<5000).map { UInt8($0 % 251) })
        try data.write(to: dir.appendingPathComponent("L'hack_v2.gba"))
        let p = Process()
        p.currentDirectoryURL = dir
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.arguments = ["-q", "a.zip", "L'hack_v2.gba"]
        try p.run(); p.waitUntilExit()
        let zip = dir.appendingPathComponent("a.zip")
        let files = try #require(Detector.archiveFiles(zip))
        #expect(files.count == 1 && files[0].name == "L'hack_v2.gba" && files[0].size == 5000)
        let want = Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(Detector.archiveSHA1(zip, entry: "L'hack_v2.gba", size: 5000) == want)
        #expect(Detector.archiveSHA1(zip, entry: "L'hack_v2.gba", size: 4999) == nil)
        #expect(Detector.archiveSHA1(zip, entry: "manca.gba", size: 5000) == nil)
    }
}
