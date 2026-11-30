import SwiftUI
import AppKit
import Carbon.HIToolbox
import ADBKit

/// «Gioca sul Mac»: lo schermo del Thor in una finestra del Mac con scrcpy (Apache 2.0, `brew install scrcpy`).
/// Si gioca con i controller del Thor; il mouse fa da touch (predefinito, `mirrorTouch`) o solo da guardare (`--no-control`).
/// Provato: schermo grande = display 0 (1920×1080), piccolo = 4 (1240×1080), decodifica hardware sul Mac.
/// Audio: il Thor rifiuta la copia su entrambi (`--audio-dup`: «registerAudioPolicy() returned -1»), quindi o sul Mac
/// (il Thor tace) o solo sul Thor — chiave `mirrorAudioOnMac`.
///
/// scrcpy gira da una COPIA dentro un pacchetto «Ayn Thor.app» (Caches/com.senzanomenero.cartuccia/schermo): nel menu in
/// alto e nel Dock si legge «Ayn Thor» con l'icona del Thor scelta, non «scrcpy». Sempre a schermo intero (⌘F = finestra,
/// scorciatoia di scrcpy), ⌘S con la finestra del Thor davanti = cambia schermo (grande ↔ piccolo, o scambia i posti con
/// due schermi). Disposizioni per i due schermi (`Layout`): sopra/sotto, affiancati, su due monitor; le affiancate stanno
/// su un fondo nero a tutto schermo (`stage`).
@MainActor enum ScreenMirror {
    enum Layout: String, CaseIterable, Identifiable {
        case main, small, stack, bigRight, bigLeft, monitors
        var id: String { rawValue }
        var title: String {
            switch self {
            case .main: return L("Schermo grande")
            case .small: return L("Schermo piccolo")
            case .stack: return L("Grande sopra, piccolo sotto")
            case .bigRight: return L("Piccolo a sinistra, grande a destra")
            case .bigLeft: return L("Grande a sinistra, piccolo a destra")
            case .monitors: return L("Uno per monitor")
            }
        }
        var short: String {
            switch self {
            case .main: return L("Grande")
            case .small: return L("Piccolo")
            case .stack: return L("Come il Thor")
            case .bigRight: return L("Grande a destra")
            case .bigLeft: return L("Grande a sinistra")
            case .monitors: return L("Due monitor")
            }
        }
        var isDual: Bool { self != .main && self != .small }
    }

    static let audioKey = "mirrorAudioOnMac"
    static let screenKey = "mirrorScreen"      // Layout.rawValue («both» delle prime prove = stack)
    static let sizeKey = "mirrorMaxSize"       // 0 = come il Thor, altrimenti lato lungo in pixel
    static let fpsKey = "mirrorMaxFps"         // 0 = come il Thor (60), 30

