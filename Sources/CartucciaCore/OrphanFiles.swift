import Foundation
import ADBKit

/// File degli emulatori rimasti senza gioco: salvataggi di stato di RetroArch (`<rom>.state`, `.state1`…, `.state.auto`,
/// con la miniatura `.png`) e cache degli shader di Eden per un ID titolo che non corrisponde a nessun gioco.
/// Regola di sicurezza: nel dubbio NON è orfano (nome non riconosciuto, giochi Switch senza ID nel nome…).
public enum OrphanFiles {
    /// Nome della ROM a cui appartiene un salvataggio di stato di RetroArch, senza estensione. nil = non è uno stato.
    public static func stateBase(_ fileName: String) -> String? {
        guard let r = fileName.range(of: #"\.state(\d{1,3}|\.auto)?(\.png)?$"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let base = String(fileName[..<r.lowerBound])
        return base.isEmpty ? nil : base
    }

    /// Stati senza gioco: quelli il cui nome di ROM non è tra i giochi. `key` = stessa chiave usata per i giochi.
    public static func orphanStates(_ paths: [String], gameKeys: Set<String>, key: (String) -> String) -> [String] {
        guard !gameKeys.isEmpty else { return [] }      // libreria non letta: nessuno è orfano
        return paths.filter { p in
            guard let base = stateBase(RemotePath.name(p)) else { return false }
            return !gameKeys.contains(key(base + ".x"))
        }
    }

    /// ID titolo (16 cifre esadecimali, minuscolo) delle cartelle shader di Eden senza un gioco della libreria.
    /// - Parameters:
    ///   - folders: nomi delle cartelle (ID titolo).
    ///   - switchGames: nomi dei file di gioco Switch della libreria.
    /// Se anche un solo gioco Switch non ha l'ID nel nome non si può sapere: nessuna cartella è orfana.
    public static func orphanShaderIDs(folders: [String], switchGames: [String]) -> Set<String> {
        var known = Set<String>()
        for g in switchGames {
            guard let t = GameNames.titleID(in: g), let b = GameNames.baseTitleID(of: t) else { return [] }
            known.insert(b.lowercased())
        }
        return Set(folders.map { $0.lowercased() }.filter { id in
            id.utf8.count == 16 && id.allSatisfy(\.isHexDigit) && !known.contains(id)
        })
    }
}
