import SwiftUI
import AppKit
import CartucciaCore

/// Pagina «Cartuccia» nella finestra principale (voce della barra laterale accanto ad Ayn Thor, Memoria interna, Cartella ROM):
/// tutte le impostazioni in un solo blocco, nella stessa veste della panoramica del Thor.
struct CartucciaPage: View {
    enum Tab: String, CaseIterable, Identifiable {
        case appearance, conversions, backups, sources
        var id: String { rawValue }
        var label: String {
            switch self {
            case .appearance: return L("Aspetto")
            case .conversions: return L("Conversioni")
            case .backups: return L("Backup")
            case .sources: return L("Altro")
            }
        }
        var symbol: String {
            switch self {
            case .appearance: return "paintbrush"
            case .conversions: return "arrow.triangle.2.circlepath"
            case .backups: return "externaldrive"
            case .sources: return "ellipsis.circle"
            }
        }
    }

    @AppStorage("cartucciaTab") private var tabRaw = Tab.appearance.rawValue
    @AppStorage(AppIconChoice.key) private var iconChoice = AppIconChoice.standard.rawValue
    @State private var shown = false
    var tab: Tab { Tab(rawValue: tabRaw) ?? .appearance }

    var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                tabs.modifier(ThorHome.Appear(index: 1, shown: shown))
                content
            }
            .padding(.top, PageHeader<EmptyView>.topPadding).padding(.bottom, 24)
        }
        .scrollIndicators(.never)
        .environment(\.colorScheme, .dark)
        .environment(\.settingsShown, shown)
        .fontDesign(.rounded)
        .tint(Color.cartuccia)
        // L'animazione d'ingresso solo entrando nella pagina (non cambiando scheda).
        .onAppear { withAnimation(.smooth(duration: 0.4)) { shown = true } }
    }

    var header: some View {
        let _ = iconChoice
        // Stessa intestazione della panoramica del Thor: logo, titolo e sottotitolo nella stessa identica posizione.
        return PageHeader(image: AppIconChoice.current.image ?? NSApp.applicationIconImage, title: AppInfo.name,
                          titleSuffix: AppInfo.subtitle,
                          subtitle: version.isEmpty ? " " : L("versione \(version)"),
                          accent: AppInfo.tagline, shown: shown) { UpdateBadge() }
    }

    /// Schede a sinistra, lingua a destra sulla stessa riga (stessi margini della pagina).
    var tabs: some View {
        HStack(spacing: 12) {
            tabPills
            Spacer(minLength: 12)
            LanguageSwitch()
        }
        .padding(.horizontal, 28)
    }

    var tabPills: some View {
        HStack(spacing: 6) {
            ForEach(Tab.allCases) { t in
                Button { tabRaw = t.rawValue } label: {
                    Label(t.label, systemImage: t.symbol)
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .foregroundStyle(tab == t ? .white : .white.opacity(0.6))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(tab == t ? Color.white.opacity(0.14) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.black.opacity(0.18)))
    }

    @ViewBuilder var content: some View {
        Group {
            switch tab {
            case .appearance: AppearanceCards()
            case .conversions: ConversionSettingsView()
            case .backups:
                // storico dei salvataggi del Thor, poi tutto quello che Cartuccia tiene sul Mac
                VStack(alignment: .leading, spacing: 14) {
                    // una sola cartella per tutta la scheda (storico, backup, spostati, APK e, a scelta, cache)
                    BackupFolderBar()
                    SaveBackupCard()
                    MacStorageCard(allOpen: true)
                }
            case .sources:
                // «Altro»: fonti e account, poi la barra dei menu.
                VStack(alignment: .leading, spacing: 14) {
                    ArtSourcesSettingsView()
                    MenuBarSettingsCard()
                    // avvisi | aggiornamenti automatici: coppia 50/50 di barre compatte, alte come il registro diagnostico
                    HStack(alignment: .top, spacing: 14) {
                        HintsResetRow()
                        AutoUpdateCard()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    // ultima barra in fondo
                    DiagnosticLogRow()
                    // in fondo alla pagina
                    Text("Chiavi e password restano solo su questo Mac (file protetto nella cartella dati di Cartuccia).")
                        .font(.caption).foregroundStyle(.white.opacity(0.45))
                }
            }
        }
        .padding(.horizontal, 28)
    }
}

private struct SettingsShownKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    /// Per l'animazione d'ingresso dei blocchi (come nella panoramica del Thor).
    var settingsShown: Bool {
        get { self[SettingsShownKey.self] }
        set { self[SettingsShownKey.self] = newValue }
    }
}

/// Due colonne di blocchi: in ogni riga i due blocchi hanno la stessa altezza e la stessa larghezza (geometria pulita).
struct SettingsGrid: View {
    let items: [AnyView]
    init(_ items: [AnyView]) { self.items = items }

    var body: some View {
        Grid(horizontalSpacing: 14, verticalSpacing: 14) {
            ForEach(Array(stride(from: 0, to: items.count, by: 2)), id: \.self) { i in
                GridRow {
                    items[i]
                    if i + 1 < items.count { items[i + 1] } else { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                }
            }
        }
    }
}

/// Riquadro dei campi di testo nella veste del Thor (stesso per testo e password).
struct ThorFieldBox: ViewModifier {
    var trailingSpace: CGFloat = 0
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .padding(.leading, 9).padding(.trailing, 9 + trailingSpace).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.black.opacity(0.28)))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.white.opacity(0.14)))
    }
}

