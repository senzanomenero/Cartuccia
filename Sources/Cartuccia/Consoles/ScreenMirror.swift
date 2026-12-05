import SwiftUI
import AppKit
import Carbon.HIToolbox
import ADBKit
import CartucciaCore

/// «Gioca sul Mac»: lo schermo del Thor in una finestra del Mac con scrcpy (Apache 2.0, incluso nell'app).
/// Si gioca con i controller del Thor; il mouse fa da touch (predefinito, `mirrorTouch`) o solo da guardare (mouse e
/// tastiera disattivati: il canale di controllo resta per la conchiglia, `ThorLid`).
/// Provato: schermo grande = display 0 (1920×1080), piccolo = 4 (1240×1080), decodifica hardware sul Mac.
/// Audio: il Thor rifiuta la copia su entrambi (`--audio-dup`: «registerAudioPolicy() returned -1»), quindi o sul Mac
/// (il Thor tace) o solo sul Thor — chiave `mirrorAudioOnMac`.
///
/// scrcpy gira da una COPIA dentro un pacchetto «Ayn Thor.app» (Caches/com.senzanomenero.cartuccia/schermo): nel menu in
/// alto e nel Dock si legge «Ayn Thor» con l'icona del Thor scelta, non «scrcpy». Sempre a schermo intero (⌘F = finestra,
/// scorciatoia di scrcpy), ⌘S con la finestra del Thor davanti = cambia schermo (grande ↔ piccolo, o scambia i posti con
/// due schermi). Tre disposizioni (`Layout`): Grande e Piccolo a schermo intero, Libera = i due schermi in due finestre
/// senza barra del titolo, da spostare dove si vuole (⌥ + trascinamento, maniglia in alto, comandi «Allinea…»).
@MainActor enum ScreenMirror {
    enum Layout: String, CaseIterable, Identifiable {
        case main, small, free
        var id: String { rawValue }
        var title: String {
            switch self {
            case .main: return L("Schermo grande")
            case .small: return L("Schermo piccolo")
            case .free: return L("Libera: finestre da spostare dove vuoi")
            }
        }
        var short: String {
            switch self {
            case .main: return L("Grande")
            case .small: return L("Piccolo")
            case .free: return L("Libera")
            }
        }
        var isDual: Bool { self == .free }

        /// Valore salvato (anche delle versioni precedenti): le vecchie disposizioni a due schermi («Come il Thor»,
        /// affiancate, «Due monitor», «both» delle prime prove) diventano «Libera».
        static func stored(_ raw: String?) -> Layout? {
            guard let raw else { return nil }
            if let l = Layout(rawValue: raw) { return l }
            return ["both", "stack", "bigRight", "bigLeft", "monitors"].contains(raw) ? .free : nil
        }
    }

    /// Comandi «Allinea…» della disposizione Libera.
    enum Arrangement: String { case stack, side }

    static let audioKey = "mirrorAudioOnMac"
    static let screenKey = "mirrorScreen"      // Layout.rawValue (vecchi valori: `Layout.stored`)
    static let sizeKey = "mirrorMaxSize"       // 0 = come il Thor, altrimenti lato lungo in pixel
    static let fpsKey = "mirrorMaxFps"         // 0 = come il Thor (60), 30

