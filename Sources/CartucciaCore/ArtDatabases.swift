import Foundation

// MARK: - LaunchBox Games Database

/// LaunchBox Games Database: archivio pubblico `Metadata.zip` (~110 MB, aggiornato ogni giorno, senza account).
/// Da `Metadata.xml` si ricava un indice compatto per piattaforma: nomi (anche alternativi, es. italiani)
/// e immagini (`https://images.launchbox-app.com/<file>`).
public enum LaunchBoxDB {
    public static let metadataURL = URL(string: "https://gamesdb.launchbox-app.com/Metadata.zip")!

    public static func imageURL(_ file: String) -> URL? {
        URL(string: "https://images.launchbox-app.com/" + (file.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? file))
    }

    /// Cartella console (id ES-DE) → piattaforma LaunchBox.
    public static let platforms: [String: String] = [
        "gb": "Nintendo Game Boy", "gbc": "Nintendo Game Boy Color", "gba": "Nintendo Game Boy Advance",
        "nds": "Nintendo DS", "n3ds": "Nintendo 3DS", "nes": "Nintendo Entertainment System",
        "famicom": "Nintendo Entertainment System", "fds": "Nintendo Famicom Disk System",
        "snes": "Super Nintendo Entertainment System", "sfc": "Super Nintendo Entertainment System",
        "n64": "Nintendo 64", "gc": "Nintendo GameCube", "wii": "Nintendo Wii", "wiiu": "Nintendo Wii U",
        "switch": "Nintendo Switch", "virtualboy": "Nintendo Virtual Boy", "pokemini": "Nintendo Pokemon Mini",
        "psx": "Sony Playstation", "ps2": "Sony Playstation 2", "ps3": "Sony Playstation 3", "psp": "Sony PSP",
        "psvita": "Sony Playstation Vita",
        "megadrive": "Sega Genesis", "genesis": "Sega Genesis", "mastersystem": "Sega Master System",
        "gamegear": "Sega Game Gear", "sega32x": "Sega 32X", "segacd": "Sega CD", "megacd": "Sega CD",
        "saturn": "Sega Saturn", "dreamcast": "Sega Dreamcast", "sg-1000": "Sega SG-1000",
        "pcengine": "NEC TurboGrafx-16", "tg16": "NEC TurboGrafx-16", "pcenginecd": "NEC TurboGrafx-CD",
        "tg-cd": "NEC TurboGrafx-CD", "pcfx": "NEC PC-FX",
        "ngp": "SNK Neo Geo Pocket", "ngpc": "SNK Neo Geo Pocket Color", "neogeo": "SNK Neo Geo AES",
        "neogeocd": "SNK Neo Geo CD", "wonderswan": "WonderSwan", "wonderswancolor": "WonderSwan Color",
        "atari2600": "Atari 2600", "atari5200": "Atari 5200", "atari7800": "Atari 7800", "atarilynx": "Atari Lynx",
        "atarijaguar": "Atari Jaguar", "atarist": "Atari ST", "3do": "3DO Interactive Multiplayer",
        "amiga": "Commodore Amiga", "c64": "Commodore 64", "amstradcpc": "Amstrad CPC", "msx": "Microsoft MSX",
        "xbox": "Microsoft Xbox", "xbox360": "Microsoft Xbox 360", "arcade": "Arcade", "mame": "Arcade",
        "fbneo": "Arcade", "windows": "Windows", "dos": "MS-DOS", "android": "Android", "steam": "Windows",
    ]

    /// Tipi d'immagine utili, nell'ordine in cui proporli.
    public static let imageTypes = ["Box - Front", "Square", "Screenshot - Game Title", "Screenshot - Gameplay",
                                    "Clear Logo", "Box - 3D", "Cart - Front", "Disc", "Fanart - Background",
                                    "Box - Front - Reconstructed"]

    public static func typeLabel(_ t: String) -> String {
        switch t {
        case "Box - Front", "Box - Front - Reconstructed": return "Copertina"
        case "Square": return "Quadrata"
        case "Screenshot - Game Title": return "Titolo"
        case "Screenshot - Gameplay": return "Gioco"
        case "Clear Logo": return "Logo"
        case "Box - 3D": return "Scatola 3D"
        case "Cart - Front": return "Cartuccia"
        case "Disc": return "Disco"
        case "Fanart - Background": return "Sfondo"
        default: return t
        }
    }

    public struct Image: Codable, Hashable, Sendable {
        public let type: String
        public let file: String
        public let region: String?
    }

    public struct Game: Codable, Hashable, Sendable {
        public let id: String
        public var name: String
        public var alternates: [String]
        public var images: [Image]
    }

