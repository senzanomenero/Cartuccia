import Testing
import Foundation
import AppKit
@testable import Cartuccia

/// «Gioca sul Mac»: tre disposizioni (Grande, Piccolo, Libera), vecchi valori salvati che diventano «Libera», voci
/// «Schermo superiore/inferiore» solo con «Libera», e i nomi delle variabili che Cartuccia passa a ThorMenu (devono
/// coincidere nei due file).
@Suite("Gioca sul Mac: disposizioni", .serialized) @MainActor
struct ScreenLayoutTests {
    static let displays = [ScreenMirror.Display(id: 0, w: 1920, h: 1080), .init(id: 4, w: 1240, h: 1080)]
    static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func onlyThreeLayouts() {
        #expect(ScreenMirror.Layout.allCases == [.main, .small, .free])
        #expect(ScreenMirror.Layout.free.isDual && !ScreenMirror.Layout.main.isDual && !ScreenMirror.Layout.small.isDual)
        #expect(ScreenMirror.dualLayout == .free)
    }

    @Test func oldSavedLayoutsBecomeFree() {
        for old in ["both", "stack", "bigRight", "bigLeft", "monitors"] {
            #expect(ScreenMirror.Layout.stored(old) == .free, "\(old)")
        }
        #expect(ScreenMirror.Layout.stored("main") == .main)
        #expect(ScreenMirror.Layout.stored("small") == .small)
        #expect(ScreenMirror.Layout.stored("qualcosa") == nil)
        #expect(ScreenMirror.Layout.stored(nil) == nil)
    }

    @Test func savedFreeFramesMustStayOnAScreen() {
        let screens = [CGRect(x: 0, y: 0, width: 1920, height: 1050), CGRect(x: -1512, y: 0, width: 1512, height: 950)]
        #expect(ScreenMirror.validFreeFrame(CGRect(x: 100, y: 100, width: 800, height: 450), screens: screens))
        #expect(ScreenMirror.validFreeFrame(CGRect(x: -1400, y: 200, width: 600, height: 520), screens: screens))   // monitor a sinistra
        #expect(!ScreenMirror.validFreeFrame(CGRect(x: 5000, y: 100, width: 800, height: 450), screens: screens))   // monitor staccato
        #expect(!ScreenMirror.validFreeFrame(CGRect(x: 1900, y: 100, width: 800, height: 450), screens: screens))   // appena un bordo
        #expect(!ScreenMirror.validFreeFrame(CGRect(x: 100, y: 100, width: 40, height: 40), screens: screens))      // troppo piccola
        #expect(!ScreenMirror.validFreeFrame(.zero, screens: screens))
    }

    @Test func freeLayoutHasWindowsWithoutTitleBar() throws {
        guard !NSScreen.screens.isEmpty else { return }
        let key = ScreenMirror.freeFramesKey
        let before = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        let a = CGRect(x: 120, y: 140, width: 640, height: 360), b = CGRect(x: 820, y: 160, width: 413, height: 360)
        UserDefaults.standard.set(["a": NSStringFromRect(a), "b": NSStringFromRect(b)], forKey: key)
        let jobs = try #require(ScreenMirror.jobs(.free, flipped: false, displays: Self.displays))
        #expect(jobs.count == 2)
        #expect(jobs.allSatisfy { !$0.place.contains("--fullscreen") && $0.place.contains("--window-borderless") })
        #expect(jobs.map(\.slot) == ["a", "b"])
        #expect(jobs[0].frame == a && jobs[1].frame == b)
        // ⌘S: gli schermi si scambiano i posti
        let flipped = try #require(ScreenMirror.jobs(.free, flipped: true, displays: Self.displays))
        #expect(flipped.map(\.slot) == ["b", "a"])
        #expect(flipped[0].frame == b && flipped[0].display == 0)
    }

