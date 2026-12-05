import SwiftUI
import ADBKit
import CartucciaCore

/// Stato del Thor per il cruscotto: batteria, temperature, app installate. Si aggiorna ogni minuto da collegato.
@MainActor
final class ThorStatus: ObservableObject {
    static let shared = ThorStatus()

    struct App: Identifiable, Hashable { let id: String; let name: String; let role: String; let version: String }

    @Published private(set) var battery: Int?
    @Published private(set) var charging = false
    @Published private(set) var batteryTemp: Double?
    @Published private(set) var cpuTemp: Double?
    @Published private(set) var gpuTemp: Double?
    @Published private(set) var apps: [App] = []
    @Published private(set) var hasObtainium = false
    @Published private(set) var updated: Date?

    /// App che contano per Cartuccia (pacchetto → nome, ruolo).
    static let known: [(String, String, String)] = [
        ("rip.moth.cocoonshell", L("Cocoon"), L("Frontend")),
        ("com.retroarch.aarch64", L("RetroArch"), L("Retro (GBA e altre)")),
        ("com.retroarch", L("RetroArch"), L("Retro")),
        ("com.pokelock.app", L("PokeLock"), L("GBA/NDS Pokémon")),
        ("com.pokedaisy.app", L("PokeDaisy"), L("GBA/NDS Pokémon")),
        ("io.github.lime3ds.android", L("Azahar"), "3DS"),
        ("org.azahar_emu.azahar", L("Azahar"), "3DS"),
        ("dev.eden.eden_emulator", L("Eden"), L("Switch")),
        ("xyz.aethersx2.android", L("NetherSX2"), "PS2"),
        ("me.magnum.melondualds", "melonDS", "NDS"),
        ("com.github.stenzek.duckstation", L("DuckStation"), "PS1"),
        ("org.ppsspp.ppsspp", "PPSSPP", "PSP"),
        ("org.dolphinemu.dolphinemu", L("Dolphin"), L("GameCube/Wii")),
        ("info.cemu.cemu", L("Cemu"), L("Wii U")),
        ("app.gamenative", L("GameNative"), L("Steam")),
    ]

    static let cpuSensor = "cpu-0-1", gpuSensor = "gpuss-6"

    func refresh(_ c: ADBClient) async {
        let pkgs = Self.known.map(\.0)
        let script = """
        for z in /sys/class/thermal/thermal_zone*; do t=; read -r t < $z/type; case "$t" in cpu*|gpu*) l="$l $z:$t";; esac; done 2>/dev/null
        for i in 1 2 3 4 5; do for x in $l; do v=; read -r v < ${x%%:*}/temp; echo "T|${x#*:}|$v"; done; sleep 0.4; done 2>/dev/null
        dumpsys battery | grep -E 'level:|status:|temperature:|powered:'
        for p in \(pkgs.joined(separator: " ")) dev.imranr.obtainium; do
          v=$(dumpsys package $p 2>/dev/null | grep versionName | head -1 | cut -d= -f2)
          [ -n "$v" ] && echo "A|$p|$v"
        done
        exit 0
        """
        guard let out = try? await c.background({ try $0.run(script) }) else { return }
        var level: Int?, status = 0, powered = false, bt: Double?
        var readings: [String: [Double]] = [:]
        var found: [App] = []
        var obtainium = false
        for raw in out.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if raw.hasPrefix("level:") { level = Int(raw.dropFirst(6).trimmingCharacters(in: .whitespaces)) }
            else if raw.hasPrefix("status:") { status = Int(raw.dropFirst(7).trimmingCharacters(in: .whitespaces)) ?? 0 }
            else if raw.hasPrefix("temperature:") { bt = Double(raw.dropFirst(12).trimmingCharacters(in: .whitespaces)).map { $0 / 10 } }
            else if raw.hasSuffix("powered: true") { powered = true }
            else if raw.hasPrefix("T|") {
                let p = raw.split(separator: "|").map(String.init)
                guard p.count == 3, let v = Double(p[2]), v > 0 else { continue }
                readings[p[1], default: []].append(v / 1000)
            } else if raw.hasPrefix("A|") {
                let p = raw.split(separator: "|", maxSplits: 2).map(String.init)
                guard p.count == 3 else { continue }
                if p[1] == "dev.imranr.obtainium" { obtainium = true; continue }
                if let k = Self.known.first(where: { $0.0 == p[1] }), !found.contains(where: { $0.name == k.1 }) {
                    found.append(App(id: p[1], name: k.1, role: k.2, version: p[2]))
                }
            }
        }
        // La temperatura interna di un core salta di molti gradi in un attimo: mediana di 5 letture in 2 secondi, prima degli
        // altri comandi (che scaldano il core proprio mentre lo si legge).
        let zones = readings.mapValues { $0.sorted()[$0.count / 2] }
        battery = level
        charging = status == 2 || status == 5 || powered
        batteryTemp = bt
        // Stessi sensori di «Game Assistant» di Ayn (letti dal suo codice): CPU = `cpu-0-1`,
        // GPU = `gpuss-6`, cercati per NOME. Su altri dispositivi: il valore più alto, come prima.
        cpuTemp = zones[Self.cpuSensor] ?? zones.filter { $0.key.hasPrefix("cpu") }.values.max()
        gpuTemp = zones[Self.gpuSensor] ?? zones.filter { $0.key.hasPrefix("gpu") }.values.max()
        apps = found
        hasObtainium = obtainium
        updated = Date()
    }

    var batterySymbol: String {
        guard let b = battery else { return "battery.0" }
        if charging { return "battery.100.bolt" }
        switch b { case 88...: return "battery.100"; case 63..<88: return "battery.75"; case 38..<63: return "battery.50"
        case 13..<38: return "battery.25"; default: return "battery.0" }
    }
}

