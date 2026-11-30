import Foundation
import ADBKit

/// Controlli della «Salute della libreria»: logica pura (testata), la schermata sta nell'app.
public enum LibraryHealth {
    public struct Folder: Sendable {
        public let name: String
        public let extensions: [String]   // supportate (systeminfo.txt)
        public let convertible: [String]  // convertibili per questa console (es. nsz per switch)
        public init(name: String, extensions: [String], convertible: [String]) {
            self.name = name; self.extensions = extensions; self.convertible = convertible
        }
    }

    /// Giochi in un formato che la cartella NON elenca tra i supportati, ma che si può convertire (es. .nsz con Eden).
    public static func unsupportedFormat(_ files: [Duplicates.File], folders: [Folder]) -> [Duplicates.File] {
        let byName = Dictionary(folders.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        return files.filter { f in
            guard let fo = byName[f.folder.lowercased()], !fo.extensions.isEmpty else { return false }
            return !fo.extensions.contains(f.ext) && fo.convertible.contains(f.ext)
        }
    }

    /// Giochi a più dischi senza playlist .m3u, per cartella (nomi di tutti i file della cartella).
    public static func missingPlaylists(_ namesByFolder: [String: [String]]) -> [(folder: String, playlist: MultiDisc.Playlist)] {
        namesByFolder.keys.sorted().flatMap { folder in
            MultiDisc.plan(files: namesByFolder[folder] ?? []).map { (folder, $0) }
        }
    }

    /// File di gioco vuoti (0 byte): copia interrotta o file rovinato.
    public static func emptyFiles(_ files: [Duplicates.File]) -> [Duplicates.File] {
        files.filter { $0.size == 0 }
    }

    /// Switch: update e DLC nella cartella dei giochi (Cocoon li mostra come giochi separati).
    public static func switchExtras(_ files: [Duplicates.File]) -> [Duplicates.File] {
        files.filter { $0.folder.lowercased() == "switch" && GameNames.kind(of: $0.name) != .game }
    }

    /// Update e DLC raggruppati per gioco, una riga ciascuno: «Mario Kart 8 Deluxe — update + 2 DLC».
    public static func switchExtrasByGame(_ names: [String]) -> [String] {
        var order: [String] = []
        var counts: [String: (updates: Int, dlc: Int)] = [:]
        for n in names {
            var t = (GameNames.cleanName(n) as NSString).deletingPathExtension
            if let r = t.range(of: #"\s*\((Update|DLC)[^)]*\)\s*$"#, options: [.regularExpression, .caseInsensitive]) {
                t.removeSubrange(r)
            }
            t = t.trimmingCharacters(in: .whitespaces)
            if counts[t] == nil { order.append(t); counts[t] = (0, 0) }
            if GameNames.kind(of: n) == .update { counts[t]!.updates += 1 } else { counts[t]!.dlc += 1 }
        }
        return order.map { t in
            let c = counts[t]!
            var parts: [String] = []
            if c.updates > 0 { parts.append(c.updates == 1 ? "update" : L("\(c.updates) update")) }
            if c.dlc > 0 { parts.append(c.dlc == 1 ? "DLC" : L("\(c.dlc) DLC")) }
            return "\(t) — " + parts.joined(separator: " + ")
        }
    }
}

extension RetroAchievements {
    /// Come RetroAchievements calcola l'impronta per le console a cartuccia (le altre hanno metodi complessi: escluse).
    public enum HashMethod: Sendable { case plain, nesHeader, snesHeader }

    public static func hashMethod(forFolder folder: String) -> HashMethod? {
        switch folder.lowercased() {
        case "gb", "gbc", "gba", "megadrive", "genesis", "mastersystem", "gamegear", "atari2600", "atari7800",
             "ngp", "ngpc", "pokemini", "virtualboy", "wonderswan", "wonderswancolor", "sg-1000", "colecovision", "vectrex":
            return .plain
        case "nes", "famicom": return .nesHeader       // senza l'intestazione iNES di 16 byte
        case "snes", "sfc": return .snesHeader          // senza l'intestazione da 512 byte del copier, se c'è
        default: return nil
        }
    }