    @Test func freeLayoutIgnoresAFrameOffScreen() throws {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let key = ScreenMirror.freeFramesKey
        let before = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(before, forKey: key) }
        UserDefaults.standard.set(["a": NSStringFromRect(CGRect(x: 90_000, y: 0, width: 640, height: 360))], forKey: key)
        let jobs = try #require(ScreenMirror.jobs(.free, flipped: false, displays: Self.displays))
        let f = try #require(jobs[0].frame)
        #expect(screen.visibleFrame.contains(f))
    }

    @Test func singleScreenLayoutsAreFullScreen() throws {
        for l in [ScreenMirror.Layout.main, .small] {
            let jobs = try #require(ScreenMirror.jobs(l, flipped: false, displays: Self.displays))
            #expect(jobs.count == 1 && jobs[0].place == ["--fullscreen"] && jobs[0].slot == nil)
        }
    }

    /// «Allinea come il Thor»: uno sopra l'altro, centrati e che si toccano; «Affianca»: stessa altezza del centro.
    @Test func alignArrangements() {
        let big = ScreenMirror.Display(id: 0, w: 1920, h: 1080), small = ScreenMirror.Display(id: 4, w: 1240, h: 1080)
        let area = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let (b, s) = ScreenMirror.tile(.stack, flipped: false, in: area, big: big, small: small)
        #expect(abs(b.minY - s.maxY) < 0.5 && abs(b.midX - s.midX) < 0.5 && area.contains(b) && area.contains(s))
        #expect(abs(b.width / b.height - 1920 / 1080) < 0.01)
        let (b2, s2) = ScreenMirror.tile(.side, flipped: false, in: area, big: big, small: small)
        #expect(abs(b2.maxX - s2.minX) < 0.5 && abs(b2.midY - s2.midY) < 0.5 && b2.minX < s2.minX)
    }

    @Test func topAndBottomScreenItemsOnlyWithFreeLayout() {
        let s = MirrorState.shared
        defer { s.clear(); s.openScreens = [] }
        s.openScreens = [.top, .bottom]
        for l in ScreenMirror.Layout.allCases {
            s.set(layout: l, key: nil, remembered: false)
            #expect(s.bringable == (l == .free ? [.top, .bottom] : []), "\(l)")
        }
    }

    /// Ogni variabile CARTUCCIA_* scritta da ScreenMirror è letta da ThorMenu, e viceversa (tranne quelle che
    /// scrivono altri file di Cartuccia, es. la mappa dei tasti).
    @Test func environmentNamesMatchThorMenu() throws {
        let swift = try String(contentsOf: Self.root.appendingPathComponent("Sources/Cartuccia/Consoles/ScreenMirror.swift"), encoding: .utf8)
        let objc = try String(contentsOf: Self.root.appendingPathComponent("Resources/thormenu/ThorMenu.m"), encoding: .utf8)
        func names(_ text: String) -> Set<String> {
            Set(text.matches(of: /"(CARTUCCIA_[A-Z_]+)"/).map { String($0.1) })
        }
        let written = names(swift), read = names(objc)
        #expect(written.subtracting(read).sorted() == [], "scritte da Cartuccia ma non lette dal menu")
        let others: Set<String> = ["CARTUCCIA_KEYMAP"]
        #expect(read.subtracting(written).subtracting(others).sorted() == [], "lette dal menu ma mai scritte")
        // il bordo in basso (Dock) non si intercetta più; niente fondo nero né «Due monitor»
        #expect(!objc.contains("CARTUCCIA_DUAL") && !swift.contains("CARTUCCIA_DUAL"))
        #expect(!objc.contains("CARTUCCIA_STAGE") && !objc.contains("CARTUCCIA_MONITORS"))
        #expect(!objc.contains("watchEdges"))
        // ⌘K consumato prima di SDL (altrimenti arriva anche al Thor)
        #expect(objc.contains("consumeShortcut(e)"))
    }

    /// Voci «… a schermo intero» solo per gli schermi aperti; menu «Tastiera» con le due voci; clic sul secondo
    /// schermo senza attivazione (niente micro-lampo); maniglia di «Libera» compatta al centro.
    @Test func screenMenusAndClickThrough() throws {
        let one = try #require(ScreenMirror.jobs(.main, flipped: false, displays: Self.displays))
        #expect(ScreenMirror.screensValue(one) == "top")
        let small = try #require(ScreenMirror.jobs(.small, flipped: false, displays: Self.displays))
        #expect(ScreenMirror.screensValue(small) == "bottom")
        let two = try #require(ScreenMirror.jobs(.free, flipped: false, displays: Self.displays))
        #expect(ScreenMirror.screensValue(two) == "top,bottom")
        let objc = try String(contentsOf: Self.root.appendingPathComponent("Resources/thormenu/ThorMenu.m"), encoding: .utf8)
        #expect(objc.contains("@\"keys:toggle\"") && objc.contains("CARTUCCIA_T_KEYEDIT") && !objc.contains("CTKeyMenu"))
        #expect(objc.contains("_setPreventsActivation:") && objc.contains("preventActivation();"))
        #expect(objc.contains("MIN(180, NSWidth(f) * 0.3)"))
        #expect(objc.contains("NSScreenNumber") && objc.contains("installFullScreen()"))
    }
}