/// Pagine del Thor nella finestra principale (stile scelto dal«A con l'anima di B», riferimento CleanMyMac,
/// tutto in un solo blocco: si cambia pagina dalla barra laterale, niente fogli sopra). Panoramica = `ThorHome`.
struct ThorPage: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject var cleanup = CleanupModel.shared
    @ObservedObject var savesModel = SavesModel.shared
    @EnvironmentObject var device: DeviceManager

    var section: ExplorerModel.ThorSection { model.thorPanel ?? .status }
    var toOverview: () -> Void { { withAnimation(.smooth(duration: 0.3)) { model.thorPanel = .status } } }

    var body: some View {
        ZStack {
            if section == .cartuccia {
                CartucciaPage()
            } else if section == .stream {
                StreamPage(model: model)
            } else {
                // Con uno strumento aperto (es. Pulizia) la pagina occupa esattamente la finestra: niente scorrimento
                // esterno, così la barra Conferma/Annulla resta sempre in vista.
                GeometryReader { g in
                    if cleanup.pageOpen || savesModel.pageOpen || AppsModel.shared.pageOpen {
                        // Fuori dallo ScrollView: dentro, disegno e clic non coincidevano (pulsanti spostati).
                        ThorHome(model: model, viewport: g.size.height)
                            .padding(.top, PageHeader<EmptyView>.topPadding).padding(.bottom, 22)
                            .frame(width: g.size.width, height: g.size.height, alignment: .top)
                    } else {
                        ScrollView { ThorHome(model: model, viewport: g.size.height).padding(.top, PageHeader<EmptyView>.topPadding).padding(.bottom, 22) }
                            .scrollIndicators(.never)
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    /// Le sezioni direttamente sullo sfondo, centrate, con la veste del Thor.
    func glass<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        c()
            .environment(\.thorStyle, true)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// Voce della barra laterale per una pagina del Thor.
struct ThorNavRow: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject var health = HealthModel.shared
    let section: ExplorerModel.ThorSection
    let title: String
    let symbol: String
    let color: Color

    var current: Bool { model.thorPanel == section }
    var badge: Int { section == .health ? health.problemCount : 0 }

    var body: some View {
        Button { withAnimation(.smooth(duration: 0.25)) { model.thorPanel = section } } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 18, height: 18).background(Circle().fill(color))
                Text(title).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if badge > 0 {
                    Text("\(badge)").font(.caption2.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 5).background(Capsule().fill(Color(hex: 0xE4A11B)))
                }
            }
            .padding(.vertical, 3).padding(.horizontal, 6)
            .foregroundStyle(current ? Color.white : Color.primary)
            .background(current ? Color.cartuccia : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Sfondo del pannello: indaco profondo come l'avvio, con due luci morbide.
struct ThorBackdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x3B3473), Color(hex: 0x17132E)], startPoint: .top, endPoint: .bottom)
            // Luce ampia e naturale in alto a sinistra: arriva anche sotto al Thor senza essergli centrata dietro.
            RadialGradient(colors: [Color(hex: 0x9A90E0).opacity(0.5), Color(hex: 0x8A80D8).opacity(0.18), .clear],
                           center: .init(x: 0.12, y: 0.0), startRadius: 0, endRadius: 620)
            RadialGradient(colors: [Color(hex: 0x5C5294).opacity(0.5), .clear], center: .init(x: 0.95, y: 0.95), startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}

/// Pagina principale: il Thor illustrato, lo «schermo» coi numeri, le schede.
struct ThorHome: View {
    @ObservedObject var model: ExplorerModel
    @EnvironmentObject var device: DeviceManager
    @ObservedObject var status = ThorStatus.shared
    @ObservedObject var health = HealthModel.shared
    @ObservedObject var library = ConsoleLibrary.shared
    @ObservedObject var thorIcon = ThorIconStore.shared
    @State private var shown = false
    /// Scheda con il fuoco della tastiera (Tab / ⇧Tab per scorrere, Invio apre).
    enum Card: Hashable, CaseIterable { case health, cleanup, apps, saves }
    /// Gestito a mano e non col fuoco di SwiftUI: su macOS il Tab raggiunge le viste solo con la
    /// «navigazione da tastiera» attiva in Impostazioni di Sistema. Tab/⇧Tab scorrono, Invio/spazio aprono, Esc toglie.
    /// Il fuoco vive in `KeyNav` (Tab arriva anche dalla barra laterale).
    @ObservedObject private var nav = KeyNav.shared
    private var focusedCard: Card? { nav.cardFocus }

    // Palette dei quattro tasti del logo (Design/Logo.svg): i colori secondari dell'app.
    static let green = Color(hex: 0x009640)
    static let blue = Color(hex: 0x005B9A)
    static let yellow = Color(hex: 0xF3C704)
    static let red = Color(hex: 0xE4001B)
    static let lavender = Color(hex: 0x8A80D8)
    /// Verde chiaro delle icone di Pulizia/Salute (cima della sfumatura «Integrità»): stato «tutto a posto».
    static let mint = Color(hex: 0x5FD38E)

    var volume: DeviceManager.Volume? { device.volumes.first { $0.volume.kind == .internalStorage } ?? device.volumes.first }
    /// Con la microSD gli anelli sono cinque: un po' più piccoli, così la riga resta nella finestra.
    var gaugeSize: CGFloat { sdVolume == nil ? 104 : 88 }
    /// microSD (se inserita): un anello in più nella panoramica.
    var sdVolume: DeviceManager.Volume? { device.volumes.first { $0.volume.kind == .sdCard } }

    @ObservedObject var cleanup = CleanupModel.shared
    @ObservedObject var saves = SavesModel.shared
    @ObservedObject var appsModel = AppsModel.shared
    @Namespace private var toolSpace
    /// Altezza visibile della pagina (per lo strumento aperto a pagina intera).
    var viewport: CGFloat = 700

    var body: some View {
        ZStack {
            if appsModel.pageOpen {
                AppsPage { withAnimation(.smooth(duration: 0.42)) { appsModel.pageOpen = false } }
                    .frame(height: max(420, viewport - PageHeader<EmptyView>.topPadding - 22))
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else if saves.pageOpen {
                SavesPage { withAnimation(.smooth(duration: 0.42)) { saves.pageOpen = false; saves.phase = .idle } }
                    .frame(height: max(420, viewport - PageHeader<EmptyView>.topPadding - 22))
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else if health.pageOpen {
                HealthReport(model: model) { withAnimation(.smooth(duration: 0.42)) { health.pageOpen = false } }
                    .frame(height: max(420, viewport - PageHeader<EmptyView>.topPadding - 22))
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else if cleanup.pageOpen {
                CleanupPage { withAnimation(.smooth(duration: 0.42)) { cleanup.pageOpen = false } }
                    .frame(height: max(420, viewport - PageHeader<EmptyView>.topPadding - 22))
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else {
                overview.transition(.opacity)
            }
        }
    }

    /// «Rivedi»: apre i risultati dell'ultimo controllo (niente nuova scansione).
    func openCleanup() {
        cleanup.phase = .results
        withAnimation(.smooth(duration: 0.42)) { cleanup.pageOpen = true }
    }

    func rescanSaves() {
        guard let c = device.client, let root = device.volumes.compactMap(\.romRoot).first else { return }
        Task { await saves.scan(client: c, root: root) }
    }

    /// ↻ nella scheda: nuovo controllo in sottofondo, l'avanzamento resta nella scheda.
    func rescanCleanup() {
        guard let c = device.client, let root = device.volumes.compactMap(\.romRoot).first else { return }
        Task { await cleanup.scan(client: c, root: root) }
    }

    var overview: some View {
        VStack(spacing: 16) {
            // Stessa intestazione della pagina Cartuccia (misure identiche al pixel); a destra i numeri del Thor.
            PageHeader(image: thorIcon.image, title: L("AYN Thor"), subtitle: subtitle, accent: verdict,
                       accentColor: hot != nil ? Color(hex: 0xFF8A8A) : health.lastRun == nil ? Color(hex: 0xB4ADDC)
                           : health.problemCount > 0 ? Color(hex: 0xFFD27A) : Color(hex: 0x9BE7B4),
                       shown: shown) {
                    HStack(spacing: sdVolume == nil ? 14 : 8) {
                        gauge(status.battery.map { "\($0)%" } ?? "—",
                              symbol: batterySymbol, help: status.charging ? L("Batteria, in carica") : L("Batteria"),
                              fraction: Double(status.battery ?? 0) / 100, level: batteryLevel)
                        gauge(volume?.info.map { L("\(Int((Double($0.free) / 1e9).rounded())) GB") } ?? "—",
                              symbol: "internaldrive", help: L("Spazio libero"),
                              fraction: 1 - (volume?.info?.usedFraction ?? 0), level: spaceLevel)
                        if let sd = sdVolume {
                            gauge(sd.info.map { L("\(Int((Double($0.free) / 1e9).rounded())) GB") } ?? "—",
                                  symbol: "sdcard", help: L("Spazio libero sulla microSD"),
                                  fraction: 1 - (sd.info?.usedFraction ?? 0), level: Self.freeLevel(sd.info?.free))
                        }
                        gauge(status.cpuTemp.map { "\(Int($0))°" } ?? "—", symbol: "cpu", help: L("Temperatura della CPU"),
                              fraction: min((status.cpuTemp ?? 0) / Self.cpuFull, 1), level: Self.tempLevel(status.cpuTemp, shift: 0))
                        gauge(status.gpuTemp.map { "\(Int($0))°" } ?? "—", symbol: "display", help: L("Temperatura della GPU"),
                              fraction: min((status.gpuTemp ?? 0) / Self.gpuFull, 1), level: Self.tempLevel(status.gpuTemp, shift: 5))
                    }
            }

            // Strumenti: Salute (con i BIOS) e Pulizia (con i doppioni) in alto, Emulatori e Wi‑Fi sotto.
            // Ogni strumento: scansione → risultati da scegliere → Conferma o Annulla (niente in automatico).
            // Rapporto FISSO: ogni scheda è esattamente metà riga (prima il contenuto della Pulizia durante il
            // controllo la allargava).
            GeometryReader { g in
                let half = (g.size.width - 14) / 2
                VStack(spacing: 14) {
                    HStack(alignment: .top, spacing: 14) {
                        HealthCard(model: model).frame(width: half).modifier(Appear(index: 0, shown: shown))
                            .modifier(CardFocus(card: .health, focused: focusedCard) {
                                // già controllata → resoconto; altrimenti parte la diagnosi (solo lettura)
                                if health.fullRun != nil { withAnimation(.smooth(duration: 0.42)) { health.pageOpen = true } }
                                else { Task { await health.runAll(device: device) } }
                            })
                        CleanupCard(open: openCleanup, rescan: rescanCleanup, width: half).frame(width: half)
                            .modifier(Appear(index: 1, shown: shown))
                            .modifier(CardFocus(card: .cleanup, focused: focusedCard) { openCleanup() })
                    }
                    // App e aggiornamenti | (Salvataggi e Wi‑Fi piccole, affiancate): tutto di nuovo in una pagina.
                    HStack(alignment: .top, spacing: 14) {
                        AppsCard(open: { withAnimation(.smooth(duration: 0.42)) { AppsModel.shared.pageOpen = true } })
                            .frame(width: half)
                            .modifier(CardFocus(card: .apps, focused: focusedCard) {
                                withAnimation(.smooth(duration: 0.42)) { AppsModel.shared.pageOpen = true }
                            })
                        SavesCard(open: { withAnimation(.smooth(duration: 0.42)) { saves.pageOpen = true } },
                                  rescan: rescanSaves).frame(width: (half - 14) / 2)
                            .modifier(CardFocus(card: .saves, focused: focusedCard) {
                                withAnimation(.smooth(duration: 0.42)) { saves.pageOpen = true }
                            })
                        WifiCard().frame(width: (half - 14) / 2)
                    }
                    .modifier(Appear(index: 2, shown: shown))
                }
            }
            .frame(height: 230 * 2 + 14)
            .padding(.horizontal, 28)

            Spacer(minLength: 0)
        }
        // niente margine extra: l'intestazione parte da PageHeader.topPadding come nella pagina Cartuccia
        .onAppear { withAnimation(.smooth(duration: 0.4)) { shown = true } }
        .onDisappear { nav.cardFocus = nil }
        .task { if let c = device.client { await status.refresh(c) } }
    }

    /// Le schede compaiono una dopo l'altra.
    struct Appear: ViewModifier {
        let index: Int
        let shown: Bool
        func body(content: Content) -> some View {
            content.opacity(shown ? 1 : 0).offset(y: shown ? 0 : 10)
                .animation(.smooth(duration: 0.32).delay(0.035 * Double(index)), value: shown)
        }
    }

    var subtitle: String {
        let link = device.connectedDevice?.isWireless == true ? L("collegato via Wi‑Fi") : L("collegato via cavo")
        if let v = device.androidVersion, !v.isEmpty { return L("Android \(v) · \(link)") }
        return link
    }

    /// Avviso di temperatura critica (CPU o GPU nella fascia rossa).
    var hot: String? {
        let cpu = status.cpuTemp.map { Self.tempLevel($0, shift: 0) == 3 } ?? false
        let gpu = status.gpuTemp.map { Self.tempLevel($0, shift: 5) == 3 } ?? false
        guard cpu || gpu else { return nil }
        let what = cpu && gpu ? L("CPU e GPU troppo calde") : cpu ? L("CPU troppo calda (\(Int(status.cpuTemp ?? 0))°)")
            : L("GPU troppo calda (\(Int(status.gpuTemp ?? 0))°)")
        return L("⚠︎ \(what): lascia riposare la console")
    }

    var verdict: String {
        if let hot { return hot }
        if health.fullRunning { return L("Controllo la salute…") }
        if health.lastRun == nil { return L("Salute da controllare") }
        let p = health.problemCount, h = health.issues.count - p
        if p > 0 { return "\(p) \(p == 1 ? L("cosa da sistemare") : L("cose da sistemare"))" }
        return h > 0 ? L("Tutto a posto · \(h) \(h == 1 ? L("suggerimento") : L("suggerimenti")) in Salute") : L("Tutto a posto")
    }

    var healthValue: String { health.problemCount > 0 ? L("\(health.problemCount) da sistemare") : L("Tutto a posto") }
    var healthDetail: String {
        let h = health.issues.count - health.problemCount
        if health.running { return L("controllo in corso…") }
        return h > 0 ? "\(h) \(h == 1 ? L("suggerimento") : L("suggerimenti"))" : L("nessun suggerimento")
    }
    var dups: [Duplicates.Group] { Duplicates.find(library.gameFiles) }
    var dupValue: String { dups.isEmpty ? L("Nessuno") : "\(dups.count) \(dups.count == 1 ? L("gioco") : L("giochi"))" }
    var dupDetail: String {
        dups.isEmpty ? L("ogni gioco c'è una volta sola")
            : L("\(ByteCountFormatter.string(fromByteCount: dups.map(\.reclaimable).reduce(0, +), countStyle: .file)) liberabili")
    }
    var biosValue: String {
        guard let m = health.biosMissing else { return "—" }
        return m.isEmpty ? (health.biosNeeded.isEmpty ? L("Non servono") : L("Tutti presenti")) : L("\(m.count) da sistemare")
    }
    var biosDetail: String {
        guard let m = health.biosMissing else { return L("controllo in corso…") }
        return (m.isEmpty ? health.biosNeeded : m).prefix(3).joined(separator: " · ").nilIfBlank ?? L("per le tue console")
    }
    var wifiValue: String {
        if device.connectedDevice?.isWireless == true { return L("Collegato") }
        if device.wirelessDevices.contains(where: \.isReady) { return L("Pronto") }
        return L("Non attivo")
    }
    var wifiDetail: String {
        if let a = device.wifiAddress { return L("ultimo indirizzo \(a)") }
        return L("abbina il Thor una volta")
    }

    var divider: some View { Rectangle().fill(.white.opacity(0.08)).frame(width: 1, height: 46) }

    // MARK: indicatori ad anello (il colore dice lo stato: verde bene, blu medio, giallo attenzione, rosso critico)

    /// Stato intermedio = lavanda di Cartuccia (il blu dei tasti era scuro sullo sfondo indaco).
    static let levelColors = [green, Color(hex: 0x8A80D8), yellow, red]

    // Soglie.
    var batteryLevel: Int {
        guard let b = status.battery else { return 0 }
        return b >= 60 ? 0 : b >= 40 ? 1 : b >= 20 ? 2 : 3
    }
    var batterySymbol: String {
        if status.charging { return "battery.100percent.bolt" }
        let b = status.battery ?? 0
        return b >= 88 ? "battery.100percent" : b >= 63 ? "battery.75percent" : b >= 38 ? "battery.50percent"
            : b >= 13 ? "battery.25percent" : "battery.0percent"
    }
    /// Spazio: colore secondo i GB liberi (l'anello resta in percentuale sulla capienza).
    var spaceLevel: Int { Self.freeLevel(volume?.info?.free) }
    static func freeLevel(_ free: Int64?) -> Int {
        guard let free else { return 0 }
        let gb = Int((Double(free) / 1e9).rounded())
        return gb > 100 ? 0 : gb > 50 ? 1 : gb > 25 ? 2 : 3
    }
    /// Temperature (alzate di 5°): CPU verde fino a 50°, lavanda 51–65, giallo 66–74,
    /// rosso da 75 (anello pieno a 81°); GPU uguale ma 5° più bassa (pieno a 76°).
    static let cpuFull = 81.0, gpuFull = 76.0
    static func tempLevel(_ t: Double?, shift: Int) -> Int {
        guard let t else { return 0 }
        let v = Int(t.rounded()) + shift
        return v <= 50 ? 0 : v <= 65 ? 1 : v <= 74 ? 2 : 3
    }

    func gauge(_ value: String, symbol: String, help: String, fraction: Double, level: Int) -> some View {
        let color = Self.levelColors[max(0, min(3, level))]
        return ZStack {
            // Mezzaluna come i cerchi di Pulizia e App: binario sottile, la parte piena si gonfia al centro
            GaugeArc(fraction: 1).stroke(.white.opacity(0.1), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            GaugeCrescent(fraction: shown ? max(0.02, min(1, fraction)) : 0, thin: 3.5, full: 10)
                .fill(color)
                .shadow(color: color.opacity(0.35), radius: 4)
            VStack(spacing: 6) {
                Text(value).font(.system(size: gaugeSize > 100 ? 19 : 16, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .lineLimit(1).fixedSize()
                    .contentTransition(.numericText())
                Image(systemName: symbol).font(.system(size: gaugeSize > 100 ? 15 : 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(height: 18)
            }
            .offset(y: 4)
        }
        .frame(width: gaugeSize, height: gaugeSize)
        .animation(.easeOut(duration: 0.6), value: level)
        .help(help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(help): \(value)")
    }

    func tile(_ i: Int, _ name: String, _ symbol: String, _ color: Color, _ value: String, _ detail: String,
              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    ZStack {
                        Circle().fill(RadialGradient(colors: [color.opacity(0.85), color], center: .init(x: 0.4, y: 0.35),
                                                     startRadius: 1, endRadius: 22))
                        Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    }
                    .frame(width: 34, height: 34)
                    .shadow(color: color.opacity(0.5), radius: 8, y: 3)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.white.opacity(0.35))
                }
                Text(name).font(.caption).foregroundStyle(.white.opacity(0.6))
                Text(value).font(.system(size: 18, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(ThorTileStyle())
        .opacity(shown ? 1 : 0)
        .offset(y: shown ? 0 : 10)
        .animation(.smooth(duration: 0.5).delay(0.05 * Double(i)), value: shown)
    }
}

/// Scheda che si illumina appena al passaggio e si abbassa al clic.
struct ThorTileStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .brightness(configuration.isPressed ? -0.05 : 0)
            .animation(.smooth(duration: 0.15), value: configuration.isPressed)
    }
}

/// Sezione App: le app che contano sul Thor, con la versione.
struct ThorAppsView: View {
    @ObservedObject var status = ThorStatus.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("App sul Thor").font(.system(size: 22, weight: .bold, design: .rounded))
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(status.apps) { a in
                        HStack {
                            Text(a.name).font(.system(.body, design: .rounded).weight(.medium)).frame(width: 120, alignment: .leading)
                            Text(a.role).foregroundStyle(.secondary)
                            Spacer()
                            Text(a.version).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        .padding(.vertical, 9).padding(.horizontal, 4)
                        Divider().opacity(0.5)
                    }
                }
            }
            if status.hasObtainium {
                Label("Gli aggiornamenti delle app li gestisce Obtainium, già installato sul Thor.", systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(20)
    }
}

private extension String {
    var nilIfBlank: String? { isEmpty ? nil : self }
}

/// Scheda in cima alla barra laterale: il Thor a colpo d'occhio, clic = pannello Thor.
struct ThorSidebarCard: View {
    @ObservedObject var model: ExplorerModel
    @EnvironmentObject var device: DeviceManager
    @ObservedObject var status = ThorStatus.shared
    @ObservedObject var health = HealthModel.shared
    @ObservedObject var library = ConsoleLibrary.shared
    @State private var hovering = false
    @State private var checkedSerial: String?
    @ObservedObject var thorIcon = ThorIconStore.shared

    var body: some View {
        let current = model.thorPanel == .status
        // Una riga come le altre (niente «pillolone»): la miniatura del Thor, il nome e la batteria.
        Button { instant { model.thorPanel = .status } } label: {
            HStack(spacing: 8) {
                Group {
                    if let img = thorIcon.image { Image(nsImage: img).resizable().scaledToFit() }
                    else { Image(systemName: "gamecontroller.fill") }
                }
                .frame(width: SidebarButton<EmptyView>.bigIcon, height: SidebarButton<EmptyView>.bigIcon)
                Text("AYN Thor").font(SidebarButton<EmptyView>.bigFont).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if let b = status.battery {
                    BatteryBadge(level: b, charging: status.charging)
                        .help(status.charging ? "Batteria \(b)%, in carica" : "Batteria \(b)%")
                }
            }
            .padding(.vertical, 4).padding(.horizontal, 6)
            .foregroundStyle(current ? Color.white : Color.primary)
            .background(current ? Color.cartuccia : (hovering ? Color.primary.opacity(0.06) : .clear),
                        in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(SidebarKeyFocus(id: KeyNav.thorID))
        .contextMenu { Menu("Gioca sul Mac") { ScreenMirrorMenu(model: model) } }
        .onHover { hovering = $0 }
        .accessibilityLabel("AYN Thor: stato, salute della libreria, duplicati, BIOS e Wi‑Fi")
        // Stato ogni minuto; salute della libreria una volta per collegamento, appena la libreria è pronta.
        .task(id: device.connectedDevice?.serial) {
            while !Task.isCancelled, let c = device.client {
                await status.refresh(c)
                try? await Task.sleep(for: .seconds(60))
            }
        }
        // La Salute non parte più da sola: si controlla col pulsante della scheda.
    }
}


// MARK: - Veste delle pagine del Thor

private struct ThorStyleKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// true dentro le pagine del Thor: titoli arrotondati, schede in vetro, niente «Chiudi», tutta la larghezza.
    var thorStyle: Bool {
        get { self[ThorStyleKey.self] }
        set { self[ThorStyleKey.self] = newValue }
    }
}

extension View {
    /// Titolo di pagina: arrotondato e grande nelle pagine del Thor.
    func thorTitle(_ on: Bool) -> some View {
        font(on ? .system(size: 28, weight: .bold, design: .rounded) : .title2.bold())
    }
    /// Misure fisse solo fuori dalle pagine del Thor (lì si usa tutto lo spazio).
    func sectionFrame(_ on: Bool, width: CGFloat, height: CGFloat) -> some View {
        frame(width: on ? nil : width, height: on ? nil : height)
            .frame(maxWidth: on ? 900 : nil, maxHeight: on ? .infinity : nil)
    }
    /// Scheda: vetro chiaro nelle pagine del Thor, grigio di sistema altrove.
    @ViewBuilder func thorCard(_ on: Bool, radius: CGFloat = 12) -> some View {
        if on {
            background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.white.opacity(0.07)))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).stroke(.white.opacity(0.1)))
        } else {
            background(.background.secondary, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
        }
    }
    /// Elenchi trasparenti sullo sfondo indaco.
    @ViewBuilder func thorList(_ on: Bool) -> some View {
        if on { scrollContentBackground(.hidden) } else { self }
    }
}

/// Anello aperto in alto (come un indicatore), riempito da sinistra in senso antiorario fino a destra.
/// Parte piena degli anelli di stato a MEZZALUNA: sottile agli estremi (come il binario), piena al centro, estremità
/// tonde. Stesso arco aperto di `GaugeArc` (raggio un po' più interno per il rigonfiamento).
struct GaugeCrescent: Shape {
    var fraction: Double
    var thin: CGFloat
    var full: CGFloat
    var animatableData: Double { get { fraction } set { fraction = newValue } }
    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2 - 4
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let start = (270 - GaugeArc.gap / 2) * .pi / 180
        let sweep = (360 - GaugeArc.gap) * fraction * .pi / 180
        guard sweep > 0.001 else { return Path() }
        let n = max(12, Int(sweep * 60))
        func pt(_ a: Double, _ rad: CGFloat) -> CGPoint { CGPoint(x: c.x + rad * CGFloat(cos(a)), y: c.y + rad * CGFloat(sin(a))) }
        func w(_ u: Double) -> CGFloat { thin + (full - thin) * CGFloat(pow(sin(.pi * u), 1.3)) }
        var p = Path()
        // l'arco va in senso orario sullo schermo = angoli che CALANO (y verso il basso)
        p.move(to: pt(start, r + w(0) / 2))
        for i in 1...n { let u = Double(i) / Double(n); p.addLine(to: pt(start - sweep * u, r + w(u) / 2)) }
        for i in stride(from: n, through: 0, by: -1) { let u = Double(i) / Double(n); p.addLine(to: pt(start - sweep * u, r - w(u) / 2)) }
        p.closeSubpath()
        // estremità tonde, larghe quanto il binario: UNITE alla forma (aggiunte al tracciato avevano il verso opposto e
        // lasciavano un «buco» a triangolo da cui si vedeva il binario grigio)
        var caps = Path()
        for a in [start, start - sweep] {
            let q = pt(a, r)
            caps.addEllipse(in: CGRect(x: q.x - thin / 2, y: q.y - thin / 2, width: thin, height: thin))
        }
        return Path(p.cgPath.union(caps.cgPath))
    }
}

struct GaugeArc: Shape {
    var fraction: Double
    var animatableData: Double { get { fraction } set { fraction = newValue } }
    static let gap = 76.0
    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2 - 4
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let start = 270 - Self.gap / 2          // alto a sinistra
        let sweep = (360 - Self.gap) * fraction
        var p = Path()
        p.addArc(center: c, radius: r, startAngle: .degrees(start), endAngle: .degrees(start - sweep), clockwise: true)
        return p
    }
}

/// Intestazione delle pagine del Thor e di Cartuccia: icona 120×120, nome, sottotitolo, riga colorata; riga alta 120 con i
/// testi centrati sull'icona, qualunque cosa ci sia a destra → passando da una pagina all'altra si sovrappongono al pixel.
struct PageHeader<Trailing: View>: View {
    let image: NSImage?
    let title: String
    /// Seconda parte del titolo come nell'avvio: «Cartuccia — for Mac» (trattino e «for Mac» non in grassetto).
    var titleSuffix: String? = nil
    let subtitle: String
    let accent: String
    var accentColor: Color = Color(hex: 0xB4ADDC)
    var shown = true
    /// Icona disegnata (al posto dell'immagine), es. la tessera di uno strumento.
    var icon: AnyView? = nil
    @ViewBuilder var trailing: Trailing

    static var topPadding: CGFloat { 26 }

    var body: some View {
        HStack(alignment: .center, spacing: 22) {
            Group {
                if let icon { icon } else if let image { Image(nsImage: image).resizable().scaledToFit() } else { Color.clear }
            }
            .frame(width: 120, height: 120)
            .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
            .scaleEffect(shown ? 1 : 0.92)
            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    (Text(title).font(.system(size: 36, weight: .bold, design: .rounded))
                     + Text(titleSuffix.map { " — \($0)" } ?? "").font(.system(size: 36, weight: .regular, design: .rounded)))
                        .foregroundStyle(.white)
                    Text(subtitle).font(.system(.body, design: .rounded)).foregroundStyle(.white.opacity(0.65))
                    Text(accent).font(.system(.callout, design: .rounded).weight(.semibold)).foregroundStyle(accentColor)
                }
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)   // mai a capo
                .layoutPriority(1)
                Spacer(minLength: 8)
                trailing
            }
        }
        .frame(height: 120)
        .padding(.horizontal, 28)
    }
}

/// Batteria della barra laterale: bordi bianchi, riempimento nel colore di stato della panoramica
/// (verde ≥ 60, lavanda ≥ 40, giallo ≥ 20, rosso sotto) e la percentuale scritta sopra; fulmine se in carica.
struct BatteryBadge: View {
    let level: Int
    let charging: Bool

    /// Bordo lavanda (come l'anello intermedio) e fulmine giallo del tasto del logo, non più bianco puro.
    static let frameColor = Color(hex: 0xB4ADDC)
    static let boltColor = Color(hex: 0xFFD84A)

    /// Prova: `--batteria <livello>` (es. 100 per vedere se il numero ci sta).
    static let forcedLevel: Int? = {
        #if DEBUG
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--batteria"), i + 1 < a.count else { return nil }
        return Int(a[i + 1])
        #else
        return nil
        #endif
    }()

    /// Come gli anelli, ma lo stato intermedio è blu (il lavanda sul lilla della barra laterale non si vedeva).
    var color: Color {
        let l = Self.forcedLevel ?? level
        return l >= 60 ? ThorHome.green : l >= 40 ? Color(hex: 0x2479C9) : l >= 20 ? ThorHome.yellow : ThorHome.red
    }

    var body: some View {
        let l = Self.forcedLevel ?? level
        let w: CGFloat = 29, h: CGFloat = 16
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .stroke(Self.frameColor, lineWidth: 1.2)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(color)
                    .frame(width: max(3, (w - 4) * CGFloat(min(max(l, 0), 100)) / 100), height: h - 4)
                    .padding(.leading, 2)
                HStack(spacing: 0.5) {
                    Text("\(l)").font(.system(size: 9.5, weight: .bold, design: .rounded)).monospacedDigit()
                    if charging { Image(systemName: "bolt.fill").font(.system(size: 6.5, weight: .black)).foregroundStyle(Self.boltColor) }
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 1)
                .frame(width: w, height: h)
            }
            .frame(width: w, height: h)
            RoundedRectangle(cornerRadius: 1).fill(Self.frameColor).frame(width: 2, height: 6)
        }
    }
}


/// Scheda della panoramica raggiungibile con Tab: contorno lavanda quando ha il fuoco; l'azione di apertura
/// si registra in `actions`, usata da Invio/spazio (vedi `KeyNav`).
struct CardFocus: ViewModifier {
    @MainActor static var actions: [ThorHome.Card: () -> Void] = [:]
    let card: ThorHome.Card
    let focused: ThorHome.Card?
    let open: () -> Void
    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Color(hex: 0xB4ADDC), lineWidth: 2.5)
                    .opacity(focused == card ? 1 : 0)
            )
            .onAppear { CardFocus.actions[card] = open }
    }
}
