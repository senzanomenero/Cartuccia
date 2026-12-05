import SwiftUI
import AppKit

/// Nome e motto dell'app in un solo posto (così cambiarli è facile).
enum AppInfo {
    static var name: String { L("Cartuccia") }
    static var subtitle: String { L("for Mac") }
    static let author = "senzanomenero"
    static var tagline: String { L("Gestione ROM per AYN Thor · ottimizzata per Cocoon") }
}

/// Avvio a tutta finestra (senza barre laterali né strumenti), sfondo e logo nei colori dell'icona scelta.
/// Logo «C» con «Cartuccia — for Mac» e una riga di descrizione; a fine caricamento la punta della C rientra
/// fino ai contatti (cartuccia schiacciata), ruota coi contatti in basso, si allunga a quadrato ed entra nella fessura.
struct SplashView: View {
    @EnvironmentObject var device: DeviceManager
    @ObservedObject var library = ConsoleLibrary.shared
    @ObservedObject var art = GameArtStore.shared
    var onFinish: () -> Void

    @State private var appear = false
    @State private var textIn = false
    @State private var started = Date()
    @State private var retract: CGFloat = 0
    @State private var piece = false
    @State private var turn: CGFloat = 0
    @State private var extend: CGFloat = 0
    @State private var slot = false
    @State private var inserted = false
    @State private var glow = false
    @State private var bloom = false
    @State private var reveal: CGFloat = 0          // 0…1: raggio del foro dell'onda d'urto
    @State private var slotCenter: CGPoint = .zero  // centro del trattino del titolo = fessura
    @State private var logoCenter: CGPoint = .zero
    @State private var approach: CGFloat = 0        // 0…1: la cartuccia si rimpicciolisce e va sopra il trattino
    @State private var finished = false             // avvio concluso (anche se saltato)
    @State private var fadeOut = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    private let pal = AppIconChoice.current.splash
    private let darkBG = AppIconChoice.current.splashDark
    private static let size: CGFloat = 200
    /// Indaco chiaro (lavanda) del bagliore: si legge come luce sull'indaco senza abbagliare.
    private static let glowColor = Color(hex: 0xB4ADDC)

    var step: String {
        switch device.status {
        case .starting: return L("Cerco il Thor…")
        case .connected:
            if device.volumes.isEmpty { return L("Leggo le memorie…") }
            if library.folders.isEmpty { return L("Carico le console…") }
            if !art.scanned { return L("Preparo le icone…") }
            return L("Pronto")
        default: return L("Thor non collegato")
        }
    }

    var ready: Bool {
        switch device.status {
        case .connected: return !device.volumes.isEmpty && !library.folders.isEmpty && art.scanned
        case .starting: return false
        default: return Date().timeIntervalSince(started) > 1.5
        }
    }

    var body: some View {
        GeometryReader { geo in
            let maxR = hypot(max(slotCenter.x, geo.size.width - slotCenter.x),
                             max(slotCenter.y, geo.size.height - slotCenter.y)) + 40
            ZStack {
                content
                    .mask {
                        // Tutto tranne il cerchio che si allarga dalla fessura: sotto c'è già l'app.
                        // La maschera è più grande della finestra (300 pt per lato): la sfumatura della sfocatura
                        // resta FUORI, così ai bordi non traspare l'app sotto (prima si vedeva la barra laterale).
                        if reveal > 0 {
                            ShockwaveHole(center: CGPoint(x: slotCenter.x + 300, y: slotCenter.y + 300), radius: reveal * maxR)
                                .fill(style: FillStyle(eoFill: true))
                                .blur(radius: 14 + 46 * reveal)   // bordo molto sfumato: luce, non chiazza
                                .frame(width: geo.size.width + 600, height: geo.size.height + 600)
                        } else {
                            Rectangle()
                        }
                    }
                // Fronte dell'onda: luce lavanda diffusa (anello largo e molto sfocato) che si dissolve allargandosi.
                Circle()
                    .stroke(Self.glowColor, lineWidth: 46 - 20 * reveal)
                    .frame(width: max(1, reveal * maxR * 2), height: max(1, reveal * maxR * 2))
                    .position(slotCenter)
                    .blur(radius: 18 + 30 * reveal)
                    .opacity(reveal > 0 ? Double(0.55 * (1 - reveal) * (1 - reveal)) : 0)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: "splash")
        .ignoresSafeArea()
        .opacity(fadeOut ? 0 : 1)
        // Clic o un tasto qualsiasi: si salta l'animazione.
        .contentShape(Rectangle())
        .onTapGesture { skip() }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onAppear { focused = true }
        .onKeyPress { _ in skip(); return .handled }
        .allowsHitTesting(reveal < 0.3 && !fadeOut)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(AppInfo.name) for Mac. \(step)")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Premi per saltare l'avvio")
    }

