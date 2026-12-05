import SwiftUI
import AppKit
import CartucciaCore

/// Capsula «Tastiera» nell'intestazione della scheda Mouse (stessa grammatica di «Display Autosync»): apre il popover dei tasti.
struct KeyControlsButton: View {
    @ObservedObject var model = KeyControlsModel.shared
    @State private var open = false

    var body: some View {
        let on = model.active
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: "keyboard").font(.system(size: 12, weight: .bold))
                Text("Tastiera").font(.system(.callout, design: .rounded).weight(.semibold))
                Circle().fill(on ? Color(hex: 0xB4ADDC) : Color.white.opacity(0.25)).frame(width: 8, height: 8)
            }
            .foregroundStyle(.white.opacity(on ? 1 : 0.7))
            .padding(.horizontal, 12).padding(.vertical, 6)
            // accesa = stesso accento delle altre scelte della pagina (indaco pieno, bordo lavanda)
            .background(Capsule().fill(on ? Color.cartuccia.opacity(0.35) : Color.white.opacity(0.06)))
            .overlay(Capsule().strokeBorder(on ? Color(hex: 0xB4ADDC) : Color.white.opacity(0.12), lineWidth: on ? 1.5 : 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(L("Gioca senza controller: tasti del Mac come pulsanti del Thor"))
        .popover(isPresented: $open, arrowEdge: .bottom) { KeyControlsPopover() }
    }
}

/// Configurazione dei tasti: profilo, un tasto per pulsante (clic → premi il tasto), tre sezioni compatte
/// (Pulsanti · Funzioni rapide · Levette). Un clic su un tasto di un profilo di serie ne crea prima una copia personale.
/// Durante una partita (`model.context`) in cima c'è la scelta «Salva i tasti per»: Emulatore (l'app davanti sul Thor)
/// o Gioco specifico (vale con qualsiasi emulatore). Stessa vista nella pagina «Gioca sul Mac» e nel pannello sopra
/// lo schermo del Thor (`hud`).
struct KeyControlsPopover: View {
    @ObservedObject var model = KeyControlsModel.shared
    /// Pannello sopra lo schermo del Thor: con la × per chiudere.
    var hud = false
    var onClose: (() -> Void)? = nil
    @State private var capturing: ThorControl?
    /// Profilo su cui scrive il tasto in ascolto (una copia personale, se serve).
    @State private var editingID: String?
    @State private var monitor: Any?
    /// Livello scelto a mano; nil = quello del profilo in uso (gioco se ne ha uno, altrimenti emulatore).
    @State private var chosenScope: KeyScope?
    @State private var gameText = ""
    @AppStorage("keyControlsTab") private var tab = ThorControl.Group.base.rawValue
    @AppStorage("keyControlsRightStick") private var showRightStick = false

    var ctx: KeyContext? { model.context }
    var scope: KeyScope {
        guard ctx != nil else { return .standard }
        if let chosenScope { return chosenScope }
        return model.resolved.scope == .game ? .game : .emulator
    }
    var profile: KeyProfile { model.store.profile(for: scope, ctx) }
    var group: ThorControl.Group { ThorControl.Group(rawValue: tab) ?? .base }
    /// «Gioco specifico» senza nome: niente da salvare finché non si scrive come si chiama.
    var needsName: Bool { scope == .game && ctx?.gameKey == nil }

    /// Nome della copia personale creata modificando un profilo di serie o ereditato.
    var copyName: String {
        switch scope {
        case .game: return ctx?.game ?? L("Personale")
        case .emulator: return ctx?.package.map(KeyControlsModel.emulatorName) ?? L("Personale")
        case .standard: return L("Personale")
        }
    }

