import SwiftUI
import ADBKit

/// Finestra senza Thor: logo e nome, il passo obbligatorio in evidenza (modalità sviluppatore) e come collegarlo
/// (cavo o Wi‑Fi). Tutto in una pagina, MAI scorrimento: se la finestra è bassa si usa la versione compatta.
struct DisconnectedView: View {
    @EnvironmentObject var device: DeviceManager
    @EnvironmentObject var sorting: SortingModel
    @Environment(\.colorScheme) private var scheme
    @State private var showWifi = false

    var body: some View {
        ViewThatFits(in: .vertical) {
            page(compact: false)
            page(compact: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .fontDesign(.rounded)
        .modifier(HiddenToolbarSeparator())
        .background {
            Group { if scheme == .dark { LogoDarkBackdrop() } else { LogoWhiteBackdrop() } }.ignoresSafeArea()
        }
        .sheet(isPresented: $showWifi) {
            VStack(spacing: 0) {
                WifiSettingsView()
                HStack { Spacer(); Button("Fine") { showWifi = false }.keyboardShortcut(.defaultAction) }
                    .padding(12)
            }
            .cartucciaSheet()
            .frame(width: 560, height: 560)
        }
    }

    private func page(compact: Bool) -> some View {
        VStack(spacing: compact ? 12 : 26) {
            Spacer(minLength: 0)
            header(compact: compact)
            // Stessa pagina in ogni stato: intestazione e riquadro giallo non si spostano mai. Negli altri stati le schede
            // tengono solo il posto.
            if case .noDevice = status { DeveloperWarning(debugOff: device.usbDebugOff, compact: compact) }
            else { StatusBanner(status: status, compact: compact) }
            connectCards(compact: compact)
                .opacity(status == .noDevice ? 1 : 0).allowsHitTesting(status == .noDevice).accessibilityHidden(status != .noDevice)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: 1060)
        .padding(.horizontal, 28)
        .padding(.vertical, compact ? 12 : 24)
        .frame(maxWidth: .infinity)
    }

    private var status: DeviceManager.Status {
        #if DEBUG   // `--prova-stato adb|server|consenti|offline`
        if let i = CommandLine.arguments.firstIndex(of: "--prova-stato"), i + 1 < CommandLine.arguments.count {
            switch CommandLine.arguments[i + 1] {
            case "adb": return .adbMissing
            case "server": return .serverError(L("Il server adb si è fermato: lo riavvio…"))
            case "consenti": if let d = ADBDevice.parseList("X unauthorized").first { return .unauthorized(d) }
            case "offline": if let d = ADBDevice.parseList("X offline").first { return .offline(d) }
            default: break
            }
        }
        #endif
        return device.status
    }

    private func header(compact: Bool) -> some View {
        HStack(spacing: compact ? 14 : 22) {
            CartridgeMark(body1: Color(hex: scheme == .dark ? 0xF2F1EC : 0x3A3C40),
                          body2: Color(hex: scheme == .dark ? 0xB3AFA2 : 0x0E0F11))
                .frame(width: compact ? 74 : 130, height: compact ? 74 : 130)
            VStack(alignment: .leading, spacing: 3) {
                (Text(AppInfo.name).font(.system(size: compact ? 27 : 39, weight: .bold, design: .rounded))
                 + Text(" — " + AppInfo.subtitle).font(.system(size: compact ? 27 : 39, weight: .regular, design: .rounded))
                    .foregroundColor(.secondary))
                Text(AppInfo.tagline).font(compact ? .callout : .title3).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 6) {
                if case .noDevice = status {
                    Label(device.usbDebugOff ? L("Thor sul cavo, Debug USB spento") : L("Thor non collegato"),
                          systemImage: device.usbDebugOff ? "cable.connector" : "circle.dashed")
                        .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(.primary.opacity(0.07)))
                }
                if !sorting.items.isEmpty {
                    Label(sorting.items.count == 1 ? "1 file pronto per lo Smistamento: collega il Thor per trasferirlo"
                                                 : "\(sorting.items.count) file pronti per lo Smistamento: collega il Thor per trasferirli",
                          systemImage: "tray.and.arrow.down")
                        .font(.caption).foregroundStyle(Color.cartuccia).lineLimit(2).multilineTextAlignment(.trailing)
                }
            }
        }
    }

    private func connectCards(compact: Bool) -> some View {
        HStack(alignment: .top, spacing: compact ? 12 : 16) {
            GuideCard(icon: "cable.connector", title: L("Con il cavo USB"), note: L("Il modo più veloce: fino a 300 MB/s."), compact: compact) {
                GuideStep(1, L("Sul Thor: Impostazioni → Sistema → Opzioni sviluppatore → attiva «Debug USB»."))
                GuideStep(2, L("Collega il cavo e sul Thor tocca «Consenti»."))
            }
            GuideCard(icon: "wifi", title: L("Senza cavo, via Wi‑Fi"), note: L("Thor e Mac sulla stessa rete Wi‑Fi. Più lento del cavo."),
                      compact: compact, action: (L("Abbina…"), { showWifi = true })) {
                GuideStep(1, L("La prima volta, sul Thor: Opzioni sviluppatore → «Debug wireless» → attivalo → «Abbina dispositivo con codice»."))
                GuideStep(2, L("Qui: premi «Abbina…» e scrivi il codice a 6 cifre che vedi sul Thor."))
                GuideStep(3, L("Le volte successive: tendina rapida del Thor → «Debug wireless». Cartuccia si collega da sola."))
            }
            .help(L("Se il riquadro non c'è: Opzioni sviluppatore → «Riquadri sviluppatore per impostazioni rapide» → «Debug wireless»."))
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Riquadro giallo delle schermate senza Thor: stessa forma, misure e colori per ogni avviso.
private struct YellowBanner<Extra: View>: View {
    static var ink: Color { Color(hex: 0x241C00) }
    let icon: String
    let title: String
    let text: String
    let compact: Bool
    @ViewBuilder var extra: Extra

    var body: some View {
        HStack(spacing: compact ? 14 : 22) {
            Image(systemName: icon)
                .font(.system(size: compact ? 38 : 72, weight: .semibold))
                // margine 30 (18) + icona 100 (56) = larghezza del logo 130 (74): i testi sono allineati al nome
                .frame(width: compact ? 56 : 100, alignment: .leading)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: compact ? 6 : 13) {
                Text(title).font(.system(size: compact ? 18 : 30, weight: .heavy, design: .rounded))
                    .fixedSize(horizontal: false, vertical: true)
                Text(text).font(compact ? .callout : .title3).fixedSize(horizontal: false, vertical: true)
                extra
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Self.ink)
        .padding(.horizontal, compact ? 18 : 30).padding(.vertical, compact ? 12 : 30)
        .frame(maxWidth: .infinity, minHeight: compact ? 104 : 208, alignment: .leading)
        .background(LinearGradient(colors: [Color(hex: 0xFFDB3D), ThorHome.yellow, Color(hex: 0xE3AE00)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: ThorHome.yellow.opacity(0.35), radius: 18, y: 6)
    }
}

private struct BannerChip: View {
    let text: String
    let strong: Bool
    let compact: Bool
    var body: some View {
        Text(text)
            .font((compact ? Font.callout : Font.title3).weight(.semibold))
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, compact ? 9 : 14).padding(.vertical, compact ? 4 : 7)
            .background(Capsule().fill(strong ? Color(hex: 0x241C00) : Color(hex: 0x241C00).opacity(0.12)))
            .foregroundStyle(strong ? ThorHome.yellow : Color(hex: 0x241C00))
    }
}

/// Gli altri avvisi prima del collegamento (adb mancante, server fermo, consenso, offline).
struct StatusBanner: View {
    let status: DeviceManager.Status
    var compact = false

    var body: some View {
        switch status {
        case .starting, .connected: ProgressView("Cerco il Thor…").frame(maxWidth: .infinity)
        case .adbMissing:
            YellowBanner(icon: "wrench.and.screwdriver.fill", title: L("Serve adb"),
                         text: L("Cartuccia usa adb per parlare con il Thor. Installalo dal Terminale:"), compact: compact) {
                let command = "brew install android-platform-tools"
                HStack(spacing: 8) {
                    Text(command).font((compact ? Font.callout : Font.title3).monospaced()).textSelection(.enabled)
                        .padding(.horizontal, compact ? 9 : 14).padding(.vertical, compact ? 4 : 7)
                        .background(Capsule().fill(Color(hex: 0x241C00).opacity(0.12)))
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    } label: { BannerChip(text: L("Copia"), strong: true, compact: compact) }
                    .buttonStyle(.plain)
                }
            }
        case .serverError(let msg):
            YellowBanner(icon: "exclamationmark.triangle.fill", title: L("Problema con il server adb"), text: msg, compact: compact) { EmptyView() }
        case .noDevice: DeveloperWarning(debugOff: false, compact: compact)
        case .unauthorized:
            YellowBanner(icon: "hand.tap.fill", title: L("Sul Thor tocca «Consenti»"),
                         text: L("Sullo schermo del Thor è comparsa la richiesta di debug USB: spunta «Consenti sempre da questo computer» e tocca «Consenti»."),
                         compact: compact) { EmptyView() }
        case .offline:
            YellowBanner(icon: "bolt.horizontal.circle.fill", title: L("Il Thor risulta offline"),
                         text: L("Scollega e ricollega il cavo USB. Se non basta, disattiva e riattiva il Debug USB."), compact: compact) { EmptyView() }
        }
    }
}

/// Il passo obbligatorio, giallo pieno con il triangolo: senza modalità sviluppatore non funziona né il cavo né il Wi‑Fi.
/// Se il Thor è già sul cavo ma col Debug USB spento, spiega solo quello che manca.
private struct DeveloperWarning: View {
    let debugOff: Bool
    let compact: Bool

    var body: some View {
        YellowBanner(icon: "exclamationmark.triangle.fill",
                     title: debugOff ? L("Il cavo funziona, manca il Debug USB") : L("Attiva la modalità sviluppatore sul Thor"),
                     text: debugOff ? L("Se «Opzioni sviluppatore» non c'è: Impostazioni → Info sul dispositivo → tocca 7 volte «Numero build».")
                                    : L("È obbligatoria: senza, Cartuccia non può collegarsi né col cavo né via Wi‑Fi. Si fa una volta sola e non cancella nulla."),
                     compact: compact) {
            HStack(spacing: compact ? 5 : 8) {
                ForEach(Array(path.enumerated()), id: \.offset) { i, step in
                    if i > 0 { Image(systemName: "chevron.right").font(.caption.weight(.heavy)).opacity(0.6) }
                    BannerChip(text: step, strong: i == path.count - 1, compact: compact)
                }
            }
        }
    }

    private var path: [String] {
        debugOff ? [L("Impostazioni"), L("Sistema"), L("Opzioni sviluppatore"), L("Debug USB"), L("Consenti")]
                 : [L("Impostazioni"), L("Info sul dispositivo"), L("Tocca 7 volte «Numero build»")]
    }
}

private struct GuideCard<Content: View>: View {
    let icon: String
    let title: String
    let note: String
    let compact: Bool
    var action: (String, () -> Void)? = nil
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 16) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: compact ? 18 : 24, weight: .semibold))
                    .foregroundStyle(Color.cartuccia).frame(width: compact ? 24 : 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(compact ? .headline : .title2.weight(.semibold))
                    Text(note).font(compact ? .caption : .callout).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                if let action {
                    Button(action.0, action: action.1).buttonStyle(.borderedProminent).controlSize(compact ? .regular : .large)
                }
            }
            content.font(compact ? .callout : .title3)
            Spacer(minLength: 0)
        }
        .padding(compact ? 14 : 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(scheme == .dark ? 0.06 : 0.5), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(scheme == .dark ? 0.09 : 0.6)))
    }
}

private struct GuideStep: View {
    let n: Int
    let text: String
    init(_ n: Int, _ text: String) { self.n = n; self.text = text }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(.caption.weight(.bold)).foregroundStyle(.white)
                .frame(width: 18, height: 18).background(Circle().fill(.tint))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Mostrata quando il Thor non è disponibile dentro la finestra: stesso avviso, compatto.
struct DeviceStatusView: View {
    @EnvironmentObject var device: DeviceManager
    var body: some View { StatusBanner(status: device.status, compact: true).fontDesign(.rounded) }
}
