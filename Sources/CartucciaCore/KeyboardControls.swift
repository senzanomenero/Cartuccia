import Foundation

// «Gioca sul Mac» senza controller: la tastiera del Mac fa da pulsanti del Thor.
//
// Come arriva al gioco: la finestra del Thor è scrcpy, che (con il controllo acceso) inoltra la tastiera ad Android come
// una tastiera fisica (`--keyboard=uhid`). Ogni emulatore lascia assegnare i tasti della tastiera ai pulsanti; per non
// rifarlo a ogni cambio di tasti, Cartuccia usa UN insieme fisso di tasti «canonici» — quelli predefiniti di RetroArch
// (frecce, X = A, Z = B, S = X, A = Y, Q = L, W = R, Invio = Start, Maiusc destro = Select) — e trasforma i tasti scelti
// dall'utente in quelli canonici dentro la finestra del Thor (modulo ThorMenu, variabile `CARTUCCIA_KEYMAP`).
// Così RetroArch funziona subito e gli altri emulatori si configurano una volta sola.

public enum ThorControl: String, Codable, CaseIterable, Sendable, Identifiable {
    case up, down, left, right, a, b, x, y, l, r, l2, r2, start, select
    case fastForward, fastForwardHold, saveState, loadState, rewind, menu, swapScreens
    case lsUp, lsDown, lsLeft, lsRight, rsUp, rsDown, rsLeft, rsRight
    public var id: String { rawValue }

    /// Sezioni del popover: pulsanti, funzioni rapide, levette.
    public enum Group: String, CaseIterable, Sendable { case base, hotkeys, analog }

    public var group: Group {
        switch self {
        case .fastForward, .fastForwardHold, .saveState, .loadState, .rewind, .menu, .swapScreens: return .hotkeys
        case .lsUp, .lsDown, .lsLeft, .lsRight, .rsUp, .rsDown, .rsLeft, .rsRight: return .analog
        default: return .base
        }
    }

    /// Levetta destra (sezione facoltativa delle levette).
    public var isRightStick: Bool { [.rsUp, .rsDown, .rsLeft, .rsRight].contains(self) }

    /// Pulsanti che un profilo deve avere (quelli di prima: i profili salvati restano validi). Gli altri sono facoltativi:
    /// senza assegnazione il loro tasto canonico passa così com'è.
    public var isRequired: Bool {
        [.up, .down, .left, .right, .a, .b, .x, .y, .l, .r, .start, .select].contains(self)
    }

    public static func controls(in g: Group) -> [ThorControl] { allCases.filter { $0.group == g } }

    /// Tasto canonico (codice virtuale macOS, kVK_*). Pulsanti e funzioni rapide = assegnazioni predefinite di RetroArch
    /// (F1 menu, F2/F4 salva/carica stato, Spazio avanti veloce acceso/spento, L avanti veloce tenendo premuto,
    /// R riavvolgi); L2/R2, «Scambia schermi» e levette non
    /// hanno un tasto in RetroArch: tasti liberi scelti da Cartuccia (1, 3, T, tastierino numerico).
    public var canonicalKey: UInt16 {
        switch self {
        case .up: return 126
        case .down: return 125
        case .left: return 123
        case .right: return 124
        case .a: return 7        // X
        case .b: return 6        // Z
        case .x: return 1        // S
        case .y: return 0        // A
        case .l: return 12       // Q
        case .r: return 13       // W
        case .l2: return 18      // 1
        case .r2: return 20      // 3
        case .start: return 36   // Invio
        case .select: return 60  // Maiusc destro
        case .fastForward: return 49   // Spazio (input_toggle_fast_forward)
        case .fastForwardHold: return 37   // L (input_hold_fast_forward)
        case .saveState: return 120    // F2
        case .loadState: return 118    // F4
        case .rewind: return 15        // R
        case .menu: return 122         // F1
        case .swapScreens: return 17   // T
        case .lsUp: return 91          // 8 del tastierino
        case .lsDown: return 84        // 2
        case .lsLeft: return 86        // 4
        case .lsRight: return 88       // 6
        case .rsUp: return 92          // 9
        case .rsDown: return 85        // 3
        case .rsLeft: return 89        // 7
        case .rsRight: return 83       // 1
        }
    }

