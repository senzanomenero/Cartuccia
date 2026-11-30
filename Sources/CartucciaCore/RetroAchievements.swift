import Foundation

/// RetroAchievements (API web): progressi dell'utente per gioco. Servono nome utente e "Web API Key"
/// (retroachievements.org → Impostazioni → Chiavi).
public enum RetroAchievements {
    public struct Progress: Sendable, Hashable, Identifiable {
        public let gameID: Int
        public let title: String
        public let console: String
        public let icon: String?
        public let total: Int
        public let awarded: Int
        public let hardcore: Int
        public let award: String?          // "mastered", "completed", "beaten-hardcore"…
        public let lastAward: Date?
        public var id: Int { gameID }
        public var gameURL: URL { URL(string: "https://retroachievements.org/game/\(gameID)")! }
        public var iconURL: URL? { icon.flatMap { URL(string: "https://media.retroachievements.org" + $0) } }
    }

    public static func progressURL(user: String, key: String, offset: Int = 0) -> URL? {
        var c = URLComponents(string: "https://retroachievements.org/API/API_GetUserCompletionProgress.php")!
        c.queryItems = [URLQueryItem(name: "u", value: user), URLQueryItem(name: "y", value: key),
                        URLQueryItem(name: "c", value: "500"), URLQueryItem(name: "o", value: String(offset))]
        return c.url
    }

    /// (risultati, totale) da API_GetUserCompletionProgress.
    public static func parseProgress(_ data: Data) -> ([Progress], Int)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let results = obj["Results"] as? [[String: Any]] else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXXXX"
        func int(_ v: Any?) -> Int { (v as? Int) ?? Int(v as? String ?? "") ?? 0 }
        let out = results.compactMap { r -> Progress? in
            guard let id = r["GameID"] as? Int, let t = r["Title"] as? String else { return nil }
            return Progress(gameID: id, title: t, console: r["ConsoleName"] as? String ?? "", icon: r["ImageIcon"] as? String,
                            total: int(r["MaxPossible"]), awarded: int(r["NumAwarded"]), hardcore: int(r["NumAwardedHardcore"]),
                            award: r["HighestAwardKind"] as? String,
                            lastAward: (r["MostRecentAwardedDate"] as? String).flatMap { f.date(from: $0) })
        }
        return (out, (obj["Total"] as? Int) ?? out.count)
    }

    /// Nome console di RetroAchievements → cartelle ES-DE.
    public static let consoles: [String: Set<String>] = [
        "Game Boy Advance": ["gba"], "Game Boy": ["gb"], "Game Boy Color": ["gbc"],
        "Nintendo DS": ["nds"], "Nintendo DSi": ["nds"], "PlayStation 2": ["ps2"], "PlayStation": ["psx"],
        "PlayStation Portable": ["psp"], "SNES/Super Famicom": ["snes", "sfc"], "NES/Famicom": ["nes", "famicom"],
        "Nintendo 64": ["n64"], "GameCube": ["gc"], "Genesis/Mega Drive": ["megadrive", "genesis"],
        "Master System": ["mastersystem"], "Game Gear": ["gamegear"], "Saturn": ["saturn"], "Dreamcast": ["dreamcast"],
        "Sega CD": ["segacd", "megacd"], "32X": ["sega32x"], "PC Engine/TurboGrafx-16": ["pcengine", "tg16"],
        "PC Engine CD/TurboGrafx-CD": ["pcenginecd", "tg-cd"], "Atari Lynx": ["atarilynx"], "Atari 2600": ["atari2600"],
        "Atari 7800": ["atari7800"], "Neo Geo Pocket": ["ngp", "ngpc"], "WonderSwan": ["wonderswan", "wonderswancolor"],
        "Virtual Boy": ["virtualboy"], "Pokemon Mini": ["pokemini"], "Arcade": ["arcade", "mame", "fbneo"],
    ]

    /// Console senza obiettivi su RetroAchievements (per non cercarle inutilmente).
    public static func supports(_ system: String) -> Bool {
        consoles.values.contains { $0.contains(system.lowercased()) }
    }

    /// Progresso del gioco: confronto per titolo (anche con il nome inglese) tra i giochi della stessa console.
    public static func match(names: [String], system: String, in all: [Progress]) -> Progress? {
        let sys = system.lowercased()
        let pool = all.filter { consoles[$0.console]?.contains(sys) == true }
        let titles = pool.map(\.title)
        for n in names {
            if let t = Thumbnails.candidates(for: n, in: titles, limit: 1).first { return pool.first { $0.title == t } }
        }
        return nil
    }
}

// MARK: - Elenco giochi e obiettivi di un gioco

