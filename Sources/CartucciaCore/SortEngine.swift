import Foundation

/// Una cartella console esistente nella destinazione (sul Thor: da systeminfo.txt di ES-DE).
public struct DestinationFolder: Sendable, Hashable {
    public var name: String
    public var fullName: String
    public var extensions: [String]
    /// Console di una cartella non standard (senza systeminfo.txt), letta da Cartuccia: «Game Boy Advance» → gba.
    public var system: String?

    public init(name: String, fullName: String = "", extensions: [String] = [], system: String? = nil) {
        self.name = name
        self.fullName = fullName
        self.extensions = extensions.map { $0.lowercased() }
        self.system = system
    }
}

/// Scelte ricordate dall'utente ("ricorda per questa estensione / cartella di origine").
public struct SortMemory: Codable, Sendable, Equatable {
    public var byExtension: [String: String] = [:]
    public var bySourceFolder: [String: String] = [:]

    public init(byExtension: [String: String] = [:], bySourceFolder: [String: String] = [:]) {
        self.byExtension = byExtension
        self.bySourceFolder = bySourceFolder
    }

    public static var url: URL { RulesStore.directory.appendingPathComponent("smistamento-ricordati.json") }

    public static func load() -> SortMemory {
        guard let d = try? Data(contentsOf: url), let m = try? JSONDecoder().decode(SortMemory.self, from: d) else {
            return SortMemory()
        }
        return m
    }

    public func save() {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(self).write(to: Self.url, options: .atomic)
    }
}

/// Esito della scelta della cartella per un file.
public struct SortDecision: Sendable, Equatable {
    public enum Reason: String, Sendable {
        case remembered        // scelta ricordata
        case recognized        // una sola console possibile
        case onlyFolder        // più console possibili, ma una sola cartella compatibile esiste
        case sourceFolder      // dal nome della cartella di origine
        case destinationCatalog // dalle estensioni dichiarate nelle cartelle di destinazione (systeminfo.txt)
        case none
    }
    /// Nome della cartella di destinazione ("" = da scegliere).
    public var folder: String
    public var reason: Reason
    /// Cartelle possibili (per l'avviso "ambiguo" e per proporre le alternative).
    public var alternatives: [String]
    /// La cartella non esiste ancora e verrà creata.
    public var isNewFolder: Bool

    public var isCertain: Bool {
        switch reason {
        case .remembered, .recognized: return !folder.isEmpty
        case .onlyFolder, .sourceFolder, .destinationCatalog: return !folder.isEmpty && alternatives.count <= 1
        case .none: return false
        }
    }
}

/// Decide in quale cartella mettere un file.
public struct SortEngine: Sendable {
    public let rules: RuleSet
    public let folders: [DestinationFolder]
    public let memory: SortMemory
    let resolver: FolderResolver

    /// Estensioni troppo generiche per dedurre la console dall'elenco di systeminfo.txt.
    static let genericExtensions: Set<String> = ["zip", "7z", "rar", "bin", "iso", "img", "cue", "chd", "m3u",
                                                 "txt", "cfg", "ccd", "sub", "mds", "mdf", "toc", "dat", "ecm",
                                                 "pbp", "cso", "rom", "elf", "dsk", "tap", "exe", "bat", "com"]

    public init(rules: RuleSet, folders: [DestinationFolder], memory: SortMemory = SortMemory()) {
        self.rules = rules
        self.folders = folders
        self.memory = memory
        self.resolver = FolderResolver(rules: rules, existingFolders: folders.map(\.name),
                                       systems: Dictionary(folders.compactMap { f in f.system.map { (f.name, $0) } },
                                                           uniquingKeysWith: { a, _ in a }))
    }

    func exists(_ name: String) -> Bool { folders.contains { $0.name.lowercased() == name.lowercased() } }

    func existingName(_ name: String) -> String {
        folders.first { $0.name.lowercased() == name.lowercased() }?.name ?? name
    }

    /// - Parameters:
    ///   - detection: risultato del riconoscimento (estensione/contenuto).
    ///   - fileExtension: estensione del file (minuscola).
    ///   - sourceFolderPath: percorso completo della cartella di origine (per le scelte ricordate).
    public func decide(detection: Detection, fileExtension: String, sourceFolderPath: String?) -> SortDecision {
        let ext = fileExtension.lowercased()
        let sourceName = sourceFolderPath.map { ($0 as NSString).lastPathComponent }

        // 1. Scelte ricordate: prima per cartella di origine (più specifica), poi per estensione.
        if let src = sourceFolderPath, let f = memory.bySourceFolder[src] {
            return SortDecision(folder: existingName(f), reason: .remembered, alternatives: [], isNewFolder: !exists(f))
        }
        if let f = memory.byExtension[ext] {
            return SortDecision(folder: existingName(f), reason: .remembered, alternatives: [], isNewFolder: !exists(f))
        }

        // 2-4. Riconoscimento + cartelle esistenti + cartella di origine (FolderResolver).
        let c = detection.candidates
        if !c.isEmpty {
            let alternatives = uniq(c.map { resolver.existingFolder(for: $0) ?? $0 })
            let folder = resolver.destination(candidates: c, sourceFolderName: sourceName)
            if !folder.isEmpty {
                let reason: SortDecision.Reason
                if c.count == 1 { reason = .recognized }
                else if alternatives.filter(exists).count == 1 && exists(folder) { reason = .onlyFolder }
                else { reason = .sourceFolder }
                // Più console possibili: la scelta va mostrata come "da controllare" con le alternative.
                return SortDecision(folder: folder, reason: reason,
                                    alternatives: reason == .recognized ? [] : alternatives,
                                    isNewFolder: !exists(folder))
            }
            return SortDecision(folder: "", reason: .none, alternatives: alternatives, isNewFolder: false)
        }

        // 5. Estensione sconosciuta alle regole: cartelle di destinazione che dichiarano di supportarla.
        if !ext.isEmpty && !Self.genericExtensions.contains(ext) {
            let supporting = folders.filter { $0.extensions.contains(ext) }.map(\.name)
            if supporting.count == 1 {
                return SortDecision(folder: supporting[0], reason: .destinationCatalog, alternatives: [], isNewFolder: false)
            }
            if supporting.count > 1 {
                // Se la cartella di origine coincide con una di queste, vince lei.
                if let s = sourceName, let m = supporting.first(where: { normalizeName($0) == normalizeName(s) }) {
                    return SortDecision(folder: m, reason: .sourceFolder, alternatives: [], isNewFolder: false)
                }
                return SortDecision(folder: "", reason: .none, alternatives: supporting, isNewFolder: false)
            }
        }

        // Ultimo ripiego: il nome della cartella di origine.
        if let s = sourceName {
            let f = resolver.destination(candidates: [], sourceFolderName: s)
            if !f.isEmpty {
                return SortDecision(folder: f, reason: .sourceFolder, alternatives: [], isNewFolder: !exists(f))
            }
        }
        return SortDecision(folder: "", reason: .none, alternatives: [], isNewFolder: false)
    }

    /// Cartella da usare se l'utente sceglie la console `systemID` (esistente o da creare).
    public func folder(forSystem systemID: String) -> String {
        resolver.existingFolder(for: systemID) ?? existingName(systemID)
    }

    private func uniq(_ a: [String]) -> [String] {
        var seen = Set<String>()
        return a.filter { seen.insert($0.lowercased()).inserted }
    }
}
