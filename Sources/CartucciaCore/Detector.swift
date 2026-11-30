import Foundation
import CryptoKit

/// Esito del riconoscimento di un file.
public struct Detection: Sendable, Equatable {
    /// Id delle console possibili (vuoto = sconosciuta).
    public var candidates: [String]
    /// Nota per l'utente (es. "riconosciuta dal contenuto").
    public var note: String

    public init(candidates: [String], note: String = "") {
        self.candidates = candidates
        self.note = note
    }

    public enum Confidence: Sendable { case certain, ambiguous, unknown }
    public var confidence: Confidence {
        switch candidates.count {
        case 0: return .unknown
        case 1: return .certain
        default: return .ambiguous
        }
    }
}

public struct LocalFile: Sendable, Hashable {
    public let url: URL
    public let size: Int64
    public init(url: URL, size: Int64) { self.url = url; self.size = size }
}

/// Motore di riconoscimento della console.
/// Ordine: estensione univoca → contenuto (iso/bin/cue/chd/zip…) → cartelle esistenti → cartella di origine.
public struct Detector: Sendable {
    public let rules: RuleSet
    let byExtension: [String: [String]]

    public static let discSystems = ["psx", "ps2", "psp", "segacd", "saturn", "dreamcast", "pcenginecd", "3do", "gc", "wii"]
    public static let cdSystems = ["psx", "segacd", "saturn", "pcenginecd", "3do"]
    public static let arcadeSystems = ["arcade", "neogeo"]
    static let discExtensions: Set<String> = ["iso", "bin", "img", "mdf", "gcm", "rvz", "gcz", "wia"]

    /// Estensioni da ignorare nello smistamento (documenti, immagini, salvataggi…).
    public static let ignoredExtensions: Set<String> = [
        "ds_store", "txt", "nfo", "jpg", "jpeg", "png", "gif", "webp", "pdf", "url", "sfv", "md5", "sha1",
        "xml", "srm", "sav", "state", "ini", "cfg", "db", "dat", "html", "htm", "torrent", "lnk",
    ]

    public init(rules: RuleSet) {
        self.rules = rules
        var m: [String: [String]] = [:]
        for s in rules.systems {
            for e in s.extensions {
                let k = e.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
                if !(m[k]?.contains(s.id) ?? false) { m[k, default: []].append(s.id) }
            }
        }
        byExtension = m
    }

    public func candidates(forExtension ext: String) -> [String] { byExtension[ext.lowercased()] ?? [] }

    // MARK: riconoscimento di un file locale