extension RetroAchievements {
    /// Cartella ES-DE → ID console di RetroAchievements.
    public static let consoleIDs: [String: Int] = [
        "megadrive": 1, "genesis": 1, "n64": 2, "snes": 3, "sfc": 3, "gb": 4, "gba": 5, "gbc": 6, "nes": 7, "famicom": 7,
        "pcengine": 8, "tg16": 8, "segacd": 9, "megacd": 9, "sega32x": 10, "mastersystem": 11, "psx": 12, "atarilynx": 13,
        "ngp": 14, "ngpc": 14, "gamegear": 15, "gc": 16, "nds": 18, "ps2": 21, "pokemini": 24, "atari2600": 25,
        "arcade": 27, "mame": 27, "fbneo": 27, "virtualboy": 28, "saturn": 39, "dreamcast": 40, "psp": 41,
        "wonderswan": 53, "wonderswancolor": 53, "atari7800": 51, "pcenginecd": 76, "tg-cd": 76,
    ]

    public struct GameEntry: Sendable, Hashable { public let id: Int; public let title: String }

    public static func gameListURL(console: Int, user: String, key: String) -> URL? {
        var c = URLComponents(string: "https://retroachievements.org/API/API_GetGameList.php")!
        c.queryItems = [URLQueryItem(name: "y", value: key), URLQueryItem(name: "z", value: user),
                        URLQueryItem(name: "i", value: String(console)), URLQueryItem(name: "f", value: "1")]
        return c.url
    }

    public static func parseGameList(_ data: Data) -> [GameEntry]? {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return arr.compactMap { r in
            guard let id = (r["ID"] as? Int) ?? Int(r["ID"] as? String ?? ""), let t = r["Title"] as? String else { return nil }
            return GameEntry(id: id, title: t)
        }
    }

    /// Miglior gioco per i nomi dati (italiano, inglese…).
    public static func matchGame(names: [String], in list: [GameEntry]) -> GameEntry? {
        let titles = list.map(\.title)
        for n in names {
            if let t = Thumbnails.candidates(for: n, in: titles, limit: 1).first { return list.first { $0.title == t } }
        }
        return nil
    }

    public struct Achievement: Sendable, Hashable, Identifiable {
        public let id: Int
        public let title: String
        public let description: String
        public let points: Int
        public let badge: String
        public let order: Int
        public let earned: Date?
        public let earnedHardcore: Date?
        public var unlocked: Bool { earned != nil || earnedHardcore != nil }
        public var badgeURL: URL? { URL(string: "https://media.retroachievements.org/Badge/\(badge)\(unlocked ? "" : "_lock").png") }
    }

    public struct GameProgress: Sendable {
        public let id: Int
        public let title: String
        public let total: Int
        public let awarded: Int
        public let awardedHardcore: Int
        public let achievements: [Achievement]
        public var url: URL { URL(string: "https://retroachievements.org/game/\(id)")! }
    }

    public static func gameProgressURL(game: Int, user: String, key: String) -> URL? {
        var c = URLComponents(string: "https://retroachievements.org/API/API_GetGameInfoAndUserProgress.php")!
        c.queryItems = [URLQueryItem(name: "y", value: key), URLQueryItem(name: "z", value: user),
                        URLQueryItem(name: "u", value: user), URLQueryItem(name: "g", value: String(game))]
        return c.url
    }

    public static func parseGameProgress(_ data: Data) -> GameProgress? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = (o["ID"] as? Int) ?? Int(o["ID"] as? String ?? "") else { return nil }
        func int(_ v: Any?) -> Int { (v as? Int) ?? Int(v as? String ?? "") ?? 0 }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let raw = (o["Achievements"] as? [String: [String: Any]]).map { Array($0.values) } ?? []
        let list = raw.map { a in
            Achievement(id: int(a["ID"]), title: a["Title"] as? String ?? "", description: a["Description"] as? String ?? "",
                        points: int(a["Points"]), badge: a["BadgeName"] as? String ?? "", order: int(a["DisplayOrder"]),
                        earned: (a["DateEarned"] as? String).flatMap { f.date(from: $0) },
                        earnedHardcore: (a["DateEarnedHardcore"] as? String).flatMap { f.date(from: $0) })
        }.sorted { ($0.unlocked ? 0 : 1, $0.order, $0.id) < ($1.unlocked ? 0 : 1, $1.order, $1.id) }
        return GameProgress(id: id, title: o["Title"] as? String ?? "", total: int(o["NumAchievements"]),
                            awarded: int(o["NumAwardedToUser"]), awardedHardcore: int(o["NumAwardedToUserHardcore"]),
                            achievements: list)
    }
}