    /// Comando shell (Android) che stampa l'impronta MD5 di `path` come la calcola RetroAchievements.
    /// `md5sum` legge dallo standard input: così il nome del file non compare mai nel risultato.
    static func hashCommand(_ method: HashMethod, path: String) -> String {
        let p = AndroidShell.quote(path)
        let whole = "md5sum < \(p) | cut -d' ' -f1"
        switch method {
        case .plain: return whole
        case .nesHeader:
            return "if [ \"$(head -c 4 < \(p))\" = \"$(printf 'NES\\032')\" ]; then tail -c +17 < \(p) | md5sum | cut -d' ' -f1; else \(whole); fi"
        case .snesHeader:
            return "s=$(stat -c %s -- \(p)); if [ $((s % 1024)) -eq 512 ]; then tail -c +513 < \(p) | md5sum | cut -d' ' -f1; else \(whole); fi"
        }
    }

    /// Impronte di molti file in pochi comandi. Ogni riga è «H|indice|impronta»: il nome del file resta sul Mac.
    public static func hashScripts(_ method: HashMethod, paths: [String]) -> [String] {
        AndroidShell.batches(paths.enumerated().map { i, p in "echo \"H|\(i)|$(\(hashCommand(method, path: p)))\"" })
    }

    /// Righe di `hashScripts` → indice del file e impronta minuscola.
    public static func parseHashes(_ out: String) -> [Int: String] {
        var r: [Int: String] = [:]
        for l in out.split(separator: "\n") {
            let p = l.split(separator: "|", omittingEmptySubsequences: false)
            if p.count == 3, p[0] == "H", let i = Int(p[1]) { r[i] = p[2].trimmingCharacters(in: .whitespaces).lowercased() }
        }
        return r
    }

    /// Elenco giochi con le impronte (`API_GetGameList` con `h=1`): tutte le impronte riconosciute, minuscole.
    public static func gameHashesURL(console: Int, user: String, key: String) -> URL? {
        var c = URLComponents(string: "https://retroachievements.org/API/API_GetGameList.php")!
        c.queryItems = [URLQueryItem(name: "y", value: key), URLQueryItem(name: "z", value: user),
                        URLQueryItem(name: "i", value: String(console)), URLQueryItem(name: "h", value: "1")]
        return c.url
    }

    public static func parseGameHashes(_ data: Data) -> Set<String>? {
        guard let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        var out = Set<String>()
        for r in arr { for h in (r["Hashes"] as? [String]) ?? [] { out.insert(h.lowercased()) } }
        return out
    }
}

// MARK: - Controlli aggiunti

/// Quali app del Thor aprono quale console (pacchetti Android). RetroArch copre molte console retrò.
public enum EmulatorMap {
    static let retroarch = ["com.retroarch.aarch64", "com.retroarch", "com.retroarch.ra32"]
    public static let byConsole: [String: [String]] = {
        var m: [String: [String]] = [
            "gba": ["com.pokelock.app", "com.pokedaisy.app", "it.dbtecno.pizzaboygbapro", "com.fastemulator.gba"],
            "gb": ["com.pokelock.app", "com.pokedaisy.app", "it.dbtecno.pizzaboypro"],
            "gbc": ["com.pokelock.app", "com.pokedaisy.app", "it.dbtecno.pizzaboypro"],
            "nds": ["me.magnum.melondualds", "me.magnum.melonds", "com.dsemu.drastic", "com.pokelock.app", "com.pokedaisy.app"],
            "n3ds": ["io.github.lime3ds.android", "org.azahar_emu.azahar", "io.github.borked3ds.android", "org.citra.citra_emu", "org.citra.emu"],
            "switch": ["dev.eden.eden_emulator", "org.yuzu.yuzu_emu", "org.citron.citron_emu", "org.sudachi.sudachi_emu", "dev.legacy.eden_emulator"],
            "ps2": ["xyz.aethersx2.android", "xyz.nethersx2.android", "come.nanodata.armsx2", "com.armsx2.android"],
            "psp": ["org.ppsspp.ppsspp", "org.ppsspp.ppssppgold"],
            "psx": ["com.github.stenzek.duckstation", "com.epsxe.ePSXe"],
            "gc": ["org.dolphinemu.dolphinemu", "org.mm.jr"], "gamecube": ["org.dolphinemu.dolphinemu", "org.mm.jr"],
            "wii": ["org.dolphinemu.dolphinemu", "org.mm.jr"],
            "wiiu": ["info.cemu.cemu"],
            "steam": ["app.gamenative"],
            "dreamcast": ["io.recompiled.redream", "com.flycast.emulator"],
            "n64": ["org.mupen64plusae.v3.fzurita"],
        ]
        // console coperte da RetroArch
        for c in ["gba", "gb", "gbc", "nes", "snes", "megadrive", "genesis", "mastersystem", "gamegear", "psx", "n64", "nds",
                  "pcengine", "tg16", "atari2600", "atarilynx", "neogeo", "arcade", "mame", "fbneo", "segacd", "sega32x",
                  "saturn", "dreamcast", "virtualboy", "wonderswan", "wonderswancolor", "ngp", "ngpc", "msx", "pokemini"] {
            m[c, default: []] += retroarch
        }
        return m
    }()