extension View {
    func thorField() -> some View { modifier(ThorFieldBox()) }
}

/// Campo password con l'occhio DENTRO il riquadro: chiuso (nascosta) di predefinito, aperto quando la si mostra.
struct PasswordField: View {
    let title: String
    @Binding var text: String
    @State private var visible = false

    init(_ title: String, text: Binding<String>) { self.title = title; self._text = text }

    var body: some View {
        Group {
            if visible { TextField(title, text: $text) } else { SecureField(title, text: $text) }
        }
        .modifier(ThorFieldBox(trailingSpace: 22))   // spazio riservato: l'occhio non copre mai i caratteri
        .overlay(alignment: .trailing) {
            Button { visible.toggle() } label: {
                Image(systemName: visible ? "eye" : "eye.slash").frame(width: 18, height: 18).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.6))
            .padding(.trailing, 8)
            .iconHelp(visible ? L("Nascondi") : L("Mostra"))
        }
    }
}

/// Blocco delle impostazioni con l'intestazione delle schede del Thor ma altezza libera.
struct SettingsCard<Content: View>: View {
    let title: String
    let symbol: String
    let color: Color
    var summary: String? = nil
    var index = 0
    var accessory: AnyView? = nil
    /// Blocco piccolo: solo intestazione (con l'interruttore), centrato in verticale.
    var compact = false
    @ViewBuilder var content: Content
    @Environment(\.settingsShown) private var shown

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                CreamGlyph(symbol: symbol)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(.headline, design: .rounded)).foregroundStyle(.white)
                    if let summary { Text(summary).font(.caption).foregroundStyle(.white.opacity(0.6)) }
                }
                Spacer(minLength: 6)
                if let accessory { accessory }
            }
            content
        }
        .padding(compact ? 14 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: compact ? .leading : .topLeading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.1)))
        .modifier(ThorHome.Appear(index: index + 2, shown: shown))
    }
}

/// Aspetto: icone delle console (forma, colore del contenitore, colore dei loghi) e icone dell'app.
struct AppearanceCards: View {
    @ObservedObject var store = IconStore.shared
    @AppStorage(SplashSound.key) private var splashSounds = true
    @AppStorage("toolSounds") private var toolSounds = true
    @AppStorage(AppTheme.key) private var theme = AppTheme.system.rawValue

