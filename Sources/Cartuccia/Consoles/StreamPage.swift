import SwiftUI
import AppKit
import ADBKit

/// Pagina «Gioca sul Mac» (voce della barra laterale sopra Cartuccia): avvio grande con l'anteprima
/// della disposizione scelta, disposizioni disegnate (uno schermo o i due insieme), audio e qualità, ultimi giochi come
/// icone con la cartuccia (clic = Gioca). Sempre a schermo intero: ⌘F finestra, ⌘S cambia schermo, ⌘Q chiude.
struct StreamPage: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject var launcher = GameLauncher.shared
    @EnvironmentObject var device: DeviceManager
    @AppStorage(ScreenMirror.screenKey) private var screen = "main"
    @AppStorage(ScreenMirror.autoKey) private var auto = true
    @AppStorage(ScreenMirror.touchKey) private var touch = true
    @AppStorage(ScreenMirror.gamepadKey) private var gamepad = false
    @AppStorage(ThorLid.key) private var lidStream = false
    @State private var remembered = ScreenMirror.remembered
    @State private var showRemembered = false
    @AppStorage(ScreenMirror.audioKey) private var audioOnMac = true
    @AppStorage(ScreenMirror.sizeKey) private var maxSize = 0
    @AppStorage(ScreenMirror.fpsKey) private var maxFps = 0
    @State private var shown = false
    @State private var hasScrcpy = ScreenMirror.scrcpyPath != nil

    var layout: ScreenMirror.Layout {
        if auto { return ScreenMirror.dualLayout }
        return ScreenMirror.Layout.stored(screen) ?? .main
    }

    /// Schede della pagina (come la pagina Cartuccia): Gioca (avvio + giochi recenti) | Impostazioni.
    enum Tab: String, CaseIterable, Identifiable {
        case play, settings
        var id: String { rawValue }
        var label: String { self == .play ? L("Gioca") : L("Impostazioni") }
        var symbol: String { self == .play ? "play.fill" : "gearshape" }
    }
    @AppStorage("streamTab2") private var tabRaw = Tab.play.rawValue
    var tab: Tab { Tab(rawValue: tabRaw) ?? .play }

    var body: some View {
        Group {
            if tab == .play {
                // la scheda Gioca riempie la pagina: le due pillole arrivano fino al margine in basso
                VStack(alignment: .leading, spacing: 20) {
                    top
                    playTab.padding(.horizontal, 28).frame(maxHeight: .infinity)
                }
                .padding(.top, PageHeader<EmptyView>.topPadding).padding(.bottom, 28)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        top
                        settingsTab.padding(.horizontal, 28)
                    }
                    .padding(.top, PageHeader<EmptyView>.topPadding).padding(.bottom, 24)
                }
                .scrollIndicators(.never)
            }
        }
        .environment(\.colorScheme, .dark)
        .environment(\.settingsShown, shown)
        .fontDesign(.rounded)
        .tint(Color.cartuccia)
        .onAppear {
            hasScrcpy = ScreenMirror.scrcpyPath != nil
            remembered = ScreenMirror.remembered
            withAnimation(.smooth(duration: 0.4)) { shown = true }
        }
        .task(id: device.connectedDevice?.serial) { if let c = device.client { await launcher.load(c) } }
    }

    @ViewBuilder var top: some View {
        PageHeader(image: nil, title: L("Gioca sul Mac"), subtitle: L("Lo schermo del Thor sul Mac, a schermo intero"),
                   accent: hasScrcpy ? L("Si gioca con i controller del Thor") : L("scrcpy manca: scarica di nuovo Cartuccia"),
                   accentColor: hasScrcpy ? Color(hex: 0xB4ADDC) : Color(hex: 0xFFD27A), shown: shown,
                   icon: AnyView(SidebarTileIcon(symbol: "laptopcomputer", tiled: true))) { EmptyView() }
        tabs.modifier(ThorHome.Appear(index: 1, shown: shown))
    }

    /// Fila delle schede; a destra l'audio (come la lingua nella pagina Cartuccia).
    var tabs: some View {
        HStack(spacing: 12) {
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
            Spacer(minLength: 12)
            audioSwitch
        }
        .padding(.horizontal, 28)
    }

    /// Audio: Mac | Thor (il Thor non sa suonare nei due posti insieme).
    var audioSwitch: some View {
        HStack(spacing: 6) {
            Image(systemName: audioOnMac ? "speaker.wave.2.fill" : "speaker.wave.2")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.55))
                .padding(.leading, 8)
                .accessibilityLabel(Text("Audio"))
            ForEach([true, false], id: \.self) { mac in
                let on = audioOnMac == mac
                Button { audioOnMac = mac } label: {
                    Label(mac ? L("Sul Mac") : L("Sul Thor"), systemImage: mac ? "laptopcomputer" : "gamecontroller.fill")
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                        .foregroundStyle(on ? .white : .white.opacity(0.6))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(on ? Color.white.opacity(0.14) : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.black.opacity(0.18)))
        .help(L("Dove si sente il gioco: il Thor non sa suonare in tutti e due i posti, quello che non suona resta in silenzio."))
    }

    // MARK: Gioca

    /// Palco dell'avvio (largo) + giochi recenti, alti quanto la pagina.
    var playTab: some View {
        GeometryReader { g in
            HStack(spacing: 14) {
                PlayStage(layout: layout, enabled: model.serial != nil, auto: auto, action: {
                    guard let s = model.serial else { return }
                    ScreenMirror.openDefault(serial: s)
                }, openSettings: { tabRaw = Tab.settings.rawValue })
                .frame(width: (g.size.width - 14) * 0.6)
                .modifier(ThorHome.Appear(index: 2, shown: shown))
                recentPanel
                    .modifier(ThorHome.Appear(index: 3, shown: shown))
            }
        }
    }

    /// Giochi avviati da Cartuccia: copertine grandi in una fila che scorre di lato (mai più alta della pillola).
    var recentPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                CreamGlyph(symbol: "clock.arrow.circlepath")
                VStack(alignment: .leading, spacing: 1) {
                    Text("Ultimi giochi").font(.system(.headline, design: .rounded)).foregroundStyle(.white)
                    Text("Un clic e si riparte").font(.caption).foregroundStyle(.white.opacity(0.6))
                }
            }
            if launcher.recents.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "gamecontroller").font(.system(size: 34, weight: .light)).foregroundStyle(.white.opacity(0.3))
                    Text("Seleziona un gioco nella Cartella ROM e premi «Gioca» nel pannello a destra: comparirà qui.")
                        .font(.callout).foregroundStyle(.white.opacity(0.55)).multilineTextAlignment(.center)
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // tre per fila, dall'alto; tanti giochi = l'elenco scorre dentro la pillola
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: 3),
                              spacing: 16) {
                        ForEach(launcher.recents) { r in
                            RecentGameTile(recent: r, busy: launcher.launching == r.path,
                                           enabled: launcher.launching == nil && device.client != nil, side: 62) {
                                guard let c = device.client else { return }
                                Task { await launcher.play(path: r.path, name: r.name, client: c, stream: true) }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(.white.opacity(0.1)))
    }

    // MARK: Impostazioni

    var settingsTab: some View {
        VStack(spacing: 14) {
            layoutCard
            SettingsGrid([
                AnyView(SettingsCard(title: L("Mouse"), symbol: "cursorarrow.click.2", color: ThorHome.yellow,
                                     summary: L("Cosa fa il clic sullo schermo del Thor"), index: 1,
                                     accessory: AnyView(KeyControlsButton())) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            ChoiceTile(symbol: "hand.tap.fill", title: L("Come touch"), detail: L("il clic tocca lo schermo"),
                                       selected: touch) { touch = true }
                            ChoiceTile(symbol: "eye.fill", title: L("Solo guardare"), detail: L("il clic non fa nulla"),
                                       selected: !touch) { touch = false }
                        }
                        Toggle(isOn: $gamepad) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Usa controller collegato al Mac").font(.callout.weight(.semibold)).foregroundStyle(.white)
                                Text("Il Thor lo vede come un controller fisico; assegnalo una volta nell'emulatore")
                                    .font(.caption).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.cartucciaSwitch)
                        .onChange(of: gamepad) { ScreenMirror.reopen() }
                    }
                }),
                AnyView(SettingsCard(title: L("Qualità"), symbol: "slider.horizontal.3", color: ThorHome.blue,
                                     summary: L("Più bassa = meno lavoro per il Thor"), index: 2) {
                    VStack(spacing: 14) {
                        row(L("Risoluzione")) {
                            Picker("", selection: $maxSize) {
                                Text("Come il Thor").tag(0); Text("1280").tag(1280); Text("960").tag(960)
                            }
                        }
                        row(L("Fluidità")) {
                            Picker("", selection: $maxFps) { Text("60 fps").tag(0); Text("30 fps").tag(30) }
                        }
                        Toggle(isOn: $lidStream) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Conchiglia chiusa: continua sul Mac").font(.callout.weight(.semibold)).foregroundStyle(.white)
                                Text("Facoltativa. Chiudendo il Thor lo schermo sul Mac continua e i due schermi del Thor si spengono; riaprendolo si riaccendono. Il Thor resta sveglio solo mentre lo schermo è aperto: alla fine Cartuccia rimette tutto com'era e, se il Thor si scalda troppo, chiude da sola.")
                                    .font(.caption).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.cartucciaSwitch)
                        .onChange(of: lidStream) {
                            if !lidStream { ThorLid.end() }
                            ScreenMirror.reopen()
                        }
                    }
                }),
            ])
        }
    }

    /// Disposizioni disegnate: tutte sempre in vista. Con Display Autosync i giochi a uno schermo vanno da soli sul
    /// grande e quelli a due schermi usano la disposizione a due scelta qui; scegliere «Grande» o «Piccolo» spegne
    /// Display Autosync (vale per tutti i giochi).
    var layoutCard: some View {
        SettingsCard(title: L("Disposizione"), symbol: "rectangle.split.2x1.fill", color: ThorHome.yellow,
                     summary: L("Menu «Schermo» in alto · ⌘F finestra o schermo intero · ⌘S cambia schermo · ⌘Q chiude"), index: 0,
                     accessory: AnyView(autosyncSwitch)) {
            VStack(alignment: .leading, spacing: 14) {
                // le tre disposizioni sulla stessa riga, tessere uguali
                HStack(spacing: 12) {
                    ForEach(ScreenMirror.Layout.allCases) { l in
                        let on = auto ? l.isDual : layout == l
                        Button {
                            if !(auto && l.isDual) { auto = false; screen = l.rawValue }
                        } label: {
                            VStack(spacing: 7) {
                                LayoutThumb(layout: l, selected: on).frame(height: 70)
                                Text(l.short).font(.callout.weight(on ? .semibold : .regular))
                                    .foregroundStyle(.white.opacity(on ? 1 : 0.7))
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity)
                            .background(RoundedRectangle(cornerRadius: 14)
                                .fill(on ? Color.cartuccia.opacity(0.35) : Color.white.opacity(0.04)))
                            .overlay(RoundedRectangle(cornerRadius: 14)
                                .strokeBorder(on ? Color(hex: 0xB4ADDC) : Color.white.opacity(0.08), lineWidth: on ? 2 : 1))
                            .contentShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                        .help(auto && !l.isDual ? L("Per tutti i giochi: spegne Display Autosync") : l.title)
                    }
                }
                if !remembered.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        // richiudibile: con tante scelte l'elenco allungherebbe la pagina
                        Button { withAnimation(.smooth(duration: 0.2)) { showRemembered.toggle() } } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                                    .rotationEffect(.degrees(showRemembered ? 90 : 0))
                                Text("Scelte ricordate dal menu «Schermo»")
                                Text("\(remembered.count)").monospacedDigit()
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(Capsule().fill(.white.opacity(0.12)))
                            }
                            .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.65))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if showRemembered {
                            ForEach(remembered.keys.sorted(), id: \.self) { k in
                                HStack(spacing: 8) {
                                    Text(MirrorState.describe(k)).foregroundStyle(.white.opacity(0.85))
                                    Text("→ " + (ScreenMirror.Layout.stored(remembered[k])?.short ?? "?"))
                                        .foregroundStyle(.white.opacity(0.55))
                                    Spacer()
                                    Button { ScreenMirror.forget(k); remembered = ScreenMirror.remembered } label: {
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.45))
                                    }
                                    .buttonStyle(.plain).iconHelp(L("Torna alla scelta automatica"))
                                }
                                .font(.callout)
                                .padding(.leading, 16)
                            }
                        }
                    }
                }
            }
        }
    }

    /// «Display Autosync»: capsula con interruttore ben visibile (lavanda acceso) nell'intestazione della Disposizione.
    var autosyncSwitch: some View {
        Button { withAnimation(.smooth(duration: 0.2)) { auto.toggle() } } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 12, weight: .bold))
                Text(verbatim: "Display Autosync").font(.system(.callout, design: .rounded).weight(.semibold))
                ZStack(alignment: auto ? .trailing : .leading) {
                    Capsule().fill(auto ? Color(hex: 0x8A80D8) : Color.white.opacity(0.2)).frame(width: 34, height: 20)
                    Circle().fill(.white).frame(width: 16, height: 16).padding(2).shadow(radius: 1)
                }
            }
            .foregroundStyle(.white.opacity(auto ? 1 : 0.7))
            .padding(.leading, 12).padding(.trailing, 5).padding(.vertical, 5)
            // acceso = stesso accento delle altre scelte della pagina (indaco pieno, bordo lavanda)
            .background(Capsule().fill(auto ? Color.cartuccia.opacity(0.35) : Color.white.opacity(0.06)))
            .overlay(Capsule().strokeBorder(auto ? Color(hex: 0xB4ADDC) : Color.white.opacity(0.12), lineWidth: auto ? 1.5 : 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(L("Acceso: Cartuccia guarda quali schermi usa l'emulatore. Un solo schermo (PS2, Switch…) = il grande; due schermi (DS, 3DS…) = la disposizione a due scelta qui."))
    }

    func row<C: View>(_ title: String, @ViewBuilder _ control: () -> C) -> some View {
        HStack {
            Text(title).foregroundStyle(.white.opacity(0.8))
            Spacer(minLength: 12)
            control().pickerStyle(.segmented).labelsHidden().fixedSize()
        }
    }

    func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
    }
}