    static var layout: Layout {
        get {
            Layout.stored(UserDefaults.standard.string(forKey: screenKey)) ?? .main
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: screenKey) }
    }

    // Schermi scelti da soli per ogni gioco: dopo l'avvio si guarda su quali schermi del Thor l'emulatore
    // ha finestre (`dumpsys window`: mDisplayId 0 = grande, gli altri = piccolo). Solo il grande (PS2, Switch…) →
    // «Schermo grande»; anche il piccolo (DS, 3DS) → «Libera» (i due schermi). Un cambio dalla
    // barra dei menu durante il gioco si ricorda per quell'emulatore e quella console (`perGameKey`).
    static let autoKey = "mirrorAuto"          // predefinito sì
    static let perGameKey = "mirrorPerEmulator" // [«pacchetto|console»: Layout.rawValue]

    /// Mouse come touch: clic = tocco sullo schermo cliccato (senza: `--mouse=disabled`). Predefinito sì.
    static let touchKey = "mirrorTouch"
    static var touch: Bool {
        get { UserDefaults.standard.object(forKey: touchKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: touchKey) }
    }

    /// Controller collegato al Mac passato al Thor come controller fisico (scrcpy `--gamepad=uhid`). Predefinito no.
    static let gamepadKey = "mirrorGamepad"
    static var gamepad: Bool { UserDefaults.standard.bool(forKey: gamepadKey) }

    static var auto: Bool { UserDefaults.standard.object(forKey: autoKey) as? Bool ?? true }
    /// Giochi a due schermi: c'è una sola disposizione con tutti e due.
    static var dualLayout: Layout { .free }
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

    /// Quello incluso nell'app (Contents/Resources/scrcpy, con scrcpy-server) vince sempre; Homebrew solo se manca.
    static var scrcpyPath: String? { ScrcpyLocator.current?.executable }

    private static var running: [Process] = []
    /// Ultima apertura (per ⌘S e per riaprire dopo il cambio).
    private static var current: (layout: Layout, serial: String, flipped: Bool, key: String?)?
    /// Cresce a ogni apertura/chiusura: le finestre in ritardo di un'apertura vecchia non partono.
    private static var generation = 0

    // MARK: pacchetto «Ayn Thor.app»

    nonisolated static var bundleURL: URL {
        BackupFolders.cache.appendingPathComponent("schermo/Ayn Thor.app", isDirectory: true)
    }

    /// Copia di scrcpy dentro un pacchetto con nome e icona del Thor; rifatta se scrcpy cambia. nil = non riuscito
    /// (si usa scrcpy così com'è).
    nonisolated private static func prepareBundle(exe: String, icon: Data?) -> String? {
        let fm = FileManager.default
        let real = (try? fm.destinationOfSymbolicLink(atPath: exe)).map {
            ((exe as NSString).deletingLastPathComponent as NSString).appendingPathComponent($0)
        } ?? exe
        let attrs = try? fm.attributesOfItem(atPath: real)
        let region = AppLanguage.active.rawValue
        let stamp = "\(real)|\((attrs?[.size] as? Int) ?? 0)|\((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)|7|\(region)"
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
                    "CFBundleName": L("AYN Thor"), "CFBundleDisplayName": L("AYN Thor"),
                    "CFBundleExecutable": "Ayn Thor", "CFBundleIdentifier": "com.senzanomenero.cartuccia.thorscreen",
                    "CFBundlePackageType": "APPL", "NSHighResolutionCapable": true,
                    // lingua di Cartuccia anche per le voci che aggiunge macOS (es. «Porta tutto in primo piano»)
                    "CFBundleDevelopmentRegion": region,
                    // app normale: icona «Ayn Thor» nel Dock e barra dei menu propria (menu «Schermo»); il secondo
                    // schermo diventa «accessory» da sé (CARTUCCIA_HIDE_DOCK), così nel Dock c'è UNA sola icona
                ]
                let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try data.write(to: contents.appendingPathComponent("Info.plist"))
                // icona «scollegato» di scrcpy (serve nella stessa cartella delle icone)
                // (accanto all'eseguibile nella versione inclusa nell'app, in share/ con Homebrew)
                let dir = (real as NSString).deletingLastPathComponent as NSString
                let share = [dir.appendingPathComponent("disconnected.png"),
                             dir.appendingPathComponent("../share/icons/hicolor/256x256/apps/disconnected.png")]
                    .first { fm.fileExists(atPath: $0) }
                if let share { try? fm.copyItem(atPath: share, toPath: res.appendingPathComponent("disconnected.png").path) }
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
        // scrcpy incluso nell'app: il server sta accanto (la copia «Ayn Thor.app» non lo vedrebbe da sola)
        if let server = ScrcpyLocator.current?.server { env["SCRCPY_SERVER_PATH"] = server }
        // schermo intero negli Spazi di macOS, dove la barra dei menu compare portando il puntatore in alto
        env["SDL_VIDEO_MAC_FULLSCREEN_SPACES"] = "1"
        // a schermo intero barra dei menu e Dock restano richiamabili (mai «nascosti» del tutto)
        env["SDL_VIDEO_MAC_FULLSCREEN_MENU_VISIBILITY"] = "1"
        // il secondo schermo cede subito l'attivazione al primo: un clic su una finestra non attiva deve arrivare
        // lo stesso al Thor come tocco
        env["SDL_MOUSE_FOCUS_CLICKTHROUGH"] = "1"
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
        let layouts = Layout.allCases
            .map { "\($0.rawValue)=\($0.title)" }.joined(separator: "|")
        return ["DYLD_INSERT_LIBRARIES": lib, "CARTUCCIA_LAYOUTS": layouts, "CARTUCCIA_LAYOUT": c.layout.rawValue,
                "CARTUCCIA_AUTO": c.key == nil ? "0" : "1",
                "CARTUCCIA_REMEMBERED": c.key.map { remembered[$0] != nil } == true ? "1" : "0",
                "CARTUCCIA_TOUCH": touch ? "1" : "0",
                "CARTUCCIA_T_MENU": L("Schermo"), "CARTUCCIA_T_SWAP": L("Cambia schermo"),
                "CARTUCCIA_T_AUTO": L("Scelta automatica per questo gioco"),
                "CARTUCCIA_T_AUTOHELP": L("Cartuccia sceglie gli schermi guardando quelli usati dall'emulatore"),
                "CARTUCCIA_T_TOUCH": L("Mouse come touch"),
                "CARTUCCIA_T_KEYMENU": L("Tastiera"), "CARTUCCIA_T_KEYEDIT": L("Modifica controlli…"),
                "CARTUCCIA_T_KEYSON": L("Attiva tastiera"), "CARTUCCIA_T_KEYSOFF": L("Disattiva tastiera"),
                "CARTUCCIA_KEYS": KeyControlsModel.shared.store.enabled ? "1" : "0",
                "CARTUCCIA_T_FSBIG": L("Schermo grande a schermo intero"),
                "CARTUCCIA_T_FSSMALL": L("Schermo piccolo a schermo intero"),
                "CARTUCCIA_T_MONITOR": L("Schermo"), "CARTUCCIA_T_FSEXIT": L("Esci dallo schermo intero"),
                "CARTUCCIA_T_TOP": L("Schermo superiore"), "CARTUCCIA_T_BOTTOM": L("Schermo inferiore"),
                "CARTUCCIA_T_ALIGNSTACK": L("Allinea come il Thor"), "CARTUCCIA_T_ALIGNSIDE": L("Affianca orizzontalmente"),
                "CARTUCCIA_T_W_WINDOW": L("Finestra"), "CARTUCCIA_T_W_ABOUT": L("Informazioni su \(L("AYN Thor"))"),
                "CARTUCCIA_T_W_HIDE": L("Nascondi \(L("AYN Thor"))"), "CARTUCCIA_T_W_HIDEOTHERS": L("Nascondi altre"),
                "CARTUCCIA_T_W_SHOWALL": L("Mostra tutte"), "CARTUCCIA_T_W_QUIT": L("Esci da \(L("AYN Thor"))"),
                "CARTUCCIA_T_W_CLOSE": L("Chiudi"), "CARTUCCIA_T_W_MINIMIZE": L("Contrai"),
                "CARTUCCIA_T_W_ZOOM": L("Ridimensiona"), "CARTUCCIA_T_W_FULLSCREEN": L("Attiva/disattiva tutto schermo"),
                "CARTUCCIA_T_W_FRONT": L("Porta tutto in primo piano"),
                "CARTUCCIA_OWNER": String(getpid())]
            .merging(KeyControlsModel.shared.environment) { $1 }
    }

    /// Scelta dal menu «Schermo».
    private static func menuAction(_ action: String, pid: pid_t) {
        guard let c = current else { return }
        if action == "swap" { swap(); return }
        if action == "raise" { raiseWindows(); return }
        if action == "keyboard" { KeyControlsHUD.toggle(over: pid); return }
        // accesa/spenta: KeyControlsModel riapre lo schermo con i nuovi argomenti (e il menu con l'etichetta giusta)
        if action == "keys:toggle" { KeyControlsModel.shared.store.enabled.toggle(); return }
        if action.hasPrefix("fs:") { fullScreen(action); return }
        if action == "bring:top" { bring(.top); return }
        if action == "bring:bottom" { bring(.bottom); return }
        if action.hasPrefix("align:"), let a = Arrangement(rawValue: String(action.dropFirst(6))) { align(a); return }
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
        if let key, let l = Layout.stored(remembered[key]) { open(l, serial: serial, key: key); return }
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

    nonisolated static let wake = WakeMemory()

    /// Da chiamare PRIMA di svegliare il Thor (avvio di un gioco o apertura dello schermo).
    nonisolated static func noteWakeState(_ client: ADBClient) {
        let out = (try? client.shell("dumpsys power | grep -m1 mWakefulness=; true", timeout: 10).stdout) ?? ""
        guard out.contains("mWakefulness=") else { return }
        wake.note(!out.contains("mWakefulness=Awake"))
    }

    /// Fine della sessione (finestra chiusa, «Chiudi», uscita): se il Thor dormiva si torna alla Home e si spegne
    /// lo schermo (nessun file toccato). I cambi di disposizione non passano di qui.
    nonisolated private static func sessionEnded(serial: String, wait: Bool = false) {
        guard wake.take() else { return }
        let work = { _ = try? ADBClient(serial: serial).shell("input keyevent KEYCODE_HOME; input keyevent KEYCODE_SLEEP; true", timeout: 5) }
        if wait { work() } else { Task.detached { work() } }
    }

    static func open(_ layout: Layout, serial: String, flipped: Bool = false, key: String? = nil) {
        guard let exe = scrcpyPath else { missingScrcpy(); return }
        let newSession = !isRunning && !wake.fresh
        stopAll(keepStage: true)
        current = (layout, serial, flipped, key)
        MirrorState.shared.set(layout: layout, key: key, remembered: key.map { remembered[$0] != nil } ?? false)
        // profilo della tastiera per il gioco e l'emulatore davanti (lettura dal Thor, arriva a caldo alle finestre)
        KeyControlsModel.shared.refreshContext(serial: serial)
        let gen = generation
        let icon = iconPNG()
        let env = environment()
        Task.detached {
            if newSession { noteWakeState(ADBClient(serial: serial)) }
            // conchiglia (facoltativa): valori originali letti e salvati PRIMA che scrcpy parta con --stay-awake
            await ThorLid.prepare(serial: serial)
            wake.begin()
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
        /// Disposizione «Libera»: posto ricordato («a»/«b») e posizione da rimettere.
        var slot: String? = nil
        var frame: CGRect? = nil
        var nudge: Bool { small } }

    private static func launch(_ layout: Layout, flipped: Bool, exe: String, serial: String, displays: [Display]) {
        installObservers()
        guard let jobs = jobs(layout, flipped: flipped, displays: displays) else { return }
        start(jobs, exe: exe, serial: serial)
    }

    /// Le finestre della disposizione. nil = non si può (un solo schermo): l'avviso è già comparso.
    static func jobs(_ layout: Layout, flipped: Bool, displays: [Display]) -> [Job]? {
        let sorted = displays.sorted { $0.area > $1.area }
        let big = sorted.first ?? Display(id: 0, w: 1920, h: 1080)
        let small = sorted.dropFirst().first
        let bigTitle = L("AYN Thor — schermo grande"), smallTitle = L("AYN Thor — schermo piccolo")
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
            // «Libera»: due finestre normali SENZA barra del titolo (blocchi puliti), spostabili ovunque; niente fondo nero
            let screen = NSScreen.main ?? NSScreen.screens[0]
            let (a, b) = freeFrames(on: screen, big: big, small: small)
            let bigSlot = flipped ? "b" : "a", smallSlot = flipped ? "a" : "b"
            let bf = bigSlot == "a" ? a : b, sf = smallSlot == "a" ? a : b
            let extra = ["--window-borderless"]
            jobs = [Job(display: big.id, title: bigTitle, audio: true, place: window(in: bf, size: bf.size) + extra,
                        slot: bigSlot, frame: bf),
                    Job(display: small.id, title: smallTitle, audio: false, place: window(in: sf, size: sf.size) + extra,
                        small: true, slot: smallSlot, frame: sf)]
        }
        return jobs
    }

    // MARK: disposizione «Libera»

    static let freeFramesKey = "mirrorFreeFrames"   // [«a»/«b»: NSStringFromRect del contenuto, coordinate di AppKit]

    /// Posti «a» e «b»: quelli salvati l'ultima volta (se stanno ancora su un monitor collegato), altrimenti i due
    /// schermi affiancati al centro dello schermo con un po' di margine.
    static func freeFrames(on screen: NSScreen, big: Display, small: Display) -> (CGRect, CGRect) {
        let area = screen.visibleFrame.insetBy(dx: screen.visibleFrame.width * 0.08, dy: screen.visibleFrame.height * 0.1)
        let (b, s) = tile(.side, flipped: false, in: area, big: big, small: small)
        let saved = UserDefaults.standard.dictionary(forKey: freeFramesKey) as? [String: String] ?? [:]
        let visible = NSScreen.screens.map(\.visibleFrame)
        func pick(_ slot: String, _ fallback: CGRect) -> CGRect {
            guard let raw = saved[slot] else { return fallback }
            return validFreeFrame(NSRectFromString(raw), screens: visible) ? NSRectFromString(raw) : fallback
        }
        return (pick("a", b), pick("b", s))
    }

    /// Una posizione salvata vale se è di misura sensata e almeno un buon pezzo sta su un monitor collegato.
    nonisolated static func validFreeFrame(_ r: CGRect, screens: [CGRect]) -> Bool {
        guard r.width >= 120, r.height >= 100, r.width <= 20_000, r.height <= 20_000 else { return false }
        return screens.contains { s in
            let i = s.intersection(r)
            return !i.isNull && i.width >= 80 && i.height >= 60
        }
    }

    /// Posizione mandata da ThorMenu (finestra spostata o ridimensionata nella disposizione «Libera»).
    private static func saveFreeFrame(slot: String, frame raw: String) {
        guard slot == "a" || slot == "b", current?.layout == .free else { return }
        let r = NSRectFromString(raw)
        guard validFreeFrame(r, screens: NSScreen.screens.map(\.visibleFrame)) else { return }
        var saved = UserDefaults.standard.dictionary(forKey: freeFramesKey) as? [String: String] ?? [:]
        saved[slot] = NSStringFromRect(r)
        UserDefaults.standard.set(saved, forKey: freeFramesKey)
    }

    /// Posti dei due schermi (grande, piccolo), grandi quanto possibile mantenendo le proporzioni del Thor.
    /// `stack` = uno sopra l'altro al centro come sul Thor; `side` = affiancati (grande a sinistra, a destra con `flipped`).
    static func tile(_ arrangement: Arrangement, flipped: Bool, in f: CGRect, big: Display, small: Display) -> (CGRect, CGRect) {
        let bw = CGFloat(big.w), bh = CGFloat(big.h), sw = CGFloat(small.w), sh = CGFloat(small.h)
        if arrangement == .stack {
            let k = min(f.width / max(bw, sw), f.height / (bh + sh))
            let top = flipped ? CGSize(width: sw * k, height: sh * k) : CGSize(width: bw * k, height: bh * k)
            let bot = flipped ? CGSize(width: bw * k, height: bh * k) : CGSize(width: sw * k, height: sh * k)
            let y0 = f.midY + (top.height + bot.height) / 2          // bordo alto (coordinate di AppKit)
            let topR = CGRect(x: f.midX - top.width / 2, y: y0 - top.height, width: top.width, height: top.height)
            let botR = CGRect(x: f.midX - bot.width / 2, y: topR.minY - bot.height, width: bot.width, height: bot.height)
            return flipped ? (botR, topR) : (topR, botR)
        }
        let bigOnRight = flipped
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
        let screens = screensValue(jobs)
        for (n, j) in jobs.enumerated() {
            if n == 0 { start(j, n: n, exe: exe, serial: serial, screens: screens) }
            else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5 * Double(n)) {
                    if gen == generation { start(j, n: n, exe: exe, serial: serial, screens: screens) }
                }
            }
        }
    }

    /// Schermi della sessione per il menu «Schermo» (voci «… a schermo intero»): «top», «bottom» o tutti e due.
    nonisolated static func screensValue(_ jobs: [Job]) -> String {
        [false, true].filter { small in jobs.contains { $0.small == small } }.map { $0 ? "bottom" : "top" }.joined(separator: ",")
    }

    private static func start(_ j: Job, n: Int, exe: String, serial: String, screens: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        var args = ["-s", serial, "--display-id=\(j.display)", "--window-title=\(j.title)",
                    "--port=\(27183 + n * 20):\(27199 + n * 20)"]
        // controllo: mouse come touch e/o tastiera come controller (tastiera fisica virtuale, UHID)
        let keys = KeyControlsModel.shared.active
        if keys { args.append("--keyboard=uhid") }
        // controller del Mac: solo sulla finestra principale (uno basta; due lo farebbero comparire due volte)
        let pad = gamepad && n == 0
        if pad { args.append("--gamepad=uhid") }
        // mai `--no-control`: senza canale di controllo scrcpy non potrebbe spegnere gli schermi del Thor a conchiglia
        // chiusa né tenerlo sveglio. «Solo guardare» = mouse (e tastiera, se non serve) disattivati.
        let mouseOff = !touch
        if !touch {
            args.append("--mouse=disabled")
            if !keys { args.append("--keyboard=disabled") }
        }
        // conchiglia chiusa: il Thor resta sveglio (solo il primo processo: lo rimette com'era all'uscita)
        if n == 0 && ThorLid.active(serial) { args.append("--stay-awake") }
        if !(j.audio && audioOnMac) { args.append("--no-audio") }
        args += qualityArgs + j.place
        p.arguments = args
        var env = environment().merging(menuEnvironment()) { $1 }
        // scrcpy 5.0.1 va in crash alla rotella con --mouse=disabled (gestore del mouse nullo): ThorMenu la scarta
        if mouseOff { env["CARTUCCIA_NO_WHEEL"] = "1" }
        env["CARTUCCIA_SCREENS"] = screens
        // UNA sola icona nel Dock: il secondo schermo resta in sottofondo («accessory», senza barra dei menu)
        if n > 0 {
            env["CARTUCCIA_HIDE_DOCK"] = "1"; env["SDL_MAC_BACKGROUND_APP"] = "1"
            // senza barra dei menu propria: col puntatore in cima (o in fondo, verso il Dock) passa la mano al primo
            // schermo, che ha «Schermo» e «Tastiera…» nella barra
            if let first = running.first(where: \.isRunning) { env["CARTUCCIA_PRIMARY"] = String(first.processIdentifier) }
        }
        if let slot = j.slot {
            env["CARTUCCIA_SLOT"] = slot
            if let f = j.frame { env["CARTUCCIA_FRAME"] = NSStringFromRect(f) }
        }
        p.environment = env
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
                screenOf[proc.processIdentifier] = nil; startedAt[proc.processIdentifier] = nil
                slotOf[proc.processIdentifier] = nil
                MirrorState.shared.openScreens = openScreens
                // chiusa una finestra (⌘Q) = si chiude anche l'altra
                if running.isEmpty {
                    unregisterHotKey(); MirrorState.shared.clear(); endKeySession()
                    ThorLid.end()
                    if let s = current?.serial { sessionEnded(serial: s) }
                } else { stopAll() }
                if proc.terminationStatus != 0, failed {
                    showAlert(L("Lo schermo del Thor non si è aperto."),
                              L("Controlla che il Thor sia collegato e sbloccato, poi riprova."))
                }
            }
        }
        do {
            try p.run(); running.append(p)
            startedAt[p.processIdentifier] = Date()
            screenOf[p.processIdentifier] = j.small
            slotOf[p.processIdentifier] = j.slot
            MirrorState.shared.openScreens = openScreens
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
            // conchiglia: appena il processo è pronto a ricevere comandi (vedi `readyPrimaryPID`), stato riapplicato
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.3) { if p.isRunning { ThorLid.streamReady() } }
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
        screenOf.removeAll(); startedAt.removeAll(); slotOf.removeAll()
        MirrorState.shared.openScreens = []
        for p in old where p.isRunning { p.terminate() }
        if !keepStage {
            unregisterHotKey(); MirrorState.shared.clear(); endKeySession()
            ThorLid.end(wait: quitting)
            if !old.isEmpty, let s = current?.serial { sessionEnded(serial: s, wait: quitting) }
        }
    }

    /// All'uscita: si aspetta che scrcpy si stacchi da adb (altrimenti sembrerebbe un altro programma che lo usa).
    private static var quitting = false

    static func closeForQuit() {
        let old = running
        quitting = true
        stopAll()
        for _ in 0..<15 where old.contains(where: \.isRunning) { Thread.sleep(forTimeInterval: 0.1) }
    }

    static var isRunning: Bool { running.contains { $0.isRunning } }

    /// Seriale della sessione aperta (per leggere dal Thor l'app davanti).
    static var currentSerial: String? { isRunning ? current?.serial : nil }
    /// Processo del primo schermo (quello con la barra dei menu).
    static var primaryPID: pid_t? {
        (running.first { $0.isRunning && screenOf[$0.processIdentifier] == false } ?? running.first { $0.isRunning })?.processIdentifier
    }
    /// Primo schermo aperto da almeno 3 s (scrcpy collegato al Thor e pronto a ricevere comandi), altrimenti nil.
    static var readyPrimaryPID: pid_t? {
        guard let pid = primaryPID, let at = startedAt[pid], Date().timeIntervalSince(at) > 3 else { return nil }
        return pid
    }
    private static var startedAt: [pid_t: Date] = [:]
    static func isMirrorProcess(_ pid: pid_t) -> Bool { running.contains { $0.processIdentifier == pid } }

    /// Finestra di ogni processo: true = schermo inferiore (piccolo).
    private static var screenOf: [pid_t: Bool] = [:]
    /// Posto nella disposizione «Libera» («a»/«b») di ogni processo.
    private static var slotOf: [pid_t: String] = [:]
    private static var openScreens: [Screen] {
        running.filter(\.isRunning).compactMap { screenOf[$0.processIdentifier] }.map { $0 ? .bottom : .top }
            .sorted { $0.rawValue < $1.rawValue }
    }

    enum Screen: Int, Identifiable { case top, bottom
        var id: Int { rawValue }
        var title: String { self == .top ? L("Schermo superiore") : L("Schermo inferiore") }
    }

    /// Porta davanti la finestra di uno schermo (utile con i due schermi su monitor diversi).
    static func bring(_ screen: Screen) {
        guard let p = running.first(where: { $0.isRunning && screenOf[$0.processIdentifier] == (screen == .bottom) }) else { return }
        // prima il processo principale (quello con la barra dei menu e l'icona nel Dock), anche se un'altra app è
        // davanti; poi la finestra chiesta sale sopra senza togliergli la barra (lo schermo inferiore è «accessory»)
        let primary = running.first { $0.isRunning && screenOf[$0.processIdentifier] == false } ?? running.first { $0.isRunning }
        if let primary { NSRunningApplication(processIdentifier: primary.processIdentifier)?.activate() }
        guard p !== primary else { return }
        for d in [0.0, 0.25] {
            DispatchQueue.main.asyncAfter(deadline: .now() + d) {
                DistributedNotificationCenter.default().postNotificationName(
                    Notification.Name("com.senzanomenero.cartuccia.raise"), object: nil,
                    userInfo: ["owner": NSNumber(value: getpid()), "pid": NSNumber(value: p.processIdentifier)],
                    deliverImmediately: true)
            }
        }
    }

    /// Fine sessione: niente più partita per i profili della tastiera, pannello chiuso.
    private static func endKeySession() {
        KeyControlsModel.shared.context = nil
        KeyControlsModel.shared.typedGame = nil
        if KeyControlsHUD.isOpen { KeyControlsHUD.close() }
    }

    /// Riapre lo schermo com'è (es. accendendo o spegnendo la tastiera, che cambia gli argomenti di scrcpy).
    static func reopen() {
        guard let c = current, isRunning else { return }
        open(c.layout, serial: c.serial, flipped: c.flipped, key: c.key)
    }

    /// Mappa dei tasti cambiata: arriva subito alle finestre aperte (ThorMenu la accetta solo dal genitore).
    static func sendKeymap(_ value: String?) {
        guard isRunning else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.senzanomenero.cartuccia.keymap"), object: nil,
            userInfo: ["keymap": value ?? "", "owner": NSNumber(value: getpid())], deliverImmediately: true)
    }

    /// ⌘S: l'altro schermo (o i due schermi che si scambiano il posto).
    static func swap() {
        guard let c = current, isRunning else { return }
        open(c.layout, serial: c.serial, flipped: !c.flipped, key: c.key)
    }

    /// «Allinea come il Thor» / «Affianca orizzontalmente» (solo «Libera»): le due finestre si rimettono al volo sul
    /// monitor dove sta lo schermo grande, senza riaprirle. Ogni finestra è di un processo diverso: la nuova posizione
    /// arriva a ThorMenu con «com.senzanomenero.cartuccia.place» (solo da Cartuccia), che poi la rimanda come «frame»
    /// e così resta ricordata.
    static func align(_ arrangement: Arrangement) {
        guard let c = current, c.layout == .free, isRunning else { return }
        let procs = running.filter(\.isRunning)
        guard let bigPID = procs.first(where: { screenOf[$0.processIdentifier] == false })?.processIdentifier,
              let smallPID = procs.first(where: { screenOf[$0.processIdentifier] == true })?.processIdentifier else { return }
        // proporzioni prese dalle finestre stesse (sono quelle degli schermi del Thor)
        let bigNow = windowFrame(pid: bigPID), smallNow = windowFrame(pid: smallPID)
        let screen = bigNow.flatMap { f in NSScreen.screens.max { overlap($0.frame, f) < overlap($1.frame, f) } }
            ?? NSScreen.main ?? NSScreen.screens[0]
        func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat { let i = a.intersection(b); return i.isNull ? 0 : i.width * i.height }
        func display(_ r: CGRect?, _ fallback: Display) -> Display {
            guard let r, r.width > 10, r.height > 10 else { return fallback }
            return Display(id: 0, w: Int(r.width * 10), h: Int(r.height * 10))
        }
        let big = display(bigNow, Display(id: 0, w: 1920, h: 1080)), small = display(smallNow, Display(id: 0, w: 1240, h: 1080))
        let area = screen.visibleFrame.insetBy(dx: screen.visibleFrame.width * 0.04, dy: screen.visibleFrame.height * 0.04)
        let (b, s) = tile(arrangement, flipped: false, in: area, big: big, small: small)
        for (pid, r) in [(bigPID, b), (smallPID, s)] {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name("com.senzanomenero.cartuccia.place"), object: nil,
                userInfo: ["owner": NSNumber(value: getpid()), "pid": NSNumber(value: pid), "frame": NSStringFromRect(r)],
                deliverImmediately: true)
        }
        raiseWindows()
    }

    /// «Schermo grande/piccolo a schermo intero → monitor» (`fs:top:<CGDirectDisplayID>`) o «Esci dallo schermo intero»
    /// (`fs:top:exit`): ogni schermo è un processo a sé, quindi il comando va a ThorMenu di quel processo, che porta la
    /// finestra sul monitor e usa lo schermo intero di scrcpy. Uscendo, nella disposizione «Libera» torna al posto
    /// salvato. Dock e barra dei menu restano richiamabili (opzioni «a scomparsa» di ThorMenu).
    private static func fullScreen(_ action: String) {
        let parts = action.split(separator: ":").map(String.init)
        guard parts.count == 3, let screen: Screen = parts[1] == "top" ? .top : parts[1] == "bottom" ? .bottom : nil,
              let p = running.first(where: { $0.isRunning && screenOf[$0.processIdentifier] == (screen == .bottom) }) else { return }
        let pid = p.processIdentifier
        var info: [String: Any] = ["owner": NSNumber(value: getpid()), "pid": NSNumber(value: pid)]
        if parts[2] == "exit" {
            if current?.layout == .free, let slot = slotOf[pid],
               let raw = (UserDefaults.standard.dictionary(forKey: freeFramesKey) as? [String: String])?[slot],
               validFreeFrame(NSRectFromString(raw), screens: NSScreen.screens.map(\.visibleFrame)) {
                info["frame"] = raw
            }
        } else {
            guard let id = UInt32(parts[2]) else { return }
            info["display"] = NSNumber(value: id)
        }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.senzanomenero.cartuccia.fullscreen"), object: nil, userInfo: info, deliverImmediately: true)
    }

    /// Schermi fisici del Thor spenti (conchiglia chiusa) o riaccesi, lasciando lo stream verso il Mac: comando di scrcpy
    /// «spegni lo schermo del dispositivo» eseguito da ThorMenu nel primo processo (accetta solo da Cartuccia).
    static func setThorDisplays(on: Bool) {
        guard let pid = primaryPID else { return }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.senzanomenero.cartuccia.power"), object: nil,
            userInfo: ["owner": NSNumber(value: getpid()), "pid": NSNumber(value: pid), "on": NSNumber(value: on)],
            deliverImmediately: true)
    }

    /// Riquadro della finestra principale di un processo (coordinate di AppKit), letto dal Window Server.
    static func windowFrame(pid: pid_t) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        let frames: [CGRect] = list.compactMap { w in
            guard (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (w[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let d = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: d), r.width > 80, r.height > 80 else { return nil }
            return CGRect(x: r.minX, y: primaryH - r.maxY, width: r.width, height: r.height)
        }
        return frames.max { $0.width * $0.height < $1.width * $1.height }
    }

    // MARK: finestre davanti

    /// Chiede alle finestre del Thor di salire davanti senza rubare il fuoco (ThorMenu accetta solo dal genitore).
    private static func raiseWindows() {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("com.senzanomenero.cartuccia.raise"), object: nil,
            userInfo: ["owner": NSNumber(value: getpid())], deliverImmediately: true)
    }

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
                menuAction(action, pid: pid)
            }
        })
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.senzanomenero.cartuccia.frame"), object: nil, queue: .main) { note in
            let pid = (note.userInfo?["pid"] as? NSNumber)?.int32Value
            let slot = note.userInfo?["slot"] as? String, frame = note.userInfo?["frame"] as? String
            MainActor.assumeIsolated {
                guard let pid, let slot, let frame, running.contains(where: { $0.processIdentifier == pid }) else { return }
                saveFreeFrame(slot: slot, frame: frame)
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
                if let pid, running.contains(where: { $0.processIdentifier == pid }) {
                    registerHotKey()
                    // finestra del Thor davanti: TUTTE e due le finestre sopra (livello normale); il fondo nero è del
                    // primo schermo e ThorMenu lo tiene subito dietro alla sua finestra
                    raiseWindows()
                    // una finestra appena aperta compare solo al primo fotogramma: si ripete per un attimo
                    for d in [0.4, 1.2, 3.0] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + d) {
                            // solo se il Thor è ancora davanti (non deve tornare sopra un'app scelta nel frattempo)
                            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
                            if running.contains(where: { $0.processIdentifier == front }) { raiseWindows() }
                        }
                    }
                } else {
                    // un'altra app davanti (anche Cartuccia): le passa sopra da sola, il fondo nero resta dov'è
                    unregisterHotKey()
                }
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

    /// scrcpy è dentro l'app: se manca, il pacchetto è incompleto (o è una build di sviluppo senza strumenti).
    private static func missingScrcpy() {
        let a = NSAlert()
        a.messageText = L("Manca una parte di Cartuccia")
        a.informativeText = L("Lo schermo sul Mac usa scrcpy, che è compreso nell'app ma qui non si trova. Scarica di nuovo Cartuccia e sostituisci quella in Applicazioni.")
        a.addButton(withTitle: L("Chiudi"))
        a.runModal()
    }

    static func showAlert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal()
    }
}