    // Misure (punti) del trattino-fessura e della cartuccia finale.
    private static let dashW: CGFloat = 34
    private var k: CGFloat { Self.size / 660 }
    /// Scala della cartuccia sopra il trattino: il blocco dei contatti (197,31 nel disegno) largo quanto il trattino.
    private var insertScale: CGFloat { (slotW - 8) / (197.31 * k) }
    /// Il trattino si allarga e si apre un po' quando diventa la fessura (i testi ai lati si scostano da soli).
    private var slotW: CGFloat { approach > 0 ? Self.dashW + 12 : Self.dashW }
    private var dashH: CGFloat { approach > 0 ? 9 : 3.5 }

    /// Spostamento della cartuccia: verso il trattino (approach) e dentro (inserted).
    private var morphOffset: CGSize {
        guard logoCenter != .zero, slotCenter != .zero else { return .zero }
        // Centro in basso del blocco dei contatti della cartuccia finale, rispetto al centro del riquadro.
        let d = CGSize(width: (484.1 - 499.5) * k, height: (776.82 - 499.5) * k)
        let target = CGPoint(x: slotCenter.x - d.width * insertScale,
                             y: slotCenter.y - dashH / 2 - d.height * insertScale)
        let depth = (776.82 - 499.81) * k * insertScale + 3
        return CGSize(width: (target.x - logoCenter.x) * approach,
                      height: (target.y - logoCenter.y) * approach + (inserted ? depth : 0))
    }