    public var label: String {
        switch self {
        case .up, .lsUp, .rsUp: return L("Su")
        case .down, .lsDown, .rsDown: return L("Giù")
        case .left, .lsLeft, .rsLeft: return L("Sinistra")
        case .right, .lsRight, .rsRight: return L("Destra")
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .l: return "L"
        case .r: return "R"
        case .l2: return "L2"
        case .r2: return "R2"
        case .start: return "Start"
        case .select: return "Select"
        case .fastForward: return L("Veloce on/off")
        case .fastForwardHold: return L("Veloce tenuto")
        case .saveState: return L("Salva stato")
        case .loadState: return L("Carica stato")
        case .rewind: return L("Riavvolgi")
        case .menu: return L("Menu emulatore")
        case .swapScreens: return L("Scambia schermi")
        }
    }

    public var isDirection: Bool { [.up, .down, .left, .right].contains(self) }
}

public struct KeyProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    /// Pulsante → tasto del Mac (codice virtuale).
    public var bindings: [ThorControl: UInt16]
    /// Profilo di serie (non si cancella; si può copiare).
    public var builtIn = false

    public init(id: String, name: String, bindings: [ThorControl: UInt16], builtIn: Bool = false) {
        self.id = id; self.name = name; self.bindings = bindings; self.builtIn = builtIn
    }

    /// Funzioni rapide su tasti che un Mac manda DAVVERO: sui portatili F1/F2/F4 sono luminosità/Mission Control
    /// (senza fn non arrivano a scrcpy). 2 = salva (come F2), 4 = carica (come F4), M = menu: diventano F2/F4/F1.
    public static let macHotkeys: [ThorControl: UInt16] = [.saveState: 19, .loadState: 21, .menu: 46]

    /// Frecce + Z/X/A/S/Q/W: le stesse canoniche (si trasformano solo le funzioni rapide, vedi `macHotkeys`).
    public static let retroArch = KeyProfile(id: "retroarch", name: L("Frecce + ZX (RetroArch)"),
                                             bindings: Dictionary(uniqueKeysWithValues: ThorControl.allCases.map { ($0, $0.canonicalKey) })
                                                .merging(macHotkeys) { $1 },
                                             builtIn: true)
    /// WASD per muoversi, J/K/U/I per i pulsanti, Q/E dorsali, Invio/Tab.
    public static let wasd = KeyProfile(id: "wasd", name: L("WASD + JKUI"), bindings: [
        .up: 13, .left: 0, .down: 1, .right: 2,        // W A S D
        .a: 40, .b: 38, .x: 34, .y: 32,                // K J I U
        .l: 12, .r: 14,                                // Q E
        .start: 36, .select: 48,                       // Invio, Tab
        .l2: 18, .r2: 20,                              // 1 3 (sopra Q/E)
        .fastForward: 49, .fastForwardHold: 37, .saveState: 19, .loadState: 21, .rewind: 15, .menu: 46, .swapScreens: 17,
        .lsUp: 126, .lsDown: 125, .lsLeft: 123, .lsRight: 124,     // frecce = levetta sinistra
        .rsUp: 92, .rsDown: 85, .rsLeft: 89, .rsRight: 83,
    ], builtIn: true)

    public static let builtIns = [retroArch, wasd]

    /// Tasti usati due volte (un tasto = un solo pulsante).
    public var duplicates: Set<UInt16> {
        var seen = Set<UInt16>(), dup = Set<UInt16>()
        for k in bindings.values where !seen.insert(k).inserted { dup.insert(k) }
        return dup
    }

    public var isValid: Bool {
        duplicates.isEmpty && ThorControl.allCases.filter(\.isRequired).allSatisfy { bindings[$0] != nil }
            && bindings.values.allSatisfy { !KeyNames.reserved.contains($0) }
    }

    /// Trasformazioni tasto dell'utente → tasto canonico. Senza le identità. Un tasto canonico che non è più assegnato
    /// al suo pulsante e che l'utente usa per altro viene trasformato (non arriva due volte).
    public var remapTable: [UInt16: UInt16] {
        var t: [UInt16: UInt16] = [:]
        for (c, k) in bindings where k != c.canonicalKey { t[k] = c.canonicalKey }
        return t
    }
}

