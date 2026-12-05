import SwiftUI

/// «Info su Cartuccia»: logo, nome, versione, motto e, in fondo, lo sviluppatore (mascotte, scritta, Ko-fi).
struct AboutView: View {
    @Environment(\.colorScheme) private var scheme

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return b.isEmpty ? L("Versione \(v)") : L("Versione \(v) (\(b))")
    }

    var body: some View {
        VStack(spacing: 0) {
            CartridgeMark(body1: Color(hex: scheme == .dark ? 0xF5F4EF : 0x3A3C40),
                          body2: Color(hex: scheme == .dark ? 0xD3D0C6 : 0x0E0F11))
                .frame(width: 96, height: 96)
                .padding(.top, 28)
            (Text(AppInfo.name).font(.system(size: 24, weight: .bold, design: .rounded))
             + Text(" — " + AppInfo.subtitle).font(.system(size: 24, weight: .regular, design: .rounded))
                .foregroundColor(.secondary))
                .padding(.top, 14)
            Text(version).font(.callout).foregroundStyle(.secondary).padding(.top, 4)
                .textSelection(.enabled)
            Text(AppInfo.tagline).font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.top, 14)
            // lo sviluppatore: mascotte, scritta e Ko-fi
            Divider().padding(.horizontal, 40).padding(.top, 22)
            HStack(spacing: 12) {
                Mascot(body1: scheme == .dark ? Color(hex: 0xF5F4EF) : Color(hex: 0x111113),
                       eyes: scheme == .dark ? Color(hex: 0x111113) : Color(hex: 0xF5F4EF))
                    .frame(width: 60, height: 60).padding(-8)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: AuthorWordmark.credit).font(.caption).foregroundStyle(.secondary)
                    AuthorWordmark(size: 15)
                }
                Spacer(minLength: 8)
                Button { Support.open() } label: {
                    Label { Text(verbatim: "Ko-fi") } icon: { KofiMark(height: 18) }
                        .font(.callout.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(CoffeeBanner.accent))
                }
                .buttonStyle(.plain)
                .help(L("Apre la pagina Ko-fi di Cartuccia"))
            }
            .padding(.horizontal, 32).padding(.top, 16).padding(.bottom, 22)
        }
        .frame(width: 360)
    }
}

/// Voce «Info su Cartuccia» del menu dell'app (apre la finestra sopra).
struct AboutCommand: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        // I comandi del menu esistono anche senza finestre: da qui la finestra principale si può sempre riaprire.
        let _ = MainWindow.shared.opener = { openWindow(id: MainWindow.sceneID) }
        Button("Info su \(AppInfo.name)") { openWindow(id: "about") }
    }
}

extension View {
    /// Suggerimento al passaggio del mouse + nome letto da VoiceOver, per i pulsanti con sola icona.
    func iconHelp(_ text: String) -> some View {
        help(text).accessibilityLabel(Text(text))
    }
}