    private var content: some View {
        let text = darkBG ? Color.white : Color.black
        return ZStack {
            Group {
                // Con le icone indaco l'avvio usa lo stesso sfondo delle pagine del Thor (indaco profondo con luci morbide).
                if [.classicIndigo, .thorRainbow, .thorWhite, .thorBlack, .thorPurple].contains(AppIconChoice.current) {
                    ThorBackdrop()
                } else {
                    LinearGradient(colors: [Color(hex: pal.bg1), Color(hex: pal.bg2)], startPoint: .top, endPoint: .bottom)
                }
            }
                .ignoresSafeArea()
            VStack(spacing: 0) {
                // Posto del logo (il logo vero è disegnato sopra, libero di muoversi fino al trattino).
                Color.clear
                    .frame(width: Self.size, height: Self.size)
                    .background(GeometryReader { g in
                        Color.clear
                            .onAppear { logoCenter = g.frame(in: .named("splash")).center }
                            .onChange(of: g.frame(in: .named("splash"))) { _, f in logoCenter = f.center }
                    })
                VStack(spacing: 8) {
                    HStack(alignment: .center, spacing: 11) {
                        Text(AppInfo.name).font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundColor(text)
                        // Il trattino è la fessura in cui entra la cartuccia.
                        // Trattino (chiaro) che sfuma nel buco (scuro, con bordo): due strati con opacità animata,
                        // così il passaggio è continuo (cambiare il riempimento faceva sparire il trattino per un istante).
                        ZStack {
                            Capsule().fill(text.opacity(0.6))
                                .opacity(approach > 0 ? 0 : 1)
                            Capsule()
                                .fill(LinearGradient(colors: [.black.opacity(0.78), .black.opacity(0.5)],
                                                     startPoint: .top, endPoint: .bottom))
                                .overlay(   // bordo da «buco»: ombra in alto, filo di luce in basso
                                    Capsule().stroke(LinearGradient(colors: [.black.opacity(0.35), .white.opacity(0.22)],
                                                                    startPoint: .top, endPoint: .bottom), lineWidth: 1)
                                )
                                .opacity(approach > 0 ? 1 : 0)
                        }
                            .frame(width: slotW, height: dashH)
                            .shadow(color: Self.glowColor.opacity(glow ? 0.9 : 0), radius: glow ? 9 : 0)
                            .background(GeometryReader { g in
                                Color.clear
                                    .onAppear { slotCenter = g.frame(in: .named("splash")).center }
                                    .onChange(of: g.frame(in: .named("splash"))) { _, f in slotCenter = f.center }
                            })
                            .padding(.top, 5)          // all'altezza di un trattino vero, non al centro della riga
                        Text(AppInfo.subtitle).font(.system(size: 36, weight: .regular, design: .rounded))
                            .foregroundColor(text.opacity(0.6))
                    }
                    Group {
                        Text(AppInfo.tagline)
                            .font(.title3)
                            .foregroundStyle(text.opacity(0.7))
                        HStack(spacing: 8) {
                            if !ready { ProgressView().controlSize(.small).tint(text) }
                            Text(step).font(.callout).foregroundStyle(text.opacity(0.5))
                                .contentTransition(.opacity)
                                .animation(.easeInOut(duration: 0.3), value: step)
                        }
                        .padding(.top, 20)
                    }
                    .opacity(approach > 0 ? 0 : 1)
                }
                .padding(.top, 26)
                .opacity(textIn ? 1 : 0)
                .offset(y: textIn ? 0 : 10)
            }
            // Il logo: dal suo posto fino al trattino; sotto il bordo del trattino non si vede (ci entra).
            CartridgeMorph(body1: Color(hex: pal.logo1), body2: Color(hex: pal.logo2), retract: retract, piece: piece, turn: turn, extend: extend)
                .frame(width: Self.size, height: Self.size)
                .scaleEffect((appear ? 1 : 0.9) * (1 + (insertScale - 1) * approach))
                .position(logoCenter)
                .offset(morphOffset)
                .mask(alignment: .topLeading) {
                    Rectangle().frame(width: 20000, height: slotCenter == .zero ? 20000 : max(0, slotCenter.y - dashH / 2 + 0.5))
                }
                .opacity(appear && logoCenter != .zero ? 1 : 0)
                .allowsHitTesting(false)
            // Firma dell'autore: piccola e discreta in basso.
            VStack {
                Spacer()
                // la scritta della copertina Ko-fi, tenue
                AuthorWordmark(size: 13, color: text.opacity(0.32), dot: Color(hex: 0x8A80D8).opacity(0.7), credit: true)
                    .padding(.bottom, 14)
            }
            .opacity(textIn ? 1 : 0)
        }
        .onAppear {
            started = Date()
            withAnimation(.easeOut(duration: 0.6)) { appear = true }
            withAnimation(.easeOut(duration: 0.5).delay(0.2)) { textIn = true }
        }
        .task {
            // Almeno 1,1 s (il logo deve respirare, ma senza far aspettare), al più 12 s.
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                let t = Date().timeIntervalSince(started)
                if (ready && t > 1.1) || t > 12 || fadeOut { break }
            }
            if fadeOut { return }      // saltato: ci pensa skip()
            if reduceMotion {
                // «Riduci movimento» attivo in macOS: solo una dissolvenza.
                withAnimation(.easeOut(duration: 0.4)) { fadeOut = true }
                try? await Task.sleep(for: .milliseconds(420))
            } else {
                await finale()
            }
            finish()
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onFinish()
    }

    private func skip() {
        guard !finished, !fadeOut else { return }
        withAnimation(.easeOut(duration: 0.3)) { fadeOut = true }
        Task { try? await Task.sleep(for: .milliseconds(320)); finish() }
    }

    /// Sequenza del disegno originale, con curve morbide e senza rimbalzi.
    private func finale() async {
        let smooth = { (d: Double) in Animation.timingCurve(0.45, 0, 0.25, 1, duration: d) }
        withAnimation(.easeInOut(duration: 0.8)) { retract = 1 }    // antioraria, dalla punta ai contatti
        try? await Task.sleep(for: .milliseconds(870))
        if fadeOut { return }
        piece = true                                   // stessa sagoma, ora come forma unica
        SplashSound.play("whoosh", volume: 0.35)
        withAnimation(smooth(0.34)) { turn = 1 }
        try? await Task.sleep(for: .milliseconds(360))
        withAnimation(smooth(0.38)) { extend = 1 }
        try? await Task.sleep(for: .milliseconds(400))
        // La cartuccia si rimpicciolisce e va sopra il trattino del titolo, che diventa la fessura.
        if fadeOut { return }
        withAnimation(smooth(0.38)) { approach = 1 }
        try? await Task.sleep(for: .milliseconds(410))
        if fadeOut { return }
        withAnimation(.timingCurve(0.55, 0, 0.85, 0.55, duration: 0.2)) { inserted = true }
        try? await Task.sleep(for: .milliseconds(190))
        // Il bagliore e il suono arrivano nell'istante in cui la cartuccia entra.
        SplashSound.play("insert", volume: 0.68)
        withAnimation(.easeOut(duration: 0.12)) { glow = true }
        try? await Task.sleep(for: .milliseconds(120))
        // Onda d'urto dalla fessura: parte forte e veloce, rallenta e rivela l'app che c'è sotto.
        withAnimation(.timingCurve(0.1, 0.75, 0.25, 1, duration: 0.48)) { reveal = 1 }
        try? await Task.sleep(for: .milliseconds(480))
    }
}

