import SwiftUI
import AppKit
import ADBKit
import CartucciaCore

/// La cartella STANDARD di update e DLC della Switch: sempre «switch/Update e DLC»,
/// una sola per tutti i giochi (le cartelle di un singolo gioco, es. «99 DLCs», non diventano lo standard). Creata al
/// primo spostamento; una guida spiega come farla leggere a Eden (Cartuccia non può: Eden la riceve col permesso di
/// Android dalla sua app). Dentro si mettono i FILE, tutti allo stesso livello: funziona anche se Eden non leggesse le
/// sottocartelle.
@MainActor final class EdenContent: ObservableObject {
    static let shared = EdenContent()
    static let defaultName = L("Update e DLC")

    @Published private(set) var config: EdenConfig?
    @Published private(set) var hasEden = false

    func refresh(_ c: ADBClient) async {
        let out = (try? await c.background { try $0.run("pm list packages dev.eden.eden_emulator; cat \(GameInfoLoader.eden)/config/config.ini 2>/dev/null; exit 0") }) ?? ""
        hasEden = out.contains("package:dev.eden.eden_emulator")
        config = out.contains("gamedirs") ? EdenConfig.parse(out) : nil
    }

    /// Cartella standard (relativa alla cartella ROM) e se Eden la legge già.
    func target(romRoot: String, switchFolder: String = "switch") -> (rel: String, active: Bool) {
        let rel = switchFolder + "/" + Self.defaultName
        let full = RemotePath.join(romRoot, rel).lowercased()
        return (rel, config?.contentDirs.contains { $0.path.lowercased() == full } ?? false)
    }

    /// Altre cartelle di update/DLC che Eden legge oggi (es. «99 DLCs»): dopo lo spostamento si possono togliere da Eden.
    func otherContentDirs(romRoot: String) -> [String] {
        let full = RemotePath.join(romRoot, "switch/" + Self.defaultName).lowercased()
        return (config?.contentDirs ?? []).map(\.path).filter { $0.lowercased() != full }
    }

    /// Guida al percorso più pulito (breve): cosa fare in Eden, nient'altro.
    @MainActor static func showSetupGuide(folder: String, oldDirs: [String] = []) {
        let a = NSAlert()
        a.messageText = L("Ora aggiungi «\(RemotePath.name(folder))» in Eden")
        var text = L("Eden → Impostazioni → cartelle dei giochi → aggiungi «ROMs › switch › \(RemotePath.name(folder))» come cartella di update e DLC.")
        if !oldDirs.isEmpty {
            text += L("\nPoi togli ") + oldDirs.map { L("«\(RemotePath.name($0))»") }.joined(separator: ", ") + L(", ormai vuota.")
        }
        a.informativeText = text
        a.addButton(withTitle: L("Ho capito"))
        a.runModal()
    }
}
