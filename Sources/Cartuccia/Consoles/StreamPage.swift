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
    @AppStorage(ScreenMirror.dualKey) private var dual = "stack"
    @State private var remembered = ScreenMirror.remembered
    @State private var showRemembered = false
    @AppStorage(ScreenMirror.audioKey) private var audioOnMac = true
    @AppStorage(ScreenMirror.sizeKey) private var maxSize = 0
    @AppStorage(ScreenMirror.fpsKey) private var maxFps = 0
    @State private var shown = false
    @State private var hasScrcpy = ScreenMirror.scrcpyPath != nil

    var layout: ScreenMirror.Layout {
        if auto { return ScreenMirror.Layout(rawValue: dual) ?? .stack }
        return screen == "both" ? .stack : ScreenMirror.Layout(rawValue: screen) ?? .main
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
                   accent: hasScrcpy ? L("Si gioca con i controller del Thor") : L("Serve scrcpy: si installa da Cartuccia → Conversioni"),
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
                PlayStage(layout: layout, enabled: model.serial != nil, auto: auto) {
                    guard let s = model.serial else { return }
                    ScreenMirror.openDefault(serial: s)
                }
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
                                     summary: L("Cosa fa il clic sullo schermo del Thor"), index: 1) {
                    HStack(spacing: 10) {
                        ChoiceTile(symbol: "hand.tap.fill", title: L("Come touch"), detail: L("il clic tocca lo schermo"),
                                   selected: touch) { touch = true }
                        ChoiceTile(symbol: "eye.fill", title: L("Solo guardare"), detail: L("il clic non fa nulla"),
                                   selected: !touch) { touch = false }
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
            let twoMonitors = NSScreen.screens.count > 1
            VStack(alignment: .leading, spacing: 14) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 12)], spacing: 12) {
                    ForEach(ScreenMirror.Layout.allCases) { l in
                        let off = l == .monitors && !twoMonitors
                        let on = auto ? (l.isDual ? layout == l : false) : layout == l
                        Button {
                            if auto && l.isDual { dual = l.rawValue }
                            else { auto = false; screen = l.rawValue }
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
                        .disabled(off)
                        .opacity(off ? 0.35 : 1)
                        .help(off ? L("Serve un secondo monitor collegato al Mac")
                                  : (auto && !l.isDual ? L("Per tutti i giochi: spegne Display Autosync") : l.title))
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
                                    Text("→ " + (ScreenMirror.Layout(rawValue: remembered[k] ?? "")?.short ?? "?"))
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

    /// «Display Autosync»: capsula con interruttore ben visibile (verde acceso) nell'intestazione della Disposizione.
    var autosyncSwitch: some View {
        Button { withAnimation(.smooth(duration: 0.2)) { auto.toggle() } } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 12, weight: .bold))
                Text(verbatim: "Display Autosync").font(.system(.callout, design: .rounded).weight(.semibold))
                ZStack(alignment: auto ? .trailing : .leading) {
                    Capsule().fill(auto ? ThorHome.green : Color.white.opacity(0.2)).frame(width: 34, height: 20)
                    Circle().fill(.white).frame(width: 16, height: 16).padding(2).shadow(radius: 1)
                }
            }
            .foregroundStyle(.white.opacity(auto ? 1 : 0.7))
            .padding(.leading, 12).padding(.trailing, 5).padding(.vertical, 5)
            .background(Capsule().fill(auto ? ThorHome.green.opacity(0.18) : Color.white.opacity(0.06)))
            .overlay(Capsule().strokeBorder(auto ? ThorHome.green.opacity(0.55) : Color.white.opacity(0.12)))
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

/// Palco dell'avvio (scheda Gioca): un «monitor» con dentro la disposizione scelta in grande, il
/// tasto ▶ al centro con anelli che si allargano piano (come un segnale in onda), luce che scorre sul fondo indaco;
/// sotto il titolo, la disposizione e i tasti utili. Tutto il palco è il pulsante.
struct PlayStage: View {
    let layout: ScreenMirror.Layout
    let enabled: Bool
    let auto: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            ZStack {
                // fondo: indaco profondo + luce che scorre in diagonale
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(LinearGradient(colors: enabled ? [Color(hex: 0x6E64C4), Color.cartuccia, Color(hex: 0x241F4D)]
                                                         : [.white.opacity(0.1), .white.opacity(0.05)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                if enabled {
                    TimelineView(.animation) { t in
                        let x = (t.date.timeIntervalSinceReferenceDate / 6).truncatingRemainder(dividingBy: 1)
                        GeometryReader { g in
                            LinearGradient(colors: [.clear, .white.opacity(0.10), .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: g.size.width * 0.35)
                                .rotationEffect(.degrees(18))
                                .offset(x: -g.size.width * 0.4 + CGFloat(x) * g.size.width * 1.6)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .allowsHitTesting(false)
                }
                VStack(spacing: 18) {
                    Spacer(minLength: 0)
                    screenPreview
                    VStack(spacing: 6) {
                        Text("Avvia lo schermo").font(.system(size: 28, weight: .heavy, design: .rounded))
                        HStack(spacing: 8) {
                            keyChip("⌘F", L("schermo intero"))
                            keyChip("⌘S", L("cambia schermo"))
                            keyChip("⌘Q", L("chiude"))
                        }
                    }
                    .foregroundStyle(.white)
                    Spacer(minLength: 0)
                }
                .padding(24)
                // disposizione in uso, piccola, in alto a sinistra
                layoutChip
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(16)
            }
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(.white.opacity(hover && enabled ? 0.4 : 0.18)))
            .shadow(color: Color(hex: 0x8A80D8).opacity(enabled ? (hover ? 0.55 : 0.3) : 0), radius: hover ? 24 : 14, y: 6)
            .scaleEffect(hover && enabled ? 1.006 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { h in withAnimation(.smooth(duration: 0.25)) { hover = h } }
        .help(enabled ? L("Apre lo schermo del Thor sul Mac con la disposizione scelta (⌥⌘G dal menu Vai)")
                      : L("Collega il Thor e installa scrcpy (Cartuccia → Conversioni)"))
    }

    /// Il portatile del Mac (lo stesso simbolo dei Salvataggi, in grande) con il ▶ sullo schermo e gli anelli «in onda».
    var screenPreview: some View {
        ZStack {
            // anelli disegnati in un Canvas di misura fissa DIETRO al portatile: prima crescevano come viste e a ogni
            // fotogramma cambiavano la misura del blocco, facendo tremare il portatile
            if enabled {
                TimelineView(.animation) { t in
                    let p = (t.date.timeIntervalSinceReferenceDate / 2.4).truncatingRemainder(dividingBy: 1)
                    Canvas { ctx, size in
                        let c = CGPoint(x: size.width / 2, y: size.height / 2 - 10)
                        for i in 0..<2 {
                            let q = (p + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
                            let r = (150 + 120 * q) / 2 - 1
                            ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                                       with: .color(.white.opacity(0.35 * (1 - q))), lineWidth: 2)
                        }
                    }
                }
                .frame(width: 280, height: 280)
                .allowsHitTesting(false)
            }
            Image(systemName: "laptopcomputer").font(.system(size: 150, weight: .light))
                .foregroundStyle(LinearGradient(colors: [Color(hex: 0xF5F4EF), Color(hex: 0xD3D0C6)],
                                                startPoint: .top, endPoint: .bottom))
                .opacity(enabled ? 1 : 0.4)
                .shadow(color: .black.opacity(0.3), radius: 10, y: 6)
            Image(systemName: "play.fill").font(.system(size: 40, weight: .heavy))
                .foregroundStyle(Color(hex: 0xF5F4EF).opacity(enabled ? 1 : 0.4))
                .offset(x: 3, y: -12)
                .scaleEffect(hover && enabled ? 1.15 : 1)
        }
        .frame(width: 280, height: 220)
    }

    /// Disposizione in uso: anteprima piccola e nome (con Display Autosync: quella dei giochi a due schermi).
    var layoutChip: some View {
        HStack(spacing: 8) {
            LayoutThumb(layout: layout, selected: true, plain: true).frame(width: 40, height: 25)
            VStack(alignment: .leading, spacing: 0) {
                Text(auto ? "Display Autosync" : L("Disposizione")).font(.caption2.weight(.semibold)).opacity(0.6)
                Text(layout.short).font(.caption.weight(.semibold))
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 5)
        .background(Capsule().fill(.black.opacity(0.22)))
        .help(auto ? L("Display Autosync · due schermi: \(layout.short)") : layout.title)
    }

    func keyChip(_ key: String, _ text: String) -> some View {
        HStack(spacing: 5) {
            Text(key).font(.caption.weight(.bold)).monospaced()
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(0.18)))
            Text(text).font(.caption)
        }
        .foregroundStyle(.white.opacity(0.75))
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(.black.opacity(0.2)))
    }
}

/// Anteprima disegnata di una disposizione: monitor del Mac con dentro gli schermi del Thor nelle loro proporzioni.
struct LayoutThumb: View {
    let layout: ScreenMirror.Layout
    var selected = false
    /// Senza cornice del monitor (dentro il pulsante di avvio).
    var plain = false

    var body: some View {
        Canvas { ctx, size in
            let monitors = layout == .monitors ? 2 : 1
            let gap: CGFloat = monitors == 2 ? 6 : 0
            let mw = (size.width - gap) / CGFloat(monitors)
            let mh = min(size.height, mw * 10 / 16)
            let big = ScreenMirror.Display(id: 0, w: 1920, h: 1080), small = ScreenMirror.Display(id: 1, w: 1240, h: 1080)
            let bigFill = GraphicsContext.Shading.color(selected ? Color(hex: 0xB4ADDC) : .white.opacity(0.55))
            let smallFill = GraphicsContext.Shading.color(selected ? Color(hex: 0xF5F4EF) : .white.opacity(0.35))
            for m in 0..<monitors {
                let r = CGRect(x: CGFloat(m) * (mw + gap), y: (size.height - mh) / 2, width: mw, height: mh)
                let mon = Path(roundedRect: r, cornerRadius: 4)
                ctx.fill(mon, with: .color(.black.opacity(plain ? 0.35 : 0.6)))
                if !plain { ctx.stroke(mon, with: .color(.white.opacity(0.25)), lineWidth: 1) }
                let inner = r.insetBy(dx: 3, dy: 3)
                func put(_ rect: CGRect, _ fill: GraphicsContext.Shading) {
                    ctx.fill(Path(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 1.5), with: fill)
                }
                func fit(_ d: ScreenMirror.Display) -> CGRect {
                    let k = min(inner.width / CGFloat(d.w), inner.height / CGFloat(d.h))
                    let w = CGFloat(d.w) * k, h = CGFloat(d.h) * k
                    return CGRect(x: inner.midX - w / 2, y: inner.midY - h / 2, width: w, height: h)
                }
                switch layout {
                case .main: put(fit(big), bigFill)
                case .small: put(fit(small), smallFill)
                case .monitors: m == 0 ? put(fit(big), bigFill) : put(fit(small), smallFill)
                default:
                    // `tile` lavora in coordinate di AppKit (y verso l'alto): si ribalta per il Canvas
                    let (b, s) = ScreenMirror.tile(layout, flipped: false, in: inner, big: big, small: small)
                    func flip(_ x: CGRect) -> CGRect {
                        CGRect(x: x.minX, y: inner.minY + inner.maxY - x.maxY, width: x.width, height: x.height)
                    }
                    put(flip(b), bigFill); put(flip(s), smallFill)
                }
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