/// Scelta a tessera (icona grande, titolo, riga sotto): selezionata = indaco con bordo lavanda.
struct ChoiceTile: View {
    let symbol: String
    let title: String
    let detail: String
    let selected: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(selected ? Color(hex: 0xF5F4EF) : .white.opacity(0.5))
                    .frame(height: 32)
                Text(title).font(.callout.weight(.semibold)).foregroundStyle(.white.opacity(selected ? 1 : 0.75))
                Text(detail).font(.caption).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            .padding(.vertical, 14).padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 14)
                .fill(selected ? Color.cartuccia.opacity(0.35) : Color.white.opacity(hover ? 0.07 : 0.04)))
            .overlay(RoundedRectangle(cornerRadius: 14)
                .strokeBorder(selected ? Color(hex: 0xB4ADDC) : Color.white.opacity(0.08), lineWidth: selected ? 2 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Tasto hero «Avvia lo schermo» (scheda Gioca): superficie indaco-elettrico satura con il filo di luce in alto e
/// la profondità di un oggetto fisico; al centro un grande tasto Play in giallo Thor con lo spessore 3D, che al passaggio
/// del mouse si solleva (spring energica) e al clic affonda, con un piccolo clic tattile se «Suoni» è acceso.
/// In alto a sinistra la disposizione in uso (clic = scheda Impostazioni), in basso il titolo e le tre scorciatoie.
/// La pagina è sempre scura (ThorBackdrop): i colori non dipendono dal tema di macOS.
struct PlayStage: View {
    let layout: ScreenMirror.Layout
    let enabled: Bool
    let auto: Bool
    let action: () -> Void
    var openSettings: () -> Void = {}
    @State private var hover = false
    @State private var sweep = false
    /// Puntatore sulla card per la repulsione dei simboli (letto a ogni fotogramma, non ridisegna la vista).
    @State private var field = GlyphField()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let yellow = Color(hex: 0xF6D02A)
    static let yellowDeep = Color(hex: 0xB8930B)
    static let ink = Color(hex: 0x1E1D22)
    /// Superficie: indaco elettrico → viola vivo → notte (mai piatta né fangosa).
    static let surface = [Color(hex: 0x7A63FF), Color(hex: 0x5638E0), Color(hex: 0x2A1B7A), Color(hex: 0x160F45)]

    var body: some View {
        ZStack(alignment: .topLeading) {
            Button {
                PatchSoundEngine.play(.tick, patchToggle: false)
                action()
            } label: { EmptyView() }
            .buttonStyle(HeroStyle(enabled: enabled, hover: hover, sweep: sweep, reduceMotion: reduceMotion, field: field))
            .disabled(!enabled)
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let p): field.pointer = p
                case .ended: field.pointer = nil
                }
            }
            .onHover { h in
                hover = h
                guard h, enabled, !reduceMotion else { return }
                sweep = false
                withAnimation(.easeInOut(duration: 0.7)) { sweep = true }
            }
            .help(enabled ? L("Apre lo schermo del Thor sul Mac con la disposizione scelta (⌥⌘G dal menu Vai)")
                          : L("Collega il Thor per aprire lo schermo"))
            layoutChip.padding(16)
        }
        .onAppear { PatchSoundEngine.prepare() }
    }

    /// Disposizione in uso (con Display Autosync: quella dei giochi a due schermi). Clic = Impostazioni.
    var layoutChip: some View {
        Button(action: openSettings) {
            HStack(spacing: 8) {
                LayoutThumb(layout: layout, selected: true, plain: true).frame(width: 40, height: 25)
                VStack(alignment: .leading, spacing: 0) {
                    Text(auto ? "Display Autosync" : L("Disposizione")).font(.caption2.weight(.semibold)).opacity(0.7)
                    Text(layout.short).font(.caption.weight(.semibold))
                }
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).opacity(0.6)
            }
            .foregroundStyle(.white)
            .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 5)
            .background(Capsule().fill(.black.opacity(0.28)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.16)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(L("Cambia la disposizione nelle Impostazioni"))
    }

    /// Tutto il palco è il pulsante: lo stile conosce la pressione e la usa per far affondare il tasto Play.
    struct HeroStyle: ButtonStyle {
        let enabled: Bool
        let hover: Bool
        let sweep: Bool
        let reduceMotion: Bool
        let field: GlyphField

        func makeBody(configuration: Configuration) -> some View {
            let pressed = configuration.isPressed && enabled
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            return ZStack {
                shape.fill(LinearGradient(colors: enabled ? PlayStage.surface : [Color.white.opacity(0.1), Color.white.opacity(0.04)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                // luce morbida dall'alto a sinistra e ombra interna in basso: volume, non piattezza
                shape.fill(RadialGradient(colors: [Color.white.opacity(enabled ? 0.22 : 0.04), .clear],
                                          center: UnitPoint(x: 0.2, y: 0.05), startRadius: 0, endRadius: 520))
                shape.fill(LinearGradient(colors: [.clear, .black.opacity(enabled ? 0.32 : 0.1)],
                                          startPoint: UnitPoint(x: 0.5, y: 0.55), endPoint: .bottom))
                // simboli dei controller che galleggiano e cambiano famiglia (dietro a tutto il resto)
                if enabled {
                    FloatingPadGlyphs(reduceMotion: reduceMotion, field: field).clipShape(shape)
                }
                // una passata di luce sola, al passaggio del mouse
                if enabled {
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .white.opacity(0.16), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.32)
                            .rotationEffect(.degrees(18))
                            .offset(x: sweep ? g.size.width * 1.2 : -g.size.width * 0.5)
                            .opacity(sweep ? 1 : 0)
                    }
                    .clipShape(shape)
                    .allowsHitTesting(false)
                }
                VStack(spacing: 22) {
                    Spacer(minLength: 0)
                    PlayKey(enabled: enabled, lifted: hover && !pressed && !reduceMotion, pressed: pressed)
                    VStack(spacing: 8) {
                        Text("Avvia lo schermo").font(.system(size: 30, weight: .heavy, design: .rounded))
                            .foregroundStyle(.white.opacity(enabled ? 1 : 0.5))
                            .shadow(color: .black.opacity(0.3), radius: 3, y: 2)
                        HStack(spacing: 8) {
                            keyChip("⌘F", L("schermo intero"))
                            keyChip("⌘S", L("cambia schermo"))
                            keyChip("⌘Q", L("chiude"))
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(24)
            }
            // filo di luce netto sul bordo superiore + bordo che si accende al passaggio
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(enabled ? 0.7 : 0.2), .white.opacity(0.08), .white.opacity(0.04)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
            .overlay(shape.strokeBorder(Color(hex: 0xB4ADDC).opacity(hover && enabled ? 0.55 : 0), lineWidth: 1.5))
            .shadow(color: Color(hex: 0x5638E0).opacity(enabled ? (hover ? 0.6 : 0.38) : 0), radius: hover ? 26 : 16, y: 8)
            .contentShape(shape)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: hover)
        }

        func keyChip(_ key: String, _ text: String) -> some View {
            HStack(spacing: 5) {
                Text(key).font(.caption.weight(.bold)).monospaced()
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(.white.opacity(0.2)))
                Text(text).font(.caption)
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(.black.opacity(0.26)))
        }
    }
}

/// Il grande tasto Play fisico: squircle giallo Thor con spessore (fondo più scuro sotto), triangolo scuro, filo di
/// luce in alto e, accanto, i 4 puntini ABXY del Thor Rainbow come firma. Si solleva e affonda.
struct PlayKey: View {
    let enabled: Bool
    let lifted: Bool
    let pressed: Bool
    static let side: CGFloat = 132
    static let depth: CGFloat = 9

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.side * 0.3, style: .continuous)
        let rise: CGFloat = pressed ? Self.depth - 1.5 : (lifted ? -5 : 0)
        ZStack {
            // ombra a terra: più ampia e morbida quando il tasto si alza
            Ellipse().fill(.black.opacity(enabled ? (pressed ? 0.25 : lifted ? 0.3 : 0.38) : 0.15))
                .frame(width: Self.side * (lifted ? 1.05 : 0.95), height: 22)
                .blur(radius: lifted ? 12 : 7)
                .offset(y: Self.side / 2 + Self.depth + 6)
            // spessore del tasto
            shape.fill(enabled ? PlayStage.yellowDeep : Color.white.opacity(0.12))
                .frame(width: Self.side, height: Self.side)
                .offset(y: Self.depth)
            // faccia superiore
            ZStack {
                shape.fill(LinearGradient(colors: enabled ? [Color(hex: 0xFFE466), PlayStage.yellow, Color(hex: 0xE2B915)]
                                                          : [Color.white.opacity(0.22), Color.white.opacity(0.12)],
                                          startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(LinearGradient(colors: [.white.opacity(enabled ? 0.75 : 0.25), .white.opacity(0)],
                                                  startPoint: .top, endPoint: .center), lineWidth: 1.5)
                Image(systemName: "play.fill").font(.system(size: 54, weight: .black))
                    .foregroundStyle(enabled ? PlayStage.ink : Color.white.opacity(0.4))
                    .offset(x: 5)
                    .shadow(color: .white.opacity(enabled ? 0.35 : 0), radius: 0, y: 1)
            }
            .frame(width: Self.side, height: Self.side)
            .offset(y: rise)
        }
        .frame(width: Self.side + 80, height: Self.side + Self.depth + 30)
        .animation(pressed ? .spring(response: 0.12, dampingFraction: 0.9) : .spring(response: 0.32, dampingFraction: 0.5), value: rise)
        .accessibilityHidden(true)
    }
}

/// Fisica dei simboli: posizioni e velocità in punti, puntatore. Classe semplice (non osservata): la legge e la aggiorna
/// il Canvas a ogni fotogramma, così muovere il mouse non ricostruisce la card.
final class GlyphField {
    var pointer: CGPoint?
    var pos: [CGPoint] = []
    var vel: [CGVector] = []
    var size: CGSize = .zero
    var last: Double?

    /// Posizioni di partenza: griglia sfalsata su tutta la card, mai sovrapposte.
    func seed(_ n: Int, in size: CGSize) {
        let cols = 6, rows = Int(ceil(Double(n) / Double(cols)))
        pos = (0..<n).map { i in
            let c = i % cols, r = i / cols
            let jx = sin(Double(i) * 12.9898) * 0.25, jy = cos(Double(i) * 78.233) * 0.25
            return CGPoint(x: (CGFloat(c) + 0.5 + CGFloat(jx) + (r % 2 == 0 ? 0 : 0.35)) / CGFloat(cols) * size.width,
                           y: (CGFloat(r) + 0.5 + CGFloat(jy)) / CGFloat(rows) * size.height)
        }
        vel = (0..<n).map { i in
            let a = Double(i) * 2.39996
            return CGVector(dx: cos(a) * 9, dy: sin(a) * 9)
        }
        self.size = size
    }
}

/// Simboli dei tasti dei controller sullo sfondo del tasto hero: 17 elementi a bassa opacità che derivano lentamente
/// su TUTTA la card come piccoli corpi: rimbalzano tra loro (urto elastico cerchio-cerchio, mai sovrapposti) e contro i
/// bordi; ogni 7 s si trasformano, uno dopo l'altro, nel set di un'altra famiglia: lettere ABXY in cerchio
/// (AYN/Nintendo) → forme △○×□ (PlayStation) → lettere su dischi pieni (Xbox). Vicino al tasto e al titolo si attenuano
/// e una spinta leggera li tiene lontani dal centro. Il puntatore li respinge già avvicinandosi (raggio 120 pt) con un
/// impulso di velocità: schizzano via, possono urtarsi, poi l'attrito li riporta alla deriva lenta.
/// Con «Riduci movimento» restano fermi sul primo set e non reagiscono al mouse. 30 fotogrammi al secondo.
struct FloatingPadGlyphs: View {
    let reduceMotion: Bool
    var field = GlyphField()
    var active = true

    static let count = 17
    static let period: Double = 7
    static let morph: Double = 1.4
    static let radius: CGFloat = 120
    static let cruise: CGFloat = 10       // velocità di deriva (pt/s)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !active)) { tl in
            let t = reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let unit = min(size.width, size.height)
                let n = Self.count
                let radii = (0..<n).map { unit * ($0 % 3 == 0 ? 0.05 : 0.04) }
                if field.pos.count != n || field.size == .zero { field.seed(n, in: size) }
                if field.size != size {
                    let kx = size.width / max(1, field.size.width), ky = size.height / max(1, field.size.height)
                    field.pos = field.pos.map { CGPoint(x: $0.x * kx, y: $0.y * ky) }
                    field.size = size
                }
                if !reduceMotion {
                    let dt = min(1.0 / 20, max(0, t - (field.last ?? t)))
                    field.last = t
                    Self.step(field, size: size, radii: radii, dt: CGFloat(dt), t: t)
                }
                for i in 0..<n {
                    let c = field.pos[i]
                    // più tenui dietro al tasto e al titolo (ellisse centrale)
                    let ex = (c.x / size.width - 0.5) / 0.3, ey = (c.y / size.height - 0.52) / 0.36
                    let calm = min(1, max(0.35, sqrt(ex * ex + ey * ey) - 0.15))
                    let r = radii[i]
                    let rot = Angle.degrees(reduceMotion ? 0 : sin(t * 0.13 + Double(i) * 1.7) * 12)
                    // passaggio al set successivo, sfalsato per simbolo
                    let local = t + Double(i) * 0.35
                    let cycle = Int(floor(local / Self.period))
                    let into = local - Double(cycle) * Self.period
                    let k = reduceMotion ? 1 : min(1, max(0, into / Self.morph))
                    let ease = k * k * (3 - 2 * k)
                    let current = ((cycle % 3) + 3) % 3, previous = (current + 2) % 3
                    if ease < 1 { draw(&ctx, set: previous, index: i, at: c, r: r, rot: rot, alpha: (1 - ease) * calm, scale: 1 - 0.35 * ease) }
                    draw(&ctx, set: current, index: i, at: c, r: r, rot: rot, alpha: ease * calm, scale: 0.65 + 0.35 * ease)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Un passo di simulazione (due sotto-passi per urti stabili).
    static func step(_ field: GlyphField, size: CGSize, radii: [CGFloat], dt: CGFloat, t: Double) {
        let n = radii.count
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.52)
        for _ in 0..<2 {
            let h = dt / 2
            for i in 0..<n {
                var v = field.vel[i]
                let p = field.pos[i]
                // deriva: direzione che gira piano, verso cui la velocità si riporta con attrito dolce
                let a = t * 0.05 + Double(i) * 2.39996
                let drift = CGVector(dx: cos(a) * Self.cruise, dy: sin(a * 0.83) * Self.cruise)
                let relax = 1 - exp(-0.9 * h)
                v.dx += (drift.dx - v.dx) * relax; v.dy += (drift.dy - v.dy) * relax
                // il centro (tasto e titolo) li allontana appena
                let cx = (p.x - center.x) / (size.width * 0.3), cy = (p.y - center.y) / (size.height * 0.36)
                let cd = sqrt(cx * cx + cy * cy)
                if cd < 1, cd > 0.001 { let f = (1 - cd) * 40 * h; v.dx += cx / cd * f; v.dy += cy / cd * f }
                // puntatore: impulso netto che cresce avvicinandosi
                if let m = field.pointer {
                    let dx = p.x - m.x, dy = p.y - m.y, d = max(1, hypot(dx, dy))
                    if d < Self.radius {
                        let f = pow(1 - d / Self.radius, 1.5) * 900 * h
                        v.dx += dx / d * f; v.dy += dy / d * f
                    }
                }
                // velocità massima (niente fughe brusche)
                let sp = hypot(v.dx, v.dy), maxV: CGFloat = 220
                if sp > maxV { v.dx *= maxV / sp; v.dy *= maxV / sp }
                field.vel[i] = v
                field.pos[i] = CGPoint(x: p.x + v.dx * h, y: p.y + v.dy * h)
            }
            // urti tra simboli: separazione + scambio elastico della velocità lungo la normale
            for i in 0..<n {
                for j in (i + 1)..<n {
                    let dx = field.pos[j].x - field.pos[i].x, dy = field.pos[j].y - field.pos[i].y
                    let minD = (radii[i] + radii[j]) * 1.08
                    let d = hypot(dx, dy)
                    guard d < minD else { continue }
                    let nx = d > 0.001 ? dx / d : 1, ny = d > 0.001 ? dy / d : 0
                    let push = (minD - d) / 2
                    field.pos[i].x -= nx * push; field.pos[i].y -= ny * push
                    field.pos[j].x += nx * push; field.pos[j].y += ny * push
                    let mi = radii[i] * radii[i], mj = radii[j] * radii[j]
                    let rel = (field.vel[i].dx - field.vel[j].dx) * nx + (field.vel[i].dy - field.vel[j].dy) * ny
                    guard rel > 0 else { continue }
                    let e: CGFloat = 0.92
                    let jimp = (1 + e) * rel / (1 / mi + 1 / mj)
                    field.vel[i].dx -= jimp / mi * nx; field.vel[i].dy -= jimp / mi * ny
                    field.vel[j].dx += jimp / mj * nx; field.vel[j].dy += jimp / mj * ny
                }
            }
            // bordi: rimbalzo elastico, dentro la card
            for i in 0..<n {
                let r = radii[i] * 1.1
                var p = field.pos[i], v = field.vel[i]
                if p.x < r { p.x = r; v.dx = abs(v.dx) * 0.9 }
                if p.x > size.width - r { p.x = size.width - r; v.dx = -abs(v.dx) * 0.9 }
                if p.y < r { p.y = r; v.dy = abs(v.dy) * 0.9 }
                if p.y > size.height - r { p.y = size.height - r; v.dy = -abs(v.dy) * 0.9 }
                field.pos[i] = p; field.vel[i] = v
            }
        }
    }

    private func draw(_ ctx: inout GraphicsContext, set: Int, index: Int, at c: CGPoint, r: CGFloat,
                      rot: Angle, alpha: Double, scale: CGFloat) {
        guard alpha > 0.01 else { return }
        var g = ctx
        g.opacity = 0.13 * alpha
        g.translateBy(x: c.x, y: c.y)
        g.rotate(by: rot)
        g.scaleBy(x: scale, y: scale)
        let line = max(1.4, r * 0.16)
        let ring = Path(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        let button = index % 4
        func letter(_ s: String, _ color: Color) {
            g.draw(Text(verbatim: s).font(.system(size: r * 1.15, weight: .heavy, design: .rounded)).foregroundStyle(color),
                   at: .zero, anchor: .center)
        }
        switch set {
        case 0:   // AYN / Nintendo: lettere nel cerchio
            g.stroke(ring, with: .color(.white), lineWidth: line)
            letter(["A", "B", "X", "Y"][button], .white)
        case 1:   // PlayStation: forme
            g.stroke(ring, with: .color(.white), lineWidth: line)
            let q = r * 0.5
            var p = Path()
            switch button {
            case 0: p.move(to: CGPoint(x: 0, y: -q)); p.addLine(to: CGPoint(x: q * 0.95, y: q * 0.65))
                    p.addLine(to: CGPoint(x: -q * 0.95, y: q * 0.65)); p.closeSubpath()
            case 1: p.addEllipse(in: CGRect(x: -q * 0.85, y: -q * 0.85, width: q * 1.7, height: q * 1.7))
            case 2: p.move(to: CGPoint(x: -q * 0.75, y: -q * 0.75)); p.addLine(to: CGPoint(x: q * 0.75, y: q * 0.75))
                    p.move(to: CGPoint(x: q * 0.75, y: -q * 0.75)); p.addLine(to: CGPoint(x: -q * 0.75, y: q * 0.75))
            default: p.addRect(CGRect(x: -q * 0.72, y: -q * 0.72, width: q * 1.44, height: q * 1.44))
            }
            g.stroke(p, with: .color(.white), style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))
        default:  // Xbox: lettere su dischi pieni (posizioni dei tasti diverse da Nintendo)
            // la lettera è un buco nel disco (livello a parte: l'opacità vale per l'insieme)
            g.drawLayer { l in
                l.fill(ring, with: .color(.white))
                l.blendMode = .destinationOut
                l.draw(Text(verbatim: ["A", "B", "Y", "X"][button]).font(.system(size: r * 1.15, weight: .heavy, design: .rounded)),
                       at: .zero, anchor: .center)
            }
        }
    }
}

/// Anteprima disegnata di una disposizione: monitor del Mac con dentro gli schermi del Thor nelle loro proporzioni.
struct LayoutThumb: View {
    let layout: ScreenMirror.Layout
    var selected = false
    /// Senza cornice del monitor (dentro il pulsante di avvio).
    var plain = false

    var body: some View {
        // stesso linguaggio per le tre: un monitor, dentro gli schermi del Thor come blocchi puliti (senza barre)
        Canvas { ctx, size in
            let mw = size.width
            let mh = min(size.height, mw * 10 / 16)
            let r = CGRect(x: 0, y: (size.height - mh) / 2, width: mw, height: mh)
            let mon = Path(roundedRect: r, cornerRadius: 4)
            ctx.fill(mon, with: .color(.black.opacity(plain ? 0.35 : 0.6)))
            if !plain { ctx.stroke(mon, with: .color(.white.opacity(0.25)), lineWidth: 1) }
            let big = ScreenMirror.Display(id: 0, w: 1920, h: 1080), small = ScreenMirror.Display(id: 1, w: 1240, h: 1080)
            let bigFill = GraphicsContext.Shading.color(selected ? Color(hex: 0xB4ADDC) : .white.opacity(0.55))
            let smallFill = GraphicsContext.Shading.color(selected ? Color(hex: 0xF5F4EF) : .white.opacity(0.35))
            func put(_ rect: CGRect, _ fill: GraphicsContext.Shading) {
                ctx.fill(Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 1.5), with: fill)
            }
            let inner = r.insetBy(dx: r.width * 0.1, dy: r.height * 0.16)
            func fit(_ d: ScreenMirror.Display, in box: CGRect) -> CGRect {
                let k = min(box.width / CGFloat(d.w), box.height / CGFloat(d.h))
                let w = CGFloat(d.w) * k, h = CGFloat(d.h) * k
                return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
            }
            switch layout {
            case .main: put(fit(big, in: inner), bigFill)
            case .small: put(fit(small, in: inner), smallFill)
            case .free:
                // due blocchi affiancati con un filo di spazio: finestre separate, da mettere dove si vuole
                let gap = inner.width * 0.06
                let (b, s) = ScreenMirror.tile(.side, flipped: false, in: inner.insetBy(dx: gap / 2, dy: 0), big: big, small: small)
                put(b.offsetBy(dx: -gap / 2, dy: 0), bigFill); put(s.offsetBy(dx: gap / 2, dy: 0), smallFill)
            }
        }
    }
}