/// Conchiglia del Thor: lettura del sensore e ripristino di `lid_behavior` (mai testo arbitrario nel comando).
@Suite("Gioca sul Mac: conchiglia")
struct ThorLidTests {
    @Test func lidStateIsRead() {
        #expect(ThorLid.parseLid("mLidState=LID_CLOSED\n") == true)
        #expect(ThorLid.parseLid("    mDockMode=EXTRA_DOCK_STATE_UNDOCKED mLidState=LID_OPEN") == false)
        #expect(ThorLid.parseLid("mLidState=LID_ABSENT") == nil)
        #expect(ThorLid.parseLid("") == nil)
    }

    @Test func originalValueIsRestoredSafely() {
        #expect(ThorLid.restoreCommand(original: "1\n") == "settings put global lid_behavior 1")
        #expect(ThorLid.restoreCommand(original: "0") == "settings put global lid_behavior 0")
        #expect(ThorLid.restoreCommand(original: "null") == "settings delete global lid_behavior")
        #expect(ThorLid.restoreCommand(original: "1; reboot") == nil)
        #expect(ThorLid.restoreCommand(original: "12345") == nil)
    }

    /// Valori salvati: «lid» delle versioni precedenti o «lid|stay» (anche `stay_on_while_plugged_in` torna com'era e
    /// `display.power.state` torna come la vuole Android).
    @Test func bothSettingsAreRestored() {
        let repair = ThorLid.powerStateRepair
        #expect(ThorLid.restoreCommands(saved: "1") == "settings put global lid_behavior 1")
        #expect(ThorLid.restoreCommands(saved: "1|0")
                == "settings put global lid_behavior 1; settings put global stay_on_while_plugged_in 0; " + repair)
        #expect(ThorLid.restoreCommands(saved: "null|null")
                == "settings delete global lid_behavior; settings delete global stay_on_while_plugged_in; " + repair)
        #expect(ThorLid.restoreCommands(saved: "1|0; reboot") == nil)
        #expect(ThorLid.restoreCommands(saved: "1|0|3") == nil)
    }

    /// Pannelli: la proprietà che sblocca lo spegnimento del secondo pannello (SurfaceFlinger di AYN) va a 0 solo per
    /// spegnerli; riaccendendo torna 1 con il Thor sveglio, 0 se dorme.
    @Test func panelPowerProperty() {
        #expect(ThorLid.panelsCommand(off: true) == "setprop display.power.state 0")
        let on = ThorLid.panelsCommand(off: false)
        #expect(on.contains("mWakefulness=Awake") && on.contains("setprop display.power.state 1")
                && on.contains("else setprop display.power.state 0"))
    }

    /// Eventi del sensore da `getevent -ql`.
    @Test func lidEventsAreRead() {
        #expect(ThorLid.parseLidEvent("EV_SW       SW_LID               00000001") == true)
        #expect(ThorLid.parseLidEvent("EV_SW       SW_LID               00000000") == false)
        #expect(ThorLid.parseLidEvent("EV_SYN      SYN_REPORT           00000000") == nil)
        #expect(ThorLid.parseLidEvent("") == nil)
    }

    @Test func temperaturesAreRead() {
        let t = ThorLid.parseTemps("  temperature: 452\ncputemp=78300\n")
        #expect(t.battery == 45.2 && t.cpu == 78.3)
        #expect(ThorLid.parseTemps("").battery == nil)
    }

    /// Mai una sessione senza stream; salvavita termico solo oltre un gioco pesante e per due letture di fila.
    @Test func watchdogStopsWithoutStreamOrWhenHot() {
        #expect(ThorLid.verdict(streamRunning: false, elapsed: 5, hotReadings: 0) == .keep)
        #expect(ThorLid.verdict(streamRunning: false, elapsed: 25, hotReadings: 0) == .noStream)
        #expect(ThorLid.verdict(streamRunning: true, elapsed: 600, hotReadings: 1) == .keep)
        #expect(ThorLid.verdict(streamRunning: true, elapsed: 600, hotReadings: 2) == .tooHot)
        #expect(!ThorLid.isHot(closed: true, battery: 42, cpu: 80))     // gioco pesante: niente falso allarme
        #expect(ThorLid.isHot(closed: true, battery: 46, cpu: 50))
        #expect(ThorLid.isHot(closed: true, battery: 35, cpu: 88))
        #expect(!ThorLid.isHot(closed: false, battery: 50, cpu: 95))    // conchiglia aperta: non è affar suo
        #expect(!ThorLid.isHot(closed: true, battery: nil, cpu: nil))
    }

    /// Opzione facoltativa: spenta se l'utente non l'ha mai scelta.
    @MainActor @Test func lidOptionIsOffByDefault() {
        let saved = UserDefaults.standard.object(forKey: ThorLid.key)
        UserDefaults.standard.removeObject(forKey: ThorLid.key)
        #expect(ThorLid.enabled == false)
        if let saved { UserDefaults.standard.set(saved, forKey: ThorLid.key) }
    }

    /// Il controllo resta sempre (serve per spegnere gli schermi del Thor): niente più `--no-control`.
    @Test func controlChannelIsAlwaysOpen() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let swift = try String(contentsOf: root.appendingPathComponent("Sources/Cartuccia/Consoles/ScreenMirror.swift"), encoding: .utf8)
        #expect(!swift.contains("\"--no-control\""))
        #expect(swift.contains("\"--stay-awake\""))
        #expect(swift.contains("ThorLid.active(serial) { args.append(\"--stay-awake\")"))
    }
}