/// Testo passato alla finestra del Thor: «da:a,da:a» (codici virtuali in decimale).
public enum KeyMapEncoding {
    public static let environmentKey = "CARTUCCIA_KEYMAP"

    public static func encode(_ table: [UInt16: UInt16]) -> String {
        table.keys.sorted().map { "\($0):\(table[$0]!)" }.joined(separator: ",")
    }

    public static func decode(_ s: String) -> [UInt16: UInt16] {
        var t: [UInt16: UInt16] = [:]
        for pair in s.split(separator: ",") {
            let p = pair.split(separator: ":")
            guard p.count == 2, let a = UInt16(p[0]), let b = UInt16(p[1]), a < 128, b < 128 else { continue }
            t[a] = b
        }
        return t
    }
}

/// Nomi dei tasti (layout ANSI; i codici virtuali non cambiano con la tastiera italiana, il nome sì per alcune lettere).
public enum KeyNames {
    /// Tasti che non si assegnano: Esc (esce dal campo), ⌘/⌥/⌃/Fn (scorciatoie della finestra del Thor), Maiusc sinistro.
    public static let reserved: Set<UInt16> = [53, 55, 54, 58, 61, 59, 62, 63, 56]

    static let names: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E",
        15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 25: "9", 26: "7", 28: "8", 29: "0",
        31: "O", 32: "U", 34: "I", 35: "P", 37: "L", 38: "J", 40: "K", 45: "N", 46: "M",
        36: "↩", 48: "⇥", 49: "␣", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑",
        43: ",", 47: ".", 44: "/", 41: ";", 39: "'", 33: "[", 30: "]", 42: "\\", 27: "-", 24: "=", 50: "`",
        82: "0 ⌨", 83: "1 ⌨", 84: "2 ⌨", 85: "3 ⌨", 86: "4 ⌨", 87: "5 ⌨", 88: "6 ⌨", 89: "7 ⌨", 91: "8 ⌨", 92: "9 ⌨",
        76: "⌅", 117: "⌦", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10",
        103: "F11", 111: "F12",
    ]

    /// Nome nella lingua dell'app (i tasti con un nome scritto, come il Maiusc destro, si traducono).
    public static func name(_ code: UInt16) -> String {
        if code == 60 { return L("⇧ dx") }
        return names[code] ?? "#\(code)"
    }
    public static func isAssignable(_ code: UInt16) -> Bool { !reserved.contains(code) && code < 128 }
}

/// Profili salvati sul Mac (`Application Support/Cartuccia/comandi-tastiera.json`).
/// Dove si usa un profilo durante una partita: il gioco aperto e l'emulatore davanti sul Thor.
public struct KeyContext: Sendable, Equatable, Codable {
    /// Pacchetto Android dell'app davanti sul Thor (es. «com.retroarch.aarch64»).
    public var package: String?
    /// Nome del gioco (pulito, senza estensione), rilevato dall'avvio o scritto dall'utente.
    public var game: String?
    public init(package: String? = nil, game: String? = nil) { self.package = package; self.game = game }
    public var gameKey: String? { game.flatMap(KeyProfileStore.gameKey) }
}

/// Livello di un profilo: gioco specifico > emulatore > predefinito.
public enum KeyScope: String, Sendable, CaseIterable, Codable { case game, emulator, standard }

public struct KeyProfileStore: Codable, Sendable, Equatable {
    public var profiles: [KeyProfile]
    /// Profilo predefinito (quando né il gioco né l'emulatore ne hanno uno).
    public var activeID: String
    public var enabled: Bool
    /// Profili per gioco: chiave del nome (`gameKey`) → id del profilo. Valgono con qualsiasi emulatore.
    public var byGame: [String: String] = [:]
    /// Nome mostrato per ogni chiave di `byGame`.
    public var gameNames: [String: String] = [:]
    /// Profili per emulatore: pacchetto Android → id del profilo.
    public var byEmulator: [String: String] = [:]

