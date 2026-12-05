import SwiftUI

// Interruttori e caselle nei colori di Cartuccia, qualunque sia l'accento scelto in macOS.
// I Toggle dentro i MENU restano senza stile: lì macOS li disegna come voci con la spunta.

/// Interruttore con il colore dell'app. Su macOS `.tint` non colora l'interruttore di sistema (resta l'accento): la
/// misura la dà comunque l'interruttore di sistema (nascosto, quindi stessa geometria per ogni `controlSize` e
/// versione di macOS) e sopra si disegna binario + manopola nei colori di Cartuccia.
struct CartucciaSwitchStyle: ToggleStyle {
    /// false per gli interruttori senza testo (`Toggle("", …).labelsHidden()`): niente spazio prima del binario.
    var showsLabel = true
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var controlSize

    /// Il riquadro dell'interruttore di sistema è sempre 54×24; macOS disegna il binario più piccolo dentro, allineato a
    /// sinistra (misurato sulle schermate: regular ≈ 52×23, mini ≈ 33×14).
    static func scale(for size: ControlSize) -> CGFloat {
        switch size {
        case .mini: return 0.62
        case .small: return 0.78
        default: return 1
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let k = Self.scale(for: controlSize)
        return HStack(spacing: showsLabel ? 8 : 0) {
            if showsLabel { configuration.label }
            Toggle("", isOn: configuration.$isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .hidden()
                .overlay(alignment: .leading) {
                    GeometryReader { g in
                        SwitchArt(on: configuration.isOn)
                            .frame(width: (g.size.width - 2) * k, height: (g.size.height - 2) * k)
                            .contentShape(Capsule())
                            .onTapGesture { configuration.isOn.toggle() }
                            .position(x: 1 + (g.size.width - 2) * k / 2, y: g.size.height / 2)
                    }
                }
        }
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityRepresentation { Toggle(configuration) }
    }
}

/// Binario e manopola: indaco acceso, bianco tenue spento; manopola a capsula come gli interruttori di macOS 26.
struct SwitchArt: View {
    let on: Bool
    var body: some View {
        GeometryReader { g in
            let h = g.size.height, w = g.size.width
            let knobH = max(0, h - 4), knobW = max(knobH, min(w * 0.58, w - 4))
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(on ? AnyShapeStyle(Color.cartuccia) : AnyShapeStyle(Color.primary.opacity(0.16)))
                Capsule().strokeBorder(Color.primary.opacity(on ? 0 : 0.08), lineWidth: 0.5)
                Capsule().fill(.white)
                    .frame(width: knobW, height: knobH)
                    .shadow(color: .black.opacity(0.22), radius: 1.2, y: 0.6)
                    .padding(.horizontal, 2)
            }
            .frame(width: w, height: h)
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: on)
    }
}

/// Casella con la stessa grafica di `CheckBox` (Pulizia), alla misura delle caselle di sistema per ogni `controlSize`.
struct CartucciaCheckboxStyle: ToggleStyle {
    /// false per le caselle senza testo (`Toggle("", …)`): niente spazio dopo il riquadro.
    var showsLabel = true
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled

    /// Lato del riquadro come le caselle di AppKit (misurato: `NSButton(checkboxWithTitle:)`.fittingSize).
    static func side(for size: ControlSize) -> CGFloat {
        switch size {
        case .mini: return 12
        case .small: return 14
        case .large, .extraLarge: return 18
        default: return 16
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let side = Self.side(for: controlSize)
        let on = configuration.isOn
        let mixed = configuration.isMixed
        let filled = on || mixed
        let box = ZStack {
            RoundedRectangle(cornerRadius: side * 0.25, style: .continuous)
                .fill(filled ? Color.cartuccia : Color.clear)
            RoundedRectangle(cornerRadius: side * 0.25, style: .continuous)
                .stroke(filled ? Color.cartuccia : Color.primary.opacity(0.35), lineWidth: 1)
            if filled {
                Image(systemName: mixed ? "minus" : "checkmark")
                    .font(.system(size: side * 0.62, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: side, height: side)

        return Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .center, spacing: showsLabel ? 6 : 0) {
                box
                if showsLabel { configuration.label }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .animation(.easeOut(duration: 0.12), value: on)
        .accessibilityRepresentation { Toggle(configuration) }
    }
}

extension ToggleStyle where Self == CartucciaSwitchStyle {
    static var cartucciaSwitch: CartucciaSwitchStyle { CartucciaSwitchStyle() }
    /// Interruttore senza testo accanto.
    static var cartucciaSwitchOnly: CartucciaSwitchStyle { CartucciaSwitchStyle(showsLabel: false) }
}

extension ToggleStyle where Self == CartucciaCheckboxStyle {
    static var cartucciaCheckbox: CartucciaCheckboxStyle { CartucciaCheckboxStyle() }
    /// Casella senza testo accanto.
    static var cartucciaCheckboxOnly: CartucciaCheckboxStyle { CartucciaCheckboxStyle(showsLabel: false) }
}
