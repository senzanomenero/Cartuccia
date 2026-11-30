import SwiftUI
import ADBKit
import CartucciaCore

/// «App sul Thor» (dalla scheda Emulatori): TUTTE le app scaricate (`pm list packages -3`), non solo gli
/// emulatori, con lo spazio che occupano (`dumpsys diskstats`). Niente in automatico: per ogni app si sceglie
/// «Disinstalla» (`pm uninstall`: via anche i dati), poi Conferma → riepilogo. La cache di una singola app NON si può svuotare
/// via ADB (a `pm clear --cache-only` manca INTERNAL_DELETE_CACHE_FILES: Android ignora la richiesta e non risponde mai):
/// «Apri sul Thor» porta alla pagina dell'app nelle Impostazioni, dove lo fa l'utente.
/// Le app di sistema non compaiono (non si possono togliere). Cocoon non si disinstalla da qui: è la schermata Home.
@MainActor final class AppsModel: ObservableObject {
    static let shared = AppsModel()

    struct App: Identifiable, Hashable {
        let id: String            // nome del pacchetto
        let name: String
        let code: Int64
        let data: Int64
        let cache: Int64
        let installer: String
        var version = ""
        var updated: Date?
        var total: Int64 { code + data }
        /// Da dove arriva (e quindi dove si aggiorna).
        var source: Source {
            switch installer {
            case "com.android.vending": return .play
            case "dev.imranr.obtainium": return .obtainium
            case "app.morphe.manager": return .morphe
            default: return .apk
            }
        }
        var kind: Kind { AppsModel.kind(id) }
        var blocked: String? { id == "rip.moth.cocoonshell" ? L("È la schermata Home del Thor") : nil }
    }
    enum Kind: Int, CaseIterable { case emulator, tool, other
        var title: String { [L("Emulatori"), L("Frontend e strumenti"), L("Altre app")][rawValue] }
    }
    enum Action: String { case uninstall
        var label: String { L("Disinstalla") }
    }
    enum Phase: Equatable { case list, confirming, running, done }
    enum Source { case play, obtainium, morphe, apk
        var label: String { switch self { case .play: L("Play Store"); case .obtainium: L("Obtainium"); case .morphe: L("Morphe"); case .apk: "APK" } }
    }
    /// Stato dell'aggiornamento: dal catalogo degli emulatori (Cartuccia aggiorna da sé) o dalla pagina del Play Store.
    enum Update: Equatable { case checking, latest, available(String), emulator(String), unknown(String) }

    @Published var apps: [App] = []
    @Published private(set) var loading = false
    @Published var pageOpen = false
    @Published var phase: Phase = .list
    @Published var chosen: [String: Action] = [:]
    @Published private(set) var report: [String] = []
    /// Nessuna operazione riuscita: la prima riga del resoconto non è «Fatto» in verde.
    @Published private(set) var reportFailed = false
    @Published private(set) var step = ""
    @Published private(set) var updates: [String: Update] = [:]
    @Published var onlyUpdates = false
    /// App di cui si è aperta la pagina dello Store sul Thor: si guarda se l'aggiornamento arriva (`watchUpdate`).
    @Published private(set) var watching: Set<String> = []
    func hasUpdate(_ id: String) -> Bool {
        switch updates[id] { case .available?, .emulator?: return true; default: return false }
    }
    var updatableCount: Int { updates.values.filter { if case .available = $0 { return true }; if case .emulator = $0 { return true }; return false }.count }

    /// Nome vero (dall'APK) se già letto, altrimenti quello ricavato dal pacchetto.
    func title(_ a: App) -> String {
        // PokeDaisy è la base di PokeLock e nell'APK ha lo stesso nome: si distinguono col nome noto
        if a.id == "com.pokedaisy.app" { return a.name }
        return AppIconStore.shared.labels[a.id] ?? a.name
    }

    nonisolated static let emulators: Set<String> = ["dev.eden.eden_emulator", "xyz.aethersx2.android", "com.retroarch.aarch64", "com.retroarch",
        "org.ppsspp.ppsspp", "org.ppsspp.ppssppgold", "org.dolphinemu.dolphinemu", "info.cemu.cemu", "me.magnum.melondualds",
        "com.github.stenzek.duckstation", "io.github.lime3ds.android", "io.github.azahar_emu.azahar", "app.gamenative",
        "com.pokelock.app", "com.pokedaisy.app", "io.github.borked3ds.android"]
    nonisolated static let tools: Set<String> = ["rip.moth.cocoonshell", "dev.imranr.obtainium", "com.odin.gameassistant", "ru.zdevs.zarchiver",
        "com.medhaapps.wififtpserver", "james.dsp", "com.moonbench.bifrost", "com.aure.clustertune", "com.feralai.o2ptweaks",
        "app.morphe.manager", "app.nanostack.pixelguide", "org.es_de.frontend"]
    nonisolated static func kind(_ pkg: String) -> Kind { emulators.contains(pkg) ? .emulator : tools.contains(pkg) ? .tool : .other }

