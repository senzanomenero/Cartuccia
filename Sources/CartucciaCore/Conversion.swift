import Foundation

/// Una regola di conversione: da quali estensioni a quale formato, con quale strumento, quando.
/// Le regole stanno in `~/Library/Application Support/Cartuccia/conversioni.json`, modificabile dall'utente.
public struct ConversionRule: Codable, Hashable, Sendable, Identifiable {
    public enum When: String, Codable, Sendable {
        /// Necessaria: si applica se la cartella di destinazione non dichiara di supportare il formato.
        case unsupported
        /// Consigliata: si applica solo se l'utente la attiva per quella console.
        case optional
    }

    public var id: String
    public var name: String
    /// Cartelle/console a cui si applica ("*" = tutte).
    public var systems: [String]
    public var inputs: [String]
    /// Estensione prodotta ("" = estrazione di un archivio: tutti i file estratti).
    public var output: String
    public var tool: String
    /// Argomenti con segnaposto: {input} {output} {outdir} {keys}
    public var arguments: [String]
    /// Verifica opzionale del risultato (stessi segnaposto).
    public var verify: [String]?
    public var when: When
    public var note: String?
    /// Moltiplicatore stimato della dimensione (per controllare lo spazio libero).
    public var sizeFactor: Double

    public init(id: String, name: String, systems: [String], inputs: [String], output: String, tool: String,
                arguments: [String], verify: [String]? = nil, when: When, note: String? = nil, sizeFactor: Double = 1) {
        self.id = id
        self.name = name
        self.systems = systems
        self.inputs = inputs
        self.output = output
        self.tool = tool
        self.arguments = arguments
        self.verify = verify
        self.when = when
        self.note = note
        self.sizeFactor = sizeFactor
    }

    public func applies(toSystem folder: String) -> Bool {
        systems.contains("*") || systems.contains { $0.lowercased() == folder.lowercased() }
    }

    public var needsKeys: Bool { arguments.contains { $0.contains("{keys}") } }

    /// Sostituisce i segnaposto.
    public func expand(_ args: [String], input: String, output: String, outdir: String, keys: String?) -> [String] {
        args.map {
            $0.replacingOccurrences(of: "{input}", with: input)
                .replacingOccurrences(of: "{output}", with: output)
                .replacingOccurrences(of: "{outdir}", with: outdir)
                .replacingOccurrences(of: "{keys}", with: keys ?? "")
        }
    }
}

/// Strumento esterno: come trovarlo e come installarlo.
public struct ConversionTool: Codable, Hashable, Sendable {
    public var name: String
    public var executables: [String]
    public var install: String
    public var extraPaths: [String]

    public init(name: String, executables: [String], install: String, extraPaths: [String] = []) {
        self.name = name
        self.executables = executables
        self.install = install
        self.extraPaths = extraPaths
    }
}

public struct ConversionConfig: Codable, Sendable {
    public var rules: [ConversionRule]
    public var tools: [ConversionTool]

    enum CodingKeys: String, CodingKey { case rules = "regole", tools = "strumenti" }

    public init(rules: [ConversionRule], tools: [ConversionTool]) {
        self.rules = rules
        self.tools = tools
    }

    public func tool(_ name: String) -> ConversionTool? { tools.first { $0.name == name } }

    /// Directory in cui cercare gli strumenti (oltre a quelle specifiche di ogni strumento).
    public static let searchPaths = ["/opt/homebrew/bin", "/usr/local/bin",
                                     NSHomeDirectory() + "/.local/bin", "/usr/bin"]