    public func detect(_ url: URL, size: Int64? = nil) -> Detection {
        let size = size ?? fileSize(url)
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "zip": return zip(url)
        case "cue": return cue(url)
        case "chd": return chd(url)
        case "m3u": return Detection(candidates: [], note: L("playlist multi-disco"))
        case "7z", "rar":
            guard let names = Self.archiveEntries(url) else {
                return Detection(candidates: [], note: L("archivio .\(ext): per guardarci dentro serve 7zz"))
            }
            return inside(names, kind: ext)
        default: break
        }
        if Detector.discExtensions.contains(ext) {
            if let s = DiscImage.detect(url, size: size), rules.system(s) != nil {
                return Detection(candidates: [s], note: L("riconosciuta dal contenuto"))
            }
            if let c = byExtension[ext], !c.isEmpty { return Detection(candidates: c) }
            return Detection(candidates: Detector.discSystems, note: L("immagine disco non riconosciuta"))
        }
        if let c = byExtension[ext] { return Detection(candidates: c) }
        return Detection(candidates: [], note: ext.isEmpty ? L("file senza estensione") : L("estensione .\(ext) sconosciuta"))
    }

    func zip(_ url: URL) -> Detection {
        guard let names = Self.zipEntries(url) else { return Detection(candidates: [], note: L("zip non leggibile")) }
        return inside(names, kind: "zip")
    }

    /// Riconoscimento dai nomi dei file dentro un archivio.
    func inside(_ names: [String], kind: String) -> Detection {
        let exts = names.map { ($0 as NSString).pathExtension.lowercased() }
        var c: [String] = []
        for e in exts {
            for id in byExtension[e] ?? [] where !c.contains(id) { c.append(id) }
        }
        if !c.isEmpty { return Detection(candidates: c, note: kind == "zip" ? L("dentro lo zip") : L("dentro l'archivio \(kind)")) }
        if exts.contains(where: { ["cue", "iso", "chd", "gdi", "bin"].contains($0) }) && names.count <= 4 {
            return Detection(candidates: Detector.discSystems, note: L("archivio con immagine disco"))
        }
        return Detection(candidates: Detector.arcadeSystems, note: L("probabile ROM arcade (MAME/FBNeo)"))
    }

    func cue(_ url: URL) -> Detection {
        let dir = url.deletingLastPathComponent()
        if let first = Self.cueFiles(url).first {
            let f = dir.appendingPathComponent(first)
            if let s = DiscImage.detect(f, size: fileSize(f)) {
                return Detection(candidates: [s], note: L("riconosciuta dal contenuto"))
            }
        }
        return Detection(candidates: Detector.cdSystems + ["ps2"], note: L("cue non riconosciuto"))
    }

    func chd(_ url: URL) -> Detection {
        let generic = Detection(candidates: Detector.discSystems.filter { $0 != "gc" && $0 != "wii" }, note: "CHD")
        guard let h = try? FileHandle(forReadingFrom: url) else { return generic }
        defer { try? h.close() }
        let b = DiscImage.read(h, 0, 0x7C)
        guard b.count >= 0x38, String(decoding: b[0..<8], as: UTF8.self) == "MComprHD" else { return generic }
        let version = DiscImage.be32(b, 12)
        var off = version >= 5 ? DiscImage.be64(b, 0x30) : DiscImage.be64(b, 0x24)
        var tags: [String] = []
        var n = 0
        while off != 0 && n < 32 {
            let e = DiscImage.read(h, off, 16)
            if e.count < 16 { break }
            tags.append(String(decoding: e[0..<4], as: UTF8.self))
            off = DiscImage.be64(e, 8)
            n += 1
        }
        if tags.contains("CHGD") { return Detection(candidates: ["dreamcast"], note: "CHD GD-ROM") }
        if tags.contains("DVD ") { return Detection(candidates: ["ps2", "psp"], note: L("CHD da DVD")) }
        if tags.contains(where: { $0.hasPrefix("CHT") || $0 == "CHCD" }) {
            return Detection(candidates: Detector.cdSystems, note: L("CHD da CD"))
        }
        return generic
    }

    // MARK: file collegati (cue/gdi/m3u)

    static func readText(_ url: URL) -> String? {
        (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1))
    }

    /// File referenziati da un .cue (righe `FILE "nome" BINARY`).
    public static func cueFiles(_ url: URL) -> [String] {
        guard let t = readText(url) else { return [] }
        var out: [String] = []
        for line in t.components(separatedBy: .newlines) {
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.uppercased().hasPrefix("FILE ") else { continue }
            if let a = l.firstIndex(of: "\""), let b = l.lastIndex(of: "\""), a < b {
                out.append(String(l[l.index(after: a)..<b]))
            } else {
                let p = l.split(separator: " ")
                if p.count >= 2 { out.append(String(p[1])) }
            }
        }
        return out
    }

    /// Tracce referenziate da un .gdi.
    public static func gdiFiles(_ url: URL) -> [String] {
        guard let t = readText(url) else { return [] }
        var out: [String] = []
        for line in t.components(separatedBy: .newlines).dropFirst() {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            if let a = l.firstIndex(of: "\""), let b = l.lastIndex(of: "\""), a < b {
                out.append(String(l[l.index(after: a)..<b]))
            } else {
                let p = l.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if p.count >= 5 { out.append(String(p[4])) }
            }
        }
        return out
    }

    /// Dischi elencati in una playlist .m3u.
    public static func m3uFiles(_ url: URL) -> [String] {
        guard let t = readText(url) else { return [] }
        return t.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// 7-Zip: prima quello incluso nell'app (Contents/Resources/bin, vedi Scripts/fetch_tools.sh), poi quello del Mac.
    public static var sevenZip: String? {
        ([Bundle.main.resourceURL?.appendingPathComponent("bin/7zz").path].compactMap { $0 }
            + ["/opt/homebrew/bin/7zz", "/usr/local/bin/7zz", "/opt/homebrew/bin/7z", "/usr/local/bin/7z"])
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Nomi dei file dentro un archivio qualsiasi. Solo lettura dell'indice.
    public static func archiveEntries(_ url: URL) -> [String]? {
        if url.pathExtension.lowercased() == "zip", let z = zipEntries(url) { return z }
        return archiveFiles(url)?.map(\.name)
    }

    /// File dentro un archivio (zip, 7z, rar) con la dimensione, dall'indice letto da 7-Zip.
    public static func archiveFiles(_ url: URL) -> [(name: String, size: Int64?)]? {
        guard let tool = sevenZip else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["l", "-ba", "-slt", "--", url.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        // un blocco per voce: «Path = …», poi «Folder = +» (rar) o «Attributes = D…» (7z) per le cartelle
        var out: [(name: String, size: Int64?)] = [], path: String?, size: Int64?, folder = false
        func flush() { if let p0 = path, !folder { out.append((p0, size)) }; path = nil; size = nil; folder = false }
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("Path = ") { flush(); path = String(line.dropFirst(7)) }
            else if line.hasPrefix("Size = ") { size = Int64(line.dropFirst(7)) }
            else if line.hasPrefix("Folder = +") { folder = true }
            else if line.hasPrefix("Attributes = "), line.dropFirst(13).hasPrefix("D") { folder = true }
        }
        flush()
        return out
    }

    /// SHA‑1 di un file dentro un archivio, senza estrarlo su disco. nil = non letto per intero.
    public static func archiveSHA1(_ url: URL, entry: String, size: Int64) -> String? {
        // i nomi con caratteri jolly sarebbero interpretati da 7-Zip
        guard let tool = sevenZip, !entry.contains(where: { "*?@".contains($0) }) else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["e", "-so", "-bd", "--", url.path, entry]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        var h = Insecure.SHA1(), n: Int64 = 0
        while true {
            let d = pipe.fileHandleForReading.readData(ofLength: 1 << 20)
            if d.isEmpty { break }
            h.update(data: d); n += Int64(d.count)
        }
        p.waitUntilExit()
        guard p.terminationStatus == 0, n == size else { return nil }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func zipEntries(_ url: URL) -> [String]? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-Z1", url.path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
            .split(separator: "\n").map(String.init)
            .filter { !$0.isEmpty && !$0.hasSuffix("/") }
    }

    // MARK: espansione cartelle

    public static func isCandidate(_ u: URL) -> Bool {
        if u.lastPathComponent.hasPrefix(".") { return false }
        return !ignoredExtensions.contains(u.pathExtension.lowercased())
    }

    /// Espande file e cartelle trascinati nell'elenco dei file da analizzare.
    public static func expand(_ urls: [URL]) -> [LocalFile] {
        var out: [LocalFile] = []
        let fm = FileManager.default
        for u in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                guard let en = fm.enumerator(at: u, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                             options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                for case let f as URL in en {
                    let v = try? f.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    if v?.isRegularFile == true, isCandidate(f) {
                        out.append(LocalFile(url: f, size: Int64(v?.fileSize ?? 0)))
                    }
                }
            } else if isCandidate(u) {
                out.append(LocalFile(url: u, size: fileSize(u)))
            }
        }
        return out
    }
}