    /// Legge `Metadata.xml` (in streaming) e restituisce piattaforma → giochi con immagini.
    public static func buildIndex(stream: InputStream, platforms wanted: Set<String>) -> [String: [Game]] {
        let d = IndexBuilder(wanted: wanted)
        let p = XMLParser(stream: stream)
        p.delegate = d
        p.parse()
        var out: [String: [Game]] = [:]
        for (id, platform) in d.platformOf {
            guard var g = d.games[id] else { continue }
            g.images = (d.images[id] ?? []).sorted {
                (imageTypes.firstIndex(of: $0.type) ?? 99) < (imageTypes.firstIndex(of: $1.type) ?? 99)
            }
            g.alternates = d.alternates[id] ?? []
            guard !g.images.isEmpty else { continue }
            out[platform, default: []].append(g)
        }
        return out
    }

    /// Giochi che corrispondono al nome della ROM (anche tramite nomi alternativi), dal più probabile.
    public static func match(romBase: String, in games: [Game], limit: Int = 2) -> [Game] {
        var byName: [String: Game] = [:]
        for g in games {
            if byName[g.name] == nil { byName[g.name] = g }
            for a in g.alternates where byName[a] == nil { byName[a] = g }
        }
        // I nomi LaunchBox non hanno tag di regione: confronto solo sul titolo.
        let names = Thumbnails.candidates(for: romBase, in: Array(byName.keys), limit: limit * 3)
        var seen = Set<String>(), out: [Game] = []
        for n in names {
            guard let g = byName[n], seen.insert(g.id).inserted else { continue }
            out.append(g)
            if out.count == limit { break }
        }
        return out
    }

    /// Gioco con lo STESSO titolo (anche un nome alternativo), non solo simile.
    public static func exact(_ title: String, in games: [Game]) -> Game? {
        games.first { g in CleanName.sameTitle(g.name, title) || g.alternates.contains { CleanName.sameTitle($0, title) } }
    }

    final class IndexBuilder: NSObject, XMLParserDelegate {
        let wanted: Set<String>
        var games: [String: Game] = [:]
        var platformOf: [String: String] = [:]
        var alternates: [String: [String]] = [:]
        var images: [String: [Image]] = [:]
        private var element = ""
        private var fields: [String: String] = [:]
        private var text = ""
        private var depth = 0

        init(wanted: Set<String>) { self.wanted = wanted }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            depth += 1
            if depth == 2 { element = name; fields = [:] }
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            defer { depth -= 1 }
            if depth == 3 {
                if ["Name", "Platform", "DatabaseID", "AlternateName", "FileName", "Type", "Region"].contains(name) {
                    fields[name] = text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return
            }
            guard depth == 2, let id = fields["DatabaseID"] else { return }
            switch element {
            case "Game":
                guard let platform = fields["Platform"], wanted.contains(platform), let n = fields["Name"] else { return }
                games[id] = Game(id: id, name: n, alternates: [], images: [])
                platformOf[id] = platform
            case "GameAlternateName":
                guard games[id] != nil, let a = fields["AlternateName"] else { return }
                alternates[id, default: []].append(a)
            case "GameImage":
                guard games[id] != nil, let t = fields["Type"], LaunchBoxDB.imageTypes.contains(t),
                      let f = fields["FileName"] else { return }
                images[id, default: []].append(Image(type: t, file: f, region: fields["Region"]))
            default: break
            }
        }
    }
}

// MARK: - SteamGridDB

/// SteamGridDB (api v2): serve una chiave API personale (gratuita, dal profilo del sito).
public enum SteamGridDB {
    public static let base = "https://www.steamgriddb.com/api/v2"

    public static func searchURL(_ term: String) -> URL? {
        guard let t = term.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "\(base)/search/autocomplete/\(t)")
    }

    /// (percorso, query, etichetta, quante)
    public static let kinds: [(String, String, String, Int)] = [
        ("grids", "dimensions=512x512,1024x1024", "Quadrata", 4),
        ("grids", "dimensions=600x900", "Copertina", 2),
        ("icons", "", "Icona", 2),
        ("logos", "", "Logo", 3),
        ("heroes", "", "Sfondo", 3),
    ]

    public static func assetsURL(path: String, query: String, gameID: Int) -> URL? {
        URL(string: "\(base)/\(path)/game/\(gameID)" + (query.isEmpty ? "" : "?\(query)"))
    }

    /// Id del primo gioco trovato.
    public static func parseSearch(_ data: Data) -> (id: Int, name: String)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["data"] as? [[String: Any]], let first = arr.first, let id = first["id"] as? Int else { return nil }
        return (id, first["name"] as? String ?? "")
    }

    public static func parseAssets(_ data: Data) -> [String] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["data"] as? [[String: Any]] else { return [] }
        return arr.compactMap { $0["url"] as? String }
    }
}