    public init(profiles: [KeyProfile] = KeyProfile.builtIns, activeID: String = KeyProfile.wasd.id, enabled: Bool = false) {
        self.profiles = profiles; self.activeID = activeID; self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey { case profiles, activeID, enabled, byGame, gameNames, byEmulator }

    /// I file salvati prima dei profili per gioco/emulatore non hanno le tre tabelle: valgono vuote.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profiles = try c.decode([KeyProfile].self, forKey: .profiles)
        activeID = try c.decode(String.self, forKey: .activeID)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        byGame = try c.decodeIfPresent([String: String].self, forKey: .byGame) ?? [:]
        gameNames = try c.decodeIfPresent([String: String].self, forKey: .gameNames) ?? [:]
        byEmulator = try c.decodeIfPresent([String: String].self, forKey: .byEmulator) ?? [:]
    }

    /// Chiave di un nome di gioco: minuscole, senza accenti, solo lettere e numeri («Pokémon: Platino» = «pokemonplatino»).
    /// nil = nome vuoto.
    public static func gameKey(_ name: String) -> String? {
        let folded = name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        let k = String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init)).lowercased()
        return k.isEmpty ? nil : k
    }

    private func exists(_ id: String?) -> Bool { id.map { i in profiles.contains { $0.id == i } } ?? false }

    /// Profilo assegnato proprio a quel livello (senza ereditare). Predefinito = sempre quello attivo.
    public func assignedID(_ scope: KeyScope, _ ctx: KeyContext?) -> String? {
        switch scope {
        case .game: return ctx?.gameKey.flatMap { byGame[$0] }.flatMap { exists($0) ? $0 : nil }
        case .emulator: return ctx?.package.flatMap { byEmulator[$0] }.flatMap { exists($0) ? $0 : nil }
        case .standard: return activeID
        }
    }

    /// Profilo in uso e da dove viene: gioco specifico > emulatore > predefinito.
    public func resolve(_ ctx: KeyContext?) -> (profile: KeyProfile, scope: KeyScope) {
        for scope in [KeyScope.game, .emulator] {
            if let id = assignedID(scope, ctx), let p = profiles.first(where: { $0.id == id }) { return (p, scope) }
        }
        return (active, .standard)
    }

    /// Profilo da mostrare per un livello: il suo, altrimenti quello che eredita dai livelli sotto.
    public func profile(for scope: KeyScope, _ ctx: KeyContext?) -> KeyProfile {
        let order: [KeyScope] = scope == .game ? [.game, .emulator] : scope == .emulator ? [.emulator] : []
        for s in order {
            if let id = assignedID(s, ctx), let p = profiles.first(where: { $0.id == id }) { return p }
        }
        return active
    }

    /// Usa un profilo per un livello. Gioco senza nome o emulatore sconosciuto: niente.
    public mutating func assign(_ id: String, scope: KeyScope, _ ctx: KeyContext?) {
        guard exists(id) else { return }
        switch scope {
        case .game:
            guard let k = ctx?.gameKey, let name = ctx?.game else { return }
            byGame[k] = id
            gameNames[k] = name.trimmingCharacters(in: .whitespacesAndNewlines)
        case .emulator:
            guard let pkg = ctx?.package, !pkg.isEmpty else { return }
            byEmulator[pkg] = id
        case .standard:
            activeID = id
        }
    }

    /// Toglie il profilo di un livello (si torna a quello che eredita). Il predefinito resta sempre.
    public mutating func clear(_ scope: KeyScope, _ ctx: KeyContext?) {
        switch scope {
        case .game: if let k = ctx?.gameKey { byGame[k] = nil; gameNames[k] = nil }
        case .emulator: if let pkg = ctx?.package { byEmulator[pkg] = nil }
        case .standard: break
        }
    }

    /// Profilo modificabile per un livello: se quello mostrato è di serie, o è ereditato da un altro livello, se ne fa
    /// una copia personale assegnata solo a questo livello (così cambiare i tasti di un gioco non cambia l'emulatore).
    public mutating func editable(_ scope: KeyScope, _ ctx: KeyContext?, copyName: String) -> String {
        if scope == .standard { return editableActive(copyName: copyName) }
        let shown = profile(for: scope, ctx)
        if !shown.builtIn && assignedID(scope, ctx) == shown.id { return shown.id }
        let canAssign = scope == .game ? ctx?.gameKey != nil : (ctx?.package?.isEmpty == false)
        guard canAssign else { return editableActive(copyName: copyName) }
        let copy = duplicate(shown.id, name: freeName(copyName), makeActive: false)
        assign(copy.id, scope: scope, ctx)
        return copy.id
    }

    /// Testo per la finestra del Thor con il profilo in uso in quel contesto; nil = tastiera non trasformata.
    public func environmentValue(for ctx: KeyContext?) -> String? {
        let p = resolve(ctx).profile
        guard enabled, p.isValid else { return nil }
        return KeyMapEncoding.encode(p.remapTable)
    }

    /// Assegnazioni a profili che non esistono più: via.
    mutating func pruneAssignments() {
        let ids = Set(profiles.map(\.id))
        byEmulator = byEmulator.filter { ids.contains($0.value) }
        byGame = byGame.filter { ids.contains($0.value) }
        gameNames = gameNames.filter { byGame[$0.key] != nil }
    }

    public var active: KeyProfile { profiles.first { $0.id == activeID } ?? KeyProfile.retroArch }

    /// Testo per la finestra del Thor; nil = tastiera non trasformata (spenta o profilo non valido).
    public var environmentValue: String? { environmentValue(for: nil) }

    public static func load(from url: URL) -> KeyProfileStore {
        guard let d = try? Data(contentsOf: url), var s = try? JSONDecoder().decode(KeyProfileStore.self, from: d) else { return KeyProfileStore() }
        // i profili di serie si aggiornano sempre
        s.profiles.removeAll { $0.builtIn }
        s.profiles.insert(contentsOf: KeyProfile.builtIns, at: 0)
        if !s.profiles.contains(where: { $0.id == s.activeID }) { s.activeID = KeyProfile.wasd.id }
        s.pruneAssignments()
        return s
    }

    public func save(to url: URL) throws {
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        try e.encode(self).write(to: url, options: .atomic)
    }

    /// Copia modificabile di un profilo (i profili di serie non si cambiano).
    public mutating func duplicate(_ id: String, name: String, makeActive: Bool = true) -> KeyProfile {
        var p = profiles.first { $0.id == id } ?? KeyProfile.retroArch
        p.id = UUID().uuidString
        p.name = name
        p.builtIn = false
        profiles.append(p)
        if makeActive { activeID = p.id }
        return p
    }

    /// Nome libero per un nuovo profilo: «Personale», «Personale 2»…
    public func freeName(_ base: String) -> String {
        let names = Set(profiles.map(\.name))
        if !names.contains(base) { return base }
        return (2...).lazy.map { "\(base) \($0)" }.first { !names.contains($0) }!
    }

    /// Profilo modificabile su cui scrivere: se quello attivo è di serie se ne fa prima una copia (che diventa l'attivo).
    public mutating func editableActive(copyName: String) -> String {
        if !active.builtIn { return activeID }
        return duplicate(activeID, name: freeName(copyName)).id
    }

    /// Toglie l'assegnazione di un pulsante facoltativo (il suo tasto canonico passa così com'è).
    public mutating func unbind(_ control: ThorControl, in id: String) {
        guard !control.isRequired, let i = profiles.firstIndex(where: { $0.id == id }), !profiles[i].builtIn else { return }
        profiles[i].bindings[control] = nil
    }

    /// Assegna un tasto; se era di un altro pulsante, i due si scambiano (mai un tasto su due pulsanti).
    public mutating func bind(_ control: ThorControl, to key: UInt16, in id: String) {
        guard let i = profiles.firstIndex(where: { $0.id == id }), !profiles[i].builtIn, KeyNames.isAssignable(key) else { return }
        let old = profiles[i].bindings[control]
        if let other = profiles[i].bindings.first(where: { $0.value == key && $0.key != control })?.key {
            // il pulsante scelto non aveva un tasto: un pulsante obbligatorio non può restare senza → niente scambio
            if old == nil && other.isRequired { return }
            profiles[i].bindings[other] = old
        }
        profiles[i].bindings[control] = key
    }

    public mutating func delete(_ id: String) {
        profiles.removeAll { $0.id == id && !$0.builtIn }
        if activeID == id { activeID = KeyProfile.wasd.id }
        pruneAssignments()
    }
}