/// Simboli della card «Avvia lo schermo»: dopo un po' di simulazione (anche col puntatore in mezzo) restano dentro la
/// card e non si sovrappongono.
@Suite("Gioca sul Mac: simboli dello sfondo")
@MainActor struct GlyphPhysicsTests {
    @Test func glyphsStayInsideAndApart() {
        let size = CGSize(width: 900, height: 420)
        let field = GlyphField()
        let n = FloatingPadGlyphs.count
        field.seed(n, in: size)
        let unit = min(size.width, size.height)
        let radii = (0..<n).map { unit * ($0 % 3 == 0 ? 0.05 : 0.04) }
        var t = 0.0
        for k in 0..<900 {
            field.pointer = k > 300 && k < 600 ? CGPoint(x: 300 + Double(k - 300), y: 210) : nil
            FloatingPadGlyphs.step(field, size: size, radii: radii, dt: 1.0 / 30, t: t)
            t += 1.0 / 30
        }
        let pos = field.pos
        for i in 0..<n {
            let p = pos[i]
            #expect(p.x >= radii[i] - 0.5 && p.x <= size.width - radii[i] + 0.5 && p.y >= radii[i] - 0.5 && p.y <= size.height - radii[i] + 0.5)
            for j in (i + 1)..<n {
                #expect(hypot(pos[j].x - p.x, pos[j].y - p.y) > (radii[i] + radii[j]) * 0.85, "\(i)-\(j)")
            }
        }
        #expect(n >= 16 && n <= 18)
    }
}
