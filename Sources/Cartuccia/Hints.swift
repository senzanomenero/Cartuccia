import SwiftUI
import AppKit

/// Avvisi che SPIEGANO e basta: si possono spegnere con «Non mostrare più» e far
/// ricomparire da Cartuccia → Altro. Le conferme di cose definitive (eliminare, sostituire, disinstallare) NON passano
/// di qui: si chiedono sempre.
enum Hints {
    enum Key: String, CaseIterable {
        case cocoonRename = "hint.cocoonRename"
        case cocoonMove = "hint.cocoonMove"
        case chdCocoon = "hint.chdCocoon"
        case groupDelete = "hint.groupDelete"
    }
    static func isOff(_ k: Key) -> Bool { UserDefaults.standard.bool(forKey: k.rawValue) }
    static func turnOff(_ k: Key) { UserDefaults.standard.set(true, forKey: k.rawValue) }
    static var anyOff: Bool { Key.allCases.contains(where: isOff) }
    static func resetAll() { Key.allCases.forEach { UserDefaults.standard.removeObject(forKey: $0.rawValue) } }

    /// Avviso con «Non mostrare più». Restituisce true se si procede (o se l'avviso era già spento).
    @MainActor static func confirm(_ k: Key, title: String, text: String, proceed: String) -> Bool {
        guard !isOff(k) else { return true }
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.addButton(withTitle: proceed)
        a.addButton(withTitle: L("Annulla"))
        a.showsSuppressionButton = true
        a.suppressionButton?.title = L("Non mostrare più")
        let ok = a.runModal() == .alertFirstButtonReturn
        // la casella vale solo se si va avanti (annullando, l'avviso resta)
        if ok, a.suppressionButton?.state == .on { turnOff(k) }
        return ok
    }
}

/// Riga in Cartuccia → Altro: fa ricomparire gli avvisi spenti.
struct HintsResetRow: View {
    @State private var off = Hints.anyOff
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "bell.badge").foregroundStyle(.white.opacity(0.7))
            Text(off ? L("Alcuni avvisi sono nascosti («Non mostrare più»).") : L("Tutti gli avvisi sono attivi."))
                .font(.callout).foregroundStyle(.white.opacity(0.75))
            Spacer()
            Button("Mostra di nuovo gli avvisi") { Hints.resetAll(); off = false }
                .disabled(!off).buttonStyle(CartucciaButtonStyle())
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.06)))
        .onAppear { off = Hints.anyOff }
    }
}