/// Dove sta scrcpy: quello incluso nell'app (`Contents/Resources/scrcpy/scrcpy` + `scrcpy-server` accanto) vince sempre;
/// Homebrew solo se il pacchetto non lo contiene (build di sviluppo).
public enum ScrcpyLocator {
    public struct Found: Sendable, Equatable {
        public let executable: String
        /// `scrcpy-server` da indicare con SCRCPY_SERVER_PATH (nil = lo trova scrcpy da solo, come con Homebrew).
        public let server: String?
        public let bundled: Bool
    }

    public static func resolve(resources: String?, systemDirs: [String] = BundledTools.systemDirectories,
                               isExecutable: (String) -> Bool, exists: (String) -> Bool) -> Found? {
        if let r = resources {
            let dir = (r as NSString).appendingPathComponent("scrcpy")
            let exe = (dir as NSString).appendingPathComponent("scrcpy"), server = (dir as NSString).appendingPathComponent("scrcpy-server")
            if isExecutable(exe), exists(server) { return Found(executable: exe, server: server, bundled: true) }
        }
        for d in systemDirs {
            let exe = (d as NSString).appendingPathComponent("scrcpy")
            if isExecutable(exe) { return Found(executable: exe, server: nil, bundled: false) }
        }
        return nil
    }