/// Un gioco recente: icona con la cartuccia (come nella Cartella ROM), nome sotto, ▶ al passaggio del mouse.
struct RecentGameTile: View {
    let recent: GameLauncher.Recent
    let busy: Bool
    let enabled: Bool
    var side: CGFloat = 76
    let action: () -> Void
    @ObservedObject var art = GameArtStore.shared
    @State private var hover = false

    var system: String { RemotePath.name(RemotePath.parent(recent.path)) }
    var romBase: String { (RemotePath.name(recent.path) as NSString).deletingPathExtension }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    if let img = art.icon(system: system, romBase: romBase) {
                        Image(nsImage: img).resizable().scaledToFit()
                    } else {
                        RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.06))
                            .overlay(Image(systemName: "gamecontroller.fill").font(.title2).foregroundStyle(.white.opacity(0.35)))
                    }
                    if hover || busy {
                        Circle().fill(.black.opacity(0.55)).frame(width: 34, height: 34)
                            .overlay {
                                if busy { ProgressView().controlSize(.small) }
                                else { Image(systemName: "play.fill").font(.system(size: 14, weight: .bold)).offset(x: 1) }
                            }
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: side, height: side)
                .shadow(color: .black.opacity(0.4), radius: hover ? 8 : 4, y: 3)
                .scaleEffect(hover && enabled ? 1.05 : 1)
                Text(recent.name).font(.caption).lineLimit(2).multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.85)).frame(width: side + 20)
                Text(recent.date.formatted(.relative(presentation: .named))).font(.caption2)
                    .foregroundStyle(.white.opacity(0.45)).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { h in withAnimation(.smooth(duration: 0.15)) { hover = h } }
        .help("Gioca a \(recent.name)")
    }
}

