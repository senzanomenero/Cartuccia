import Testing
import Foundation
@testable import CartucciaCore

@Suite("Fonti immagini")
struct ArtDatabasesTests {
    let xml = """
    <?xml version="1.0" standalone="yes"?>
    <LaunchBox>
      <Game><Name>Pokémon LeafGreen Version</Name><DatabaseID>2314</DatabaseID><Platform>Nintendo Game Boy Advance</Platform></Game>
      <Game><Name>Pokémon FireRed Version</Name><DatabaseID>2313</DatabaseID><Platform>Nintendo Game Boy Advance</Platform></Game>
      <Game><Name>Halo</Name><DatabaseID>1</DatabaseID><Platform>Microsoft Xbox</Platform></Game>
      <GameAlternateName><AlternateName>Pokémon Verde Foglia</AlternateName><DatabaseID>2314</DatabaseID><Region>Italy</Region></GameAlternateName>
      <GameImage><DatabaseID>2314</DatabaseID><FileName>a.jpg</FileName><Type>Screenshot - Gameplay</Type></GameImage>
      <GameImage><DatabaseID>2314</DatabaseID><FileName>b.jpg</FileName><Type>Box - Front</Type><Region>Europe</Region></GameImage>
      <GameImage><DatabaseID>2314</DatabaseID><FileName>c.jpg</FileName><Type>Advertisement Flyer - Front</Type></GameImage>
      <GameImage><DatabaseID>2313</DatabaseID><FileName>d.jpg</FileName><Type>Box - Front</Type></GameImage>
      <GameImage><DatabaseID>1</DatabaseID><FileName>e.jpg</FileName><Type>Box - Front</Type></GameImage>
    </LaunchBox>
    """

    @Test func launchBoxIndexAndMatch() {
        let idx = LaunchBoxDB.buildIndex(stream: InputStream(data: Data(xml.utf8)), platforms: ["Nintendo Game Boy Advance"])
        let games = idx["Nintendo Game Boy Advance"] ?? []
        #expect(games.count == 2)
        #expect(idx["Microsoft Xbox"] == nil)
        let leaf = games.first { $0.id == "2314" }
        #expect(leaf?.alternates == ["Pokémon Verde Foglia"])
        #expect(leaf?.images.map(\.file) == ["b.jpg", "a.jpg"])   // copertina prima, volantino escluso
        #expect(LaunchBoxDB.match(romBase: "Pokemon - Versione Verde Foglia (Italy)", in: games).first?.id == "2314")
        #expect(LaunchBoxDB.imageURL("b.jpg")?.absoluteString == "https://images.launchbox-app.com/b.jpg")
    }

    @Test func steamGridParsing() {
        let s = #"{"success":true,"data":[{"id":5248,"name":"Mario Kart 8 Deluxe"}]}"#
        #expect(SteamGridDB.parseSearch(Data(s.utf8))?.id == 5248)
        let a = #"{"success":true,"data":[{"url":"https://cdn2.steamgriddb.com/grid/a.png"},{"url":"https://cdn2.steamgriddb.com/grid/b.png"}]}"#
        #expect(SteamGridDB.parseAssets(Data(a.utf8)).count == 2)
    }
}

@Suite("RetroAchievements")
struct RetroAchievementsTests {
    @Test func parseAndMatch() throws {
        let json = #"{"Count":2,"Total":2,"Results":[{"GameID":515,"Title":"Pokemon Emerald Version","ImageIcon":"/Images/1.png","ConsoleID":5,"ConsoleName":"Game Boy Advance","MaxPossible":"86","NumAwarded":12,"NumAwardedHardcore":10,"MostRecentAwardedDate":"2026-10-21T01:08:15+00:00","HighestAwardKind":null},{"GameID":7,"Title":"Pokemon Emerald Version","ConsoleID":2,"ConsoleName":"Nintendo DS","MaxPossible":5,"NumAwarded":1,"NumAwardedHardcore":0}]}"#
        let (list, total) = try #require(RetroAchievements.parseProgress(Data(json.utf8)))
        #expect(total == 2 && list[0].total == 86 && list[0].awarded == 12)
        #expect(list[0].lastAward != nil)
        let m = RetroAchievements.match(names: ["Pokemon - Versione Smeraldo (Italy)", "Pokémon Emerald Version"], system: "gba", in: list)
        #expect(m?.gameID == 515)
        #expect(RetroAchievements.supports("ps2") && !RetroAchievements.supports("switch"))
    }
}

@Suite("RetroAchievements, obiettivi")
struct RAGameTests {
    @Test func gameProgress() throws {
        let json = #"{"ID":515,"Title":"Pokemon Emerald Version","NumAchievements":3,"NumAwardedToUser":1,"NumAwardedToUserHardcore":1,"Achievements":{"1":{"ID":1,"Title":"Prima medaglia","Description":"Batti Roxanne","Points":5,"BadgeName":"12345","DisplayOrder":2,"DateEarned":"2026-10-21 01:08:15","DateEarnedHardcore":"2026-10-21 01:08:15"},"2":{"ID":2,"Title":"Campione","Description":"Diventa campione","Points":25,"BadgeName":"12346","DisplayOrder":1}}}"#
        let p = try #require(RetroAchievements.parseGameProgress(Data(json.utf8)))
        #expect(p.total == 3 && p.awarded == 1 && p.achievements.count == 2)
        #expect(p.achievements[0].title == "Prima medaglia")   // sbloccati prima
        #expect(p.achievements[1].badgeURL?.absoluteString.hasSuffix("_lock.png") == true)
        let list = RetroAchievements.parseGameList(Data(#"[{"Title":"Pokemon Emerald Version","ID":515},{"Title":"Pokemon Ruby Version","ID":516}]"#.utf8))!
        #expect(RetroAchievements.matchGame(names: ["Pokémon Emerald Version"], in: list)?.id == 515)
    }
}