    static var layout: Layout {
        get {
            let v = UserDefaults.standard.string(forKey: screenKey)
            return v == "both" ? .stack : Layout(rawValue: v ?? "") ?? .main
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: screenKey) }
    }

    // Schermi scelti da soli per ogni gioco: dopo l'avvio si guarda su quali schermi del Thor l'emulatore
    // ha finestre (`dumpsys window`: mDisplayId 0 = grande, gli altri = piccolo). Solo il grande (PS2, Switch…) →
    // «Schermo grande»; anche il piccolo (DS, 3DS) → la disposizione per i due schermi (`dualKey`). Un cambio dalla
    // barra dei menu durante il gioco si ricorda per quell'emulatore e quella console (`perGameKey`).
    static let autoKey = "mirrorAuto"          // predefinito sì
    static let dualKey = "mirrorDual"          // Layout dei giochi a due schermi (predefinito «Come il Thor»)
    static let perGameKey = "mirrorPerEmulator" // [«pacchetto|console»: Layout.rawValue]

    /// Mouse come touch: clic = tocco sullo schermo cliccato (scrcpy senza `--no-control`). Predefinito sì.
    static let touchKey = "mirrorTouch"
    static var touch: Bool {
        get { UserDefaults.standard.object(forKey: touchKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: touchKey) }
    }

    static var auto: Bool { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }
    static var dualLayout: Layout {
        let l = Layout(rawValue: UserDefaults.standard.string(forKey: dualKey) ?? "") ?? .stack
        return l.isDual ? l : .stack
    }
    static var remembered: [String: String] {
        // le chiavi senza console («pacchetto|», da «Avvia schermo» senza gioco) non si usano più: doppioni dello stesso emulatore
        get { (UserDefaults.standard.dictionary(forKey: perGameKey) as? [String: String] ?? [:]).filter { !$0.key.hasSuffix("|") } }
        set { UserDefaults.standard.set(newValue, forKey: perGameKey) }
    }

    static var qualityArgs: [String] {
        let d = UserDefaults.standard
        var a: [String] = []
        if d.integer(forKey: sizeKey) > 0 { a.append("--max-size=\(d.integer(forKey: sizeKey))") }
        if d.integer(forKey: fpsKey) > 0 { a.append("--max-fps=\(d.integer(forKey: fpsKey))") }
        return a
    }
    static var audioOnMac: Bool {
        get { UserDefaults.standard.object(forKey: audioKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: audioKey) }
    }

    static var scrcpyPath: String? {
        ["/opt/homebrew/bin/scrcpy", "/usr/local/bin/scrcpy"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static var running: [Process] = []
    /// Ultima apertura (per ⌘S e per riaprire dopo il cambio).
    private static var current: (layout: Layout, serial: String, flipped: Bool, key: String?)?
    /// Cresce a ogni apertura/chiusura: le finestre in ritardo di un'apertura vecchia non partono.
    private static var generation = 0

    // MARK: pacchetto «Ayn Thor.app»

    nonisolated static var bundleURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.senzanomenero.cartuccia/schermo/Ayn Thor.app", isDirectory: true)
    }

    /// Copia di scrcpy dentro un pacchetto con nome e icona del Thor; rifatta se scrcpy cambia. nil = non riuscito
    /// (si usa scrcpy così com'è).
    nonisolated private static func prepareBundle(exe: String, icon: Data?) -> String? {
        let fm = FileManager.default
        let real = (try? fm.destinationOfSymbolicLink(atPath: exe)).map {
            ((exe as NSString).deletingLastPathComponent as NSString).appendingPathComponent($0)
        } ?? exe
        let attrs = try? fm.attributesOfItem(atPath: real)
        let stamp = "\(real)|\((attrs?[.size] as? Int) ?? 0)|\((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|2"
        let contents = bundleURL.appendingPathComponent("Contents")
        let bin = contents.appendingPathComponent("MacOS/Ayn Thor")
        let res = contents.appendingPathComponent("Resources")
        let stampFile = res.appendingPathComponent("stamp.txt")
        if (try? String(contentsOf: stampFile, encoding: .utf8)) != stamp || !fm.isExecutableFile(atPath: bin.path) {
            try? fm.removeItem(at: bundleURL)
            do {
                try fm.createDirectory(at: bin.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.createDirectory(at: res, withIntermediateDirectories: true)
                try fm.copyItem(atPath: real, toPath: bin.path)
                let plist: [String: Any] = [
                    "CFBundleName": L("Ayn Thor"), "CFBundleDisplayName": L("Ayn Thor"),
                    "CFBundleExecutable": L("Ayn Thor"), "CFBundleIdentifier": "com.senzanomenero.cartuccia.thorscreen",
                    "CFBundlePackageType": "APPL", "NSHighResolutionCapable": true,
                ]
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: contents.appendingPathComponent("Info.plist"))
                // icona «scollegato» di scrcpy (serve nella stessa cartella delle icone)
                let share = ((real as NSString).deletingLastPathComponent as NSString)
                    .appendingPathComponent("../share/icons/hicolor/256x256/apps/disconnected.png")
                try? fm.copyItem(atPath: share, toPath: res.appendingPathComponent("disconnected.png").path)
                let sign = Process()
                sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                sign.arguments = ["-f", "-s", "-", bundleURL.path]
                sign.standardOutput = FileHandle.nullDevice; sign.standardError = FileHandle.nullDevice
                try sign.run(); sign.waitUntilExit()
                try stamp.write(to: stampFile, atomically: true, encoding: .utf8)
            } catch {
                try? fm.removeItem(at: bundleURL)
                return nil
            }
        }
        // icona della finestra e del Dock = icona di Ayn Thor scelta (scrcpy la cerca come «scrcpy.png»)
        if let icon { try? icon.write(to: res.appendingPathComponent("scrcpy.png")) }
        return bin.path
    }

    private static func iconPNG() -> Data? {
        guard let img = ThorIconStore.shared.image, let tiff = img.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    /// scrcpy cerca adb nel PATH (e nella variabile ADB): gli passiamo quello che usa Cartuccia.
    private static func environment() -> [String: String] {
        var env = ADBServer.environment
        var dirs = ["/opt/homebrew/bin", "/usr/local/bin"]
        if let adb = ADBServer.locateBinary() {
            env["ADB"] = adb
            dirs.insert((adb as NSString).deletingLastPathComponent, at: 0)
        }
        env["PATH"] = (dirs + [env["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
        env["SCRCPY_ICON_DIR"] = bundleURL.appendingPathComponent("Contents/Resources").path
        return env
    }

    // MARK: menu «Schermo» nella barra in alto della finestra del Thor

    /// Il menu è un piccolo modulo nostro (Resources/thormenu/ThorMenu.m) caricato nella copia di scrcpy con
    /// DYLD_INSERT_LIBRARIES (la copia è firmata da Cartuccia senza «runtime protetto»: macOS lo permette).
    /// scrcpy resta com'è; se il modulo non si carica, lo schermo funziona lo stesso senza menu.
    nonisolated static var menuLibrary: String? {
        let dest = bundleURL.deletingLastPathComponent().appendingPathComponent("ThorMenu.dylib")
        let fm = FileManager.default
        if let src = Bundle.main.url(forResource: "ThorMenu", withExtension: "dylib") {
            let a = try? fm.attributesOfItem(atPath: src.path), b = try? fm.attributesOfItem(atPath: dest.path)
            if (a?[.size] as? Int) != (b?[.size] as? Int) || (a?[.modificationDate] as? Date) != (b?[.modificationDate] as? Date) {
                try? fm.removeItem(at: dest)
                try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.copyItem(at: src, to: dest)
            }
            return fm.fileExists(atPath: dest.path) ? dest.path : nil
        }
        return nil
    }

    private static var menuLibraryPath: String?

    /// Stato passato al menu (a ogni cambio lo schermo si riapre, quindi bastano le variabili d'ambiente).
    private static func menuEnvironment() -> [String: String] {
        guard let lib = menuLibraryPath, let c = current else { return [:] }
        let layouts = Layout.allCases.filter { $0 != .monitors || NSScreen.screens.count > 1 }
            .map { "\($0.rawValue)=\($0.title)" }.joined(separator: "|")
        return ["DYLD_INSERT_LIBRARIES": lib, "CARTUCCIA_LAYOUTS": layouts, "CARTUCCIA_LAYOUT": c.layout.rawValue,
                "CARTUCCIA_AUTO": c.key == nil ? "0" : "1",
                "CARTUCCIA_REMEMBERED": c.key.map { remembered[$0] != nil } == true ? "1" : "0",
                "CARTUCCIA_TOUCH": touch ? "1" : "0",
                "CARTUCCIA_T_MENU": L("Schermo"), "CARTUCCIA_T_SWAP": L("Cambia schermo"),
                "CARTUCCIA_T_AUTO": L("Scelta automatica per questo gioco"),
                "CARTUCCIA_T_AUTOHELP": L("Cartuccia sceglie gli schermi guardando quelli usati dall'emulatore"),
                "CARTUCCIA_T_TOUCH": L("Mouse come touch")]
    }

    /// Scelta dal menu «Schermo».
    private static func menuAction(_ action: String) {
        guard let c = current else { return }
        if action == "swap" { swap(); return }
        if action == "touch" { touch.toggle(); open(c.layout, serial: c.serial, flipped: c.flipped, key: c.key); return }
        if action == "auto", let key = c.key {
            forget(key)
            let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            openForGame(serial: c.serial, package: parts[0], system: parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil)
            return
        }
        if action.hasPrefix("layout:"), let l = Layout(rawValue: String(action.dropFirst(7))) { switchTo(l, serial: c.serial) }
    }

    // MARK: apertura

    /// «Avvia schermo» senza un gioco: con la scelta automatica si guarda l'app davanti sul Thor.
    static func openDefault(serial: String) {
        guard auto else { open(layout, serial: serial); return }
        Task.detached {
            let out = shell(serial, "dumpsys activity activities | grep -E 'topResumedActivity' | head -1; true")
            let pkg = out.firstMatch(of: /u0 ([A-Za-z0-9_.]+)\//).map { String($0.1) }
            await MainActor.run {
                if let pkg { openForGame(serial: serial, package: pkg, system: nil) } else { open(dualLayout, serial: serial) }
            }
        }
    }

    /// Dopo l'avvio di un gioco: disposizione ricordata per emulatore+console, altrimenti scelta dagli schermi usati.
    static func openForGame(serial: String, package: String, system: String?) {
        // senza console nota (schermo aperto senza un gioco) la scelta non si ricorda: valeva per tutti i giochi di
        // quell'emulatore e compariva come seconda voce accanto a quella della console
        let key: String? = system.flatMap { $0.isEmpty ? nil : package + "|" + $0 }
        if let key, let raw = remembered[key], let l = Layout(rawValue: raw) { open(l, serial: serial, key: key); return }
        guard auto else { open(layout, serial: serial, key: key); return }
        // Cocoon (la Home) occupa sempre tutti e due gli schermi
        if package == "rip.moth.cocoonshell" { open(dualLayout, serial: serial, key: nil); return }
        Task.detached {
            // la seconda finestra può arrivare un attimo dopo la prima
            var dual = false
            for n in 0..<3 {
                if usesSmallScreen(serial, package) { dual = true; break }
                if n < 2 { try? await Task.sleep(for: .milliseconds(500)) }
            }
            let first = dual
            await MainActor.run { open(first ? dualLayout : .main, serial: serial, key: key) }
            guard !first else { return }
            // alcuni emulatori aprono lo schermo piccolo solo a gioco caricato: si guarda ancora per 12 s
            for _ in 0..<12 {
                try? await Task.sleep(for: .seconds(1))
                let still = await MainActor.run { current?.key == key && current?.layout == .main && isRunning }
                guard still else { return }
                if usesSmallScreen(serial, package) {
                    await MainActor.run { if current?.key == key { open(dualLayout, serial: serial, key: key) } }
                    return
                }
            }
        }
    }

    /// Cambio dalla barra dei menu (o dal menu Vai) mentre lo schermo è aperto: si ricorda per quel gioco/emulatore.
    static func switchTo(_ l: Layout, serial: String) {
        if let c = current, isRunning {
            if let key = c.key { remembered[key] = l.rawValue }
            open(l, serial: c.serial, key: c.key)
        } else {
            open(l, serial: serial)
        }
    }

    /// Torna alla scelta automatica per l'emulatore+console dello schermo aperto (o per una chiave data).
    static func forget(_ key: String) {
        remembered[key] = nil
        if MirrorState.shared.key == key { MirrorState.shared.remembered = false }
    }

    /// L'emulatore ha una finestra su uno schermo diverso dal grande (0)?
    nonisolated static func usesSmallScreen(_ serial: String, _ package: String) -> Bool {
        let out = shell(serial, "dumpsys window windows | grep -oE 'mDisplayId=[0-9]+|package=[^ ]+' | paste - - "
                        + "| grep -F \(AndroidShell.quote("package=" + package)) | sort -u; true")
        return out.split(separator: "\n").contains { l in
            l.hasSuffix("package=" + package) && !l.hasPrefix("mDisplayId=0\t") && l.hasPrefix("mDisplayId=")
        }
    }

    nonisolated static func shell(_ serial: String, _ cmd: String) -> String {
        (try? ADBClient(serial: serial).shell(cmd, timeout: 20).stdout) ?? ""
    }

    static func open(_ layout: Layout, serial: String, flipped: Bool = false, key: String? = nil) {
        guard let exe = scrcpyPath else { askInstall(); return }
        stopAll(keepStage: true)
        current = (layout, serial, flipped, key)
        MirrorState.shared.set(layout: layout, key: key, remembered: key.map { remembered[$0] != nil } ?? false)
        let gen = generation
        let icon = iconPNG()
        let env = environment()
        Task.detached {
            let bin = prepareBundle(exe: exe, icon: icon) ?? exe
            let lib = bin == exe ? nil : menuLibrary
            let displays = listDisplays(exe: bin, serial: serial, env: env)
            await MainActor.run {
                guard gen == generation else { return }
                menuLibraryPath = lib
                launch(layout, flipped: flipped, exe: bin, serial: serial, displays: displays)
            }
        }
    }

    struct Display { var id: Int; var w: Int; var h: Int; var area: Int { w * h } }

    nonisolated private static func listDisplays(exe: String, serial: String, env: [String: String]) -> [Display] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = ["-s", serial, "--list-displays"]
        p.environment = env
        let out = Pipe()
        p.standardOutput = out; p.standardError = out
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        let re = /--display-id=(\d+)\s+\((\d+)x(\d+)\)/
        return text.matches(of: re).compactMap { m in
            guard let id = Int(m.1), let w = Int(m.2), let h = Int(m.3) else { return nil }
            return Display(id: id, w: w, h: h)
        }
    }

    private static var observers: [Any] = []

    /// Una finestra da aprire. `small` = schermo piccolo: se è fermo va «svegliato» (il titolo è tradotto, non vale).
    struct Job { var display: Int; var title: String; var audio: Bool; var place: [String]; var small = false
        var nudge: Bool { small } }

    private static func launch(_ layout: Layout, flipped: Bool, exe: String, serial: String, displays: [Display]) {
        installObservers()
        closeStage()
        guard let jobs = jobs(layout, flipped: flipped, displays: displays) else { return }
        start(jobs, exe: exe, serial: serial)
    }

    /// Le finestre della disposizione. nil = non si può (un solo schermo): l'avviso è già comparso.
    static func jobs(_ layout: Layout, flipped: Bool, displays: [Display]) -> [Job]? {
        let sorted = displays.sorted { $0.area > $1.area }
        let big = sorted.first ?? Display(id: 0, w: 1920, h: 1080)
        let small = sorted.dropFirst().first
        let bigTitle = L("Ayn Thor — schermo grande"), smallTitle = L("Ayn Thor — schermo piccolo")
        var jobs: [Job] = []
        if layout == .main || layout == .small {
            // ⌘S su uno schermo solo = l'altro schermo
            let wantSmall = (layout == .small) != flipped
            if wantSmall {
                guard let small else { showAlert(L("Il Thor ha un solo schermo collegato."), ""); return nil }
                jobs = [Job(display: small.id, title: smallTitle, audio: true, place: ["--fullscreen"], small: true)]
            } else {
                jobs = [Job(display: big.id, title: bigTitle, audio: true, place: ["--fullscreen"])]
            }
        } else {
            guard let small else {
                jobs = [Job(display: big.id, title: bigTitle, audio: true, place: ["--fullscreen"])]
                return jobs
            }
            let screen = NSScreen.main ?? NSScreen.screens[0]
            if layout == .monitors, NSScreen.screens.count > 1 {
                // uno schermo per monitor, ognuno a schermo intero sul suo
                var screens = [screen] + NSScreen.screens.filter { $0 != screen }
                if flipped { screens.swapAt(0, 1) }
                jobs = [Job(display: big.id, title: bigTitle, audio: true, place: window(in: screens[0].visibleFrame, size: nil) + ["--fullscreen"]),
                        Job(display: small.id, title: smallTitle, audio: false, place: window(in: screens[1].visibleFrame, size: nil) + ["--fullscreen"], small: true)]
            } else {
                // sotto la barra dei menu (resta visibile: le finestre messe lì sotto venivano spostate in basso)
                var area = screen.frame
                area.size.height -= screen.frame.maxY - screen.visibleFrame.maxY
                let (b, s) = tile(layout == .monitors ? .stack : layout, flipped: flipped, in: area, big: big, small: small)
                let extra = ["--window-borderless", "--always-on-top"]
                jobs = [Job(display: big.id, title: bigTitle, audio: true, place: window(in: b, size: b.size) + extra),
                        Job(display: small.id, title: smallTitle, audio: false, place: window(in: s, size: s.size) + extra, small: true)]
                showStage(on: screen)
            }
        }
        return jobs
    }

    /// Posti dei due schermi nella disposizione, grandi quanto possibile mantenendo le proporzioni del Thor.
    static func tile(_ layout: Layout, flipped: Bool, in f: CGRect, big: Display, small: Display) -> (CGRect, CGRect) {
        let bw = CGFloat(big.w), bh = CGFloat(big.h), sw = CGFloat(small.w), sh = CGFloat(small.h)
        if layout == .stack {
            let k = min(f.width / max(bw, sw), f.height / (bh + sh))
            let top = flipped ? CGSize(width: sw * k, height: sh * k) : CGSize(width: bw * k, height: bh * k)
            let bot = flipped ? CGSize(width: bw * k, height: bh * k) : CGSize(width: sw * k, height: sh * k)
            let y0 = f.midY + (top.height + bot.height) / 2          // bordo alto (coordinate di AppKit)
            let topR = CGRect(x: f.midX - top.width / 2, y: y0 - top.height, width: top.width, height: top.height)
            let botR = CGRect(x: f.midX - bot.width / 2, y: topR.minY - bot.height, width: bot.width, height: bot.height)
            return flipped ? (botR, topR) : (topR, botR)
        }
        let bigOnRight = (layout == .bigRight) != flipped
        let k = min(f.width / (bw + sw), f.height / max(bh, sh))
        let B = CGSize(width: bw * k, height: bh * k), S = CGSize(width: sw * k, height: sh * k)
        let x0 = f.midX - (B.width + S.width) / 2
        let left = bigOnRight ? S : B, right = bigOnRight ? B : S
        let lR = CGRect(x: x0, y: f.midY - left.height / 2, width: left.width, height: left.height)
        let rR = CGRect(x: lR.maxX, y: f.midY - right.height / 2, width: right.width, height: right.height)
        return bigOnRight ? (rR, lR) : (lR, rR)
    }

    /// Opzioni di posizione di scrcpy (coordinate di SDL: dall'angolo in alto a sinistra dello schermo principale).
    private static func window(in r: CGRect, size: CGSize?) -> [String] {
        let primary = NSScreen.screens.first?.frame.height ?? r.maxY
        var a = ["--window-x=\(Int(r.minX.rounded()))", "--window-y=\(Int((primary - r.maxY).rounded()))"]
        if let size { a += ["--window-width=\(Int(size.width.rounded()))", "--window-height=\(Int(size.height.rounded()))"] }
        else { a += ["--window-width=\(Int(r.width * 0.6))", "--window-height=\(Int(r.height * 0.6))"] }
        return a
    }

    // due finestre insieme: avviate a 2,5 s di distanza e su porte diverse (partendo insieme le connessioni si
    // incrociavano: «Could not listen on port 27183», «Unknown codec id»)
    private static func start(_ jobs: [Job], exe: String, serial: String) {
        let gen = generation
        for (n, j) in jobs.enumerated() {
            if n == 0 { start(j, n: n, exe: exe, serial: serial) }
            else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5 * Double(n)) {
                    if gen == generation { start(j, n: n, exe: exe, serial: serial) }
                }
            }
        }
    }

    private static func start(_ j: Job, n: Int, exe: String, serial: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        var args = ["-s", serial, "--display-id=\(j.display)", "--window-title=\(j.title)",
                    "--port=\(27183 + n * 20):\(27199 + n * 20)"]
        if !touch { args.append("--no-control") }
        if !(j.audio && audioOnMac) { args.append("--no-audio") }
        args += qualityArgs + j.place
        p.arguments = args
        p.environment = environment().merging(menuEnvironment()) { $1 }
        p.standardOutput = FileHandle.nullDevice
        // il registro si legge mentre scorre (con una sessione lunga il tubo pieno bloccherebbe scrcpy)
        let err = Pipe()
        p.standardError = err
        let sawError = ErrorFlag(), sawFrame = ErrorFlag()
        err.fileHandleForReading.readabilityHandler = { h in
            let t = String(decoding: h.availableData, as: UTF8.self)
            if t.contains("ERROR") { sawError.set() }
            if t.contains("Texture:") { sawFrame.set() }
        }
        p.terminationHandler = { proc in
            err.fileHandleForReading.readabilityHandler = nil
            let failed = sawError.value
            Task { @MainActor in
                // chiusa da Cartuccia (cambio schermo, uscita): già tolta dall'elenco
                guard running.contains(where: { $0 === proc }) else { return }
                running.removeAll { $0 === proc }
                // chiusa una finestra (⌘Q) = si chiude anche l'altra
                if running.isEmpty { closeStage(); unregisterHotKey(); MirrorState.shared.clear() } else { stopAll() }
                if proc.terminationStatus != 0, failed {
                    showAlert(L("Lo schermo del Thor non si è aperto."),
                              L("Controlla che il Thor sia collegato e sbloccato, poi riprova."))
                }
            }
        }
        do {
            try p.run(); running.append(p)
            // Lo schermo piccolo di Cocoon è fermo: senza un cambiamento il Thor non manda nemmeno il primo
            // fotogramma e la finestra non compare. Se dopo 2,5 s non c'è, si accende e spegne per un attimo la
            // «posizione del puntatore» (impostazione di sviluppo, rimessa com'era) che fa ridisegnare gli schermi.
            if j.nudge {
                for delay in [2.5, 5.5] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                        guard p.isRunning, !sawFrame.value else { return }
                        nudge(serial: serial)
                    }
                }
            }
            // la finestra nasce dietro a Cartuccia: portarla davanti appena compare
            let pid = p.processIdentifier
            for delay in [1.0, 2.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    NSRunningApplication(processIdentifier: pid)?.activate()
                }
            }
        } catch { showAlert(L("Lo schermo del Thor non si è aperto."), error.localizedDescription) }
    }

    nonisolated private static func nudge(serial: String) {
        // dai socket di ADBKit: il binario adb potrebbe riavviare il server (e con lui un trasferimento in corso)
        Task.detached {
            _ = try? ADBClient(serial: serial).shell("v=$(settings get system pointer_location); settings put system pointer_location 1; "
                + "sleep 0.15; if [ \"$v\" = null ]; then settings delete system pointer_location; "
                + "else settings put system pointer_location \"$v\"; fi", timeout: 10)
        }
    }

    /// Chiude le finestre aperte da Cartuccia (anche all'uscita).
    static func stopAll(keepStage: Bool = false) {
        generation += 1
        let old = running
        running.removeAll()
        for p in old where p.isRunning { p.terminate() }
        if !keepStage { closeStage(); unregisterHotKey(); MirrorState.shared.clear() }
    }

    /// All'uscita: si aspetta che scrcpy si stacchi da adb (altrimenti sembrerebbe un altro programma che lo usa).
    static func closeForQuit() {
        let old = running
        stopAll()
        for _ in 0..<15 where old.contains(where: \.isRunning) { Thread.sleep(forTimeInterval: 0.1) }
    }

    static var isRunning: Bool { running.contains { $0.isRunning } }

    /// ⌘S: l'altro schermo (o i due schermi che si scambiano il posto).
    static func swap() {
        guard let c = current, isRunning else { return }
        open(c.layout, serial: c.serial, flipped: !c.flipped, key: c.key)
    }

    // MARK: fondo nero per i due schermi affiancati

    private static var stage: NSWindow?

    private static func showStage(on screen: NSScreen) {
        closeStage()
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.backgroundColor = .black
        w.isReleasedWhenClosed = false
        w.level = .normal
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        w.title = L("Ayn Thor")
        w.setFrame(screen.frame, display: true)
        w.orderFrontRegardless()
        stage = w
    }

    private static func closeStage() { stage?.close(); stage = nil }

    // MARK: ⌘S solo con la finestra del Thor davanti

    private static var hotKey: EventHotKeyRef?
    private static var handlerInstalled = false

    private static func installObservers() {
        guard observers.isEmpty else { return }
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.senzanomenero.cartuccia.mirror"), object: nil, queue: .main) { note in
            let action = note.userInfo?["action"] as? String
            let pid = (note.userInfo?["pid"] as? NSNumber)?.int32Value
            MainActor.assumeIsolated {
                // solo dalle finestre aperte da Cartuccia
                guard let action, let pid, running.contains(where: { $0.processIdentifier == pid }) else { return }
                menuAction(action)
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                                                object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { stopAll() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                if let pid, running.contains(where: { $0.processIdentifier == pid }) { registerHotKey() }
                else { unregisterHotKey() }
            }
        })
    }

    private static func registerHotKey() {
        guard hotKey == nil else { return }
        if !handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { ScreenMirror.swap() } }
                return noErr
            }, 1, &spec, nil, nil)
            handlerInstalled = true
        }
        let id = EventHotKeyID(signature: OSType(0x43415254), id: 1)   // «CART»
        RegisterEventHotKey(UInt32(kVK_ANSI_S), UInt32(cmdKey), id, GetApplicationEventTarget(), 0, &hotKey)
    }

    private static func unregisterHotKey() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }

    // MARK: avvisi

    private static func askInstall() {
        let a = NSAlert()
        a.messageText = L("Per vedere il Thor sul Mac serve scrcpy")
        a.informativeText = L("È gratuito e facoltativo. Cartuccia ti mostra il comando e lo installa solo se confermi.")
        a.addButton(withTitle: L("Installa…"))
        a.addButton(withTitle: L("Chiudi"))
        if a.runModal() == .alertFirstButtonReturn { ToolInstaller.shared.open(.scrcpy) }
    }

    private static func showAlert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal()
    }
}