/// Effetti sonori dell'avvio (Impostazioni → Aspetto → «Suoni all'avvio»).
@MainActor
enum SplashSound {
    static let key = "splashSounds"
    private static var playing: [NSSound] = []
    /// `setting`: chiave dell'interruttore che li accende (avvio: «Suoni all'avvio»; strumenti: `toolSounds`).
    static func play(_ name: String, volume: Float, setting: String = key) {
        // Anche macOS deve avere attivi gli effetti sonori dell'interfaccia (Impostazioni → Suono).
        let systemUI = CFPreferencesCopyAppValue("com.apple.sound.uiaudio.enabled" as CFString,
                                                 "com.apple.systemsound" as CFString) as? Int ?? 1
        guard systemUI != 0, UserDefaults.standard.object(forKey: setting) as? Bool ?? true,
              let url = Bundle.main.url(forResource: name, withExtension: "wav", subdirectory: "Sounds"),
              let s = NSSound(contentsOf: url, byReference: true) else { return }
        s.volume = volume
        playing.append(s)
        s.play()
        playing.removeAll { !$0.isPlaying && $0 !== s }
    }
}

/// Rettangolo enorme con un cerchio in mezzo: riempito pari-dispari = tutto tranne il cerchio.
struct ShockwaveHole: Shape {
    var center: CGPoint
    var radius: CGFloat
    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }
    func path(in rect: CGRect) -> Path {
        var p = Path(rect.insetBy(dx: -200, dy: -200))
        if radius > 0.5 {
            p.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        return p
    }
}

private extension CGRect {
    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

/// L'avvio in una finestra trasparente agganciata SOPRA la finestra dell'app (stesse misure, angoli arrotondati):
/// così copre davvero barra laterale e cartelle (che macOS disegna sopra la grafica SwiftUI) e l'onda d'urto apre l'app vera.
@MainActor
enum SplashOverlay {
    private static var window: NSWindow?
    private static weak var parent: NSWindow?
    private static var observers: [NSObjectProtocol] = []

    final class KeyWindow: NSWindow {
        override var canBecomeKey: Bool { true }
    }

    static func show(over p: NSWindow, device: DeviceManager, onFinish: @escaping () -> Void) {
        guard window == nil else { return }
        let w = KeyWindow(contentRect: p.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: SplashView(onFinish: { finish(); onFinish() }).environmentObject(device))
        host.wantsLayer = true
        host.layer?.cornerRadius = 16
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        w.contentView = host
        p.addChildWindow(w, ordered: .above)
        w.setFrame(p.frame, display: true)
        w.makeKey()
        for name in [NSWindow.didResizeNotification, NSWindow.didMoveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: p, queue: .main) { _ in
                MainActor.assumeIsolated { window?.setFrame(p.frame, display: true) }
            })
        }
        window = w
        parent = p
    }

    static func finish() {
        guard let w = window else { return }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        parent?.removeChildWindow(w)
        w.orderOut(nil)
        parent?.makeKey()
        window = nil
    }
}

/// Dà accesso alla NSWindow che contiene una vista SwiftUI.
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView { Reader(onWindow: onWindow) }
    func updateNSView(_ nsView: NSView, context: Context) {}
    final class Reader: NSView {
        let onWindow: (NSWindow) -> Void
        init(onWindow: @escaping (NSWindow) -> Void) { self.onWindow = onWindow; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let w = window { DispatchQueue.main.async { self.onWindow(w) } }
        }
    }
}