    /// Nomi leggibili: Android non dà l'etichetta senza leggere l'APK; per le app note un nome, per le altre il pacchetto
    /// ripulito («com.x8bit.bitwarden» → «Bitwarden»).
    static func displayName(_ pkg: String) -> String {
        let known: [String: String] = [
            "org.telegram.messenger": L("Telegram"), "com.google.android.gm": L("Gmail"), "app.morphe.android.youtube": L("YouTube (Morphe)"),
            "app.morphe.manager": L("Morphe Manager"), "com.x8bit.bitwarden": L("Bitwarden"), "com.google.android.apps.bard": L("Gemini"),
            "ru.zdevs.zarchiver": L("ZArchiver"), "dev.imranr.obtainium": L("Obtainium"), "rip.moth.cocoonshell": L("Cocoon"),
            "com.medhaapps.wififtpserver": L("WiFi FTP Server"), "james.dsp": L("JamesDSP"), "com.blueskysoft.colorwidgets": L("Color Widgets"),
            "colorwidgets.ios.widget.topwidgets": L("Top Widgets"), "com.google.android.safetycore": L("Android System SafetyCore"),
            "com.google.android.contactkeys": L("Android System Key Verifier"), "com.google.android.verifier": L("Verifica app di Google"),
            "app.revanced.android.gms": L("GmsCore (ReVanced)"), "com.t6requiem.bo2arm": L("BO2 (port)"), "com.antutu.ABenchMark": L("AnTuTu"),
            "com.feralai.o2ptweaks": L("O2P Tweaks"), "com.moonbench.bifrost": L("Bifrost"), "com.aure.clustertune": L("ClusterTune"),
            "app.nanostack.pixelguide": L("Pixel Guide"), "com.theboisclub.pokemonred": L("Pokémon Red (port)"),
            "io.github.lime3ds.android": L("Lime3DS"), "app.gamenative": L("GameNative"), "com.pokelock.app": L("PokeLock"),
            "com.pokedaisy.app": L("PokeDaisy"), "com.odin.gameassistant": L("Game Assistant")]
        if let k = known[pkg] { return k }
        let c = CleanupModel.appName(pkg)
        if c != pkg { return c }
        if pkg.hasPrefix("org.chromium.webapk") { return L("App web (Chrome)") }
        let skip: Set<String> = ["com", "org", "app", "android", "io", "github", "dev", "net", "me", "ru", "info", "aarch64", "frontpage"]
        let part = pkg.split(separator: ".").map(String.init).last { !skip.contains($0) } ?? pkg
        return part.prefix(1).uppercased() + part.dropFirst()
    }

    var chosenApps: [App] { apps.filter { chosen[$0.id] != nil } }
    var uninstallCount: Int { chosen.values.filter { $0 == .uninstall }.count }
    var freedEstimate: Int64 {
        chosenApps.map(\.total).reduce(0, +)
    }
    var totalSize: Int64 { apps.map(\.total).reduce(0, +) }