/// Voci «Gioca sul Mac» (menu Vai e tasto destro su Ayn Thor nella barra laterale).
struct ScreenMirrorMenu: View {
    @ObservedObject var model: ExplorerModel
    @AppStorage(ScreenMirror.audioKey) private var audioOnMac = true

    var body: some View {
        Button("Avvia schermo") { guard let s = model.serial else { return }; ScreenMirror.openDefault(serial: s) }
            .keyboardShortcut("g", modifiers: [.command, .option])
        Divider()
        ForEach(ScreenMirror.Layout.allCases) { l in
            if l != .monitors || NSScreen.screens.count > 1 {
                Button(l.title) { guard let s = model.serial else { return }; ScreenMirror.switchTo(l, serial: s) }
            }
        }
        Divider()
        Toggle("Audio sul Mac (il Thor tace)", isOn: $audioOnMac)
    }
}

/// Stato dello schermo aperto, per la barra dei menu.
@MainActor final class MirrorState: ObservableObject {
    static let shared = MirrorState()
    @Published private(set) var layout: ScreenMirror.Layout?
    @Published private(set) var key: String?
    /// La disposizione viene da una scelta ricordata (non da quella automatica).
    @Published var remembered = false

    func set(layout: ScreenMirror.Layout, key: String?, remembered: Bool) {
        self.layout = layout; self.key = key; self.remembered = remembered
    }
    func clear() { layout = nil; key = nil; remembered = false }

    /// «PokeDaisy · gba» per la chiave «pacchetto|console».
    static func describe(_ key: String) -> String {
        let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        let name = GameLauncher.name(of: parts[0]) ?? AppsModel.displayName(parts[0])
        return parts.count > 1 && !parts[1].isEmpty ? "\(name) · \(parts[1])" : name
    }
}

/// Segnala dal thread del registro di scrcpy che è comparso un errore.
private final class ErrorFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.lock(); flag = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
