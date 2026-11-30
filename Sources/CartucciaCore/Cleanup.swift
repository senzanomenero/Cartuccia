import Foundation
import ADBKit

/// Regole (pure, testate) dello strumento Pulizia: cosa è un orfano, quando un APK è superfluo.
/// Nessuna di queste funzioni tocca il Thor: decidono soltanto cosa PROPORRE all'utente.
public enum Cleanup {
    /// Nome della ROM a cui appartiene un'immagine di Cocoon («<rom>__cocoon_edit_N_<uuid>.png») o di ES-DE
    /// («<rom>.png»). Nil se il nome non segue nessuno dei due schemi.
    public static func mediaROMBase(_ fileName: String) -> String? {
        if let r = fileName.range(of: "__cocoon_edit_") { return String(fileName[..<r.lowerBound]) }
        let base = (fileName as NSString).deletingPathExtension
        return base.isEmpty ? nil : base
    }

    /// Nomi (senza estensione) di tutti i file di una cartella console: un'immagine è orfana solo se il suo nome
    /// non corrisponde a NESSUN file (prudente: basta un .cue, un .m3u o un salvataggio con quel nome per tenerla).
    public static func romBases(_ fileNames: [String]) -> Set<String> {
        Set(fileNames.map { ($0 as NSString).deletingPathExtension.lowercased() })
    }

    public static func isOrphanMedia(_ fileName: String, romBases: Set<String>) -> Bool {
        guard let b = mediaROMBase(fileName)?.lowercased() else { return false }
        return !romBases.contains(b)
    }

    public enum APKState: Equatable, Sendable {
        /// Installata con la stessa versione o una più nuova: l'APK non serve più.
        case installed
        /// L'app sul Thor è più vecchia di questo APK: potrebbe servire per aggiornarla.
        case newerThanInstalled
        /// L'app non è installata.
        case notInstalled
        /// Non si è riusciti a leggere l'APK.
        case unreadable
    }

    public static func apkState(apkVersion: Int?, installedVersion: Int?, readable: Bool) -> APKState {
        guard readable else { return .unreadable }
        guard let inst = installedVersion else { return .notInstalled }
        guard let v = apkVersion else { return .unreadable }
        return inst >= v ? .installed : .newerThanInstalled
    }

    /// Cartelle in Android/data o Android/obb rimaste senza la loro app.
    public static func leftoverPackages(folders: [String], installed: Set<String>) -> [String] {
        folders.filter { f in
            !f.hasPrefix(".") && f.contains(".") && !installed.contains(f)
        }
    }

    /// Doppioni: si possono eliminare tutte le copie tranne almeno una per gruppo.
    public static func canSelect(_ selectedInGroup: Int, groupSize: Int) -> Bool { selectedInGroup < groupSize - 1 }

    /// Cartella degli shader di UN gioco: esattamente `<cartella di Eden>/<ID titolo di 16 cifre>`, niente altro (`du` scrive
    /// riga per riga: una riga qualsiasi non deve diventare un percorso da svuotare).
    public static func isShaderFolder(_ path: String, root: String) -> Bool {
        guard path.hasPrefix(root + "/") else { return false }
        let id = path.dropFirst(root.count + 1)
        return id.utf8.count == 16 && id.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
    }

    /// Copie interrotte di Cartuccia (cavo staccato): file o cartelle `.xxxxxxxx.cartuccia-tmp` in una memoria. L'ora è quella
    /// del Thor.
    public static func temporaryCommand(_ volume: String) -> String {
        "date +%s; find \(AndroidShell.quote(volume + "/")) -name '.*\(ADBClient.temporarySuffix)' \(AndroidShell.skipNewlines) -prune -exec stat -c 'T|%s|%Y|%F|%n' {} + 2>/dev/null"
    }
    public struct Temporary: Equatable, Sendable { public var path: String; public var size: Int64; public var modified: Int64; public var isFolder: Bool }
    /// Età minima: un file appena scritto potrebbe essere di una copia ancora viva (anche da un altro Mac).
    public static let temporaryAge: Int64 = 3600
    public static func temporaries(_ out: String, volume: String) -> [Temporary] {
        let lines = out.split(separator: "\n").map(String.init)
        guard let now = lines.first.flatMap({ Int64($0.trimmingCharacters(in: .whitespaces)) }) else { return [] }
        return lines.dropFirst().compactMap { l in
            let f = l.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
            guard f.count == 5, f[0] == "T", let s = Int64(f[1]), let m = Int64(f[2]), f[4].hasPrefix(volume + "/"),
                  ADBClient.isTemporary(f[4]), now - m >= temporaryAge else { return nil }
            return Temporary(path: f[4], size: s, modified: m, isFolder: f[3].lowercased().contains("directory"))
        }
    }