/// Voce «Gioca sul Mac» nella barra laterale (sotto Cartuccia).
struct StreamSidebarRow: View {
    @ObservedObject var model: ExplorerModel
    @State private var hovering = false

    var body: some View {
        let current = model.thorPanel == .stream
        Button { instant { model.thorPanel = .stream } } label: {
            HStack(spacing: 8) {
                SidebarTileIcon(symbol: "laptopcomputer", tiled: true)
                    .frame(width: SidebarButton<EmptyView>.bigIcon, height: SidebarButton<EmptyView>.bigIcon)
                Text("Gioca sul Mac").font(SidebarButton<EmptyView>.bigFont).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // a destra come le altre voci (GB, console, ingranaggio)
                Image(systemName: "play.fill").font(.system(size: 12))
                    .foregroundStyle(current ? Color.white.opacity(0.85) : .secondary)
            }
            .padding(.vertical, 4).padding(.horizontal, 6)
            .foregroundStyle(current ? Color.white : Color.primary)
            .background(current ? Color.cartuccia : (hovering ? Color.primary.opacity(0.06) : .clear),
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(SidebarKeyFocus(id: KeyNav.streamID))
        .onHover { hovering = $0 }
        .help("Lo schermo del Thor sul Mac: impostazioni e avvio")
    }
}