    public static let `default` = ConversionConfig(
        rules: [
            ConversionRule(id: "switch-nsz", name: L("Switch: NSZ → NSP"), systems: ["switch"], inputs: ["nsz"],
                           output: "nsp", tool: "nsz",
                           arguments: ["-D", "{input}", "-o", "{outdir}", "--keys", "{keys}"],
                           when: .unsupported, note: L("Serve il file prod.keys della tua console."), sizeFactor: 2),
            ConversionRule(id: "switch-xcz", name: L("Switch: XCZ → XCI"), systems: ["switch"], inputs: ["xcz"],
                           output: "xci", tool: "nsz",
                           arguments: ["-D", "{input}", "-o", "{outdir}", "--keys", "{keys}"],
                           when: .unsupported, note: L("Serve il file prod.keys della tua console."), sizeFactor: 2),
            ConversionRule(id: "cd-chd", name: L("Dischi CD → CHD"),
                           systems: ["psx", "saturn", "segacd", "megacd", "pcenginecd", "tg-cd", "3do", "dreamcast",
                                     "neogeocd", "amigacd32", "cdimono1", "pcfx"],
                           inputs: ["cue", "gdi", "toc"], output: "chd", tool: "chdman",
                           arguments: ["createcd", "-i", "{input}", "-o", "{output}"],
                           verify: ["verify", "-i", "{output}"], when: .optional,
                           note: L("Un solo file per gioco e molto spazio risparmiato."), sizeFactor: 0.8),
            ConversionRule(id: "ps2-chd", name: "PS2: ISO → CHD", systems: ["ps2"], inputs: ["iso"],
                           output: "chd", tool: "chdman", arguments: ["createdvd", "-i", "{input}", "-o", "{output}"],
                           verify: ["verify", "-i", "{output}"], when: .optional,
                           note: L("AetherSX2 e NetherSX2 leggono i CHD."), sizeFactor: 0.8),
            ConversionRule(id: "psp-chd", name: "PSP: ISO → CHD", systems: ["psp"], inputs: ["iso"],
                           output: "chd", tool: "chdman", arguments: ["createdvd", "-i", "{input}", "-o", "{output}"],
                           verify: ["verify", "-i", "{output}"], when: .optional,
                           note: L("PPSSPP legge i CHD."), sizeFactor: 0.8),
            ConversionRule(id: "dolphin-rvz", name: L("GameCube/Wii → RVZ"), systems: ["gc", "gamecube", "wii"],
                           inputs: ["iso", "gcm", "gcz", "wbfs"], output: "rvz", tool: "dolphin-tool",
                           arguments: ["convert", "-i", "{input}", "-o", "{output}", "-f", "rvz",
                                       "-c", "zstd", "-l", "5", "-b", "131072"],
                           when: .optional, note: L("Formato nativo di Dolphin."), sizeFactor: 0.7),
            // Giochi a cartuccia compressi in .zip (facoltativo, per console): solo se la cartella accetta .zip
            // (systeminfo.txt), altrimenti Cocoon/ES-DE non vedrebbero il gioco. Un file per archivio.
            ConversionRule(id: "cart-zip", name: L("Cartucce → ZIP"), systems: ConversionConfig.cartridgeSystems,
                           inputs: ConversionConfig.cartridgeExtensions, output: "zip", tool: "7zz",
                           arguments: ["a", "-tzip", "-mx=9", "-y", "{output}", "{input}"],
                           verify: ["t", "{output}"], when: .optional,
                           note: L("Meno spazio: RetroArch e quasi tutti gli emulatori leggono i giochi a cartuccia dentro uno zip."),
                           sizeFactor: 0.6),
            // Archivi: si estraggono SEMPRE, tranne per le console arcade (vedi planner);
            // sul Thor arriva la ROM, non lo zip (non tutti gli emulatori Android leggono gli archivi).
            ConversionRule(id: "extract-archives", name: L("Estrai archivi (zip, 7z, RAR)"), systems: ["*"], inputs: ["zip", "7z", "rar"],
                           output: "", tool: "7zz", arguments: ["x", "-y", "-o{outdir}", "{input}"],
                           when: .unsupported, note: L("Sul Thor arriva la ROM estratta; gli arcade restano compressi."), sizeFactor: 2),
        ],
        tools: [
            ConversionTool(name: "nsz", executables: ["nsz"],
                           install: L("Cartuccia → Conversioni → Installa"),
                           extraPaths: [NSHomeDirectory() + "/.local/bin"]),
            ConversionTool(name: "chdman", executables: ["chdman"], install: "brew install rom-tools"),
            // L'app Dolphin per macOS non include dolphin-tool: si usa solo se è già sul Mac.
            ConversionTool(name: "dolphin-tool", executables: ["dolphin-tool"],
                           install: "",
                           extraPaths: ["/Applications/Dolphin.app/Contents/MacOS"]),
            ConversionTool(name: "7zz", executables: ["7zz", "7z"], install: "brew install sevenzip"),
        ])
}

