import SwiftUI

/// Veste comune dei fogli («fogli nella nuova veste»): stesso sfondo indaco delle pagine del Thor, sempre scuri,
/// carattere arrotondato, niente barre di scorrimento, pulsanti a capsula. I pulsanti con uno stile già scelto
/// (es. `.borderedProminent` per l'azione principale, `.plain` per le miniature) restano come sono.
struct CartucciaButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let destructive = configuration.role == .destructive
        configuration.label
            .font(.system(.callout, design: .rounded).weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .foregroundStyle(.white)
            .background(Capsule().fill(destructive ? ThorHome.red.opacity(configuration.isPressed ? 1 : 0.85)
                                                   : Color.white.opacity(configuration.isPressed ? 0.2 : 0.1)))
            .overlay(Capsule().stroke(.white.opacity(0.15)))
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Capsule())
    }
}

/// Azione principale dei fogli: stessa capsula di `CartucciaButtonStyle` (stesse misure), piena nella sfumatura
/// indaco di `ConfirmButton` (`#8A80D8 → cartuccia → #3B3473`) con un filo di luce in alto. Premuta si scurisce.
struct CartucciaPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.callout, design: .rounded).weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 16).padding(.vertical, 6)
            .foregroundStyle(.white)
            .background(Capsule().fill(LinearGradient(colors: [Color(hex: 0x8A80D8), Color.cartuccia, Color(hex: 0x3B3473)],
                                                      startPoint: .top, endPoint: .bottom)))
            .overlay(Capsule().fill(.black.opacity(configuration.isPressed ? 0.18 : 0)))
            .overlay(Capsule().stroke(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.08)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: Color(hex: 0x3B3473).opacity(0.5), radius: 6, y: 3)
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Capsule())
    }
}

extension View {
    func cartucciaSheet() -> some View {
        self
            .buttonStyle(CartucciaButtonStyle())
            .fontDesign(.rounded)
            .scrollIndicators(.never)
            .scrollContentBackground(.hidden)
            .tint(Color.cartuccia)
            .background(ThorBackdrop().ignoresSafeArea())
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
    }
}
