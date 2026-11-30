import AppKit
import CartucciaCore
import ADBKit

/// Testo tradotto. Le chiavi sono le frasi italiane; le traduzioni stanno in
/// `Resources/Localization/<lingua>.lproj/Localizable.strings`. Il compilatore estrae da solo i testi di `L(...)`,
/// `String(localized:)` e dei `Text("…")` di SwiftUI (vedi `Scripts/strings.sh`).
func L(_ v: String.LocalizationValue) -> String {
    if let b = LanguageBundle.target { return String(localized: v, bundle: b) }
    return String(localized: v)
}

/// Traduzione di un testo deciso a runtime (nomi tenuti come identificatori, es. «Dal Mac»). Queste chiavi il
/// compilatore non le vede: si aggiungono a mano in `Resources/Localization/en.json`.
func LD(_ key: String) -> String { Bundle.main.localizedString(forKey: key, value: nil, table: nil) }

/// Bundle principale con le traduzioni ridirette alla lingua scelta: così la lingua cambia SENZA
/// riavviare. `Bundle.main` diventa di questa classe all'avvio (`object_setClass`); `Text("…")` di SwiftUI,
/// `String(localized:)` e `LD` passano tutti da `localizedString(forKey:value:table:)`.
final class LanguageBundle: Bundle, @unchecked Sendable {
    nonisolated(unsafe) static var target: Bundle?
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        if let t = Self.target { return t.localizedString(forKey: key, value: value, table: tableName) }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}

/// Lingua dell'app: inglese predefinito, italiano scegliendolo in Cartuccia. Le traduzioni
/// si leggono dalla cartella `<lingua>.lproj` scelta; al cambio Cartuccia si riavvia da sola (senza animazione).
enum AppLanguage: String, CaseIterable, Identifiable {
    case en, it
    var id: String { rawValue }
    var name: String { self == .en ? "English" : "Italiano" }

    static let key = "appLanguage"

    /// Lingua scelta (`-AppleLanguages (it)` da riga di comando vince, per le prove).
    static var current: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .en
    }

    /// Lingua in uso adesso.
    nonisolated(unsafe) private(set) static var active: AppLanguage = .en

    /// Da chiamare per PRIMA cosa all'avvio, prima di qualsiasi testo.
    static func applyAtLaunch() {
        object_setClass(Bundle.main, LanguageBundle.self)
        var l: AppLanguage
        if let i = CommandLine.arguments.firstIndex(of: "-AppleLanguages"), i + 1 < CommandLine.arguments.count {
            l = CommandLine.arguments[i + 1].contains("it") ? .it : .en
        } else {
            l = current
            #if DEBUG   // l'autotest controlla i messaggi in italiano
            if CommandLine.arguments.contains("--selftest") { l = .it }
            #endif
        }
        var remember = true
        #if DEBUG
        remember = !CommandLine.arguments.contains("--selftest")
        #endif
        use(l, remember: remember)
    }

    private static func use(_ l: AppLanguage, remember: Bool = true) {
        active = l
        if remember { UserDefaults.standard.set([l.rawValue], forKey: "AppleLanguages") }
        let b = Bundle.main.path(forResource: l.rawValue, ofType: "lproj").flatMap { Bundle(path: $0) }
        LanguageBundle.target = b
        CartucciaCoreLanguage.bundle = b
        ADBKitLanguage.bundle = b
    }

    /// Argomento del riavvio dopo il cambio di lingua: niente animazione d'avvio, si riapre la pagina Cartuccia.
    static let reopenFlag = "--dopo-cambio-lingua"

    /// Cambio dalla pagina Cartuccia: Cartuccia si riavvia da sola, senza animazione, sulla stessa pagina.
    /// (Provato il cambio dal vivo: l'interfaccia sì, ma i menu della barra in alto li ricompone SwiftUI con i testi
    /// dell'avvio, anche traducendoli voce per voce: il riavvio è l'unico modo di avere tutto giusto.)
    @MainActor static func choose(_ l: AppLanguage) {
        UserDefaults.standard.set(l.rawValue, forKey: key)
        guard l != active else { return }
        relaunch()
    }

    @MainActor static func relaunch() {
        guard ActiveWork.confirmQuit() else { return }      // la lingua varrà dal prossimo avvio
        AppDelegate.quitConfirmed = true
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // aspetta che questo processo sia uscito, poi riapre l'app
        p.arguments = ["-c", "while kill -0 $1 2>/dev/null; do sleep 0.1; done; /usr/bin/open -n \"$0\" --args \"$2\"",
                       Bundle.main.bundlePath, String(ProcessInfo.processInfo.processIdentifier), reopenFlag]
        try? p.run()
        NSApp.terminate(nil)
    }
}
