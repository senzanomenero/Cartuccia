import Foundation
import ADBKit

/// Rilevamento dei duplicati nella libreria: stesso gioco in più copie, formati o cartelle.
public enum Duplicates {
    public struct File: Sendable, Hashable, Identifiable, Codable {
        public let path: String
        public let folder: String     // cartella console (id ES-DE)
        public let size: Int64
        public var name: String { (path as NSString).lastPathComponent }
        public var ext: String { (name as NSString).pathExtension.lowercased() }
        public var id: String { path }
        public init(path: String, folder: String, size: Int64) { self.path = path; self.folder = folder; self.size = size }
    }

    /// `identical` = stessa SHA‑1 letta da OGNI copia. Stessa dimensione non basta (le ROM di una console ce l'hanno quasi tutte).
    public enum Kind: Sendable { case identical, sameGame }

    public struct Group: Sendable, Identifiable {
        public let key: String
        public let title: String
        public var files: [File]
        public var kind: Kind
        public var id: String { key }
        /// Spazio liberabile tenendo solo la copia più grande.
        public var reclaimable: Int64 { files.map(\.size).reduce(0, +) - (files.map(\.size).max() ?? 0) }
    }

    /// Tracce e file accessori: non sono giochi a sé quando c'è un .cue/.gdi/.m3u accanto.
    static let companions: Set<String> = ["bin", "img", "raw", "sub", "ape", "wav", "iso"]
    static let indexes: Set<String> = ["cue", "gdi", "m3u", "ccd", "mds"]

    /// Chiave di confronto (sempre con la console: «Tetris» per Game Boy e per NES sono due giochi): per Switch l'ID titolo (+ tipo e versione per update), altrimenti il nome pulito
    /// normalizzato (le parentesi "Disc N" restano, così i dischi diversi non risultano duplicati).
    public static func key(for f: File) -> String {
        let kind = GameNames.kind(of: f.name)
        let console = NameKey.fold(f.folder.split(separator: "/").first.map(String.init) ?? f.folder)
        if let id = titleID(f.name) {
            return "\(console)|id:\(id)" + (kind == .update ? ":u" : "")
        }
        let clean = (GameNames.cleanName(f.name) as NSString).deletingPathExtension
        let folded = clean.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        let words = String(folded.map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").joined(separator: " ")
        return "\(console)|\(kind):\(words)"
    }

    static func titleID(_ name: String) -> String? {
        guard let id = GameNames.titleID(in: name), id.hasPrefix("01") else { return nil }
        return id
    }

    public static func find(_ files: [File], sha1: [String: String] = [:]) -> [Group] {
        // Le tracce accanto a un indice (.cue ecc.) con lo stesso nome base non contano.
        var indexBases = Set<String>()
        for f in files where indexes.contains(f.ext) {
            indexBases.insert((f.path as NSString).deletingPathExtension.lowercased())
        }
        let candidates = files.filter { f in
            if f.ext == "m3u" { return false }
            if companions.contains(f.ext) {
                let base = (f.path as NSString).deletingPathExtension.lowercased()
                // "Gioco (Track 2).bin" → controllo anche il prefisso prima di " (track".
                let trimmed = base.components(separatedBy: " (track").first ?? base
                if indexBases.contains(base) || indexBases.contains(trimmed) { return false }
            }
            return true
        }
        var byKey: [String: [File]] = [:]
        for f in candidates { byKey[key(for: f), default: []].append(f) }
        var out: [Group] = []
        for (k, fs) in byKey where fs.count > 1 {
            let sorted = fs.sorted { $0.size > $1.size }
            let prints = fs.compactMap { sha1[$0.path] }.filter { $0.count == 40 }
            let identical = prints.count == fs.count && Set(prints.map { $0.lowercased() }).count == 1
            let title = (GameNames.cleanName(sorted[0].name) as NSString).deletingPathExtension
            out.append(Group(key: k, title: title, files: sorted, kind: identical ? .identical : .sameGame))
        }
        return out.sorted { $0.reclaimable > $1.reclaimable }
    }

    /// Copie che POTREBBERO essere identiche (stessa dimensione): solo di queste vale la pena leggere l'impronta.
    public static func worthHashing(_ groups: [Group], maxSize: Int64 = 1 << 30) -> [String] {
        groups.filter { Set($0.files.map(\.size)).count == 1 && ($0.files.first?.size ?? 0) <= maxSize }.flatMap { $0.files.map(\.path) }
    }
}
