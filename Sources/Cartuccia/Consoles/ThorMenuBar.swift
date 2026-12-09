import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Cartuccia nella barra dei menu del Mac:
/// - icona = la C PIENA del logo, sola, come le icone di sistema (immagine «modello», niente batteria accanto);
/// - pannello indipendente dalla finestra: stato a 4 anelli, Wi‑Fi acceso/spento, Pulizia completa DENTRO il pannello,
///   Smistamento come contenitore (si trascinano le ROM e si trasferiscono senza aprire la finestra);
/// - Aspetto: «Cartuccia nella barra dei menu» e «Resta nella barra dei menu chiudendo la finestra».
enum ThorMenuBar {
    static let key = "menuBarExtra"               // mostra l'icona nella barra dei menu
    static let keepKey = "menuBarKeepOpen"        // pulsante rosso = nascondi (resta nella barra dei menu)

    static var shown: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
    static var keepsRunning: Bool { shown && (UserDefaults.standard.object(forKey: keepKey) as? Bool ?? true) }
}

// MARK: - Icona (la C piena in stile barra dei menu)

enum MenuBarIcon {
    @MainActor private static var cache: [CGFloat: NSImage] = [:]

    /// Immagine «modello» (macOS la colora come le altre icone). La C è alta l'88% del riquadro: con 16 pt resta
    /// sui ~14 pt delle icone di sistema.
    @MainActor static func image(side: CGFloat = 16) -> NSImage {
        if let i = cache[side] { return i }
        let img = NSImage(size: NSSize(width: side, height: side), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let s = rect.height * 0.88 / 641.3        // disegno: 186,6…813,4 × 179,3…820,6
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.scaleBy(x: s, y: s)
            ctx.translateBy(x: -500, y: -500)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.addPath(CartridgeShape.bodyPath.cgPath)
            ctx.fillPath()
            return true
        }
        img.isTemplate = true
        cache[side] = img
        return img
    }
}

// MARK: - Icona e pannello della barra dei menu (finestra di Cartuccia)

/// Finestra senza bordo che può diventare attiva: senza, i pulsanti SwiftUI non ricevono i clic.
final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// La C nella barra dei menu e il suo pannello. Il pannello è una finestra DI CARTUCCIA (NSPanel), non quello di sistema
/// di MenuBarExtra: quello non riceve i file trascinati (verificato col registro). Così il pannello resta un
/// pezzo unico e accetta le ROM ovunque; trascinando file sopra la C il pannello si apre da solo.
@MainActor final class StatusPanel: NSObject, NSWindowDelegate, NSDraggingDestination {
    static let shared = StatusPanel()
    private var item: NSStatusItem?
    private var panel: NSPanel?
    private var host: NSHostingController<AnyView>?
    private var outsideMonitor: Any?
    private var keyMonitor: Any?
    private var models: (DeviceManager, ExplorerModel, SortingModel, TransferQueue)?
    var sorting: SortingModel? { models?.2 }

    func configure(device: DeviceManager, explorer: ExplorerModel, sorting: SortingModel, queue: TransferQueue) {
        models = (device, explorer, sorting, queue)
    }

