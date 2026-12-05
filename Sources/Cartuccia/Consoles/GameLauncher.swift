import SwiftUI
import AppKit
import ADBKit
import CartucciaCore

/// «Gioca»: avvia un gioco sul Thor con lo stesso emulatore di Cocoon (regole in `CartucciaCore/GameLaunch`) e, se
/// richiesto, apre lo schermo del Thor sul Mac (`ScreenMirror`). PROVATI dal vivo: Eden, melonDS, Lime3DS.
@MainActor final class GameLauncher: ObservableObject {
    static let shared = GameLauncher()

    @Published private(set) var log: [GameLaunch.Record] = []
    @Published private(set) var grants: [String: [String]] = [:]
    @Published private(set) var loadedSerial: String?
    @Published var launching: String?

    /// Ultimi giochi avviati da Cartuccia (per la pagina «Gioca sul Mac»).
    struct Recent: Codable, Hashable, Identifiable {
        var path: String
        var name: String
        var date: Date
        var id: String { path }
    }
    @Published private(set) var recents: [Recent] = {
        guard let d = UserDefaults.standard.data(forKey: "recentLaunches"),
              let r = try? JSONDecoder().decode([Recent].self, from: d) else { return [] }
        return r
    }()

    @Published private(set) var installed: Set<String> = []
    @Published private(set) var allFiles: Set<String> = []

    /// Comandi di avvio di ES-DE (Resources/esde, MIT): nel pacchetto dell'app o, nelle prove, nella cartella del progetto.
    nonisolated static let catalog: ESDELaunch.Catalog = {
        func url(_ name: String) -> URL? {
            if let u = Bundle.main.url(forResource: name, withExtension: "xml", subdirectory: "esde") { return u }
            // prove con `swift run` dalla cartella del progetto (niente #filePath: metterebbe nel binario il percorso
            // della cartella dello sviluppatore, con il suo nome utente)
            let dev = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("Resources/esde/\(name).xml")
            return FileManager.default.fileExists(atPath: dev.path) ? dev : nil
        }
        guard let s = url("es_systems").flatMap({ try? Data(contentsOf: $0) }),
              let r = url("es_find_rules").flatMap({ try? Data(contentsOf: $0) }) else { return ESDELaunch.Catalog() }
        return ESDELaunch.Catalog.parse(systems: s, rules: r)
    }()