    /// Il menu dei profili sceglie il profilo del livello scelto.
    var profileSelection: Binding<String> {
        Binding(get: { profile.id }, set: { id in
            if scope == .standard { model.store.activeID = id } else { model.store.assign(id, scope: scope, ctx) }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "keyboard").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color(hex: 0xF5F4EF))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Tastiera come controller").font(.headline).foregroundStyle(.white)
                    Text("Le modifiche valgono subito, anche durante il gioco").font(.caption).foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 8)
                Toggle("", isOn: $model.store.enabled).labelsHidden().toggleStyle(.cartucciaSwitchOnly)
                if hud, let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white.opacity(0.75))
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(.white.opacity(0.12)))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .iconHelp(L("Chiudi (Esc o ⌘K)"))
                }
            }
            if ctx != nil { scopeBar }
            HStack(spacing: 8) {
                Picker("", selection: profileSelection) {
                    ForEach(model.store.profiles) { p in Text(p.name).tag(p.id) }
                }
                .labelsHidden().fixedSize()
                .disabled(needsName)
                Spacer(minLength: 4)
                Button {
                    let copy = model.store.duplicate(profile.id, name: model.store.freeName(copyName), makeActive: scope == .standard)
                    if scope != .standard { model.store.assign(copy.id, scope: scope, ctx) }
                } label: {
                    Image(systemName: "plus")
                }
                .iconHelp(L("Nuovo profilo personale (parte dai tasti di questo)"))
                .disabled(needsName)
                if !profile.builtIn {
                    Button { model.store.delete(profile.id) } label: { Image(systemName: "trash") }
                        .iconHelp(L("Elimina questo profilo"))
                }
            }
            .controlSize(.small)
            Picker("", selection: $tab) {
                Text("Pulsanti").tag(ThorControl.Group.base.rawValue)
                Text("Funzioni rapide").tag(ThorControl.Group.hotkeys.rawValue)
                Text("Levette").tag(ThorControl.Group.analog.rawValue)
            }
            .pickerStyle(.segmented).labelsHidden().controlSize(.small)
            // altezza FISSA = quella della scheda più alta: le schede si sovrappongono, solo quella scelta si vede
            // (le altre restano invisibili e servono a misurare), così il pannello non salta cambiando scheda
            ZStack(alignment: .topLeading) {
                ForEach(ThorControl.Group.allCases, id: \.self) { g in
                    tabBody(g, rightStick: true, builtIn: true, warning: warningText ?? Self.longestWarning).hidden()
                    tabBody(g, rightStick: true, builtIn: false, warning: warningText ?? Self.longestWarning).hidden()
                }
                tabBody(group, rightStick: showRightStick, builtIn: profile.builtIn, warning: warningText)
            }
        }
        .padding(16)
        .frame(width: 380)
        .fontDesign(.rounded)
        .environment(\.colorScheme, .dark)
        .onAppear { model.checkRetroArch(); gameText = ctx?.game ?? "" }
        .onChange(of: ctx?.game) { _, g in if (g ?? "") != gameText { gameText = g ?? "" } }
        .onChange(of: ctx?.package) { chosenScope = nil }
        .onDisappear { stopCapture() }
    }

    // MARK: per chi si salvano i tasti

    /// «Salva i tasti per»: Emulatore | Gioco specifico (capsule come le schede della pagina), sotto il nome del gioco
    /// modificabile e la riga del profilo in uso.
    var scopeBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Salva i tasti per").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
            HStack(spacing: 4) {
                scopeChip(.emulator, symbol: "cpu",
                          title: ctx?.package.map(KeyControlsModel.emulatorName) ?? L("Emulatore"), caption: L("Emulatore"))
                scopeChip(.game, symbol: "opticaldisc.fill",
                          title: (ctx?.game).flatMap { $0.isEmpty ? nil : $0 } ?? L("Gioco specifico"), caption: L("Gioco specifico"))
            }
            .padding(4)
            .background(Capsule().fill(Color.black.opacity(0.22)))
            if scope == .game {
                HStack(spacing: 8) {
                    TextField(L("Nome del gioco"), text: $gameText)
                        .textFieldStyle(.plain)
                        .thorField()
                        .onSubmit { model.setTypedGame(gameText) }
                        .onChange(of: gameText) { _, t in if t != (ctx?.game ?? "") { model.setTypedGame(t) } }
                    Text("con qualsiasi emulatore").font(.caption2).foregroundStyle(.white.opacity(0.5)).fixedSize()
                }
                if needsName {
                    Text("Cartuccia non sa quale gioco è aperto: scrivi il suo nome per salvare i tasti solo per lui.")
                        .font(.caption).foregroundStyle(ThorHome.yellow).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 6) {
                Circle().fill(Color(hex: 0xB4ADDC)).frame(width: 6, height: 6)
                Text(usageText).font(.caption).foregroundStyle(.white.opacity(0.7))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if scope != .standard, model.store.assignedID(scope, ctx) != nil {
                    Button(scope == .game ? L("Usa quello dell'emulatore") : L("Usa il predefinito")) {
                        model.store.clear(scope, ctx)
                    }
                    .buttonStyle(CartucciaButtonStyle())
                    .controlSize(.small)
                }
            }
        }
    }

    var usageText: String {
        let r = model.resolved
        switch r.scope {
        case .game: return L("In uso: «\(r.profile.name)», scelto per questo gioco")
        case .emulator: return L("In uso: «\(r.profile.name)», scelto per questo emulatore")
        case .standard: return L("In uso: «\(r.profile.name)», il predefinito")
        }
    }

    func scopeChip(_ s: KeyScope, symbol: String, title: String, caption: String) -> some View {
        let on = scope == s
        let possible = s == .emulator ? ctx?.package != nil : true
        return Button { withAnimation(.smooth(duration: 0.2)) { chosenScope = s } } label: {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 12, weight: .bold))
                VStack(alignment: .leading, spacing: 0) {
                    Text(caption).font(.caption2.weight(.semibold)).opacity(0.6)
                    Text(title).font(.callout.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(on ? .white : .white.opacity(0.6))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(Capsule().fill(on ? Color.cartuccia.opacity(0.55) : .clear))
            .overlay(Capsule().strokeBorder(on ? Color(hex: 0xB4ADDC).opacity(0.8) : .clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!possible)
        .help(s == .game ? L("I tasti valgono solo per questo gioco, con qualsiasi emulatore")
                         : L("I tasti valgono per tutti i giochi di questo emulatore"))
    }

    /// Avviso dalla configurazione di RetroArch sul Thor (solo nella scheda Funzioni rapide).
    var warningText: String? {
        guard let r = model.retroArch, !r.ok else { return nil }
        if r.enableBound {
            return L("RetroArch sul Thor ha un «tasto abilita scorciatoie» (es. Select): le funzioni rapide da tastiera valgono solo tenendolo premuto. Toglilo in RetroArch → Impostazioni → Comandi → Scorciatoie.")
        }
        return L("In RetroArch alcune funzioni rapide hanno tasti diversi da quelli di serie: \(r.mismatched.map(\.label).joined(separator: ", ")).")
    }
    static var longestWarning: String {
        L("RetroArch sul Thor ha un «tasto abilita scorciatoie» (es. Select): le funzioni rapide da tastiera valgono solo tenendolo premuto. Toglilo in RetroArch → Impostazioni → Comandi → Scorciatoie.")
    }

    @ViewBuilder func tabBody(_ g: ThorControl.Group, rightStick: Bool, builtIn: Bool, warning: String?) -> some View {
        let list = ThorControl.controls(in: g).filter { g != .analog || rightStick || !$0.isRightStick }
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if g == .analog {
                    HStack {
                        Text("Levetta sinistra").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                        Spacer()
                        Toggle("Levetta destra", isOn: $showRightStick).toggleStyle(.cartucciaCheckbox).controlSize(.small)
                            .foregroundStyle(.white.opacity(0.8))
                    }
                }
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    ForEach(Array(stride(from: 0, to: list.count, by: 2)), id: \.self) { i in
                        GridRow {
                            cell(list[i])
                            if i + 1 < list.count { cell(list[i + 1]) }
                        }
                    }
                }
            }
            .disabled(!model.store.enabled || needsName)
            .opacity(model.store.enabled && !needsName ? 1 : 0.45)
            Text(builtIn
                 ? L("Profilo di serie: fai clic su un tasto e Cartuccia ne crea una copia personale da modificare.")
                 : L("Clic su un tasto, poi premi quello nuovo (Esc annulla, ⌫ toglie le funzioni facoltative). Se è già usato, i due pulsanti si scambiano."))
                .font(.caption).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            Text(note(g)).font(.caption2).foregroundStyle(.white.opacity(0.45)).fixedSize(horizontal: false, vertical: true)
            if g == .hotkeys, let warning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(ThorHome.yellow).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func note(_ g: ThorControl.Group) -> String {
        switch g {
        case .base: return L("RetroArch funziona subito. Negli altri emulatori assegna una volta, nelle impostazioni dei comandi, i tasti di serie: frecce, X = A, Z = B, S = X, A = Y, Q = L, W = R, 1 = L2, 3 = R2, Invio = Start, Maiusc destro = Select.")
        case .hotkeys: return L("RetroArch li capisce subito (Spazio veloce on/off, L veloce tenuto, F2 salva, F4 carica, R riavvolgi, F1 menu: 2, 4 e M del Mac diventano F2, F4 e F1). melonDS, Azahar e gli altri emulatori NON usano i tasti di RetroArch: assegna una volta, nelle loro impostazioni dei comandi, questi tasti alle loro funzioni (in melonDS «Avanti veloce» è on/off, «Scambia schermi» = T).")
        case .analog: return L("Le levette arrivano come tasti (8 4 2 6 e 9 7 3 1 del tastierino): assegnali una volta alla levetta nelle impostazioni dei comandi dell'emulatore.")
        }
    }

    func cell(_ c: ThorControl) -> some View {
        let key = profile.bindings[c]
        let listening = capturing == c
        return HStack(spacing: 8) {
            Text(c.label).font(.callout).foregroundStyle(.white.opacity(0.8)).lineLimit(1).minimumScaleFactor(0.7)
                .frame(width: 64, alignment: .leading)
            Button { startCapture(c) } label: {
                Text(listening ? L("Premi…") : key.map(KeyNames.name) ?? "—")
                    .font(.callout.weight(.semibold).monospaced())
                    .foregroundStyle(listening ? Color(hex: 0x231C52) : .white.opacity(key == nil ? 0.4 : 1))
                    .frame(width: 84, height: 24)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(listening ? ThorHome.yellow : Color.black.opacity(0.28)))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Color.white.opacity(0.14)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    func startCapture(_ c: ThorControl) {
        stopCapture()
        // profilo di serie o ereditato da un altro livello: si lavora su una copia personale di QUESTO livello
        let id = model.store.editable(scope, ctx, copyName: copyName)
        editingID = id
        capturing = c
        model.capturing = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
            guard let target = capturing, let id = editingID else { return e }
            if e.type == .keyDown && e.keyCode == 53 { stopCapture(); return nil }       // Esc
            if e.type == .keyDown && e.keyCode == 51 && !target.isRequired {             // ⌫ = nessun tasto
                model.store.unbind(target, in: id); stopCapture(); return nil
            }
            if e.type == .flagsChanged && !(e.keyCode == 60 && e.modifierFlags.contains(.shift)) { return e }
            model.store.bind(target, to: e.keyCode, in: id)
            stopCapture()
            return nil
        }
    }

    func stopCapture() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        capturing = nil
        editingID = nil
        // il pannello chiude col tasto Esc solo dopo un giro: l'Esc che annulla l'ascolto non deve chiuderlo
        DispatchQueue.main.async { model.capturing = false }
    }
}