    /// All'avvio: crea l'icona (se l'utente la vuole) e segue l'interruttore in Cartuccia → Altro.
    func start() {
        apply()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { StatusPanel.shared.apply() }
        }
        // Un'altra finestra di Cartuccia diventa attiva (clic sulla finestra principale) → il pannello si chiude.
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { n in
            let wid = (n.object as? NSWindow).map { ObjectIdentifier($0) }
            MainActor.assumeIsolated {
                let sp = StatusPanel.shared
                if sp.isOpen, let wid, wid != sp.panel.map({ ObjectIdentifier($0) }) { sp.close() }
            }
        }
        // (due monitor) macOS disegna la C in UNA finestra per schermo: solo quella del pulsante (schermo attivo)
        // era registrata, e sulla barra dello schermo spento il trascinamento non arrivava.
        // Si registrano TUTTE, e di nuovo quando cambiano schermi, app attiva o scrivanie (le copie nascono e si scambiano).
        for name in [NSApplication.didChangeScreenParametersNotification, NSApplication.didBecomeActiveNotification,
                     NSApplication.didResignActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { StatusPanel.shared.registerBarWindows() }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { StatusPanel.shared.registerBarWindows() }
        }
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated { StatusPanel.shared.registerBarWindows() }
        }
        // Barra «spenta» (schermo non attivo): VERIFICATO col registro che macOS non le consegna i trascinamenti nemmeno
        // registrata. Allora si guarda il mouse durante OGNI trascinamento (monitor globale = altre app, es. il Finder;
        // locale = da Cartuccia): quando arriva sopra una C con dei file, il pannello si apre su quello schermo e i file
        // si rilasciano lì (il pannello li riceve ovunque).
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDragged]) { _ in
            MainActor.assumeIsolated { StatusPanel.shared.dragMoved() }
        }
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged]) { e in
            MainActor.assumeIsolated { StatusPanel.shared.dragMoved() }
            return e
        }
    }

    /// Ogni finestra della C (una per schermo) riceve i file trascinati, con questo oggetto come delegato.
    func registerBarWindows() {
        guard item != nil else { return }
        for w in NSApp.windows where String(describing: type(of: w)).contains("NSStatusBarWindow") {
            if w.delegate !== self { w.delegate = self }
            w.registerForDraggedTypes([.fileURL, Self.legacyFilenames])
        }
    }

    /// Il mouse che trascina è sopra una delle C (anche quella della barra spenta)? Con file nel trascinamento → apre il
    /// pannello su quello schermo. Controllo leggero: solo la posizione, gli appunti del trascinamento solo se serve.
    private var lastDragCheck = Date.distantPast
    func dragMoved() {
        guard item != nil, !isOpen, !opening, Date().timeIntervalSince(lastDragCheck) > 0.12 else { return }
        lastDragCheck = Date()
        let m = NSEvent.mouseLocation
        guard let w = NSApp.windows.first(where: {
            String(describing: type(of: $0)).contains("NSStatusBarWindow") && $0.isVisible && $0.frame.insetBy(dx: -4, dy: -4).contains(m)
        }) else { return }
        let pb = NSPasteboard(name: .drag)
        guard DragWatch.shared.trust.isFresh(pb.changeCount), !Self.fileURLs(pb).isEmpty else { return }
        dropScreen = w.screen
        open()
    }

    /// Schermo su cui sono stati rilasciati i file: il pannello si apre lì (non sempre sullo schermo del pulsante).
    private var dropScreen: NSScreen?

    private func apply() {
        if ThorMenuBar.shown {
            guard item == nil else { return }
            let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            it.button?.image = MenuBarIcon.image()
            it.button?.target = self
            it.button?.action = #selector(toggle)
            it.button?.toolTip = L("Cartuccia")
            // la finestra dell'icona riceve i file trascinati sopra la C
            it.button?.window?.registerForDraggedTypes([.fileURL, Self.legacyFilenames])
            it.button?.window?.delegate = self
            item = it
            registerBarWindows()
        } else if let it = item {
            close()
            NSStatusBar.system.removeStatusItem(it)
            item = nil
        }
    }

    var isOpen: Bool { panel?.isVisible == true && panel?.alphaValue ?? 0 > 0.5 }
    /// Vero mentre il pannello si sta aprendo (l'uscita animata non deve nasconderlo).
    var opening = false

    @objc func toggle() { isOpen ? close() : open() }

    func open() {
        guard let (device, explorer, sorting, queue) = models, let button = item?.button else { return }
        if panel == nil {
            let root = AnyView(
                ThorMenuBarPanel(device: device, explorer: explorer, sorting: sorting, queue: queue)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.14)))
            )
            let h = NSHostingController(rootView: root)
            h.sizingOptions = [.preferredContentSize]
            let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 600),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .popUpMenu
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.isReleasedWhenClosed = false
            p.contentViewController = h
            p.delegate = self
            host = h
            panel = p
        }
        guard let p = panel else { return }
        // misura giusta PRIMA di mostrarlo (altrimenti la finestra nasceva 0×0 e prendeva la misura dopo)
        if let h = host {
            let fit = h.sizeThatFits(in: CGSize(width: 2000, height: 2000))
            if fit.width > 10, fit.height > 10 { p.setContentSize(fit) }
        }
        // Entra da destra come il Centro Notifiche: parte fuori dallo schermo e scivola al suo posto.
        place(p, under: button)
        let target = p.frame
        opening = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { StatusPanel.shared.opening = false }
        p.setFrame(target.offsetBy(dx: target.width + 24, dy: 0), display: false)
        p.alphaValue = 0
        p.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.32
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            p.animator().setFrame(target, display: true)
            p.animator().alphaValue = 1
        }
        button.highlight(true)
        // fuori dal pannello (clic in un'altra app o sulla scrivania) si chiude, come i menu
        if outsideMonitor == nil {
            outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
                MainActor.assumeIsolated { StatusPanel.shared.close() }
            }
        }
        if keyMonitor == nil {
            // Solo Esc: un monitor locale sui clic «mangiava» la pressione del tasto nel pannello (verificato col
            // registro: arrivava solo il rilascio) e nessun pulsante rispondeva.
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { e in
                let isKey = e.type == .keyDown, code = e.keyCode
                let wid = e.window.map { ObjectIdentifier($0) }
                let swallow = MainActor.assumeIsolated { StatusPanel.shared.localEvent(isKey: isKey, code: code, window: wid) }
                return swallow ? nil : e
            }
        }
    }

    /// Esc chiude (e il tasto non va oltre).
    private func localEvent(isKey: Bool, code: UInt16, window: ObjectIdentifier?) -> Bool {
        guard isOpen else { return false }
        if isKey { if code == 53 { close(); return true }; return false }
        let mine = [panel, item?.button?.window].compactMap { $0 }.map { ObjectIdentifier($0) }
        if window == nil || !mine.contains(window!) { close() }
        return false
    }

    func close() {
        if let p = panel, p.isVisible {
            // esce verso destra
            let out = p.frame.offsetBy(dx: p.frame.width + 24, dy: 0)
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
                p.animator().setFrame(out, display: true)
                p.animator().alphaValue = 0
            }, completionHandler: { MainActor.assumeIsolated { if !StatusPanel.shared.opening { p.orderOut(nil) }; p.alphaValue = 1 } })
        }
        item?.button?.highlight(false)
        dropScreen = nil
        if let m = outsideMonitor { NSEvent.removeMonitor(m); outsideMonitor = nil }
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
    }

    /// Lato destro dello schermo della C, sotto la barra dei menu (come il Centro Notifiche), con il bordo superiore fermo
    /// (il pannello cambia altezza: Smistamento a pannello intero).
    private func place(_ p: NSWindow, under button: NSStatusBarButton) {
        guard let sf = (dropScreen ?? button.window?.screen ?? NSScreen.main)?.visibleFrame else { return }
        let size = p.frame.size
        p.setFrame(NSRect(x: sf.maxX - size.width - 10, y: sf.maxY - 10 - size.height, width: size.width, height: size.height),
                   display: true)
    }

    func windowDidResize(_ notification: Notification) {
        guard !opening, let p = panel, p.alphaValue > 0.9, let b = item?.button, (notification.object as? NSWindow) === p else { return }
        place(p, under: b)
    }

    // MARK: file trascinati sopra la C → si apre il pannello (che li accetta ovunque)

    /// Le pile del Dock (es. Download) mettono i file anche nel vecchio tipo «NSFilenamesPboardType».
    static let legacyFilenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")

    static func fileURLs(_ pb: NSPasteboard) -> [URL] {
        var urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if urls.isEmpty, let names = pb.propertyList(forType: legacyFilenames) as? [String] {
            urls = names.map { URL(fileURLWithPath: $0) }
        }
        return urls.map { ($0 as NSURL).filePathURL ?? $0 }
    }

    /// File ricevuti → Smistamento (il pannello, aperto, si allarga da solo).
    @discardableResult
    func deliver(_ urls: [URL]) -> Bool {
        let items = urls.compactMap { ExplorerModel.localItem($0) }
        guard let sorting, !items.isEmpty else { return false }
        sorting.ensureDestination()
        sorting.add(items)
        // il clic suona in `SortingModel.add` (vale per tutti i modi di aggiungere ROM)
        if !isOpen { open() }
        return true
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if !isOpen, let sc = sender.draggingDestinationWindow?.screen { dropScreen = sc }
        if (sender.draggingSource as? NSView)?.window !== panel, !isOpen { open() }
        return .copy
    }
    func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    func performDragOperation(_ sender: NSDraggingInfo) -> Bool { deliver(Self.fileURLs(sender.draggingPasteboard)) }
}