    var body: some View {
        SettingsGrid([
            AnyView(SettingsCard(title: L("Icone delle console"), symbol: "square.grid.2x2", color: ThorHome.green,
                                 summary: L("Cartella ROM e barra laterale"), index: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 22) {
                        choiceRow(L("Forma")) {
                            ForEach(IconStore.IconShape.allCases) { sh in
                                option(sh.label, selected: store.iconShape == sh) { side in
                                    LogoThemePicker.preview(store.logoTheme, shape: sh, fill: store.iconFill, size: side)
                                } action: { store.iconShape = sh }
                            }
                        }
                        choiceRow(L("Colore dei loghi")) {
                            ForEach(IconStore.LogoTheme.allCases) { t in
                                option(t.label, selected: store.logoTheme == t) { side in
                                    LogoThemePicker.preview(t, shape: store.iconShape, fill: store.iconFill, size: side)
                                } action: { store.logoTheme = t }
                            }
                        }
                    }
                    choiceRow(store.iconShape == .folder ? L("Colore della cartella") : L("Colore del blocco")) {
                        ForEach(IconStore.IconFill.allCases) { f in
                            option(f.label, selected: store.iconFill == f) { side in
                                LogoThemePicker.preview(store.logoTheme, shape: store.iconShape, fill: f, size: side)
                            } action: { store.iconFill = f }
                        }
                    }
                    Spacer(minLength: 0)
                    Text(IconStore.logoCredit).font(.caption2).foregroundStyle(.white.opacity(0.4))
                }
            }),
            AnyView(SettingsCard(title: L("Icone e avvio"), symbol: "app.badge", color: ThorHome.blue,
                                 summary: L("Dock, AYN Thor e animazione d'avvio"), index: 1) {
                VStack(alignment: .leading, spacing: 14) {
                    AppIconPicker()
                    Spacer(minLength: 0)

                    HStack(spacing: 16) {
                        // Un solo interruttore per tutti i suoni (avvio + strumenti).
                        Toggle(isOn: Binding(get: { splashSounds || toolSounds },
                                             set: { splashSounds = $0; toolSounds = $0 })) {
                            Text("Suoni").lineLimit(1).fixedSize()
                        }
                        .toggleStyle(.cartucciaSwitch)
                        .help("Avvio e pulizia (solo con gli effetti sonori di macOS attivi)")
                        Spacer(minLength: 8)
                        Picker("Tema", selection: $theme) {
                            Text("Sistema").tag(AppTheme.system.rawValue)
                            Text("Chiaro").tag(AppTheme.light.rawValue)
                            Text("Scuro").tag(AppTheme.dark.rawValue)
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                        .onChange(of: theme) { _, _ in AppTheme.apply() }
                        .help("Foglio delle cartelle e schermata senza Thor; «Sistema» segue macOS (anche l'orario)")
                    }
                }
            }),
        ])
    }

    func choiceRow<C: View>(_ title: String, @ViewBuilder _ items: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.55)).textCase(.uppercase)
            HStack(alignment: .top, spacing: 10) { items() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Opzione che si allarga quanto la colonna: l'anteprima riempie il blocco (niente vuoto a destra).
    func option<P: View>(_ label: String, selected: Bool, @ViewBuilder preview: @escaping (CGFloat) -> P,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                GeometryReader { g in
                    preview(g.size.width * 0.84)
                        .frame(width: g.size.width, height: g.size.height)
                }
                .aspectRatio(1, contentMode: .fit)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(selected ? Color.cartuccia.opacity(0.22) : .clear))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(selected ? Color.cartuccia : .white.opacity(0.08), lineWidth: selected ? 2 : 1))
                Text(label).font(.caption).foregroundStyle(selected ? .white : .white.opacity(0.6)).lineLimit(1)
            }
            .frame(maxWidth: 110)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
    }
}

/// Primo avvio: «Quale Ayn Thor hai?» — l'icona del Thor nella panoramica e nella barra laterale.
/// Una volta sola (`thorIconAsked`); si cambia poi da Cartuccia → Aspetto. Prova: `--thor-intro`.
struct ThorIconIntroView: View {
    static let askedKey = "thorIconAsked"
    static var shouldShow: Bool {
        #if DEBUG
        if CommandLine.arguments.contains("--thor-intro") { return true }
        #endif
        return !UserDefaults.standard.bool(forKey: askedKey)
    }

    @Binding var isPresented: Bool
    @ObservedObject var store = ThorIconStore.shared

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 6) {
                Text(L("Quale AYN Thor hai?")).font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(.white)
                Text(L("Scegli il colore: lo vedrai nella panoramica e nella barra laterale."))
                    .font(.system(.callout, design: .rounded)).foregroundStyle(.white.opacity(0.65))
            }
            HStack(spacing: 18) {
                ForEach(AppIconChoice.allCases.filter(\.isThor)) { c in
                    Button { withAnimation(.smooth(duration: 0.2)) { store.choice = c } } label: {
                        VStack(spacing: 8) {
                            Group {
                                if let img = store.image(c) { Image(nsImage: img).resizable().scaledToFit() }
                            }
                            .frame(width: 92, height: 92)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(store.choice == c ? Color.cartuccia.opacity(0.25) : .clear))
                            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .stroke(store.choice == c ? Color.cartuccia : .white.opacity(0.1), lineWidth: store.choice == c ? 2.5 : 1))
                            .scaleEffect(store.choice == c ? 1.04 : 1)
                            Text(c.label).font(.system(.callout, design: .rounded).weight(.semibold))
                                .foregroundStyle(store.choice == c ? .white : .white.opacity(0.6))
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Button(L("Continua")) {
                UserDefaults.standard.set(true, forKey: Self.askedKey)
                isPresented = false
            }
            .keyboardShortcut(.defaultAction)
            .controlSize(.large)
        }
        .padding(28)
        .fontDesign(.rounded)
        .background(ThorBackdrop())
        .environment(\.colorScheme, .dark)
        .tint(Color.cartuccia)
    }
}