    /// Registro di Cocoon, permessi delle cartelle, app installate e accesso a tutti i file: una volta per
    /// collegamento (e di nuovo prima di ogni avvio). Solo lettura.
    func load(_ client: ADBClient, force: Bool = false) async {
        guard force || loadedSerial != client.serial else { return }
        let known = Set(Self.catalog.emulators.values.flatMap { $0 }.map { String($0.prefix { $0 != "/" }) })
        let (log, grants, installed, allFiles) = await Task.detached {
            () -> ([GameLaunch.Record], [String: [String]], Set<String>, Set<String>) in
            let text = (try? client.shell("cat /sdcard/Cocoon/launch_debug.log 2>/dev/null; true", timeout: 20).stdout) ?? ""
            let dump = (try? client.shell("dumpsys activity permissions", timeout: 20).stdout) ?? ""
            let pkgs = Set(((try? client.shell("pm list packages -3; true", timeout: 20).stdout) ?? "")
                .split(separator: "\n").compactMap { l -> String? in
                    l.hasPrefix("package:") ? String(l.dropFirst(8)).trimmingCharacters(in: .whitespaces) : nil })
            let log = GameLaunch.parseLog(text)
            // accesso a tutti i file: solo per gli emulatori noti (ES-DE o Cocoon) installati
            let used = Set(log.map(\.package))
            let check = pkgs.filter { (known.contains($0) || used.contains($0)) && AndroidShell.isValidPackage($0) }
            var all = Set<String>()
            if !check.isEmpty {
                let cmd = check.sorted().map { "appops get \($0) MANAGE_EXTERNAL_STORAGE 2>/dev/null | grep -q allow && echo \($0)" }
                    .joined(separator: "; ") + "; true"
                let out = (try? client.shell(cmd, timeout: 20).stdout) ?? ""
                all = Set(out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
            }
            return (log, GameLaunch.parseGrants(dump), pkgs, all)
        }.value
        self.log = log
        self.grants = grants
        self.installed = installed
        self.allFiles = allFiles
        self.loadedSerial = client.serial
    }

    /// Quale emulatore usare: la scelta salvata per il gioco, «Automatico» o uno preciso.
    enum Choice: Equatable {
        case saved, automatic
        case emulator(String)
    }

    private func systemID(_ path: String) -> String {
        ConsoleLibrary.shared.system(forFolder: RemotePath.name(RemotePath.parent(path)))
    }

    /// Emulatori adatti al gioco e installati sul Thor (vuoto finché il Thor non è stato letto).
    func options(for path: String) -> [GameLaunch.Option] {
        guard loadedSerial != nil else { return [] }
        return GameLaunch.options(path: path, log: log, catalog: Self.catalog, installed: installed,
                                  systemID: systemID(path))
    }

    /// Scelta salvata per il gioco, confrontata con gli emulatori installati.
    func decision(for path: String) -> LaunchPrefs.Decision {
        LaunchPrefsStore.shared.decision(for: path,
                                         available: loadedSerial == nil ? nil : Set(options(for: path).map(\.package)))
    }

    func emulator(for path: String, _ choice: Choice) -> String? {
        switch choice {
        case .saved: return decision(for: path).emulator
        case .automatic: return nil
        case .emulator(let p): return p
        }
    }

    func plan(for path: String, choice: Choice = .saved) -> Result<GameLaunch.Plan, GameLaunch.Problem> {
        GameLaunch.plan(path: path, log: log, grants: grants, quote: AndroidShell.quote,
                        catalog: Self.catalog, installed: installed, allFiles: allFiles,
                        systemID: systemID(path), preferred: emulator(for: path, choice))
    }

    /// Voce «Automatico · Eden»: dice quale emulatore userebbe la scelta automatica.
    func automaticTitle(for path: String) -> String {
        guard case .success(let p) = plan(for: path, choice: .automatic) else { return L("Automatico") }
        let name = options(for: path).first { $0.package == p.package }?.name ?? p.player
        return L("Automatico · \(name)")
    }

    /// Spiegazione breve per chi non è tecnico.
    static func explain(_ p: GameLaunch.Problem) -> String {
        switch p {
        case .neverLaunched:
            return L("Cartuccia non sa con quale emulatore aprire questa console: avvialo dal Thor.")
        case .noFolderPermission(let player, let folder):
            return L("\(player) non può ancora leggere questa cartella. Sul Thor apri \(player) e aggiungi «\(folder)» ")
                + L("alle cartelle dei giochi (una volta sola): poi «Gioca» funzionerà.")
        case .unknownShape(let player):
            return L("\(player) non si lascia avviare con un gioco da fuori: aprilo e scegli il gioco sul Thor.")
        case .noEmulator(let names):
            return L("Sul Thor non c'è un emulatore per questa console. Si può usare: \(names).")
        }
    }

    /// Android ha rifiutato l'avvio? nil = nessuna risposta. `am` risponde sempre in inglese: mai confrontare testi tradotti.
    nonisolated static func refused(_ out: String?) -> Bool {
        guard let out else { return true }
        return out.contains("Error") || out.contains("Exception")
    }

    /// Avvia il gioco. `stream` = apre anche lo schermo sul Mac.
    func play(_ item: FileItem, client: ADBClient, stream: Bool, choice: Choice = .saved) async {
        await play(path: item.path, name: item.displayName, client: client, stream: stream, choice: choice)
    }

    /// `choice` = .saved: scelta salvata per il gioco (o «Automatico» se manca o l'emulatore non c'è più).
    func play(path: String, name: String, client: ADBClient, stream: Bool, choice: Choice = .saved) async {
        await load(client, force: true)
        let plan: GameLaunch.Plan
        switch self.plan(for: path, choice: choice) {
        case .failure(let p): await manual(p, client: client, stream: stream); return
        case .success(let p): plan = p
        }
        // L'emulatore è già aperto: se c'è QUESTO gioco si riprende la partita (il compito torna davanti, niente nuovo
        // avvio); se c'è un altro gioco, un nuovo avvio chiuderebbe la partita in corso senza salvare.
        if let open = await running(plan.package, client: client) {
            let same = open.game.map { $0 == GameLaunch.storagePath(path) } ?? false
            if same {
                await resume(open, plan: plan, path: path, name: name, client: client, stream: stream)
                return
            }
            let a = NSAlert()
            let other = open.game.map { ((($0 as NSString).lastPathComponent) as NSString).deletingPathExtension }
            if let other {
                a.messageText = L("Sul Thor è aperto «\(other)»")
                a.informativeText = L("Avviando «\(name)», \(plan.player) chiude la partita in corso senza salvare. Salva prima sul Thor, se serve.")
                a.addButton(withTitle: L("Riprendi «\(other)»"))
                a.addButton(withTitle: L("Avvia «\(name)»"))
            } else {
                a.messageText = L("\(plan.player) è già aperto sul Thor")
                a.informativeText = L("Cartuccia non sa quale gioco c'è aperto. «Riprendi» lo riporta davanti com'è; avviando «\(name)» la partita in corso si chiude senza salvare.")
                a.addButton(withTitle: L("Riprendi"))
                a.addButton(withTitle: L("Avvia «\(name)»"))
            }
            a.addButton(withTitle: L("Annulla"))
            switch a.runModal() {
            case .alertFirstButtonReturn:
                await resume(open, plan: plan, path: nil, name: nil, client: client, stream: stream); return
            case .alertSecondButtonReturn: break
            default: return
            }
        }
        launching = path
        defer { launching = nil }
        let out = await Task.detached {
            ScreenMirror.noteWakeState(client); return try? client.shell("input keyevent KEYCODE_WAKEUP; am start \(plan.arguments)", timeout: 30).output
        }.value
        let refused = Self.refused(out)
        // l'emulatore deve comparire davanti entro qualche secondo (alcuni rifiutano in silenzio)
        var started = false
        if !refused {
            for _ in 0..<12 {
                try? await Task.sleep(for: .milliseconds(500))
                if await isFront(plan.package, client: client) { started = true; break }
            }
        }
        guard started else {
            await manual(.unknownShape(plan.player), client: client, stream: stream, package: plan.package)
            return
        }
        remember(path: path, name: name, package: plan.package)
        if stream {
            let system = ConsoleLibrary.shared.system(forFolder: RemotePath.name(RemotePath.parent(path)))
            ScreenMirror.openForGame(serial: client.serial, package: plan.package, system: system)
        }
    }

    /// Casi in cui Cartuccia non può aprire il gioco da sola: spiega cosa fare e (se si gioca sul Mac) apre lo schermo
    /// del Thor e l'emulatore, così si finisce a mano dal Thor.
    private func manual(_ p: GameLaunch.Problem, client: ADBClient, stream: Bool, package: String? = nil) async {
        let pkg: String? = {
            if let package { return package }
            if case .noFolderPermission(let player, _) = p { return installed.first { Self.name(of: $0) == player } }
            return nil
        }()
        let a = NSAlert()
        a.messageText = { switch p {
            case .noEmulator: return L("Manca l'emulatore")
            case .noFolderPermission: return L("Un passo da fare una volta sul Thor")
            default: return L("Questo gioco va avviato dal Thor")
        } }()
        a.informativeText = Self.explain(p)
        let canOpen = pkg != nil
        if canOpen { a.addButton(withTitle: stream ? L("Apri l'emulatore e lo schermo") : L("Apri l'emulatore")) }
        a.addButton(withTitle: canOpen ? L("Annulla") : "OK")
        guard canOpen, a.runModal() == .alertFirstButtonReturn, let pkg else { if !canOpen { a.runModal() }; return }
        _ = await Task.detached {
            ScreenMirror.noteWakeState(client); return try? client.shell("input keyevent KEYCODE_WAKEUP; monkey -p \(AndroidShell.quote(pkg)) -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; true", timeout: 20)
        }.value
        if stream { ScreenMirror.openDefault(serial: client.serial) }
    }

    /// Nome mostrato per un pacchetto (quello che ES-DE usa nei suoi comandi), per ritrovarlo dal nome dell'emulatore.
    static func name(of pkg: String) -> String? {
        for (sys, cmds) in catalog.systems { _ = sys
            for c in cmds where catalog.components(c.emulator).contains(where: { $0.package == pkg }) {
                return c.label.hasSuffix(" (Standalone)") ? String(c.label.dropLast(13)) : L("RetroArch · ") + c.label
            }
        }
        return nil
    }

    /// Ultimo gioco avviato da Cartuccia per ogni emulatore (pacchetto → percorso e ora).
    private static let lastKey = "lastLaunchByPackage"

    struct Running {
        var task: GameLaunch.RecentTask
        /// Percorso (/storage/emulated/0/…) del gioco aperto, se si sa.
        var game: String?
    }

    /// L'emulatore è aperto (processo vivo + compito nei recenti) e con quale gioco. Solo lettura.
    /// (Il compito da solo non basta: Android lo tiene nei recenti anche dopo aver chiuso il processo.)
    private func running(_ pkg: String, client: ADBClient) async -> Running? {
        let q = AndroidShell.quote(pkg)
        let out = await Task.detached {
            (try? client.shell("pid=$(pidof \(q) | cut -d' ' -f1); [ -n \"$pid\" ] || exit 0; "
                + "echo \"START $(stat -c %Y /proc/$pid) $(date +%s) $(date +%z)\"; dumpsys activity recents; true", timeout: 20).stdout) ?? ""
        }.value
        guard let head = out.split(separator: "\n").first(where: { $0.hasPrefix("START ") }) else { return nil }
        let f = head.split(separator: " ")
        guard f.count >= 4, let start = Double(f[1]), let now = Double(f[2]),
              let task = GameLaunch.parseRecents(out).first(where: { $0.package == pkg }) else { return nil }
        // ora del Thor → ora del Mac (gli orologi possono differire)
        let processStart = Date().addingTimeInterval(start - now)
        let z = String(f[3])   // +0100
        let tz: TimeZone = {
            guard z.count == 5, let h = Int(z.dropFirst().prefix(2)), let m = Int(z.suffix(2)) else { return .current }
            return TimeZone(secondsFromGMT: (z.hasPrefix("-") ? -1 : 1) * (h * 3600 + m * 60)) ?? .current
        }()
        let skew = Date().timeIntervalSince1970 - now
        let text = await Task.detached {
            (try? client.shell("cat /sdcard/Cocoon/launch_debug.log 2>/dev/null; true", timeout: 20).stdout) ?? ""
        }.value
        let records = GameLaunch.parseLog(text, timeZone: tz).map { r -> GameLaunch.Record in
            var r = r; r.date = r.date?.addingTimeInterval(skew); return r
        }
        let mine: (String, Date)? = {
            guard let d = (UserDefaults.standard.dictionary(forKey: Self.lastKey) as? [String: [String: Any]])?[pkg],
                  let p = d["path"] as? String, let t = d["date"] as? Double else { return nil }
            return (p, Date(timeIntervalSince1970: t))
        }()
        return Running(task: task, game: GameLaunch.currentGame(package: pkg, records: records, cartuccia: mine,
                                                                processStart: processStart))
    }

    /// Riporta davanti l'emulatore com'è (stesso intent con cui è nato il compito: Android non avvia nulla).
    private func resume(_ open: Running, plan: GameLaunch.Plan, path: String?, name: String?, client: ADBClient,
                        stream: Bool) async {
        let args = open.task.resumeArguments(quote: AndroidShell.quote)
        let out = await Task.detached {
            ScreenMirror.noteWakeState(client); return try? client.shell("input keyevent KEYCODE_WAKEUP; am start \(args)", timeout: 30).output
        }.value
        var front = false
        for _ in 0..<6 {
            try? await Task.sleep(for: .milliseconds(400))
            if await isFront(plan.package, client: client) { front = true; break }
        }
        guard front, !Self.refused(out) else {
            Self.alert(L("Non riesco a riprendere la partita"),
                       L("Sul Thor apri \(plan.player) dai recenti (il tasto con i quadrati): la partita è ancora lì."))
            if stream { ScreenMirror.openDefault(serial: client.serial) }
            return
        }
        if let path, let name { remember(path: path, name: name) }
        if stream {
            let folder = (path ?? open.game).map { RemotePath.name(RemotePath.parent($0)) }
            ScreenMirror.openForGame(serial: client.serial, package: plan.package,
                                     system: folder.flatMap { ConsoleLibrary.shared.system(forFolder: $0) })
        }
    }

    private func isFront(_ pkg: String, client: ADBClient) async -> Bool {
        let out = await Task.detached {
            (try? client.shell("dumpsys activity activities | grep -E 'topResumedActivity|mResumedActivity' | head -2; true").stdout) ?? ""
        }.value
        return out.contains(" " + pkg + "/")
    }

    /// Doppio clic su un gioco e «▶» del pannello: chiede conferma (con «Avvia con:» se ci sono più emulatori) e avvia
    /// sul Thor e sul Mac. Senza conferma se l'utente l'ha tolta per QUESTO gioco, salvo che l'emulatore scelto sia
    /// stato disinstallato: allora si chiede di nuovo.
    func confirmAndPlay(_ item: FileItem, client: ADBClient) async {
        await load(client)
        let store = LaunchPrefsStore.shared
        let opts = options(for: item.path)
        let d = decision(for: item.path)
        guard d.confirm else { await play(item, client: client, stream: true); return }
        let current = plan(for: item.path, choice: d.emulator.map { .emulator($0) } ?? .automatic)
        if case .failure = current, opts.count < 2 {
            await play(item, client: client, stream: true); return   // spiega lui cosa fare
        }
        // stesso gioco già aperto: si riprende (l'emulatore è quello della partita)
        if case .success(let p) = current, let open = await running(p.package, client: client),
           open.game == GameLaunch.storagePath(item.path) {
            let a = NSAlert()
            a.messageText = L("Riprendere «\(item.displayName)»?")
            a.informativeText = L("È già aperto in \(p.player): torna davanti com'è, senza ripartire. Lo schermo compare sul Mac.")
            a.addButton(withTitle: L("Riprendi"))
            a.addButton(withTitle: L("Annulla"))
            if a.runModal() == .alertFirstButtonReturn { await play(item, client: client, stream: true) }
            return
        }
        let a = NSAlert()
        a.messageText = L("Giocare a «\(item.displayName)»?")
        var info = ""
        if d.stale { info = L("L'emulatore scelto per questo gioco non è più sul Thor: scegline un altro.") + "\n\n" }
        if opts.count >= 2 {
            info += L("Si avvia sul Thor e lo schermo compare sul Mac.")
        } else if case .success(let p) = current {
            info += L("Si avvia sul Thor con \(p.player) e lo schermo compare sul Mac.")
        }
        a.informativeText = info
        let picker = LaunchDialogAccessory(automatic: automaticTitle(for: item.path),
                                           options: opts.count >= 2 ? opts : [],
                                           selected: d.emulator,
                                           skip: store.entry(for: item.path).skipConfirm)
        a.accessoryView = picker.view
        a.addButton(withTitle: L("Gioca"))
        a.addButton(withTitle: L("Annulla"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let chosen = picker.selectedEmulator
        // la scelta vale solo per questo gioco; con un solo emulatore si toglie solo una scelta ormai inutile
        if opts.count >= 2 || d.stale { store.setEmulator(chosen, for: item.path) }
        store.setSkipConfirm(picker.skip, for: item.path)
        await play(item, client: client, stream: true, choice: chosen.map { .emulator($0) } ?? .automatic)
    }

    private func remember(path: String, name: String, package: String? = nil) {
        if let package {
            var last = UserDefaults.standard.dictionary(forKey: Self.lastKey) as? [String: [String: Any]] ?? [:]
            last[package] = ["path": path, "date": Date().timeIntervalSince1970]
            UserDefaults.standard.set(last, forKey: Self.lastKey)
        }
        var r = recents.filter { $0.path != path }
        r.insert(Recent(path: path, name: name, date: Date()), at: 0)
        recents = Array(r.prefix(8))
        if let d = try? JSONEncoder().encode(recents) { UserDefaults.standard.set(d, forKey: "recentLaunches") }
    }

    static func alert(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal()
    }
}

/// «Gioca» del pannello del gioco: pillola colorata con la sola icona, al centro della fila in fondo (ore a sinistra,
/// obiettivi a destra); clic = avvia sul Thor e apre lo schermo sul Mac, ▾ = «Solo sul Thor». Se non si può,
/// pillola spenta e motivo nel suggerimento.
struct PlayButton: View {
    static let width: CGFloat = 46
    @ObservedObject var launcher = GameLauncher.shared
    @EnvironmentObject var device: DeviceManager
    let item: FileItem
    @State private var hover = false

    var body: some View {
        let plan = launcher.loadedSerial == nil ? nil : launcher.plan(for: item.path)
        let problem: GameLaunch.Problem? = { if case .failure(let p) = plan { return p }; return nil }()
        let busy = launcher.launching == item.path
        let player: String? = { if case .success(let p) = plan { return p.player }; return nil }()
        Button { play(stream: true) } label: {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(hex: 0x8A80D8), Color.cartuccia, Color(hex: 0x3B3473)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                Circle().strokeBorder(.white.opacity(hover && problem == nil ? 0.45 : 0.2))
                if busy { ProgressView().controlSize(.small).tint(.white) }
                else { Image(systemName: "play.fill").font(.system(size: 18, weight: .bold)).offset(x: 1.5) }
            }
            .foregroundStyle(.white)
            .frame(width: Self.width, height: Self.width)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .shadow(color: Color.cartuccia.opacity(problem == nil ? 0.55 : 0), radius: hover ? 10 : 6, y: 2)
        .scaleEffect(hover && problem == nil ? 1.06 : 1)
        .opacity(problem == nil ? 1 : 0.6)
        .disabled(busy || plan == nil)
        .onHover { h in withAnimation(.smooth(duration: 0.15)) { hover = h } }
        .accessibilityLabel("Gioca")
        .help(problem.map(GameLauncher.explain)
              ?? (player.map { L("Gioca: avvia sul Thor con \($0) e mostra lo schermo sul Mac") } ?? "Gioca"))
        .task(id: device.connectedDevice?.serial) {
            if let c = device.client { await launcher.load(c) }
        }
    }

    /// Stessa conferma del doppio clic sul gioco (con «Avvia con:» se ci sono più emulatori).
    func play(stream: Bool) {
        guard let c = device.client else { return }
        Task { await launcher.confirmAndPlay(item, client: c) }
    }
}