/// Voci «Gioca sul Mac» (menu Vai e tasto destro su Ayn Thor nella barra laterale).
struct ScreenMirrorMenu: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject var mirror = MirrorState.shared
    @AppStorage(ScreenMirror.audioKey) private var audioOnMac = true

    var body: some View {
        Button("Avvia schermo") { guard let s = model.serial else { return }; ScreenMirror.openDefault(serial: s) }
            .keyboardShortcut("g", modifiers: [.command, .option])
        Divider()
        ForEach(ScreenMirror.Layout.allCases) { l in
            Button(l.title) { guard let s = model.serial else { return }; ScreenMirror.switchTo(l, serial: s) }
        }
        Divider()
        Toggle("Audio sul Mac (il Thor tace)", isOn: $audioOnMac)
        Divider()
        Button(L("Tastiera…")) { KeyControlsHUD.show() }
        if !mirror.bringable.isEmpty {
            Divider()
            ForEach(mirror.bringable) { sc in Button(sc.title) { ScreenMirror.bring(sc) } }
        }
    }
}

/// Stato dello schermo aperto, per la barra dei menu.
@MainActor final class MirrorState: ObservableObject {
    static let shared = MirrorState()
    @Published private(set) var layout: ScreenMirror.Layout?
    @Published private(set) var key: String?
    /// La disposizione viene da una scelta ricordata (non da quella automatica).
    @Published var remembered = false
    /// Schermi con una finestra aperta (menu «Schermo» e menu del Dock).
    @Published var openScreens: [ScreenMirror.Screen] = []
    /// «Schermo superiore/inferiore» servono (e si mostrano) solo con «Libera», l'unica con due finestre.
    var bringable: [ScreenMirror.Screen] { layout == .free ? openScreens : [] }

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
/// Stato del Thor PRIMA di «Gioca sul Mac» (schermo spento o conchiglia chiusa): a fine sessione si rimette così.
final class WakeMemory: @unchecked Sendable {
    private let lock = NSLock()
    private var asleep: Bool?
    private var at = Date.distantPast
    private var inSession = false
    /// true = il Thor dormiva. Valido per un minuto prima dell'apertura (lettura fatta prima di KEYCODE_WAKEUP);
    /// a sessione aperta non si sovrascrive (un secondo gioco avviato trova il Thor già sveglio).
    func note(_ v: Bool) { lock.lock(); if !inSession { asleep = v; at = Date() }; lock.unlock() }
    var fresh: Bool { lock.lock(); defer { lock.unlock() }; return asleep != nil && Date().timeIntervalSince(at) < 60 }
    func begin() { lock.lock(); inSession = true; lock.unlock() }
    /// Legge e azzera (una sessione = una sola decisione).
    func take() -> Bool {
        lock.lock(); defer { lock.unlock() }
        let v = inSession && (asleep ?? false); asleep = nil; inSession = false; return v
    }
}

private final class ErrorFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.lock(); flag = true; lock.unlock() }
    var value: Bool { lock.lock(); defer { lock.unlock() }; return flag }
}