// MARK: - Finestra: pulsante rosso = nascondi (se scelto), ⌘Q = esci da tutto

/// Con «Resta nella barra dei menu» il pulsante rosso e ⌘W nascondono la finestra e tolgono Cartuccia dal Dock;
/// la barra dei menu la riapre. ⌘Q e «Chiudi Cartuccia» escono da tutto.
@MainActor final class MainWindow: NSObject {
    static let shared = MainWindow()
    private(set) weak var window: NSWindow?
    private var interceptor: CloseInterceptor?
    static let sceneID = "main"
    /// Nascosta da noi (pulsante rosso, ⌘W): è ancora viva, basta rimetterla davanti.
    private var hidden = false
    /// Apre la finestra principale se non c'è, altrimenti la porta davanti (`Window`: non ne crea mai una seconda).
    var opener: (() -> Void)?

    func attach(_ w: NSWindow) {
        guard window !== w else { return }
        window = w
        w.isReleasedWhenClosed = false
        // Il delegato di SwiftUI resta: un intermediario risponde solo a «windowShouldClose» (pulsante rosso, ⌘W,
        // accessibilità) e gira tutto il resto all'originale. (Cambiare il target del pulsante rosso non bastava.)
        if !(w.delegate is CloseInterceptor) {
            let proxy = CloseInterceptor(original: w.delegate)
            interceptor = proxy
            w.delegate = proxy
        }
    }