    /// Console con giochi ma senza nessuna app nota installata che le apra (solo quelle che conosciamo).
    public static func missing(consolesWithGames: [String], installed: Set<String>) -> [String] {
        consolesWithGames.filter { c in
            guard let apps = byConsole[c.lowercased()] else { return false }   // console sconosciuta: non giudichiamo
            return !apps.contains(where: installed.contains)
        }
    }
}

extension LibraryHealth {
    /// File in una cartella console che NON sono giochi di quella console ma lo sono di un'altra (es. un .nds in gba).
    /// `files`: (cartella, nome) di TUTTI i file delle cartelle console. Ritorna file e cartella giusta.
    public static func misplaced(_ files: [(folder: String, name: String)], folders: [Folder]) -> [(folder: String, name: String, belongs: String)] {
        var owners: [String: [String]] = [:]   // estensione → cartelle che la leggono
        for f in folders { for e in f.extensions { owners[e.lowercased(), default: []].append(f.name) } }
        let ignore: Set<String> = ["txt", "sav", "srm", "png", "jpg", "jpeg", "xml", "keys", "zip", "7z", "rar", "bin", "cue", "m3u", "iso", "chd", "img", "dat", "json", "cfg", "ini", "nfo"]
        var out: [(String, String, String)] = []
        for f in files {
            let ext = (f.name as NSString).pathExtension.lowercased()
            guard !ext.isEmpty, !ignore.contains(ext),
                  let me = folders.first(where: { $0.name.lowercased() == f.folder.lowercased() }),
                  !me.extensions.isEmpty,          // cartelle non di console (es. «updates»): non si giudicano
                  !me.extensions.map({ $0.lowercased() }).contains(ext), !me.convertible.contains(ext),
                  let others = owners[ext]?.filter({ $0.lowercased() != f.folder.lowercased() }), others.count == 1
            else { continue }
            out.append((f.folder, f.name, others[0]))
        }
        return out
    }
}

extension LibraryHealth {
    /// Nomi dei file di più cartelle: «D|indice», poi un nome per riga (senza percorso).
    public static func listScripts(root: String, folders: [String]) -> [String] {
        AndroidShell.batches(folders.enumerated().map { i, f in
            "echo 'D|\(i)'; find \(AndroidShell.quote(RemotePath.join(root, f) + "/")) -mindepth 1 -maxdepth 1 \(AndroidShell.skipNewlines) 2>/dev/null"
        })
    }

    public static func parseLists(_ out: String, folders: [String]) -> [String: [String]] {
        var names: [String: [String]] = [:], cur: String?
        for l in out.split(separator: "\n").map(String.init) {
            if l.hasPrefix("D|"), let i = Int(l.dropFirst(2)), folders.indices.contains(i) { cur = folders[i] }
            else if l.hasPrefix("/"), let c = cur { names[c, default: []].append(RemotePath.name(l)) }
        }
        return names
    }
}
