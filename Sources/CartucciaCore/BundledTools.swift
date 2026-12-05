import Foundation

/// Strumenti esterni inclusi nell'app (Contents/Resources/bin, vedi Scripts/fetch_tools.sh).
/// Regola unica: il binario dentro il pacchetto vince SEMPRE, anche sui nomi alternativi (7zz prima di un 7z di sistema).
/// Le cartelle del Mac (Homebrew, /usr/local) servono solo quando il pacchetto non lo contiene: build di sviluppo
/// (`swift build`, eseguibile in .build) o pacchetto creato senza `fetch_tools.sh`.
public enum BundledTools {
    /// Cartelle di sistema provate dopo il pacchetto.
    public static let systemDirectories = ["/opt/homebrew/bin", "/usr/local/bin"]

    /// Cartella `bin` del pacchetto dell'app (nil se non c'è un pacchetto).
    public static var bundleBinDirectory: String? {
        Bundle.main.resourceURL?.appendingPathComponent("bin").path
    }

    /// Risoluzione pura (testabile): prima ogni nome nella cartella del pacchetto, poi ogni nome nelle cartelle di sistema.
    /// - Parameters:
    ///   - names: nomi in ordine di preferenza (es. ["7zz", "7z"]).
    ///   - bundleBin: cartella `bin` del pacchetto.
    ///   - systemDirs: cartelle di ripiego.
    ///   - isExecutable: controllo del file (nei test: un insieme finto).
    public static func resolve(_ names: [String], bundleBin: String?, systemDirs: [String],
                               isExecutable: (String) -> Bool) -> String? {
        if let bin = bundleBin {
            for n in names {
                let p = (bin as NSString).appendingPathComponent(n)
                if isExecutable(p) { return p }
            }
        }
        for d in systemDirs {
            for n in names {
                let p = (d as NSString).appendingPathComponent(n)
                if isExecutable(p) { return p }
            }
        }
        return nil
    }

    /// Risoluzione sul Mac vero.
    public static func locate(_ names: [String], extraSystemDirs: [String] = []) -> String? {
        resolve(names, bundleBin: bundleBinDirectory, systemDirs: systemDirectories + extraSystemDirs,
                isExecutable: { FileManager.default.isExecutableFile(atPath: $0) })
    }

    /// Il binario trovato viene dal pacchetto dell'app?
    public static func isBundled(_ path: String, bundleBin: String? = bundleBinDirectory) -> Bool {
        guard let bin = bundleBin else { return false }
        return (path as NSString).deletingLastPathComponent == (bin as NSString).standardizingPath
            || (path as NSString).deletingLastPathComponent == bin
    }

    /// 7-Zip: `7zz` (build ufficiale) o `7z` (p7zip).
    public static let sevenZipNames = ["7zz", "7z"]
    public static var sevenZip: String? { locate(sevenZipNames) }
}