/// Riga in fondo a «Altro»: a sinistra la barra dei menu (blocco sottile, due interruttori brevi affiancati), a destra il
/// banner «Offrimi un caffè» tutto cliccabile.
struct MenuBarSettingsCard: View {
    @AppStorage(ThorMenuBar.key) private var menuBar = true
    @AppStorage(ThorMenuBar.keepKey) private var keepOpen = true

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    CreamGlyph(symbol: "menubar.rectangle", size: 30)
                    Text(L("Barra dei menu")).font(.system(.headline, design: .rounded)).foregroundStyle(.white)
                }
                HStack(spacing: 18) {
                    Toggle(isOn: $menuBar) { Text(L("Mostra")).lineLimit(1).fixedSize() }
                        .toggleStyle(.cartucciaSwitch)
                        .help(L("La C di Cartuccia nella barra dei menu"))
                    Toggle(isOn: $keepOpen) { Text(L("Resta aperta")).lineLimit(1).fixedSize() }
                        .toggleStyle(.cartucciaSwitch)
                        .disabled(!menuBar)
                        .help(L("Chiudendo la finestra Cartuccia resta nella barra dei menu (⌘Q esce da tutto)"))
                    Spacer(minLength: 0)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.1)))
            CoffeeBanner()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .fixedSize(horizontal: false, vertical: true)
        .modifier(ThorHome.Appear(index: 6, shown: true))
    }
}

/// Banner Ko-fi (scelto al posto di Buy Me a Coffee: più diffuso nella comunità retro/emulazione e senza
/// commissioni sulle donazioni). Tutta la pillola è il pulsante; colori dell'app (sfumatura indaco, dal),
/// mascotte dello sviluppatore, chicchi sullo sfondo, freccia che si sposta al passaggio del mouse.
struct CoffeeBanner: View {
    @State private var hover = false
    /// Colori dell'app al posto dell'azzurro di Ko-fi: sfumatura indaco come «Avvia lo schermo», testo indaco
    /// sul pulsante crema.
    static let accent = Color.cartuccia
    static let gradient = [Color(hex: 0x8A80D8), Color.cartuccia, Color(hex: 0x3B3473)]
    var body: some View {
        Button { Support.open() } label: {
            ZStack(alignment: .leading) {
                LinearGradient(colors: Self.gradient, startPoint: .topLeading, endPoint: .bottomTrailing)
                GeometryReader { g in
                    ForEach(0..<7, id: \.self) { i in
                        CoffeeBean()
                            .fill(.white.opacity(0.12), style: FillStyle(eoFill: true))
                            .frame(width: 18, height: 24)
                            .rotationEffect(.degrees(Double(i) * 47 - 20))
                            .position(x: g.size.width * (0.45 + 0.09 * Double(i)), y: g.size.height * (i.isMultiple(of: 2) ? 0.28 : 0.72))
                    }
                }
                HStack(spacing: 14) {
                    // la mascotte dello sviluppatore nel cerchio bianco (al posto della tazza)
                    ZStack {
                        Circle().fill(.white).frame(width: 52, height: 52)
                            .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                        Mascot().frame(width: 62, height: 62)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("Offrimi un caffè")).font(.system(size: 18, weight: .heavy, design: .rounded))
                        Text(L("Sostieni Cartuccia su Ko-fi")).font(.system(size: 11, weight: .semibold, design: .rounded)).opacity(0.85)
                    }
                    .foregroundStyle(.white)
                    Spacer(minLength: 0)
                    KofiMark(height: 24)
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(.white))
                        .offset(x: hover ? 3 : 0)
                }
                .padding(.horizontal, 16)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.35)))
            .shadow(color: Color(hex: 0x8A80D8).opacity(hover ? 0.45 : 0.2), radius: hover ? 14 : 8, y: 4)
            .scaleEffect(hover ? 1.015 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h } }
        .help("Apre la pagina Ko-fi di Cartuccia")
    }
}

