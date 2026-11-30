import Foundation
import ADBKit
import CartucciaCore

/// Dove sta un file: sul Thor (seriale adb) o sul Mac.
enum FileSource: Hashable, Sendable {
    case device(String)
    case local

    var isDevice: Bool { if case .device = self { return true } else { return false } }
}

/// Una posizione navigabile: sorgente + cartella.
struct Place: Hashable, Sendable {
    var source: FileSource
    var path: String
}

/// Categoria per i filtri rapidi.
enum FileCategory: String, CaseIterable, Sendable {
    case folder, rom, save, image, other

    var label: String {
        switch self {
        case .folder: return L("Cartella")
        case .rom: return "ROM"
        case .save: return L("Salvataggio")
        case .image: return L("Immagine")
        case .other: return L("Other")
        }
    }
}

/// Un file o una cartella mostrato nell'esplora file.
struct FileItem: Identifiable, Hashable, Sendable {
    var source: FileSource
    var name: String
    var path: String
    var isDirectory: Bool
    var size: Int64
    var modified: Date
    /// Nome esteso della console (cartelle ROM o file con estensione riconosciuta).
    var console: String = ""
    var consoleID: String = ""
    var category: FileCategory = .other
    /// Cartella console dentro la cartella ROM (mostra l'icona della console).
    var isConsoleFolder = false
    /// Giochi contenuti (solo cartelle console).
    var gameCount: Int?
    /// Dentro una cartella console: è un gioco? (nil = fuori dalle cartelle console)
    var isGame: Bool?
    /// Per i giochi: base, aggiornamento o DLC.
    var contentKind: ContentKind?

    var id: String {
        switch source {
        case .device(let s): return "adb:\(s):\(path)"
        case .local: return "file:\(path)"
        }
    }

    var place: Place { Place(source: source, path: path) }

    /// Nome da mostrare: per i giochi nelle cartelle console, la versione pulita (il file NON viene rinominato).
    var displayName: String {
        guard isGame == true, UserDefaults.standard.object(forKey: "cleanDisplayNames") as? Bool ?? true else { return name }
        return (GameNames.cleanName(name) as NSString).deletingPathExtension
    }
    var parentPlace: Place { Place(source: source, path: RemotePath.parent(path)) }
    var fileExtension: String { isDirectory ? "" : (name as NSString).pathExtension.lowercased() }
    var isHidden: Bool { name.hasPrefix(".") }
    var localURL: URL? { source == .local ? URL(fileURLWithPath: path) : nil }

    /// Descrizione del tipo per la colonna "Tipo".
    var kindLabel: String {
        if isDirectory { return consoleID.isEmpty ? L("Cartella") : L("Cartella ROM") }
        let e = fileExtension
        if category == .rom { return L("ROM \(e.uppercased())") }
        return e.isEmpty ? L("Documento") : L("File \(e.uppercased())")
    }

    // Chiavi di ordinamento (Table richiede valori Comparable non opzionali).
    var sortSize: Int64 { isDirectory && gameCount == nil ? -1 : size }
    var sortConsole: String { console.isEmpty ? "\u{FFFF}" : console }
}

/// Classifica i file e associa le console usando le regole dell'utente.
struct FileAnnotator: Sendable {
    let rules: RuleSet
    let detector: Detector

    static let saveExtensions: Set<String> = ["srm", "sav", "state", "sv", "dsv", "sa1", "mcr", "mcd", "ps2",
                                              "eep", "fla", "sra", "mpk", "auto", "ss0", "ss1", "ss2", "ss3"]
    static let documentExtensions: Set<String> = ["txt", "nfo", "md", "pdf", "xml", "json", "cfg", "ini",
                                                  "html", "htm", "dat", "log", "sfv", "md5", "sha1", "url"]
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "bmp", "heic", "tif", "tiff"]
    static let romLikeExtensions: Set<String> = ["iso", "bin", "cue", "chd", "img", "zip", "7z", "rar", "m3u", "gdi",
                                                 "mdf", "pbp", "cso", "rvz", "gcz", "wia", "wbfs"]

    init(rules: RuleSet) {
        self.rules = rules
        self.detector = Detector(rules: rules)
    }

    /// - Parameter romRoot: cartella ROM principale; le sue sottocartelle vengono associate a una console.
    func annotate(_ items: [FileItem], romRoot: String?) -> [FileItem] {
        let resolver = FolderResolver(rules: rules, existingFolders: [])
        return items.map { item in
            var it = item
            if it.isDirectory {
                it.category = .folder
                if let root = romRoot, RemotePath.parent(it.path).lowercased() == root.lowercased(),
                   let sys = resolver.system(forFolder: it.name) {
                    it.consoleID = sys.id
                    it.console = sys.name
                }
                return it
            }
            let e = it.fileExtension
            if Self.saveExtensions.contains(e) {
                it.category = .save
            } else if Self.imageExtensions.contains(e) {
                it.category = .image
            } else {
                let c = detector.candidates(forExtension: e)
                if !c.isEmpty {
                    it.category = .rom
                    if c.count == 1 {
                        it.consoleID = c[0]
                        it.console = rules.displayName(c[0])
                    } else {
                        it.console = c.map { rules.displayName($0) }.joined(separator: " / ")
                    }
                } else if Self.romLikeExtensions.contains(e) {
                    it.category = .rom
                }
            }
            // Dentro una cartella console, la console della cartella vale per i suoi file.
            if it.consoleID.isEmpty, let root = romRoot, it.category != .image, it.category != .save,
               !Self.documentExtensions.contains(e) {
                let parent = RemotePath.parent(it.path)
                if RemotePath.parent(parent).lowercased() == root.lowercased(),
                   let sys = resolver.system(forFolder: RemotePath.name(parent)) {
                    it.consoleID = sys.id
                    it.console = sys.name
                }
            }
            return it
        }
    }
}