    var isVisible: Bool { window?.isVisible == true }

    func hide() {
        hidden = true
        window?.orderOut(nil)
        if !NSApp.windows.contains(where: { $0 !== window && $0.isVisible && $0.canBecomeMain }) {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func show() {
        closeMenuBarPanel()
        NSApp.setActivationPolicy(.regular)
        AppIconChoice.apply()          // tornando nel Dock l'icona scelta va rimessa
        NSApp.activate(ignoringOtherApps: true)
        if let w = window, w.isVisible || w.isMiniaturized || hidden {
            hidden = false
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        } else { opener?() }
    }

    func quit() { NSApp.terminate(nil) }

    func closeMenuBarPanel() { StatusPanel.shared.close() }
}

/// Intermediario del delegato della finestra: chiudere = nascondere (se l'utente l'ha scelto).
final class CloseInterceptor: NSObject, NSWindowDelegate {
    weak var original: NSWindowDelegate?
    init(original: NSWindowDelegate?) { self.original = original }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        MainActor.assumeIsolated {
            if ThorMenuBar.keepsRunning { MainWindow.shared.hide(); return false }
            return original?.windowShouldClose?(sender) ?? true
        }
    }
    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || (original?.responds(to: aSelector) ?? false)
    }
    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        original?.responds(to: aSelector) == true ? original : nil
    }
}

struct MainWindowHook: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async { if let w = v.window { MainWindow.shared.attach(w) } }
    }
}

// MARK: - Pannello

struct ThorMenuBarPanel: View {
    @ObservedObject var status = ThorStatus.shared
    @ObservedObject var device: DeviceManager
    @ObservedObject var explorer: ExplorerModel
    @ObservedObject var sorting: SortingModel
    @ObservedObject var queue: TransferQueue
    @ObservedObject var cleanup = CleanupModel.shared
    @ObservedObject var thorIcon = ThorIconStore.shared
    @State private var cleanupOpen = false
    /// «Indietro» dallo Smistamento a pannello intero: torna la schermata normale, i file restano in attesa.
    @State private var sortingCollapsed = false
    @State private var dropTargeted = false
    /// Altezza della vista principale (la Pulizia la riusa uguale).
    @State private var mainHeight: CGFloat = 637
    @State private var wifiWorking = false
    @State private var wifiNote: String?

    static let width: CGFloat = 400
    var inner: CGFloat { Self.width - 32 }
    var half: CGFloat { (inner - 10) / 2 }

    var connected: Bool { device.connectedDevice != nil }
    var volume: DeviceManager.Volume? { device.volumes.first { $0.volume.kind == .internalStorage } ?? device.volumes.first }
    var romRoot: String? { device.volumes.compactMap(\.romRoot).first }

