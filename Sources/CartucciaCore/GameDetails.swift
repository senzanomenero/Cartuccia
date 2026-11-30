import Foundation

/// Versione, regione e altre etichette di un gioco, ricavate dal nome originale del file.
public struct GameDetails: Sendable, Equatable {
    public var versions: [String] = []
    public var year: String?
    public var regions: [String] = []
    public var other: [String] = []

    public init(_ fileName: String) {
        func add(_ s: String, to a: inout [String]) { if !a.contains(where: { $0.caseInsensitiveCompare(s) == .orderedSame }) { a.append(s) } }
        for raw in CleanName(fileName).details {
            let t = raw.trimmingCharacters(in: .whitespaces), l = t.lowercased()
            func has(_ p: String) -> Bool { l.range(of: p, options: .regularExpression) != nil }
            if t.isEmpty || GameNames.titleID(in: "[\(t)]") != nil { continue }
            if has(#"^(19|20)\d\d$"#) { year = year ?? t; continue }
            if has(#"^(19|20)\d\d[-.]\d\d[-.]\d\d$"#) { add(t, to: &versions); continue }
            if has(#"^v?\d+(\.\d+)+[a-z]?$"#) { add(l.hasPrefix("v") ? String(t.dropFirst()) : t, to: &versions); continue }
            if has(#"^v\d+[a-z]?$"#) { if l != "v0" { add(String(t.dropFirst()), to: &versions) }; continue }
            if has(#"^(version|versione|ver\.?) ?v?\d"#), let r = t.range(of: #"\d.*$"#, options: .regularExpression) { add(String(t[r]), to: &versions); continue }
            if has(#"^rev\.? ?[a-z0-9.]{1,4}$"#) || has(#"^(beta|alpha|proto|prototype|demo|sample|kiosk|final|unl|aftermarket)( ?[0-9.]+)?$"#) { add(t, to: &versions); continue }
            // «English v3.005»: lingua e versione insieme
            if let r = t.range(of: #"(?i)\bv\d+(\.\d+)*[a-z]?$"#, options: .regularExpression) {
                add(String(t[r].dropFirst()), to: &versions)
                let rest = t[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { add(rest, to: &other) }
                continue
            }
            let parts = t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if !parts.isEmpty, parts.allSatisfy({ Self.regionNames[$0.lowercased()] != nil }) {
                parts.forEach { add(Self.regionNames[$0.lowercased()]!, to: &regions) }
                continue
            }
            if has(#"^!$"#) { continue }
            add(t, to: &other)
        }
    }

    /// «4.1 · 2016», nil se non si sa nulla.
    public var versionText: String? {
        let p = versions + [year].compactMap { $0 }
        return p.isEmpty ? nil : p.joined(separator: " · ")
    }

    /// Versione Switch dal nome: ogni aggiornamento vale 65536.
    public static func switchUpdate(_ fileName: String) -> Int? {
        GameNames.switchVersion(in: fileName).flatMap { $0 >= 65536 ? $0 / 65536 : nil }
    }

    static let regionNames: [String: String] = ["u": "USA", "usa": "USA", "us": "USA", "e": "Europe", "eur": "Europe", "europe": "Europe", "eu": "Europe", "pal": "PAL", "ntsc": "NTSC",
        "ntsc-u": "NTSC-U", "ntsc-j": "NTSC-J", "j": "Japan", "jp": "Japan", "jpn": "Japan", "jap": "Japan", "japan": "Japan", "i": "Italy", "it": "Italy", "ita": "Italy", "italy": "Italy",
        "world": "World", "w": "World", "australia": "Australia", "france": "France", "germany": "Germany", "spain": "Spain", "korea": "Korea", "china": "China", "asia": "Asia",
        "brazil": "Brazil", "canada": "Canada", "netherlands": "Netherlands", "sweden": "Sweden", "taiwan": "Taiwan", "united kingdom": "United Kingdom", "uk": "United Kingdom",
        "latin america": "Latin America", "scandinavia": "Scandinavia", "russia": "Russia", "hong kong": "Hong Kong"]
}

/// Nomi originali dei giochi a cui Cartuccia ha dato un nome pulito, per percorso sul Thor. La dimensione dice se il file è
/// ancora quello: uno diverso arrivato dopo allo stesso percorso non eredita il nome.
public struct GameOrigins: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable { public var name: String; public var size: Int64 }
    public private(set) var entries: [String: Entry] = [:]
    public init() {}

    public func original(path: String, size: Int64) -> String? {
        guard let e = entries[path], e.size == size else { return nil }
        return e.name
    }
    /// nil = quel percorso è ora un file arrivato col suo nome.
    public mutating func note(path: String, original: String?, size: Int64) {
        entries[path] = original.flatMap { $0 == (path as NSString).lastPathComponent ? nil : Entry(name: $0, size: size) }
    }
    /// - Returns: vero se è cambiato qualcosa. Una cartella porta con sé ciò che contiene.
    public mutating func moved(from old: String, to new: String) -> Bool {
        let hit = entries.filter { $0.key == old || $0.key.hasPrefix(old + "/") }
        for (k, e) in hit {
            entries[k] = nil
            entries[new + k.dropFirst(old.count)] = e
        }
        return !hit.isEmpty
    }
}
