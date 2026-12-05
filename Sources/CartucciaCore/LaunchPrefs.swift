import Foundation

/// Scelte di avvio per singolo gioco: emulatore preferito e «non mostrare più» la conferma.
/// Indicizzate per chiave stabile (`console|percorso relativo alla cartella della console`), mai per un elenco fisso:
/// un gioco nuovo non ha voce e quindi mostra la conferma finché l'utente non dice altrimenti.
public struct LaunchPrefs: Codable, Equatable, Sendable {

    public struct Entry: Codable, Equatable, Sendable {
        /// Pacchetto dell'emulatore scelto; nil = «Automatico».
        public var emulator: String?
        /// «Non mostrare più per questo gioco».
        public var skipConfirm: Bool
        public init(emulator: String? = nil, skipConfirm: Bool = false) {
            self.emulator = emulator; self.skipConfirm = skipConfirm
        }
        var isEmpty: Bool { emulator == nil && !skipConfirm }
    }

    public var games: [String: Entry] = [:]
    public init(games: [String: Entry] = [:]) { self.games = games }

    // MARK: chiave

    /// Chiave stabile di un file del Thor: id della console + percorso relativo alla sua cartella
    /// («gba|Pokemon Verde.gba», «psx|Final Fantasy VII/Disc 1.chd»). `/sdcard/…` e `/storage/emulated/0/…` coincidono.
    /// `system` traduce il nome della cartella console nel suo id (cartelle non standard). Fuori dalla cartella ROM:
    /// cartella del file come console e il solo nome del file.
    public static func key(path: String, romRoot: String?, system: (String) -> String) -> String {
        let p = GameLaunch.storagePath(path)
        if let root = romRoot.map({ GameLaunch.storagePath($0) }).map({ $0.hasSuffix("/") ? String($0.dropLast()) : $0 }),
           p.lowercased().hasPrefix(root.lowercased() + "/") {   // FUSE del Thor: maiuscole indifferenti
            let rel = p.dropFirst(root.count + 1)
            let parts = rel.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            let console = system(String(parts[0]))
            return console + "|" + (parts.count > 1 ? String(parts[1]) : "")
        }
        let parent = ((p as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return system(parent) + "|" + (p as NSString).lastPathComponent
    }

    // MARK: lettura

    public func entry(_ key: String) -> Entry { games[key] ?? Entry() }

    /// Come avviare un gioco adesso. `available` = pacchetti degli emulatori adatti e installati (nil = non ancora
    /// letti dal Thor: la scelta salvata si prende per buona).
    public struct Decision: Equatable, Sendable {
        /// Emulatore da usare; nil = «Automatico».
        public var emulator: String?
        /// Mostrare la conferma prima di avviare.
        public var confirm: Bool
        /// L'emulatore scelto non c'è più sul Thor: si torna ad «Automatico» e si richiede la conferma.
        public var stale: Bool
    }

    public func decision(_ key: String, available: Set<String>?) -> Decision {
        let e = entry(key)
        if let emu = e.emulator, let available, !available.contains(emu) {
            return Decision(emulator: nil, confirm: true, stale: true)
        }
        return Decision(emulator: e.emulator, confirm: !e.skipConfirm, stale: false)
    }

    // MARK: scrittura (solo la voce di quel gioco)

    public mutating func setEmulator(_ emulator: String?, for key: String) {
        var e = entry(key); e.emulator = emulator; store(e, key)
    }

    public mutating func setSkipConfirm(_ skip: Bool, for key: String) {
        var e = entry(key); e.skipConfirm = skip; store(e, key)
    }

    private mutating func store(_ e: Entry, _ key: String) {
        if e.isEmpty { games[key] = nil } else { games[key] = e }
    }

    /// Un file o una cartella rinominati/spostati: le voci seguono il nuovo percorso. Chiavi di cartella: quella di
    /// una cartella console finisce con «|» (vale per tutto il suo contenuto). true = qualcosa è cambiato.
    @discardableResult
    public mutating func moved(fromKey old: String, toKey new: String) -> Bool {
        guard old != new else { return false }
        var changed = false
        for (k, v) in games {
            let target: String?
            if k == old { target = new }
            else if old.hasSuffix("|"), k.hasPrefix(old) { target = new + k.dropFirst(old.count) }
            else if k.hasPrefix(old + "/") { target = new + k.dropFirst(old.count) }
            else { target = nil }
            guard let target else { continue }
            games[k] = nil
            games[target] = v
            changed = true
        }
        return changed
    }
}
