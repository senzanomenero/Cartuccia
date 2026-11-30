import Foundation

/// Una console: id (= nome della cartella da creare se manca), nome esteso, estensioni, alias cartella.
/// Le chiavi JSON restano in italiano perché il file è pensato per essere modificato dall'utente.
public struct ConsoleSystem: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var extensions: [String]
    public var folderAliases: [String]

    enum CodingKeys: String, CodingKey {
        case id
        case name = "nome"
        case extensions = "estensioni"
        case folderAliases = "cartelle"
    }

    public init(id: String, name: String, extensions: [String], folderAliases: [String]) {
        self.id = id
        self.name = name
        self.extensions = extensions
        self.folderAliases = folderAliases
    }

    /// Tutti i nomi normalizzati con cui la cartella di questa console può chiamarsi.
    public var normalizedAliases: Set<String> {
        Set(([id, name] + folderAliases).map(normalizeName))
    }
}

public struct RuleSet: Codable, Sendable {
    public var systems: [ConsoleSystem]

    enum CodingKeys: String, CodingKey { case systems = "sistemi" }

    public init(systems: [ConsoleSystem]) { self.systems = systems }

    public func system(_ id: String) -> ConsoleSystem? { systems.first { $0.id == id } }
    public func displayName(_ id: String) -> String { system(id)?.name ?? id }

    public static let `default` = RuleSet(systems: DefaultRules.systems)
}

/// Normalizza un nome cartella: minuscolo, solo lettere e cifre ("Game Boy Advance" → "gameboyadvance").
public func normalizeName(_ s: String) -> String {
    String(s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
        .lowercased()
        .filter { $0.isLetter || $0.isNumber })
}

/// Cartelle dei dati dell'utente.
public enum AppFolders {
    public static let name = "Cartuccia"

    /// Solo per i test: mai i dati dell'utente.
    nonisolated(unsafe) static var testBase: URL?
    public static var supportBase: URL { testBase ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0] }
    /// `~/Documents/Cartuccia` (backup di salvataggi e immagini). La cartella Documenti è protetta da macOS: si tocca
    /// solo quando serve davvero, mai all'avvio (la richiesta di permesso bloccherebbe l'app prima della finestra).
    public static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
    }
}

/// Lettura/scrittura di `~/Library/Application Support/Cartuccia/regole.json`.
public enum RulesStore {
    public static var directory: URL {
        let base = AppFolders.supportBase.appendingPathComponent(AppFolders.name, isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    public static var url: URL { directory.appendingPathComponent("regole.json") }

    /// Carica le regole dell'utente; se il file non esiste lo crea con quelle predefinite.
    /// Se il file è illeggibile restituisce le predefinite senza sovrascriverlo.
    public static func load() -> RuleSet {
        if let d = try? Data(contentsOf: url) {
            if let r = try? JSONDecoder().decode(RuleSet.self, from: d) { return r }
            return .default
        }
        let r = RuleSet.default
        try? save(r)
        return r
    }

    public static func save(_ r: RuleSet) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(r).write(to: url, options: .atomic)
    }
}

enum DefaultRules {
    private static func S(_ id: String, _ name: String, _ ext: [String], _ aliases: [String]) -> ConsoleSystem {
        ConsoleSystem(id: id, name: name, extensions: ext, folderAliases: aliases)
    }

    // id = cartella da creare se manca (convenzione ES-DE); alias = altri nomi riconosciuti.
    static let systems: [ConsoleSystem] = [
        S("gb", "Game Boy", ["gb"], ["gameboy"]),
        S("gbc", "Game Boy Color", ["gbc"], ["gameboycolor"]),
        S("gba", "Game Boy Advance", ["gba"], ["gameboyadvance"]),
        S("nds", "Nintendo DS", ["nds", "dsi"], ["ds", "nintendods"]),
        S("n3ds", "Nintendo 3DS", ["3ds", "cci", "cia", "cxi", "3dsx"], ["3ds", "nintendo3ds"]),
        S("nes", "NES", ["nes", "unf", "unif"], ["famicom", "fc"]),
        S("fds", "Famicom Disk System", ["fds"], ["famicomdisk", "famicomdisksystem"]),
        S("snes", "Super Nintendo", ["sfc", "smc"], ["sfc", "superfamicom", "supernintendo", "snesna"]),
        S("n64", "Nintendo 64", ["n64", "z64", "v64"], ["nintendo64"]),
        S("gc", "GameCube", ["gcm", "rvz", "gcz", "wia"], ["gamecube", "ngc"]),
        S("wii", "Wii", ["wbfs", "wad", "rvz", "gcz", "wia"], ["nintendowii"]),
        S("switch", "Switch", ["nsp", "xci", "nsz", "xcz"], ["nintendoswitch"]),
        S("psx", "PlayStation", ["pbp", "ecm"], ["ps1", "ps", "playstation", "playstation1"]),
        S("ps2", "PlayStation 2", [], ["playstation2"]),
        S("psp", "PSP", ["cso", "pbp"], ["playstationportable"]),
        S("psvita", "PS Vita", ["vpk"], ["vita", "psv"]),
        S("megadrive", "Mega Drive / Genesis", ["md", "gen", "smd", "sgd"],
          ["genesis", "segagenesis", "segamegadrive", "md"]),
        S("mastersystem", "Master System", ["sms"], ["sms", "segamastersystem"]),
        S("gamegear", "Game Gear", ["gg"], ["gg", "segagamegear"]),
        S("sega32x", "Sega 32X", ["32x"], ["32x"]),
        S("segacd", "Sega CD / Mega CD", [], ["megacd", "segamegacd"]),
        S("saturn", "Sega Saturn", [], ["segasaturn"]),
        S("dreamcast", "Dreamcast", ["gdi", "cdi"], ["dc", "segadreamcast"]),
        S("pcengine", "PC Engine / TurboGrafx-16", ["pce", "sgx"],
          ["tg16", "turbografx16", "turbografx", "pce", "supergrafx"]),
        S("pcenginecd", "PC Engine CD", [], ["tgcd", "turbografxcd", "pcecd"]),
        S("ngp", "Neo Geo Pocket", ["ngp", "ngc"], ["ngpc", "neogeopocket", "neogeopocketcolor"]),
        S("wonderswan", "WonderSwan", ["ws", "wsc"], ["wswan", "wswanc", "wonderswancolor"]),
        S("atari2600", "Atari 2600", ["a26"], ["2600"]),
        S("atari7800", "Atari 7800", ["a78"], ["7800"]),
        S("atarilynx", "Atari Lynx", ["lnx"], ["lynx"]),
        S("virtualboy", "Virtual Boy", ["vb", "vboy"], ["vb"]),
        S("pokemini", "Pokémon Mini", ["min"], ["pokemonmini"]),
        S("arcade", "Arcade", [], ["mame", "fbneo", "fba", "finalburn", "cps1", "cps2", "cps3"]),
        S("neogeo", "Neo Geo", [], ["neogeoaes", "neogeomvs"]),
        S("3do", "3DO", [], ["panasonic3do"]),
    ]
}
