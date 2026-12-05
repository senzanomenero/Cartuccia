import SwiftUI
import ADBKit
import CartucciaCore

/// Profili della tastiera come controller («Gioca sul Mac»), salvati in `Application Support/Cartuccia/comandi-tastiera.json`
/// (lo stesso file per la pagina di Cartuccia e il pannello sopra lo schermo del Thor).
/// Profilo in uso = quello del gioco aperto > quello dell'emulatore davanti sul Thor > il predefinito (`context`).
/// Le modifiche ai tasti arrivano subito alle finestre aperte (notifica a ThorMenu); accendere o spegnere la tastiera
/// riapre lo schermo (cambiano gli argomenti di scrcpy).
@MainActor
final class KeyControlsModel: ObservableObject {
    static let shared = KeyControlsModel()
    static var url: URL { RulesStore.directory.appendingPathComponent("comandi-tastiera.json") }

    @Published var store: KeyProfileStore {
        didSet {
            try? store.save(to: Self.url)
            guard store != oldValue else { return }
            // accesa/spenta: cambiano gli argomenti di scrcpy (tastiera virtuale) → si riapre lo schermo;
            // altrimenti la nuova mappa arriva a caldo alle finestre aperte
            if store.enabled != oldValue.enabled { ScreenMirror.reopen() }
            else { ScreenMirror.sendKeymap(store.environmentValue(for: context)) }
        }
    }

    /// Partita in corso (emulatore davanti sul Thor e gioco); nil = nessuna sessione «Gioca sul Mac».
    @Published var context: KeyContext? {
        didSet {
            guard context != oldValue else { return }
            ScreenMirror.sendKeymap(store.environmentValue(for: context))
        }
    }

    /// Profilo in uso adesso e da dove viene.
    var resolved: (profile: KeyProfile, scope: KeyScope) { store.resolve(context) }

    private init() { store = KeyProfileStore.load(from: Self.url) }

    /// Tastiera trasformata (accesa e con un profilo valido).
    var active: Bool { store.enabled && resolved.profile.isValid }

    /// Funzioni rapide in RetroArch (letto dal Thor, sola lettura): nil = non ancora letto o RetroArch assente.
    @Published private(set) var retroArch: RetroArchHotkeys.Report?

    func checkRetroArch() {
        Task.detached {
            guard let d = (try? ADBServer.devices())?.first(where: { $0.state == .device && $0.mayBeThor() }) else { return }
            let cfg = (try? ADBClient(serial: d.serial).shell(
                "cat /sdcard/Android/data/com.retroarch.aarch64/files/retroarch.cfg /sdcard/Android/data/com.retroarch/files/retroarch.cfg 2>/dev/null; true",
                timeout: 10).stdout) ?? ""
            let r = cfg.contains("input_") ? RetroArchHotkeys.check(cfg) : nil
            await MainActor.run { KeyControlsModel.shared.retroArch = r }
        }
    }

    /// Variabili per la finestra del Thor (vuote = tastiera com'è).
    var environment: [String: String] {
        guard active, let v = store.environmentValue(for: context) else { return [:] }
        return [KeyMapEncoding.environmentKey: v]
    }

    /// Nome di un emulatore per i testi («RetroArch», «melonDS»…).
    /// RetroArch è uno solo per tutti i core: niente «RetroArch · <core>» (il core non si vede dal Mac).
    static func emulatorName(_ pkg: String) -> String {
        if pkg.lowercased().contains("retroarch") { return "RetroArch" }
        return GameLauncher.name(of: pkg) ?? AppsModel.displayName(pkg)
    }

    /// Nome del gioco da mostrare e da usare come chiave del profilo: nome pulito del file, senza estensione.
    nonisolated static func gameName(fromPath path: String) -> String {
        (GameNames.cleanName(RemotePath.name(path)) as NSString).deletingPathExtension
    }

    /// Guarda sul Thor (sola lettura) l'app davanti e il gioco aperto: l'ultimo avviato da Cartuccia o da Cocoon con
    /// quell'emulatore (il più recente dei due, entro 12 ore). Il nome scritto a mano nel pannello resta finché
    /// l'emulatore non cambia.
    func refreshContext(serial: String) {
        let raw = UserDefaults.standard.dictionary(forKey: "lastLaunchByPackage") as? [String: [String: Any]] ?? [:]
        let lastByPackage: [String: (path: String, date: Double)] = raw.compactMapValues { v in
            guard let path = v["path"] as? String, let t = v["date"] as? Double else { return nil }
            return (path, t)
        }
        let typed = typedGame
        Task.detached {
            let out = (try? ADBClient(serial: serial).shell(
                "dumpsys activity activities | grep -m1 topResumedActivity; echo '@@CARTUCCIA@@'; "
                + "tail -c 300000 /sdcard/Cocoon/launch_debug.log 2>/dev/null; true", timeout: 15).stdout) ?? ""
            let parts = out.components(separatedBy: "@@CARTUCCIA@@")
            guard let pkg = parts.first?.firstMatch(of: /u0 ([A-Za-z0-9_.]+)\//).map({ String($0.1) }) else { return }
            var game: (String, Date)?
            if let last = lastByPackage[pkg] { game = (last.path, Date(timeIntervalSince1970: last.date)) }
            if parts.count > 1, let r = GameLaunch.parseLog(parts[1]).last(where: { $0.package == pkg }), !r.file.isEmpty {
                let d = r.date ?? .distantPast
                if game == nil || d > game!.1 { game = (r.file, d) }
            }
            let fresh = game.flatMap { Date().timeIntervalSince($0.1) < 12 * 3600 ? $0.0 : nil }
            let name = fresh.map(Self.gameName(fromPath:))
            await MainActor.run {
                let m = KeyControlsModel.shared
                let keepTyped = typed != nil && m.context?.package == pkg
                m.context = KeyContext(package: pkg, game: keepTyped ? typed : name)
                if !keepTyped { m.typedGame = nil }
            }
        }
    }

    /// Un tasto è in ascolto nel pannello (Esc lo annulla e non deve chiudere il pannello).
    @Published var capturing = false

    /// Nome del gioco scritto a mano nel pannello (per i giochi che Cartuccia non riconosce).
    @Published var typedGame: String?

    func setTypedGame(_ name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        typedGame = t.isEmpty ? nil : t
        var c = context ?? KeyContext()
        c.game = typedGame
        context = c
    }
}