extension ConversionConfig {
    /// Console a cartuccia (id ES-DE) per la compressione in .zip.
    /// GBA e DS esclusi (anche da regole salvate prima): melonDS standalone e PokeDaisy non leggono i giochi dentro uno zip.
    public static let cartZipExcluded: Set<String> = ["gba", "nds"]
    public static let cartridgeSystems = ["gb", "gbc", "nes", "famicom", "snes", "sfc", "n64", "megadrive", "genesis",
                                          "mastersystem", "gamegear", "sega32x", "pcengine", "tg16", "atari2600", "atari7800",
                                          "atarilynx", "ngp", "ngpc", "wonderswan", "wonderswancolor", "virtualboy", "pokemini", "sg-1000"]
    /// Estensioni delle ROM a cartuccia (mai .bin/.iso: possono essere dischi).
    public static let cartridgeExtensions = ["gb", "gbc", "nes", "fds", "sfc", "smc", "n64", "z64", "v64", "md", "gen", "smd",
                                             "sms", "gg", "32x", "pce", "a26", "a78", "lnx", "ngp", "ngc", "ws", "wsc", "vb", "min", "sg"]
}

/// Preferenze dell'utente sulle conversioni.
public struct ConversionSettings: Codable, Sendable, Equatable {
    /// Regole "consigliate" attive, per cartella: "ps2" → ["ps2-chd"].
    public var optionalEnabled: [String: [String]] = [:]
    /// Regole "necessarie" disattivate per cartella (l'emulatore legge comunque quel formato).
    public var necessaryDisabled: [String: [String]] = [:]
    public var parallel: Int = 2
    public var deleteOriginals: Bool = false
    public var keysPath: String?
    public var extraToolPath: String?

    public init() {}

    /// La scelta per "*" vale per tutte le cartelle (regole generiche come l'estrazione degli archivi).
    public func isEnabled(_ rule: ConversionRule, folder: String) -> Bool {
        let f = folder.lowercased()
        switch rule.when {
        case .optional:
            return (optionalEnabled[f]?.contains(rule.id) ?? false) || (optionalEnabled["*"]?.contains(rule.id) ?? false)
        case .unsupported:
            return !((necessaryDisabled[f]?.contains(rule.id) ?? false) || (necessaryDisabled["*"]?.contains(rule.id) ?? false))
        }
    }

    public mutating func set(_ rule: ConversionRule, folder: String, enabled: Bool) {
        let f = folder.lowercased()
        switch rule.when {
        case .optional:
            var s = Set(optionalEnabled[f] ?? [])
            if enabled { s.insert(rule.id) } else { s.remove(rule.id) }
            optionalEnabled[f] = s.isEmpty ? nil : Array(s).sorted()
        case .unsupported:
            var s = Set(necessaryDisabled[f] ?? [])
            if enabled { s.remove(rule.id) } else { s.insert(rule.id) }
            necessaryDisabled[f] = s.isEmpty ? nil : Array(s).sorted()
        }
    }
}

/// Cosa fare con un file: quale regola, se necessaria o consigliata, e se è attiva.
public struct ConversionChoice: Sendable, Equatable {
    public var rule: ConversionRule
    public var necessary: Bool
    public var enabled: Bool
}