    /// Firmware e chiavi Switch sparsi nella memoria (copie di quelli già installati nell'emulatore).
    public static func isSwitchSetupFile(_ name: String) -> Bool {
        let n = name.lowercased()
        if n == "prod.keys" || n == "title.keys" { return true }
        guard n.hasSuffix(".zip") else { return false }
        return n.contains("firmware") || n.contains("prodkeys") || n.contains("prod.keys") || n.contains("keys.zip")
    }
}

extension Cleanup {
    /// Manifest di più APK: «A|indice» seguito dal manifest in base64.
    public static func apkManifestScripts(paths: [String]) -> [String] {
        AndroidShell.batches(paths.enumerated().map { i, p in
            "echo 'A|\(i)'; unzip -p \(AndroidShell.quote(p)) AndroidManifest.xml 2>/dev/null | base64 -w0; echo"
        }, maxCount: 20)
    }

    /// Versioni installate: «P|indice», poi la riga di dumpsys. Il pacchetto viene da un APK qualsiasi: solo nomi validi.
    public static func packageVersionScripts(_ packages: [String]) -> (valid: [String], scripts: [String]) {
        let valid = packages.filter(AndroidShell.isValidPackage)
        return (valid, AndroidShell.batches(valid.enumerated().map { i, p in
            "echo 'P|\(i)'; dumpsys package \(AndroidShell.quote(p)) | grep -m1 versionCode="
        }, maxCount: 40))
    }
}

/// Immagini senza gioco: si confrontano con i giochi di TUTTE le cartelle ROM di tutte le memorie.
public enum OrphanMedia {
    /// Una cartella ROM: `entries` = percorsi relativi di file e cartelle; nil = non si è riusciti a leggerla.
    public struct Root: Equatable, Sendable {
        public var path: String
        public var entries: [String]?
        public init(path: String, entries: [String]?) { self.path = path; self.entries = entries }
    }

    /// Elenco di file E cartelle (anche un gioco fatto di una cartella ha le sue immagini), con l'esito in fondo.
    public static func listCommand(_ root: String) -> String {
        // «/» finale: se la cartella è un collegamento, `find` ci entra
        "find \(AndroidShell.quote(root + "/")) -mindepth 1 \(AndroidShell.skipNewlines) 2>&1; echo \"@@RC $?\""
    }

    /// nil = elenco incompleto o non letto (errori di `find`, comando interrotto).
    public static func parse(_ out: String, root: String) -> [String]? {
        var lines = out.split(separator: "\n").map(String.init)
        guard lines.popLast() == "@@RC 0" else { return nil }
        var entries: [String] = []
        for l in lines {
            var p = Substring(l)
            guard p.hasPrefix(root + "/") else { return nil }       // un messaggio d'errore: non ci si fida
            p = p.dropFirst(root.count).drop { $0 == "/" }
            if !p.isEmpty { entries.append(String(p)) }
        }
        return entries
    }

    /// File che ES-DE, Android e macOS mettono in ogni cartella: da soli non dicono che lì ci sono giochi.
    static func isService(_ name: String) -> Bool {
        name.hasPrefix(".") || ["systeminfo.txt", "noload.txt", "gamelist.xml", "readme.txt"].contains(name.lowercased())
    }

    /// Console con almeno un gioco (in qualsiasi memoria) → nomi da non considerare orfani. Una console con le sole cartelle
    /// preparate da ES-DE non compare: delle sue immagini non si dice nulla.
    public static func names(_ roots: [Root]) -> [String: Set<String>] {
        var out: [String: Set<String>] = [:]
        for e in roots.flatMap({ $0.entries ?? [] }) {
            let parts = e.split(separator: "/").map(String.init)
            guard parts.count >= 2, let name = parts.last, !isService(name) else { continue }
            // nome intero (cartelle, anche con un punto) e senza estensione (file)
            let key = NameKey.fold(parts[0]), n = NameKey.fold(name)
            out[key, default: []].formUnion([n, NameKey.fold((n as NSString).deletingPathExtension)])
        }
        return out
    }

    public static func isOrphan(_ media: String, system: String, names: [String: Set<String>]) -> Bool {
        guard let set = names[NameKey.fold(system)], let base = Cleanup.mediaROMBase(media) else { return false }
        return !set.contains(NameKey.fold(base))
    }

    /// Proposte già selezionate SOLO se si sa tutto: una memoria sola, una cartella ROM sola, letta per intero.
    public static func preselect(_ roots: [Root], volumes: Int) -> Bool {
        volumes == 1 && roots.count == 1 && roots.allSatisfy { $0.entries != nil }
    }
}