    /// Elenco e dimensioni: due comandi in sola lettura.
    func load(client c: ADBClient) async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let list = (try? await c.background { try $0.run("pm list packages -3 -i ; true") }) ?? ""
        guard list.contains("package:") else { return }     // Thor scollegato: resta l'elenco di prima
        let stats = (try? await c.background { try $0.run("dumpsys diskstats ; true") }) ?? ""
        let vers = (try? await c.background { try $0.run("for p in $(pm list packages -3 | cut -d: -f2); do echo \"@@$p\"; dumpsys package \"$p\" 2>/dev/null | grep -E 'versionName=|lastUpdateTime=' | head -2; done ; true") }) ?? ""
        var version: [String: (String, Date?)] = [:]
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"; df.locale = Locale(identifier: "en_US_POSIX")
        var cur = ""
        for raw in vers.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("@@") { cur = String(line.dropFirst(2)); version[cur] = ("", nil) }
            else if line.hasPrefix("versionName=") { version[cur]?.0 = String(line.dropFirst(12)) }
            else if line.hasPrefix("lastUpdateTime=") { version[cur]?.1 = df.date(from: String(line.dropFirst(15))) }
        }
        var installers: [String: String] = [:]
        for line in list.split(separator: "\n") {
            let parts = line.split(separator: " ")
            guard let p = parts.first, p.hasPrefix("package:") else { continue }
            installers[String(p.dropFirst(8))] = parts.dropFirst().first.map { String($0.split(separator: "=").last ?? "") } ?? ""
        }
        func array(_ key: String) -> [String] {
            guard let line = stats.split(separator: "\n").first(where: { $0.hasPrefix(key + ": [") }) else { return [] }
            return line.dropFirst(key.count + 3).dropLast().split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) }
        }
        let names = array("Package Names"), code = array("App Sizes"), data = array("App Data Sizes"), cache = array("Cache Sizes")
        var size: [String: (Int64, Int64, Int64)] = [:]
        for (i, n) in names.enumerated() where i < code.count && i < data.count && i < cache.count {
            size[n] = (Int64(code[i]) ?? 0, Int64(data[i]) ?? 0, Int64(cache[i]) ?? 0)
        }
        apps = installers.map { pkg, inst in
            let s = size[pkg] ?? (0, 0, 0)
            return App(id: pkg, name: Self.displayName(pkg), code: s.0, data: s.1, cache: s.2, installer: inst,
                       version: version[pkg]?.0 ?? "", updated: version[pkg]?.1)
        }
        .sorted { $0.total > $1.total }
        chosen = chosen.filter { k, _ in apps.contains { $0.id == k } }
        let iconList = apps.map { (pkg: $0.id, stamp: $0.version.isEmpty ? "0" : $0.version.replacingOccurrences(of: "/", with: "-")) }
        Task { await AppIconStore.shared.load(client: c, apps: iconList) }
        Task { await checkUpdates() }
    }

    /// Pagina pubblica di un'app sul Play Store (sostituita nei test).
    var fetchPlayPage: @Sendable (String) async -> String = { id in
        (try? await URLSession.shared.data(for: PlayStore.request(id))).map { String(decoding: $0.0, as: UTF8.self) } ?? ""
    }
    /// Versioni lette dal Play Store in questa sessione (solo dopo il clic dell'utente).
    private var playVersions: [String: Update] = [:]
    @Published private(set) var checkingPlay = false
    /// Avanzamento ed esito dell'ultimo controllo sul Play Store (per il riquadro della pagina).
    struct PlayCheck: Equatable { var date = Date(); var done = 0, total = 0, ready = 0, current = 0, hidden = 0, failed = 0 }
    @Published private(set) var playCheck: PlayCheck?
    var playCount: Int { apps.filter { $0.source == .play }.count }

    /// Solo su clic: manda a Google i nomi delle app installate dal Play Store, per leggerne la pagina pubblica.
    func checkPlayStore() async {
        guard !checkingPlay else { return }
        checkingPlay = true
        defer { checkingPlay = false }
        playCheck = PlayCheck(total: playCount)
        await checkUpdates(play: true)
        playCheck?.date = Date()
    }

    /// Aggiornamenti (sola lettura): emulatori dal catalogo di Cartuccia, Obtainium/Morphe/APK si controllano nelle loro app.
    /// `play`: anche le app del Play Store (pagina pubblica dell'app, versione non sempre pubblicata). MAI da solo.
    func checkUpdates(play askPlay: Bool = false) async {
        let emu = Dictionary(EmulatorUpdater.shared.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var play: [App] = []
        for a in apps {
            if let it = emu[a.id] {
                switch it.state {
                case .update(let r): updates[a.id] = .emulator(r.version)
                case .current, .newer: updates[a.id] = .latest
                default: updates[a.id] = .unknown(L("controllo degli emulatori"))
                }
            } else if a.source == .play {
                if askPlay { updates[a.id] = .checking; play.append(a) }
                else { updates[a.id] = playVersions[a.id] ?? .unknown(L("Play Store non ancora controllato")) }
            } else {
                updates[a.id] = .unknown(a.source == .apk ? L("installata da file APK") : L("si aggiorna in \(a.source.label)"))
            }
        }
        let fetch = fetchPlayPage
        await withTaskGroup(of: (String, String, String?, Bool).self) { g in
            var it = play.makeIterator()
            func add() -> Bool {
                guard let a = it.next() else { return false }
                let id = a.id, mine = a.version
                g.addTask {
                    let html = await fetch(id)
                    return (id, mine, PlayStore.version(html: html), html.isEmpty)
                }
                return true
            }
            for _ in 0..<4 { _ = add() }
            for await (id, mine, latest, unreachable) in g {
                if let latest {
                    updates[id] = EmulatorUpdates.compare(installed: mine, latest: latest) == .update ? .available(latest) : .latest
                } else {
                    updates[id] = .unknown(unreachable ? L("Play Store non raggiungibile") : L("il Play Store non pubblica la versione"))
                }
                playCheck?.done += 1
                switch updates[id] {
                case .available?: playCheck?.ready += 1
                case .latest?: playCheck?.current += 1
                default: if unreachable { playCheck?.failed += 1 } else { playCheck?.hidden += 1 }
                }
                playVersions[id] = updates[id]
                _ = add()
            }
        }
    }

    /// Apre sul Thor la pagina dell'app nelle Impostazioni di Android (Spazio di archiviazione → Svuota cache).
    /// Solo apertura: Cartuccia non tocca nulla al posto dell'utente.
    /// Uscendo, la pagina si chiude da sola (`no-history`): lasciata aperta per ore, sul Thor è andata in ciclo e teneva la
    /// CPU al 250 % anche a schermo spento.
    func openSettings(_ a: App, client c: ADBClient) async {
        let uri = AndroidShell.quote("package:" + a.id)
        _ = try? await c.background {
            try $0.run("input keyevent KEYCODE_WAKEUP; am start -a android.settings.APPLICATION_DETAILS_SETTINGS -d \(uri) --activity-no-history --activity-exclude-from-recents >/dev/null 2>&1 ; true")
        }
    }

    /// Apre sul Thor il posto dove si aggiorna l'app (pagina del Play Store, Obtainium, Morphe). Non installa nulla.
    func openStore(_ a: App, client c: ADBClient) async {
        let q = AndroidShell.quote(a.id)
        let cmd: String
        switch a.source {
        case .play: cmd = "am start -a android.intent.action.VIEW -d \(AndroidShell.quote("market://details?id=" + a.id)) -p com.android.vending"
        case .obtainium: cmd = "monkey -p dev.imranr.obtainium -c android.intent.category.LAUNCHER 1"
        case .morphe: cmd = "monkey -p app.morphe.manager -c android.intent.category.LAUNCHER 1"
        case .apk: cmd = "monkey -p \(q) -c android.intent.category.LAUNCHER 1"
        }
        _ = try? await c.background { try $0.run(cmd + " >/dev/null 2>&1 ; true") }
        watchUpdate(a.id, client: c)
    }

    /// Dopo «Aggiorna»/«Verifica»: ogni 4 s (fino a 20 minuti) si rilegge la data di aggiornamento dell'app sul Thor;
    /// quando cambia, la riga si aggiorna da sola (versione nuova, ✓) senza uscire dalla pagina.
    func watchUpdate(_ id: String, client c: ADBClient) {
        guard !watching.contains(id), let before = apps.first(where: { $0.id == id }) else { return }
        watching.insert(id)
        let q = AndroidShell.quote(id)
        Task {
            defer { watching.remove(id) }
            let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"; df.locale = Locale(identifier: "en_US_POSIX")
            for _ in 0..<300 {
                try? await Task.sleep(for: .seconds(4))
                let out = (try? await c.background { try $0.run("dumpsys package \(q) 2>/dev/null | grep -E 'versionName=|lastUpdateTime=' | head -2 ; true") }) ?? ""
                var ver = "", date: Date?
                for raw in out.split(separator: "\n") {
                    let l = raw.trimmingCharacters(in: .whitespaces)
                    if l.hasPrefix("versionName=") { ver = String(l.dropFirst(12)) }
                    if l.hasPrefix("lastUpdateTime=") { date = df.date(from: String(l.dropFirst(15))) }
                }
                guard let date, date != before.updated || (!ver.isEmpty && ver != before.version) else { continue }
                if let i = apps.firstIndex(where: { $0.id == id }) { apps[i].version = ver; apps[i].updated = date }
                switch updates[id] {
                case .available(let latest)?:
                    updates[id] = EmulatorUpdates.compare(installed: ver, latest: latest) == .update ? .available(latest) : .latest
                default: updates[id] = .latest
                }
                playVersions[id] = updates[id]
                SplashSound.play("confirm", volume: 0.5, setting: "toolSounds")
                return
            }
        }
    }

    func cancel() { chosen = [:]; phase = .list }

    func run(client c: ADBClient) async {
        let todo = chosenApps
        guard !todo.isEmpty else { return }
        phase = .running
        report = []
        var ok = 0, freed: Int64 = 0, failed: [String] = []
        for a in todo {
            guard let act = chosen[a.id], a.blocked == nil else { continue }
            step = "\(act.label): \(title(a))"
            let cmd = "pm uninstall \(AndroidShell.quote(a.id)) 2>&1"
            let out = (try? await c.background { try $0.shell(cmd, timeout: 120).output }) ?? ""
            if out.isEmpty, !(await c.isAlive()) {
                failed.append(L("Il Thor si è scollegato: le operazioni rimaste non sono state fatte."))
                break
            }
            if out.contains("Success") {
                ok += 1; freed += a.total
            } else {
                failed.append("\(title(a)): \(out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L("nessuna risposta") : out.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
        }
        reportFailed = ok == 0
        report = [ok == 0 ? L("Niente è stato cambiato")
                          : L("Fatto: \(ok) \(ok == 1 ? L("operazione") : L("operazioni")) · circa \(fmtSize(freed)) liberati")] + failed
        chosen = [:]
        phase = .done
        SplashSound.play("trash-empty", volume: 0.7, setting: "toolSounds")
        await load(client: c)
    }
}

/// Pagina «App sul Thor»: a sinistra i gruppi, al centro le app con la scelta sempre in vista
/// (Apri sul Thor | Disinstalla), sotto Conferma → riepilogo. Nella veste delle pagine del Thor.
struct AppsPage: View {
    @ObservedObject var model = AppsModel.shared
    @EnvironmentObject var device: DeviceManager
    let close: () -> Void
    @State private var filter: AppsModel.Kind? = nil
    @State private var width: CGFloat = 820
    @ObservedObject private var drivers = DriverCheck.shared

    /// Le card in alto e le app usano le stesse colonne: due, una sola se la finestra è stretta.
    var columns: Int { width - 56 >= 2 * 390 + 10 ? 2 : 1 }

    @ViewBuilder var topCards: some View {
        let layout = columns == 2 ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 8))
        layout {
            if drivers.status != nil { DriverRow().frame(maxWidth: .infinity, maxHeight: .infinity) }
            if model.playCount > 0 { PlayStoreRow(model: model).frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .fixedSize(horizontal: false, vertical: true)      // stessa altezza: quella della più alta
    }

    @ObservedObject var icons = AppIconStore.shared
    var shown: [AppsModel.App] {
        model.apps.filter { (filter == nil || $0.kind == filter) && (!model.onlyUpdates || model.hasUpdate($0.id)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Button { model.cancel(); close() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: 15, weight: .bold))
                        Text("Ayn Thor").font(.system(.title3, design: .rounded).weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(.white.opacity(0.08))).contentShape(Capsule())
                }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                Text("App e aggiornamenti · \(model.apps.count) app · \(fmtSize(model.totalSize))").font(.callout).foregroundStyle(.white.opacity(0.5))
                Spacer()
                if model.loading { ProgressView().controlSize(.small) }
                Button { if let c = device.client { Task { await model.load(client: c) } } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).foregroundStyle(.white.opacity(0.7)).disabled(model.loading || model.phase == .running)
                    .iconHelp(L("Ricarica l'elenco"))
            }
            .padding(.horizontal, 28)
            topCards.padding(.horizontal, 28)
            HStack(spacing: 6) {
                chip(L("Tutte"), count: model.apps.count, on: filter == nil && !model.onlyUpdates) { filter = nil; model.onlyUpdates = false }
                ForEach(AppsModel.Kind.allCases, id: \.self) { k in
                    chip(k.title, count: model.apps.filter { $0.kind == k }.count, on: filter == k && !model.onlyUpdates) { filter = k; model.onlyUpdates = false }
                }
                Spacer()
                if EmulatorUpdater.shared.updatable.count > 1 {
                    Button("Aggiorna tutti gli emulatori") {
                        if let c = device.client { Task { await EmulatorUpdater.shared.updateAll(client: c); await model.checkUpdates() } }
                    }
                    .controlSize(.small).disabled(EmulatorUpdater.shared.busy)
                    .help("Scarica le nuove versioni dalle fonti ufficiali e le installa: salvataggi e impostazioni restano")
                }
                if model.updatableCount > 0 {
                    Button { filter = nil; model.onlyUpdates.toggle() } label: {
                        Label("Da aggiornare  \(model.updatableCount)", systemImage: "arrow.down.circle.fill").font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .foregroundStyle(model.onlyUpdates ? Color(hex: 0x231C52) : ThorHome.yellow)
                            .background(Capsule().fill(model.onlyUpdates ? ThorHome.yellow : ThorHome.yellow.opacity(0.14)))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                } else if model.updates.values.contains(.checking) {
                    HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("controllo gli aggiornamenti…").font(.caption) }
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            .padding(.horizontal, 28)
            if model.phase == .done {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(model.report.enumerated()), id: \.offset) { i, r in
                        Text(r).font(i == 0 ? .callout.weight(.semibold) : .caption)
                            .foregroundStyle(i == 0 && !model.reportFailed ? Color(hex: 0x9BE7B4) : Color(hex: 0xFF8A8A))
                    }
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.06)))
                .padding(.horizontal, 28)
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: columns), spacing: 10) {
                    ForEach(shown) { a in AppRow(app: a, model: model) }
                }
                .padding(.horizontal, 28).padding(.bottom, 8)
            }
            .scrollIndicators(.never)
            if model.phase == .confirming { confirmPanel.padding(.horizontal, 28).transition(.move(edge: .bottom).combined(with: .opacity)) }
            else if model.phase == .running {
                HStack(spacing: 10) { ProgressView().controlSize(.small); Text(model.step).font(.callout).foregroundStyle(.white.opacity(0.8)) }
                    .padding(.horizontal, 28)
            } else {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("«Aggiorna» e «Verifica» aprono sul Thor la pagina dello Store: l'aggiornamento si conferma lì.",
                              systemImage: "arrow.up.forward.app").font(.caption).foregroundStyle(.white.opacity(0.6))
                        Text("«Apri sul Thor» mostra la pagina dell'app nelle Impostazioni: la cache si svuota da lì.")
                            .font(.caption).foregroundStyle(.white.opacity(0.5))
                        Text("Gli emulatori invece li aggiorna Cartuccia. Le app di sistema non compaiono: non si possono togliere.")
                            .font(.caption).foregroundStyle(.white.opacity(0.4))
                    }
                    Spacer()
                    ConfirmButton(count: model.chosen.count, size: model.freedEstimate, enabled: !model.chosen.isEmpty, unit: L("operazioni"), unitOne: L("operazione"),
                                  icon: AnyView(Image(systemName: "square.grid.2x2.fill").font(.system(size: 20)).foregroundStyle(SavesLogo.cream))) {
                        withAnimation(.smooth(duration: 0.3)) { model.phase = .confirming }
                    }
                }
                .padding(.horizontal, 28)
            }
        }
        .padding(.bottom, 18)
        .fontDesign(.rounded)
        .background(GeometryReader { g in
            Color.clear.onAppear { width = g.size.width }.onChange(of: g.size.width) { _, w in width = w }
        })
        .task(id: device.client?.serial) { if let c = device.client, model.apps.isEmpty { await model.load(client: c) } }
    }

    func chip(_ title: String, count: Int, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("\(title)  \(count)").font(.caption.weight(.semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .foregroundStyle(on ? .white : .white.opacity(0.6))
                .background(Capsule().fill(on ? Color.cartuccia : .white.opacity(0.07)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Riepilogo: le disinstallazioni tolgono anche i dati (salvataggi interni all'app compresi) e non si annullano.
    var confirmPanel: some View {
        let un = model.chosenApps.filter { model.chosen[$0.id] == .uninstall }
        let danger = !un.isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            if danger {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ThorHome.yellow)
                    Text("\(un.count) \(un.count == 1 ? L("app verrà disinstallata") : L("app verranno disinstallate")) con i loro dati, per sempre")
                        .font(.headline).foregroundStyle(.white)
                }
                Text(un.map { model.title($0) }.joined(separator: " · ")).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                if un.contains(where: { $0.kind == .emulator }) {
                    Text("Attenzione: tra queste ci sono emulatori. I salvataggi e le impostazioni tenuti DENTRO l'app (es. in Android/data) spariscono con lei.")
                        .font(.caption).foregroundStyle(Color(hex: 0xFFD27A)).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Button("Torna indietro") { withAnimation { model.phase = .list } }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
                Spacer()
                Button {
                    guard let c = device.client else { return }
                    Task { await model.run(client: c) }
                } label: {
                    Text("Disinstalla per sempre").font(.callout.weight(.semibold))
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background(Capsule().fill(danger ? ThorHome.red : Color.cartuccia)).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke((danger ? ThorHome.red : Color.cartuccia).opacity(0.6)))
    }
}

/// Controllo sul Play Store: SOLO su clic (i nomi delle app vanno a Google). Stessa veste della riga del driver di Eden;
/// dopo il controllo mostra l'esito e il pulsante per ripeterlo.
struct PlayStoreRow: View {
    @ObservedObject var model: AppsModel

    /// Esito in parole: riga breve e colore (il dettaglio completo è nel suggerimento).
    var status: (text: String, color: Color) {
        let quiet = Color.white.opacity(0.6)
        guard let c = model.playCheck else { return (L("\(model.playCount) app · nomi a Google solo al clic"), quiet) }
        if model.checkingPlay { return (L("Controllo \(c.done) di \(c.total)…"), quiet) }
        if c.total > 0, c.failed == c.total { return (L("Non raggiungibile: riprova"), Color(hex: 0xFF8A8A)) }
        var parts = [c.ready == 0 ? L("nessun aggiornamento") : c.ready == 1 ? L("1 aggiornamento") : L("\(c.ready) aggiornamenti")]
        if c.current > 0 { parts.append(L("aggiornate: \(c.current)")) }
        var rest: [String] = []
        if c.hidden > 0 { rest.append(L("senza versione: \(c.hidden)")) }
        if c.failed > 0 { rest.append(L("non raggiungibili: \(c.failed)")) }
        // al massimo due righe, mai spezzate a metà: prima l'esito, sotto ciò che non si è potuto leggere
        return ([parts, rest].filter { !$0.isEmpty }.map { $0.joined(separator: " · ") }.joined(separator: "\n"), c.ready > 0 ? ThorHome.yellow : (c.failed > 0 ? quiet : Color(hex: 0x9BE7B4)))
    }

    var detail: String {
        guard let c = model.playCheck, !model.checkingPlay else { return "" }
        return status.text + "\n" + L("controllato alle \(c.date.formatted(date: .omitted, time: .shortened))")
            + (c.hidden > 0 ? "\n" + L("Senza versione: lo Store non la pubblica, «Verifica» apre la pagina sul Thor.") : "")
    }

    var body: some View {
        let ready = (model.playCheck?.ready ?? 0) > 0 && !model.checkingPlay
        HStack(spacing: 12) {
            Image(systemName: "storefront.fill").font(.system(size: 19)).foregroundStyle(SavesLogo.cream).frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text("Aggiornamenti dal Play Store").font(.callout.weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.85)
                Text(status.text).font(.caption).foregroundStyle(status.color).lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
            }
            .help(detail)
            Spacer(minLength: 8)
            if model.checkingPlay { ProgressView().controlSize(.small).tint(.white) }
            Button { Task { await model.checkPlayStore() } } label: {
                Label(model.playCheck == nil ? L("Controlla ora") : L("Ricontrolla"),
                      systemImage: model.playCheck == nil ? "magnifyingglass" : "arrow.clockwise")
                    .font(.callout.weight(.semibold)).lineLimit(1)
                    .padding(.horizontal, 13).padding(.vertical, 6)
                    .foregroundStyle(Color(hex: 0x231C52))
                    .background(Capsule().fill(SavesLogo.cream))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain).fixedSize()
            .disabled(model.checkingPlay || model.loading).opacity(model.checkingPlay || model.loading ? 0.45 : 1)
            .help("Legge la pagina pubblica di ogni app installata dal Play Store: i nomi delle app vengono inviati a Google. Succede solo quando premi qui.")
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ready ? ThorHome.yellow.opacity(0.08) : .white.opacity(0.05)))
        .overlay(PlayBorder(mode: model.checkingPlay ? .scanning : model.playCheck == nil ? .idle : .still))
    }
}

/// Bordo sottile a quattro colori che gira lungo il perimetro: piano finché non si è mai controllato, più vivace durante
/// il controllo, fermo dopo (e sempre con «Riduci movimento»; piano si ferma anche con la finestra non attiva).
/// Core Animation: ridisegnarlo da SwiftUI a ogni fotogramma costava il 24% di CPU, così l'app non lavora.
struct PlayBorder: View {
    enum Mode { case idle, scanning, still
        /// Secondi per giro.
        var period: Double? { switch self { case .idle: 7.5; case .scanning: 2.8; case .still: nil } }
    }
    let mode: Mode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var active

    static func period(_ mode: Mode, reduceMotion: Bool, active: Bool) -> Double? {
        reduceMotion || (mode == .idle && !active) ? nil : mode.period
    }

    var body: some View {
        PlayBorderLayer(period: Self.period(mode, reduceMotion: reduceMotion, active: active != .inactive))
            .opacity(mode == .still ? 0.35 : 0.5)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Cerchio di colori (gradiente conico) che ruota sotto una maschera a forma di bordo.
struct PlayBorderLayer: NSViewRepresentable {
    let period: Double?
    func makeNSView(context: Context) -> Canvas { Canvas() }
    func updateNSView(_ v: Canvas, context: Context) { v.period = period }

    final class Canvas: NSView {
        let wheel = CAGradientLayer()
        private let edge = CAShapeLayer()
        var period: Double? { didSet { if period != oldValue { spin() } } }

        static let colors: [CGColor] = [0x4285F4, 0xEA4335, 0xFBBC05, 0x34A853, 0x4285F4].map { NSColor(Color(hex: $0)).cgColor }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            wheel.type = .conic
            wheel.colors = Self.colors
            wheel.startPoint = CGPoint(x: 0.5, y: 0.5); wheel.endPoint = CGPoint(x: 1, y: 0.5)
            edge.fillColor = nil; edge.strokeColor = NSColor.black.cgColor; edge.lineWidth = 1.25
            layer?.addSublayer(wheel)
            layer?.mask = edge
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let side = hypot(bounds.width, bounds.height)
            wheel.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            wheel.position = CGPoint(x: bounds.midX, y: bounds.midY)
            edge.frame = bounds
            edge.path = RoundedRectangle(cornerRadius: 14, style: .continuous).path(in: bounds.insetBy(dx: 0.625, dy: 0.625)).cgPath
            CATransaction.commit()
        }

        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); spin() }

        /// Riparte (o si ferma) dall'angolo che si vede in quel momento: nessuno scatto al cambio di ritmo.
        func spin() {
            let now = (wheel.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double) ?? 0
            wheel.removeAnimation(forKey: "spin")
            CATransaction.begin(); CATransaction.setDisableActions(true)
            wheel.setAffineTransform(CGAffineTransform(rotationAngle: now))
            CATransaction.commit()
            guard let period else { return }
            let a = CABasicAnimation(keyPath: "transform.rotation.z")
            a.fromValue = now; a.toValue = now - 2 * .pi      // senso orario
            a.duration = period; a.repeatCount = .infinity; a.isRemovedOnCompletion = false
            wheel.add(a, forKey: "spin")
        }
    }
}

/// Una app: iniziale su riquadro, nome, pacchetto, dimensioni e la scelta sempre visibile.
private struct AppRow: View {
    let app: AppsModel.App
    @ObservedObject var model: AppsModel
    @ObservedObject var icons = AppIconStore.shared
    @ObservedObject var emu = EmulatorUpdater.shared
    @EnvironmentObject var device: DeviceManager
    @State private var hover = false

    var tint: Color { [ThorHome.blue, Color.cartuccia, Color(hex: 0x5C5294)][app.kind.rawValue] }

    var body: some View {
        let pick = model.chosen[app.id]
        HStack(spacing: 12) {
            AppIconView(pkg: app.id, name: model.title(app), tint: tint)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(model.title(app)).font(.callout.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    updateBadge
                }
                Text(([app.version.isEmpty ? nil : app.version, app.source.label,
                       app.updated.map { L("agg. ") + $0.formatted(.dateTime.day().month(.abbreviated).year(.twoDigits)) }].compactMap { $0 })
                    .joined(separator: " · "))
                    .font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                Text("\(fmtSize(app.total)) · dati \(app.data > 0 ? fmtSize(app.data) : L("nessuno")) · cache \(app.cache > 0 ? fmtSize(app.cache) : L("vuota"))")
                    .font(.caption2).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
            }
            .help("\(app.id)\n" + updateHelp)
            Spacer(minLength: 4)
            HStack(spacing: 2) {
                seg(L("Apri sul Thor"), on: false, color: ThorHome.green, enabled: device.client != nil) {
                    if let c = device.client { Task { await model.openSettings(app, client: c) } }
                }
                .help(L("Apre sul Thor la pagina dell'app: da lì Spazio di archiviazione → Svuota cache"))
                seg(L("Disinstalla"), on: pick == .uninstall, color: ThorHome.red, enabled: app.blocked == nil) { toggle(.uninstall) }
                    .help(app.blocked.map { "\($0): non si disinstalla da qui" } ?? "")
            }
            .fixedSize()
            .padding(2).background(Capsule().fill(.white.opacity(0.08)))
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(pick == .uninstall ? ThorHome.red.opacity(0.12)  : .white.opacity(hover ? 0.09 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .stroke(pick == .uninstall ? ThorHome.red.opacity(0.6)  : .white.opacity(0.08)))
        .onHover { hover = $0 }
        .disabled(model.phase == .running || model.phase == .confirming)
    }

    var updateHelp: String {
        switch model.updates[app.id] {
        case .available(let v)?: return L("Sul Play Store c'è la \(v): «Aggiorna» apre la sua pagina SUL THOR, dove si tocca «Aggiorna»")
        case .emulator(let v)?: return L("Nuova versione \(v) dalla fonte ufficiale: Cartuccia la scarica e la installa (i dati restano)")
        case .latest?: return L("Aggiornata")
        case .unknown(let why)?: return L("Versione più recente non nota (\(why))") + (app.source == .apk ? "" : L(": «Verifica» apre sul Thor la pagina dove controllare"))
        default: return ""
        }
    }

    /// Aggiornamento in vista accanto al nome: «Aggiorna» (emulatori: lo fa Cartuccia; Play Store: apre la pagina sul Thor).
    @ViewBuilder var updateBadge: some View {
        if model.watching.contains(app.id), model.updates[app.id] != .latest {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text("Aggiorna sul Thor…").font(.caption2.weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(ThorHome.yellow)
            .help("Cartuccia controlla da sola: appena il Thor finisce l'aggiornamento la riga si aggiorna")
        } else {
            updateBadgeCore
        }
    }

    @ViewBuilder var updateBadgeCore: some View {
        switch model.updates[app.id] {
        case .available(let v)?:
            Button { if let c = device.client { Task { await model.openStore(app, client: c) } } } label: { badge(L("Aggiorna · \(v)"), icon: "arrow.up.forward.app.fill") }
                .buttonStyle(.plain)
        case .emulator(let v)?:
            if case .working(let what, _)? = emu.items.first(where: { $0.id == app.id })?.state {
                Text(what).font(.caption2).foregroundStyle(ThorHome.yellow).lineLimit(1)
            } else {
                Button { if let c = device.client { Task { await emu.update(app.id, client: c); await model.checkUpdates() } } } label: {
                    badge(L("Aggiorna · \(v)"), icon: "arrow.down.circle.fill")
                }
                .buttonStyle(.plain).disabled(emu.busy)
            }
        case .latest?:
            Image(systemName: "checkmark.seal.fill").font(.system(size: 11)).foregroundStyle(ThorHome.green.opacity(0.8))
        case .unknown?: if app.source != .apk {
            // Versione non pubblicata: «Verifica» apre sul Thor la pagina dello Store (o Obtainium/Morphe) per vedere se c'è.
            Button { if let c = device.client { Task { await model.openStore(app, client: c) } } } label: {
                Label("Verifica", systemImage: "arrow.up.forward.app").font(.caption2.weight(.bold)).lineLimit(1)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().stroke(.white.opacity(0.35)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        default:
            EmptyView()
        }
    }

    func badge(_ t: String, icon: String) -> some View {
        Label(t, systemImage: icon).font(.caption2.weight(.bold)).lineLimit(1)
            .foregroundStyle(Color(hex: 0x231C52))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(ThorHome.yellow))
    }

    func toggle(_ a: AppsModel.Action) {
        model.chosen[app.id] = model.chosen[app.id] == a ? nil : a
        if model.phase == .done { model.phase = .list }
    }

    func seg(_ label: String, on: Bool, color: Color, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.caption.weight(.semibold))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .foregroundStyle(on ? .white : .white.opacity(enabled ? 0.6 : 0.2))
                .background(Capsule().fill(on ? color : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).disabled(!enabled)
    }
}