/// Pannello «Tastiera…» sopra lo schermo del Thor (menu «Schermo», ⌘K, Dock): la stessa vista della pagina «Gioca sul
/// Mac» in un pannello HUD che NON attiva Cartuccia (pannello «non attivante»: riceve la tastiera ma l'app attiva resta
/// «Ayn Thor», niente finestra di Cartuccia davanti). Si chiude con ×, Esc, ⌘K o passando a un'altra app.
@MainActor
enum KeyControlsHUD {
    final class HUDPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }

    private static var panel: HUDPanel?
    private static var keyMonitor: Any?
    private static var appObserver: Any?
    /// Processo dello schermo da cui si è aperto: torna attivo alla chiusura.
    private static var owner: pid_t?

    static var isOpen: Bool { panel?.isVisible == true }

    static func toggle(over pid: pid_t?) { isOpen ? close() : show(over: pid) }

    static func show(over pid: pid_t? = nil) {
        if let serial = ScreenMirror.currentSerial { KeyControlsModel.shared.refreshContext(serial: serial) }
        let target = pid ?? ScreenMirror.primaryPID
        owner = target
        if panel == nil {
            let host = NSHostingController(rootView: KeyControlsPopover(hud: true, onClose: { KeyControlsHUD.close() })
                .background(ThorBackdrop().opacity(0.96))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.14))))
            host.sizingOptions = .preferredContentSize
            let p = HUDPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 460),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.contentViewController = host
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.isFloatingPanel = true
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.becomesKeyOnlyIfNeeded = false
            p.isMovableByWindowBackground = true
            p.appearance = NSAppearance(named: .darkAqua)
            p.title = L("Tastiera")
            panel = p
        }
        guard let p = panel else { return }
        let size = p.contentViewController?.view.fittingSize ?? NSSize(width: 380, height: 460)
        p.setContentSize(size)
        p.setFrameOrigin(origin(for: size, over: target))
        p.orderFrontRegardless()
        p.makeKey()
        installMonitors()
    }

    static func close() {
        panel?.orderOut(nil)
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = nil
        if let o = appObserver { NSWorkspace.shared.notificationCenter.removeObserver(o) }
        appObserver = nil
        // la tastiera torna allo schermo del Thor
        if let owner, let app = NSRunningApplication(processIdentifier: owner) { app.activate() }
        owner = nil
    }

    /// Al centro della finestra del Thor (sola lettura delle posizioni delle finestre), dentro lo schermo che la
    /// contiene; senza finestra del Thor al centro dello schermo principale.
    private static func origin(for size: NSSize, over pid: pid_t?) -> NSPoint {
        var area = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var center = NSPoint(x: area.midX, y: area.midY)
        if let pid, let r = windowFrame(of: pid) {
            center = NSPoint(x: r.midX, y: r.midY)
            if let s = NSScreen.screens.first(where: { $0.frame.contains(center) }) { area = s.visibleFrame }
        }
        var o = NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
        o.x = min(max(o.x, area.minX + 8), area.maxX - size.width - 8)
        o.y = min(max(o.y, area.minY + 8), area.maxY - size.height - 8)
        return o
    }

    /// Finestra più grande del processo (coordinate di AppKit).
    static func windowFrame(of pid: pid_t) -> NSRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        var best: NSRect?
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  let cg = CGRect(dictionaryRepresentation: b as CFDictionary) else { continue }
            let r = NSRect(x: cg.minX, y: primaryHeight - cg.maxY, width: cg.width, height: cg.height)
            if r.width * r.height > (best.map { $0.width * $0.height } ?? 0) { best = r }
        }
        return best
    }

    private static func installMonitors() {
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
                guard isOpen, e.window === panel else { return e }
                let cmd = e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
                if cmd && e.charactersIgnoringModifiers?.lowercased() == "k" { close(); return nil }
                if e.keyCode == 53 && !KeyControlsModel.shared.capturing { close(); return nil }
                return e
            }
        }
        if appObserver == nil {
            // passando a un'altra app (né il Thor né Cartuccia) il pannello sparisce
            appObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
                let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                MainActor.assumeIsolated {
                    guard let pid, pid != getpid(), !ScreenMirror.isMirrorProcess(pid) else { return }
                    close()
                }
            }
        }
    }
}