    var body: some View {
        Group {
            if sortingOpen && !sortingCollapsed {
                // File da smistare: il pannello diventa lo Smistamento dell'app (sopra a tutto il resto); premuto
                // «Trasferisci» torna piccolo e mostra solo l'avanzamento. «Indietro» lascia i file in attesa.
                VStack(spacing: 0) {
                    HStack {
                        Button { withAnimation(.smooth(duration: 0.25)) { sortingCollapsed = true } } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold))
                                Text("Indietro").font(.system(size: 14, weight: .semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(.white.opacity(0.1)))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                    .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 4)
                    DropContainer(fill: true, onTarget: { _ in }, onDrop: { urls in
                        sorting.add(urls.compactMap { ExplorerModel.localItem($0) })
                    }) {
                        SortingPanel(model: sorting, inlineConfirm: true)
                            .environment(\.colorScheme, .dark)
                            .tint(Color.cartuccia)
                    }
                }
                .frame(width: 420, height: 640)
            } else if cleanupOpen {
                // La Pulizia ridisegnata per entrare nel pannello (stessa larghezza).
                // stessa misura della vista principale: il pannello non cambia dimensione entrando nella Pulizia
                MenuCleanupPage(device: device, width: Self.width, height: mainHeight) {
                    withAnimation(.smooth(duration: 0.3)) { cleanupOpen = false }
                }
            } else {
                main.frame(width: Self.width)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in if h > 200 { mainHeight = h } }
            }
        }
        .background(background)
        .environment(\.colorScheme, .dark)
        .fontDesign(.rounded)
        .tint(Color.cartuccia)
        .onChange(of: sorting.items.count) { old, new in if new > old { sortingCollapsed = false } }
    }

    /// File in attesa nello Smistamento (non ancora trasferiti): il pannello si allarga.
    var sortingOpen: Bool {
        sorting.items.contains { $0.state == .pending || { if case .failed = $0.state { return true } else { return false } }($0) }
    }

    var main: some View {
        return VStack(alignment: .leading, spacing: 12) {
            header
            DropContainer(onTarget: { dropTargeted = $0 }, onDrop: { urls in
                sorting.ensureDestination()
                let items = urls.compactMap { ExplorerModel.localItem($0) }
                sorting.add(items)
            }) {
                MenuSortingBox(sorting: sorting, queue: queue,
                               expand: { withAnimation(.smooth(duration: 0.25)) { sortingCollapsed = false } },
                               targeted: dropTargeted)
                    .environment(\.colorScheme, .dark)
                    .fontDesign(.rounded)
                    .tint(Color.cartuccia)
            }
            if connected {
                HStack(alignment: .top, spacing: 10) {
                    statusBlock.frame(width: half)
                    wifiBlock.frame(width: half)
                }
                .fixedSize(horizontal: false, vertical: true)
                MenuCleanupCard(width: inner, open: openCleanup, rescan: rescanCleanup)
            } else {
                Text("Collega il Thor con il cavo USB o via Wi‑Fi (Debug wireless).")
                    .font(.callout).foregroundStyle(.white.opacity(0.75))
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(block)
            }
            footer
        }
        .padding(16)
    }

    var background: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x3B3180), Color(hex: 0x231C52), Color(hex: 0x17123A)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(hex: 0x948AE0).opacity(0.35), .clear], center: .topLeading, startRadius: 0, endRadius: 280)
        }
    }

    var block: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.07))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.1)))
    }

    var header: some View {
        HStack(spacing: 10) {
            Group {
                if let i = thorIcon.image { Image(nsImage: i).resizable().interpolation(.high) }
                else { Image(nsImage: NSApp.applicationIconImage).resizable() }
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("AYN Thor").font(.system(size: 16, weight: .bold))
                Text(subtitle).font(.caption).foregroundStyle(hot ? Color(hex: 0xFF8A8A) : .white.opacity(0.6)).lineLimit(1)
            }
            Spacer()
            Button { open { explorer.thorPanel = .cartuccia } } label: {
                Image(systemName: "gearshape").font(.system(size: 14, weight: .medium)).frame(width: 28, height: 28)
                    .background(Circle().fill(.white.opacity(0.1)))
            }
            .buttonStyle(.plain).help("Impostazioni di Cartuccia")
        }
    }

    var hot: Bool { ThorHome.tempLevel(status.cpuTemp, shift: 0) == 3 || ThorHome.tempLevel(status.gpuTemp, shift: 5) == 3 }
    var subtitle: String {
        guard let d = device.connectedDevice else { return L("Non collegato") }
        if hot { return L("Troppo calda: lascia riposare la console") }
        return d.isWireless ? L("Collegato via Wi‑Fi") : L("Collegato con il cavo")
    }

    // MARK: stato (4 anelli come nella panoramica, su 2 righe e 2 colonne)

    var statusBlock: some View {
        let b = status.battery
        let free = volume?.info?.free
        return Grid(horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                MenuGauge(value: b.map { "\($0)%" } ?? "—", symbol: status.charging ? "battery.100percent.bolt" : batterySymbol(b),
                          fraction: Double(b ?? 0) / 100, level: b.map { $0 >= 60 ? 0 : $0 >= 40 ? 1 : $0 >= 20 ? 2 : 3 } ?? 0,
                          help: status.charging ? L("Batteria, in carica") : L("Batteria"))
                MenuGauge(value: free.map { L("\(Int((Double($0) / 1e9).rounded()))") } ?? "—", unit: "GB", symbol: "internaldrive",
                          fraction: 1 - (volume?.info?.usedFraction ?? 0), level: ThorHome.freeLevel(free), help: L("Spazio libero"))
            }
            GridRow {
                MenuGauge(value: status.cpuTemp.map { "\(Int($0))°" } ?? "—", symbol: "cpu",
                          fraction: min((status.cpuTemp ?? 0) / ThorHome.cpuFull, 1),
                          level: ThorHome.tempLevel(status.cpuTemp, shift: 0), help: L("Temperatura della CPU"))
                MenuGauge(value: status.gpuTemp.map { "\(Int($0))°" } ?? "—", symbol: "display",
                          fraction: min((status.gpuTemp ?? 0) / ThorHome.gpuFull, 1),
                          level: ThorHome.tempLevel(status.gpuTemp, shift: 5), help: L("Temperatura della GPU"))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(block)
    }

    func batterySymbol(_ b: Int?) -> String {
        let b = b ?? 0
        return b >= 88 ? "battery.100percent" : b >= 63 ? "battery.75percent" : b >= 38 ? "battery.50percent"
            : b >= 13 ? "battery.25percent" : "battery.0percent"
    }

    // MARK: Wi‑Fi (acceso / spento)

    var wifiOn: Bool { device.wirelessDevices.contains(where: \.isReady) }

    /// Wi‑Fi essenziale (le spiegazioni stanno nell'app): stato in grande e un solo pulsante Connetti/Disconnetti.
    var wifiBlock: some View {
        let color = wifiOn ? Color(hex: 0x6FA8E8) : Color.white.opacity(0.45)
        return VStack(spacing: 8) {
            Image(systemName: wifiOn ? "wifi" : "wifi.slash").font(.system(size: 26, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 54, height: 54)
                .background(Circle().fill(color.opacity(0.16)))
            VStack(spacing: 1) {
                Text("Wi‑Fi").font(.system(size: 13, weight: .semibold))
                Text(wifiWorking ? L("Attendi…") : wifiOn ? L("Connesso") : L("Non connesso"))
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
            }
            Spacer(minLength: 0)
            Button { setWifi(!wifiOn) } label: {
                Text(wifiOn ? "Disconnetti" : "Connetti").font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity).frame(height: 28)
                    .foregroundStyle(.white)
                    .background(Capsule().fill(wifiOn ? AnyShapeStyle(Color.white.opacity(0.12))
                                                      : AnyShapeStyle(Color(hex: 0x2B6FE0))))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(wifiWorking || (!wifiOn && device.usbDevice == nil))
            .opacity(!wifiOn && device.usbDevice == nil ? 0.45 : 1)
            .help(wifiNote ?? (wifiOn ? wifiText : wifiText + "\n\n" + WifiSettingsView.tcpipNotice))
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(block)
    }

    var wifiText: String {
        if device.localNetworkRefused { return L("Impostazioni di Sistema → Privacy e sicurezza → Rete locale → attiva Cartuccia.") }
        if device.localNetworkWaiting { return L("macOS ti chiede di usare la rete locale: premi «Consenti» e mi collego da sola.") }
        if let wifiNote { return wifiNote }
        let wireless = device.connectedDevice?.isWireless == true
        if wifiOn { return wireless ? L("Collegato senza cavo.") : L("Acceso: puoi staccare il cavo.") }
        if device.usbDevice != nil { return L("Spento. Accendilo per usare il Thor senza cavo (fino al riavvio).") }
        return L("Spento.")
    }

    func setWifi(_ on: Bool) {
        wifiWorking = true
        wifiNote = nil
        Task {
            wifiNote = on ? await device.enableWifiFromUSB() : await device.disableWifi()
            wifiWorking = false
        }
    }

    // MARK: Pulizia

    func openCleanup() {
        guard cleanup.lastScan != nil, !cleanup.scanning else { return }
        cleanup.phase = .results
        withAnimation(.smooth(duration: 0.3)) { cleanupOpen = true }
    }

    func rescanCleanup() {
        guard !cleanup.scanning, let c = device.client, let r = romRoot else { return }
        Task { await cleanup.scan(client: c, root: r) }
    }

    // MARK: piede: due pulsanti uguali, «Chiudi» più spento

    var footer: some View {
        HStack(spacing: 10) {
            footerButton(L("Apri Cartuccia"), icon: Image(nsImage: MenuBarIcon.image(side: 15)).renderingMode(.template),
                         prominent: true) { MainWindow.shared.show() }
            footerButton(L("Chiudi Cartuccia"), icon: Image(systemName: "power"), prominent: false) { MainWindow.shared.quit() }
                .help("Esce da Cartuccia (finestra e barra dei menu)")
        }
    }

    func footerButton(_ title: String, icon: Image, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                icon.font(.system(size: 13, weight: .semibold))
                Text(title).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(prominent ? .white : .white.opacity(0.7))
            .frame(maxWidth: .infinity).frame(height: 34)
            .background(Capsule().fill(prominent
                ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x948AE0), Color(hex: 0x5C5294)], startPoint: .top, endPoint: .bottom))
                : AnyShapeStyle(Color.white.opacity(0.09))))
            .overlay(Capsule().stroke(.white.opacity(prominent ? 0.18 : 0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Apre la finestra e poi una pagina (senza animazioni).
    func open(_ then: @escaping () -> Void) {
        MainWindow.shared.show()
        DispatchQueue.main.async { instant { then() } }
    }
}

/// Anello come nella panoramica di Ayn Thor (stesse soglie e colori), in piccolo.
struct MenuGauge: View {
    let value: String
    var unit: String? = nil
    let symbol: String
    let fraction: Double
    let level: Int
    let help: String
    static let side: CGFloat = 70

    var body: some View {
        let color = ThorHome.levelColors[max(0, min(3, level))]
        ZStack {
            GaugeArc(fraction: 1).stroke(.white.opacity(0.1), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            GaugeCrescent(fraction: max(0.02, min(1, fraction)), thin: 3, full: 8)
                .fill(color)
                .shadow(color: color.opacity(0.35), radius: 3)
            VStack(spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(value).font(.system(size: 15, weight: .bold, design: .rounded))
                    if let unit { Text(unit).font(.system(size: 9, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.7)) }
                }
                .foregroundStyle(.white).lineLimit(1).fixedSize()
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                    .frame(height: 14)
            }
            .offset(y: 3)
        }
        .frame(width: Self.side, height: Self.side)
        .help(help)
    }
}

// MARK: - Smistamento nel pannello (contenitore: si trascinano le ROM; con file da smistare il pannello diventa lo
// Smistamento dell'app, durante il trasferimento qui restano avanzamento e file corrente)

struct MenuSortingBox: View {
    @ObservedObject var sorting: SortingModel
    @ObservedObject var queue: TransferQueue
    @ObservedObject var recent = GameCollections.shared
    var expand: () -> Void = {}
    /// File trascinati sopra (lo dice il contenitore AppKit che riceve il rilascio, vedi `DropContainer`).
    var targeted = false

    var waiting: Int {
        sorting.items.filter { $0.linkedTo == nil && ($0.state == .pending || { if case .failed = $0.state { return true }; return false }($0)) }.count
    }

    var running: Bool { sorting.items.contains { $0.state == .queued || $0.state == .converting } }
    var job: TransferJob? { queue.jobs.first { $0.isActive && $0.title.hasPrefix(L("Smistamento")) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(ThorHome.yellow)
                    .frame(width: 26, height: 26).background(Circle().fill(ThorHome.yellow.opacity(0.18)))
                Text("Smistamento").font(.system(size: 13, weight: .semibold))
                Spacer()
            }
            if running { progress } else { dropArea }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(targeted ? 0.14 : 0.07)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .stroke(targeted ? ThorHome.yellow : .white.opacity(0.1), lineWidth: targeted ? 1.5 : 1))
    }

    var progress: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let j = job {
                ProTransferLine(job: j)
            } else {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Preparo i file…").font(.callout) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Area tratteggiata: vuota → «Trascina qui le ROM»; con file in attesa (dopo «Indietro») stessa area con il numero,
    /// tutta cliccabile per riprendere.
    var dropArea: some View {
        VStack(spacing: 6) {
            Image(systemName: waiting > 0 ? "tray.full" : "square.and.arrow.down.on.square").font(.system(size: 22, weight: .light))
                .foregroundStyle(waiting > 0 ? ThorHome.yellow : .white.opacity(0.55))
            if waiting > 0 {
                Text("\(waiting) file in attesa").font(.callout.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                Text("Clicca qui o trascina altre ROM per riprendere").font(.caption).foregroundStyle(.white.opacity(0.55))
            } else {
                Text("Trascina qui le ROM").font(.callout.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                HStack(spacing: 8) {
                    Button("Scegli i file…") { choose() }.font(.caption.weight(.semibold))
                    if !recent.recent.isEmpty {
                        // Resta finché non arrivano file nuovi; apre la pagina nell'app.
                        Button {
                            MainWindow.shared.show()
                            DispatchQueue.main.async { sorting.showRecent() }
                        } label: {
                            Label("Appena caricati (\(recent.recent.count))", systemImage: "tray.and.arrow.down.fill")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(YellowPill(small: true))
                        .help("Apre Cartuccia sui giochi dell'ultimo caricamento (per cambiarne le immagini)")
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 104)
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(waiting > 0 ? ThorHome.yellow.opacity(0.6) : .white.opacity(0.18),
                          style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture { if waiting > 0 { expand() } }
    }

    func add(_ urls: [URL]) {
        let items = urls.compactMap { ExplorerModel.localItem($0) }
        guard !items.isEmpty else { return }
        sorting.ensureDestination()
        sorting.add(items)
    }

    func choose() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        p.message = L("Scegli le ROM da smistare sul Thor")
        p.prompt = L("Aggiungi")
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK { add(p.urls) }
    }
}

/// Contenitore AppKit che riceve i file e ospita dentro la vista SwiftUI: AppKit cerca chi accetta il rilascio risalendo
/// dalla vista sotto il puntatore ai suoi genitori, quindi i file arrivano qui ovunque si rilascino nel riquadro, mentre
/// clic e pulsanti restano alla vista SwiftUI ospitata. (Nel pannello della barra dei menu né `onDrop` né una vista
/// sovrapposta trasparente ricevevano i file.)
struct DropContainer<Content: View>: NSViewRepresentable {
    /// Occupa tutto lo spazio proposto (Smistamento a pannello intero) invece dell'altezza del contenuto.
    var fill = false
    let onTarget: (Bool) -> Void
    let onDrop: ([URL]) -> Void
    @ViewBuilder var content: Content

    final class Coordinator { var host: NSHostingController<AnyView>?; var width: CGFloat = 0 }
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Box: NSView {
        var onTarget: ((Bool) -> Void)?
        var onDrop: (([URL]) -> Void)?
        override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            onTarget?(true); return .copy
        }
        override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
        override func draggingExited(_ sender: NSDraggingInfo?) { onTarget?(false) }
        override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            onTarget?(false)
            let urls = MainActor.assumeIsolated { StatusPanel.fileURLs(sender.draggingPasteboard) }
            guard !urls.isEmpty else { return false }
            onDrop?(urls)
            return true
        }
    }

    func makeNSView(context: Context) -> Box {
        let box = Box()
        box.registerForDraggedTypes([.fileURL, StatusPanel.legacyFilenames])
        let host = NSHostingController(rootView: AnyView(content))
        host.view.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: box.leadingAnchor), host.view.trailingAnchor.constraint(equalTo: box.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: box.topAnchor), host.view.bottomAnchor.constraint(equalTo: box.bottomAnchor),
        ])
        context.coordinator.host = host
        return box
    }

    func updateNSView(_ box: Box, context: Context) {
        context.coordinator.host?.rootView = AnyView(content)
        box.onTarget = { t in DispatchQueue.main.async { onTarget(t) } }
        box.onDrop = onDrop
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Box, context: Context) -> CGSize? {
        let w = proposal.width ?? 368
        if fill, let h = proposal.height { return CGSize(width: w, height: h) }
        let s = context.coordinator.host?.sizeThatFits(in: CGSize(width: w, height: .greatestFiniteMagnitude)) ?? .zero
        return CGSize(width: w, height: s.height)
    }
}

/// File da un rilascio SwiftUI: l'URL arriva come Data, URL o NSURL a seconda di chi trascina (Finder, Dock, app).
func droppedFileURLs(_ providers: [NSItemProvider]) async -> [URL] {
    var urls: [URL] = []
    for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
        let item = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier)
        var u: URL?
        if let d = item as? Data { u = URL(dataRepresentation: d, relativeTo: nil) }
        else if let x = item as? URL { u = x }
        else if let x = item as? NSURL { u = x as URL }
        else if let s = item as? String { u = URL(string: s) }
        if let u { urls.append((u as NSURL).filePathURL ?? u) }
    }
    return urls
}

/// Avanzamento di un lavoro della coda: barra e file corrente.
struct ProTransferLine: View {
    @ObservedObject var job: TransferJob
    var body: some View {
        let frac = job.bytesTotal > 0 ? Double(job.bytesDone) / Double(job.bytesTotal) : 0
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Trasferisco…").font(.callout.weight(.semibold))
                Spacer()
                Text("\(Int(frac * 100))%").font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
            }
            ProgressView(value: frac).tint(ThorHome.yellow)
            Text(job.currentName.isEmpty ? job.title : job.currentName)
                .font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1).truncationMode(.middle)
        }
    }
}