public enum ConversionPlanner {
    /// Regola applicabile a un file destinato alla cartella `folder`.
    /// - Parameter supported: estensioni supportate dalla cartella (systeminfo.txt); vuoto = sconosciute.
    public static func choice(for ext: String, folder: String, supported: [String],
                              config: ConversionConfig, settings: ConversionSettings) -> ConversionChoice? {
        let e = ext.lowercased()
        guard !folder.isEmpty else { return nil }
        // Arcade: gli zip/7z vanno lasciati come sono (MAME/FBNeo li vogliono compressi).
        let arcade: Set<String> = ["arcade", "mame", "fbneo", "fba", "neogeo", "cps1", "cps2", "cps3", "naomi", "atomiswave"]
        let sup = Set(supported.map { $0.lowercased() })
        // ZIP delle cartucce acceso per questa cartella: gli zip che arrivano restano zip (non si estraggono).
        let zipExcluded = ConversionConfig.cartZipExcluded.contains(folder.lowercased())
        if e == "zip", sup.contains("zip"), !zipExcluded, let z = config.rules.first(where: { $0.id == "cart-zip" }),
           z.applies(toSystem: folder), settings.isEnabled(z, folder: folder) { return nil }
        for rule in config.rules where rule.inputs.contains(e) && rule.applies(toSystem: folder) {
            if rule.output.isEmpty && arcade.contains(folder.lowercased()) { continue }
            // .zip solo dove la cartella lo accetta: altrimenti il gioco sparirebbe dal frontend
            if rule.id == "cart-zip" && (!sup.contains("zip") || zipExcluded) { continue }
            // Estrazione degli archivi: sempre (fuori dagli arcade), anche se l'elenco della cartella cita zip/7z.
            if rule.output.isEmpty {
                return ConversionChoice(rule: rule, necessary: true, enabled: settings.isEnabled(rule, folder: folder))
            }
            switch rule.when {
            case .unsupported:
                // Se non conosciamo i formati supportati non deduciamo nulla: niente conversione automatica.
                guard !sup.isEmpty, !sup.contains(e) else { continue }
                return ConversionChoice(rule: rule, necessary: true, enabled: settings.isEnabled(rule, folder: folder))
            case .optional:
                return ConversionChoice(rule: rule, necessary: false, enabled: settings.isEnabled(rule, folder: folder))
            }
        }
        return nil
    }

    /// Nome del file prodotto (per le regole con un'unica uscita).
    public static func outputName(for input: String, rule: ConversionRule) -> String {
        guard !rule.output.isEmpty else { return input }
        return ((input as NSString).deletingPathExtension as NSString).appendingPathExtension(rule.output) ?? input
    }
}

public enum ConversionStore {
    public static var configURL: URL { RulesStore.directory.appendingPathComponent("conversioni.json") }
    public static var settingsURL: URL { RulesStore.directory.appendingPathComponent("conversioni-preferenze.json") }

    public static func loadConfig() -> ConversionConfig {
        if let d = try? Data(contentsOf: configURL), var c = try? JSONDecoder().decode(ConversionConfig.self, from: d) {
            // Gli strumenti predefiniti si aggiornano sempre (comandi d'installazione, percorsi);
            // le regole nuove arrivano senza toccare quelle che l'utente ha modificato.
            let def = ConversionConfig.default
            let custom = c.tools.filter { t in !def.tools.contains { $0.name == t.name } }
            c.tools = def.tools + custom
            c.rules.removeAll { $0.id == "extract-7z" }      // sostituita da «extract-archives» (anche zip)
            // nome e nota delle regole predefinite nella lingua in uso (il file li tiene nella lingua del primo avvio)
            for i in c.rules.indices {
                if let d = def.rules.first(where: { $0.id == c.rules[i].id }) { c.rules[i].name = d.name; c.rules[i].note = d.note }
            }
            for r in def.rules where !c.rules.contains(where: { $0.id == r.id }) { c.rules.append(r) }
            return c
        }
        let c = ConversionConfig.default
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if !FileManager.default.fileExists(atPath: configURL.path) { try? enc.encode(c).write(to: configURL) }
        return c
    }

    public static func loadSettings() -> ConversionSettings {
        guard let d = try? Data(contentsOf: settingsURL),
              let s = try? JSONDecoder().decode(ConversionSettings.self, from: d) else { return ConversionSettings() }
        return s
    }

    public static func save(_ s: ConversionSettings) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(s).write(to: settingsURL, options: .atomic)
    }
}
