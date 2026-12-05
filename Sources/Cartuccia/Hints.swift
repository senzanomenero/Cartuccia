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

/// Barra in Cartuccia → Altro: fa ricomparire gli avvisi spenti (metà sinistra della riga, accanto agli aggiornamenti).
struct HintsResetRow: View {
    @State private var off = Hints.anyOff
    var body: some View {
        AltroBar(symbol: "bell.badge", title: L("Avvisi")) {
            Button(L("Mostra di nuovo")) { Hints.resetAll(); off = false }
                .disabled(!off).buttonStyle(CartucciaButtonStyle())
        }
        .help(off ? L("Alcuni avvisi sono nascosti («Non mostrare più»).") : L("Tutti gli avvisi sono attivi."))
        .onAppear { off = Hints.anyOff }
    }
}

/// Barra compatta della scheda «Altro» su UNA riga (icona crema, titolo, comandi a destra): stessa altezza, fondo e
/// raggio del registro diagnostico, così le barre si impilano senza scorrere.
struct AltroBar<Trailing: View>: View {
    let symbol: String
    let title: String
    @ViewBuilder var trailing: Trailing
    static var height: CGFloat { 58 }
    var body: some View {
        HStack(spacing: 10) {
            CreamGlyph(symbol: symbol, size: 24)
            Text(title).font(.system(.callout, design: .rounded).weight(.semibold)).foregroundStyle(.white)
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.08)))
    }
}