/// Simbolo ufficiale di Ko-fi (marchio di Ko-fi Labs Ltd), mai modificato: solo scalato in proporzione. Vedi THIRD_PARTY.md.
struct KofiMark: View {
    let height: CGFloat
    private static let image: NSImage? = Bundle.main.url(forResource: "kofi_symbol", withExtension: "png", subdirectory: "Kofi")
        .flatMap(NSImage.init(contentsOf:))

    var body: some View {
        if let img = Self.image {
            Image(nsImage: img).resizable().interpolation(.high).antialiased(true).scaledToFit()
                .frame(height: height)
                .accessibilityHidden(true)
        }
    }
}

/// Ko-fi: un solo posto per il collegamento (pagina dell'autore).
enum Support {
    static let kofiURL: URL? = URL(string: "https://ko-fi.com/senzanomenero")
    /// «Non mostrare più» dell'invito nello Smistamento: solo in memoria, torna a ogni avvio dell'app.
    @MainActor static var hiddenThisSession = false
    @MainActor static func open() { if let u = kofiURL { NSWorkspace.shared.open(u) } }
}

/// Invito discreto in fondo allo Smistamento dopo un trasferimento riuscito: mascotte, una riga, X e «Non mostrare più».
struct SupportNudge: View {
    let close: () -> Void
    @State private var hover = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    Circle().fill(Color(hex: 0xF5F4EF)).frame(width: 30, height: 30)
                    Mascot().frame(width: 36, height: 36)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Fatto! Ti è stata utile?").font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .lineLimit(1)
                    // frase intera, va a capo solo dove serve (mai parola per parola)
                    Text("Cartuccia è gratis e la creo da solo: un caffè mi aiuta a tenerla viva e a sviluppare nuovi strumenti.")
                        .font(.caption2).foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                        .frame(width: 18, height: 18).background(Circle().fill(.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
                .iconHelp(L("Chiudi"))
            }
            HStack {
                Button { Support.hiddenThisSession = true; close() } label: {
                    Text("Non mostrare più").font(.caption2).underline().foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1).fixedSize()
                }
                .buttonStyle(.plain)
                .help(L("Fino alla prossima apertura di Cartuccia"))
                Spacer(minLength: 8)
                Button { Support.open() } label: {
                    Label { Text("Offrimi un caffè") } icon: { KofiMark(height: 16) }
                        .font(.caption.weight(.bold)).foregroundStyle(CoffeeBanner.accent)
                        .lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(Color(hex: 0xF5F4EF)))
                        .scaleEffect(hover ? 1.04 : 1)
                }
                .buttonStyle(.plain)
                .onHover { h in withAnimation(.smooth(duration: 0.15)) { hover = h } }
                .help(L("Apre la pagina Ko-fi di Cartuccia"))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(LinearGradient(colors: CoffeeBanner.gradient, startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.22)))
    }
}

/// Chicco di caffè: ellisse con il solco a S al centro.
struct CoffeeBean: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(ellipseIn: r)
        var s = Path()
        s.move(to: CGPoint(x: r.midX, y: r.minY + r.height * 0.1))
        s.addCurve(to: CGPoint(x: r.midX, y: r.maxY - r.height * 0.1),
                   control1: CGPoint(x: r.midX + r.width * 0.3, y: r.midY - r.height * 0.15),
                   control2: CGPoint(x: r.midX - r.width * 0.3, y: r.midY + r.height * 0.15))
        p.addPath(s.strokedPath(StrokeStyle(lineWidth: r.width * 0.12, lineCap: .round)))
        return p
    }
}

/// Lingua nella fila delle schede della pagina Cartuccia, all'estremità destra: globo + English | Italiano
/// nella stessa capsula delle schede. Il cambio vale subito (finestra ricostruita, senza ripetere l'avvio).
struct LanguageSwitch: View {
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "globe").font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .padding(.leading, 8)
                .help(Text(verbatim: "Language · Lingua"))
                .accessibilityLabel(Text(verbatim: "Language · Lingua"))
            ForEach(AppLanguage.allCases) { l in
                let on = AppLanguage.active == l
                Button { AppLanguage.choose(l) } label: {
                    Text(verbatim: l.name)
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .foregroundStyle(on ? .white : .white.opacity(0.6))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(on ? Color.white.opacity(0.14) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.black.opacity(0.18)))
    }
}