func fileSize(_ u: URL) -> Int64 {
    Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
}

// MARK: - Scelta della cartella di destinazione

/// Associa le console alle cartelle già presenti nella cartella ROM (sul Thor o in locale).
public struct FolderResolver: Sendable {
    public let rules: RuleSet
    public let existingFolders: [String]
    /// Cartelle non standard già lette (nome → id della console).
    public let systems: [String: String]

    public init(rules: RuleSet, existingFolders: [String], systems: [String: String] = [:]) {
        self.rules = rules
        self.existingFolders = existingFolders
        self.systems = systems
    }

    /// Cartella già esistente per la console (confronto con gli alias normalizzati).
    /// Preferisce la cartella che si chiama esattamente come l'id.
    public func existingFolder(for systemID: String) -> String? {
        if let exact = existingFolders.first(where: { $0.lowercased() == systemID.lowercased() }) { return exact }
        if let read = existingFolders.first(where: { systems[$0]?.lowercased() == systemID.lowercased() }) { return read }
        guard let s = rules.system(systemID) else { return nil }
        if let exact = existingFolders.first(where: { $0.lowercased() == s.id.lowercased() }) { return exact }
        let aliases = s.normalizedAliases
        return existingFolders.first { aliases.contains(normalizeName($0)) }
    }

    /// Console a cui corrisponde una cartella (es. "Game Boy Advance" → "gba").
    public func system(forFolder name: String) -> ConsoleSystem? {
        if let id = systems[name], let s = rules.system(id) { return s }
        let n = normalizeName(name)
        if let exact = rules.systems.first(where: { normalizeName($0.id) == n }) { return exact }
        return rules.systems.first { $0.normalizedAliases.contains(n) }
    }

    /// Cartella di destinazione per un file: "" se non si riesce a decidere.
    /// - Parameter sourceFolderName: nome della cartella da cui arriva il file sul Mac (ripiego).
    public func destination(candidates c: [String], sourceFolderName: String?) -> String {
        if c.count == 1 { return existingFolder(for: c[0]) ?? c[0] }
        // Più candidate: se sul dispositivo esiste una sola cartella compatibile, usa quella.
        var found: [String] = []
        for id in c {
            if let f = existingFolder(for: id), !found.contains(f) { found.append(f) }
        }
        if found.count == 1 { return found[0] }
        // Ripiego: il nome della cartella di origine sul Mac.
        if let src = sourceFolderName {
            let g = normalizeName(src)
            if let f = existingFolders.first(where: { normalizeName($0) == g }),
               c.isEmpty || system(forFolder: f).map({ c.contains($0.id) }) ?? true {
                return f
            }
            if let s = system(forFolder: src), c.isEmpty || c.contains(s.id) {
                return existingFolder(for: s.id) ?? s.id
            }
        }
        return ""
    }
}
