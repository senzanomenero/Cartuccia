import Foundation

/// Decide se un file in una cartella console è un gioco.
public enum GameFilter {
    /// Mai giochi, anche se una cartella le elencasse (documenti, chiavi, salvataggi, immagini…).
    public static let neverGames: Set<String> = [
        "txt", "nfo", "md", "pdf", "xml", "json", "cfg", "ini", "log", "html", "htm", "url", "dat",
        "keys", "key", "srm", "sav", "state", "dsv", "sv", "mcr", "png", "jpg", "jpeg", "gif", "webp", "bmp",
        "db", "sfv", "md5", "sha1", "torrent", "lnk", "ds_store",
    ]

    /// - Parameters:
    ///   - name: nome del file.
    ///   - supported: estensioni dichiarate dalla cartella (systeminfo.txt), minuscole senza punto.
    ///   - convertible: estensioni che Cartuccia sa convertire per questa console (es. nsz per switch).
    ///   - fallback: estensioni ROM note dalle regole, usate quando la cartella non dichiara nulla.
    public static func isGame(_ name: String, supported: [String], convertible: [String] = [],
                              fallback: Set<String> = []) -> Bool {
        if name.hasPrefix(".") || name.lowercased() == "systeminfo.txt" { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        guard !ext.isEmpty, !neverGames.contains(ext) else { return false }
        if supported.contains(ext) || convertible.contains(ext) { return true }
        return supported.isEmpty && fallback.contains(ext)
    }

    /// Estensioni convertibili per una cartella secondo le regole di conversione.
    public static func convertibleExtensions(for folder: String, config: ConversionConfig) -> [String] {
        config.rules.filter { $0.applies(toSystem: folder) && !$0.systems.contains("*") }.flatMap(\.inputs)
    }
}
