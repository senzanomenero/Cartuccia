import Foundation

/// Traduzioni (vedi Sources/Cartuccia/Localization.swift). `bundle` = cartella <lingua>.lproj scelta nell'app:
/// impostata dall'app perché la lingua cambi senza riavviare.
public enum ADBKitLanguage {
    nonisolated(unsafe) public static var bundle: Bundle?
}

func L(_ v: String.LocalizationValue) -> String {
    if let b = ADBKitLanguage.bundle { return String(localized: v, bundle: b) }
    return String(localized: v)
}