    public static var current: Found? {
        resolve(resources: Bundle.main.resourceURL?.path,
                isExecutable: { FileManager.default.isExecutableFile(atPath: $0) },
                exists: { FileManager.default.fileExists(atPath: $0) })
    }
}
extension ThorControl: CodingKeyRepresentable {}

/// Controllo (sola lettura) di `retroarch.cfg`: le funzioni rapide della tastiera funzionano in RetroArch?
public enum RetroArchHotkeys {
    public struct Report: Sendable, Equatable {
        /// «Tasto abilita scorciatoie» assegnato: le scorciatoie (anche da tastiera) valgono solo tenendolo premuto.
        public var enableBound: Bool
        /// Funzioni rapide il cui tasto in RetroArch non è quello canonico di Cartuccia (es. salva stato ≠ F2).
        public var mismatched: [ThorControl]
        public var ok: Bool { !enableBound && mismatched.isEmpty }
    }

    /// Nome del tasto in retroarch.cfg per i tasti canonici delle funzioni rapide.
    static let names: [ThorControl: (String, String)] = [
        .fastForward: ("input_toggle_fast_forward", "space"), .fastForwardHold: ("input_hold_fast_forward", "l"),
        .saveState: ("input_save_state", "f2"), .loadState: ("input_load_state", "f4"),
        .rewind: ("input_rewind", "r"), .menu: ("input_menu_toggle", "f1"),
    ]

    public static func values(_ cfg: String) -> [String: String] {
        var v: [String: String] = [:]
        for line in cfg.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let k = parts[0].trimmingCharacters(in: .whitespaces)
            v[k] = parts[1].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        return v
    }

    public static func check(_ cfg: String) -> Report {
        let v = values(cfg)
        let bound = { (k: String) in v[k].map { !$0.isEmpty && $0 != "nul" } ?? false }
        let enable = ["input_enable_hotkey", "input_enable_hotkey_btn", "input_enable_hotkey_axis", "input_enable_hotkey_mbtn"]
            .contains(where: bound)
        let wrong = ThorControl.allCases.filter { c in
            guard let (k, want) = names[c], let have = v[k] else { return false }
            return have.lowercased() != want
        }
        return Report(enableBound: enable, mismatched: wrong)
    }
}
