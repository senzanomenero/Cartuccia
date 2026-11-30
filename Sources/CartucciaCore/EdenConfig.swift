import Foundation

/// Cartelle da cui Eden legge giochi, update e DLC (dal suo `config.ini`). Eden su Android NON installa nella NAND:
/// legge update e DLC dalle cartelle dei giochi (se `ext_content_from_game_dirs`) e da quelle dei contenuti aggiuntivi
/// (`external_content_dirs`). Quindi «installato in Eden» = il file sta in una cartella che Eden legge.
public struct EdenConfig: Sendable, Equatable {
    public struct Dir: Sendable, Equatable { public let path: String; public let deep: Bool }
    public var gameDirs: [Dir] = []
    public var contentDirs: [Dir] = []
    public var contentFromGameDirs = true

    public init() {}

    /// `content://…/tree/primary%3AROMs%2Fswitch` → `/sdcard/ROMs/switch`; `XXXX-XXXX:` → `/storage/XXXX-XXXX/…`.
    public static func path(fromURI raw: String) -> String? {
        var s = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        if s.hasPrefix("/") { return s }
        guard let r = s.range(of: "/tree/") else { return nil }
        s = String(s[r.upperBound...]).removingPercentEncoding ?? String(s[r.upperBound...])
        guard let colon = s.firstIndex(of: ":") else { return nil }
        let vol = String(s[..<colon]), rest = String(s[s.index(after: colon)...])
        let base = vol == "primary" ? "/sdcard" : "/storage/" + vol
        return rest.isEmpty ? base : base + "/" + rest
    }

    public static func parse(_ ini: String) -> EdenConfig {
        var c = EdenConfig()
        var games: [Int: (String?, Bool)] = [:], content: [Int: String] = [:]
        for raw in ini.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]), value = String(line[line.index(after: eq)...])
            if key == "ext_content_from_game_dirs" { c.contentFromGameDirs = value == "true" }
            let parts = key.split(separator: "\\")
            guard parts.count >= 4, parts[0] == "Paths", let n = Int(parts[2]) else { continue }
            if parts[1] == "gamedirs" {
                if parts[3] == "path" { games[n, default: (nil, false)].0 = path(fromURI: value) }
                if parts[3] == "deep_scan" { games[n, default: (nil, false)].1 = value == "true" }
            } else if parts[1] == "external_content_dirs", parts[3] == "path" {
                content[n] = path(fromURI: value)
            }
        }
        c.gameDirs = games.keys.sorted().compactMap { k in games[k]!.0.map { Dir(path: $0, deep: games[k]!.1) } }
        c.contentDirs = content.keys.sorted().compactMap { content[$0].map { Dir(path: $0, deep: true) } }
        return c
    }

    /// Eden legge questo file come update/DLC? (cartelle senza distinzione di maiuscole: il FUSE del Thor non le distingue)
    public func reads(_ file: String) -> Bool {
        let f = file.lowercased(), parent = (file as NSString).deletingLastPathComponent.lowercased()
        func inside(_ d: Dir) -> Bool {
            let p = d.path.lowercased()
            return d.deep ? f.hasPrefix(p + "/") : parent == p
        }
        if contentDirs.contains(where: inside) { return true }
        return contentFromGameDirs && gameDirs.contains(where: inside)
    }
}
