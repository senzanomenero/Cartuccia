import SwiftUI
import AppKit
import Combine
import UserNotifications
import ADBKit
import CartucciaCore

/// Immagini dei giochi appena arrivati sul Thor: le regole sono in `NewArtFlow` (testate), qui ci sono le fonti, la
/// scrittura e l'aspetto.
@MainActor
final class NewGameArt: ObservableObject {
    static let shared = NewGameArt()

    typealias Art = (role: ArtRole, image: NSImage)
    typealias Flow = NewArtFlow<Art>

    private(set) var flow: Flow
    private var bag: AnyCancellable?

    /// Smistamento: immagini predefinite da sole per i giochi che non ne hanno.
    nonisolated static let key = "autoNewGameArt"
    static var automatic: Bool { UserDefaults.standard.object(forKey: key) == nil || UserDefaults.standard.bool(forKey: key) }

    static let duration: Double = 20
    static let notificationID = "cartuccia.immagini-nuovi-giochi"

    private init() {
        flow = Flow(isAutomatic: { Self.automatic }, actions: .init(
            existing: { games in
                guard let serial = games.first?.serial else { return nil }
                let client = ADBClient(serial: serial)
                let roots = GameArtStore.cocoonRoots
                let cmd = ArtPresence.command(roots: roots, systems: games.map(\.system))
                guard let out = try? await client.background({ try $0.run(cmd) }),
                      let found = ArtPresence.parse(out, roots: roots) else { return nil }
                // Le proposte partono dalle immagini che ci sono davvero adesso.
                await GameArtStore.shared.scan(client: client)
                return found
            },
            find: { g, _ in
                let store = GameArtStore.shared
                var sure: [Art] = [], similar: [Art] = []
                for role in ArtRole.allCases {
                    guard let src = await store.defaultSource(role: role, system: g.system, romBase: g.romBase),
                          !Self.alreadyThere(src, role: role),
                          let img = await store.image(for: src, system: g.system, maxSize: role == .hero ? 2400 : 1024) else { continue }
                    if await ArtSources.shared.isSure(src, system: g.system, romBase: g.romBase) || store.hasCustomSearch(system: g.system, romBase: g.romBase) {
                        sure.append((role, img))
                    } else { similar.append((role, img)) }
                }
                return (sure, similar)
            },
            write: { g, art, replace in
                let client = ADBClient(serial: g.serial)
                var wrote = 0, ok = true
                for (role, img) in art {
                    do {
                        if try await CocoonSync.shared.applyAuto(img, role: role, system: g.system, romBase: g.romBase,
                                                                 client: client, replace: replace) { wrote += 1 }
                    } catch { ok = false }
                }
                return (wrote, ok)
            }))
        attach(flow)
    }

    private func attach(_ f: Flow) {
        bag = f.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        f.onBanner = { [weak self, weak f] _ in
            Self.playChime()
            self?.notifyIfBackground()
            // Il tempo scorre anche se il banner non è a schermo (altra pagina, finestra chiusa).
            Task { await f?.countdown(seconds: Self.duration) }
        }
    }

    /// `games`: (cartella console, nome del file sul Thor, percorso completo).
    /// Le ROM con immagini scelte a mano prima dell'invio (card della patch) non passano dalle grafiche automatiche:
    /// arrivano sul Thor le immagini scelte, senza mai sostituire quelle che ci sono già.
    func prepare(_ games: [(system: String, file: String, path: String)], serial: String) {
        var rest: [(system: String, file: String, path: String)] = []
        for g in games {
            if pinnedDone.contains(g.path) { continue }      // stessa ROM vista sia dallo Smistamento sia dalla coda
            if let p = pinned[g.file.lowercased()] {
                pinned = pinned.filter { $0.value != p }        // anche l'altra forma del nome
                pinnedDone.insert(g.path)
                Task { await writePinned(p, to: g, serial: serial) }
            } else { rest.append(g) }
        }
        flow.add(rest.map { .init(system: $0.system, romBase: ($0.file as NSString).deletingPathExtension, path: $0.path, serial: serial) })
    }

    // MARK: immagini scelte prima dell'invio

    /// Nome del file in arrivo (minuscolo) → sistema e nome con cui le immagini scelte sono salvate in Cartuccia.
    private struct Pinned: Equatable { let system: String, romBase: String }
    private var pinned: [String: Pinned] = [:]
    /// Percorsi sul Thor già sistemati così.
    private var pinnedDone: Set<String> = []

    /// La ROM `fileName` sta per andare nello Smistamento con immagini scelte a mano (salvate per `system`/`romBase`).
    /// Senza nessuna scelta non serve: valgono le grafiche automatiche.
    func pin(fileName: String, system: String, romBase: String) {
        let store = GameArtStore.shared
        guard ArtRole.allCases.contains(where: { store.choice(system: system, romBase: romBase, role: $0) != nil }) else { return }
        let p = Pinned(system: system, romBase: romBase)
        pinned[fileName.lowercased()] = p
        // lo Smistamento può dare al file il nome pulito: vale anche quello
        let ext = (fileName as NSString).pathExtension
        let clean = CleanName(fileName).title
        if !clean.isEmpty { pinned[(ext.isEmpty ? clean : clean + "." + ext).lowercased()] = p }
    }

    func isPinned(fileName: String) -> Bool { pinned[fileName.lowercased()] != nil }

    /// Scelte copiate sotto la cartella e il nome veri sul Thor, poi scritte nel frontend con `replace` falso.
    private func writePinned(_ p: Pinned, to g: (system: String, file: String, path: String),
                             serial: String) async {
        let store = GameArtStore.shared
        let base = (g.file as NSString).deletingPathExtension
        let client = ADBClient(serial: serial)
        var wrote = 0
        for role in ArtRole.allCases {
            guard let src = store.choice(system: p.system, romBase: p.romBase, role: role) else { continue }
            if p.system != g.system || p.romBase != base { store.setChoice(src, system: g.system, romBase: base, role: role) }
            guard let img = await store.image(for: src, system: g.system, maxSize: role == .hero ? 2400 : 1024) else { continue }
            if (try? await CocoonSync.shared.applyAuto(img, role: role, system: g.system, romBase: base,
                                                         client: client, replace: false)) == true { wrote += 1 }
        }
        DiagnosticLog.shared.info("art", "patched ROM: \(wrote) chosen images written")
        if wrote > 0 { await store.scan(client: client) }
    }

    /// È già l'immagine che il frontend usa per quel ruolo: riscriverla non serve.
    private static func alreadyThere(_ s: ArtSource, role: ArtRole) -> Bool {
        guard case .cocoon(let p) = s else { return false }
        let type = RemotePath.name(RemotePath.parent(p)).lowercased()
        if p.hasPrefix(CocoonSync.esdeRoot + "/") { return type == CocoonSync.esdeFolder(role) }
        switch role {
        case .icon: return type == "icon"
        case .logo: return GameArtStore.cocoonLogoTypes.contains(type)
        case .hero: return GameArtStore.cocoonHeroTypes.contains(type)
        }
    }

    /// Piccolo suono di avviso (quello di sistema «Glass»), solo se macOS ha attivi gli effetti sonori dell'interfaccia.
    static func playChime() {
        let systemUI = CFPreferencesCopyAppValue("com.apple.sound.uiaudio.enabled" as CFString,
                                                 "com.apple.systemsound" as CFString) as? Int ?? 1
        guard systemUI != 0 else { return }
        NSSound(named: "Glass")?.play()
    }

    #if DEBUG
    /// Solo per le prove (`--prova-avviso`): banner e tempo veri, giochi finti, nessuna scrittura.
    func preview() {
        let img = NSImage(systemSymbolName: "gamecontroller.fill", accessibilityDescription: nil) ?? NSImage()
        flow = Flow(isAutomatic: { Self.automatic }, actions: .init(
            existing: { _ in [] }, find: { _, _ in CommandLine.arguments.contains("--prova-simile") ? ([], [(.icon, img)]) : ([(.icon, img)], []) }, write: { _, a, _ in (a.count, true) }))
        attach(flow)
        flow.add(["Prova 1", "Prova 2"].map { .init(system: "gba", romBase: $0, path: "/prova/\($0).gba", serial: "") })
    }
    #endif

    var banner: Flow.Banner? { flow.banner }
    private var count: Int { banner.map { flow.members($0).count } ?? 0 }
    var countText: String { count == 1 ? L("1 gioco nuovo") : L("\(count) giochi nuovi") }

    func title(_ b: Flow.Banner) -> String {
        switch b {
        case .applied: return L("Grafiche aggiunte a \(countText)")
        case .offer: return count == 1 ? L("Vuoi aggiungere le grafiche?") : L("Vuoi aggiungere le grafiche a questi giochi?")
        case .similar: return L("Trovato solo un titolo simile")
        case .confirm: return L("Immagini pronte per \(countText)")
        }
    }
    func subtitle(_ b: Flow.Banner) -> String {
        switch b {
        case .applied: return L("Le tieni o le cambi?")
        case .offer: return countText
        case .similar: return L("Forse è una hack: uso quelle grafiche?")
        case .confirm: return L("Hanno già grafiche: sostituisco quelle attuali?")
        }
    }

    /// Cartuccia in secondo piano: notifica di macOS; cliccandola si apre l'elenco.
    private func notifyIfBackground() {
        guard let app = NSApp, !app.isActive, let b = banner, Bundle.main.bundlePath.hasSuffix(".app") else { return }   // autotest da riga di comando: niente notifiche
        let c = UNMutableNotificationContent()
        c.title = title(b)
        c.body = subtitle(b)
        c.sound = .default
        c.categoryIdentifier = Self.notificationID
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notificationID, content: c, trigger: nil))
    }

    func openFromNotification() {
        if flow.banner != nil { flow.review() } else if !flow.entries.isEmpty { flow.listVisible = true }
    }
}

/// Domanda dopo il caricamento: resta 20 s (fermi finché ci passi sopra col mouse). Senza risposta le grafiche già
/// aggiunte restano, le altre non si scrivono. Con Cartuccia in secondo piano arriva anche una notifica.
/// Sta nello Smistamento, al posto della riga «Grafiche automatiche»; in basso a destra solo se lo Smistamento non si vede.
struct NewGameArtBanner: View {
    @ObservedObject var art = NewGameArt.shared
    let banner: NewGameArt.Flow.Banner

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: "photo.fill.on.rectangle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.cartuccia))
                VStack(alignment: .leading, spacing: 1) {
                    Text(art.title(banner)).font(.callout.weight(.semibold))
                    Text(art.subtitle(banner)).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                buttons
            }
            .controlSize(.small)
            // Tempo che resta prima che si chiuda da solo.
            GeometryReader { g in
                Capsule().fill(Color.cartuccia.opacity(0.7))
                    .frame(width: g.size.width * art.flow.remaining, height: 2)
                    .animation(.linear(duration: 0.1), value: art.flow.remaining)
            }
            .frame(height: 2)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .onHover { art.flow.hovering = $0 }
        .onDisappear { art.flow.hovering = false }
    }

    @ViewBuilder private var buttons: some View {
        switch banner {
        case .applied:
            Button { review() } label: { Text("Cambia…").modifier(QuietCapsule()) }.buttonStyle(.plain).fixedSize()
            Button("Tieni") { close() }.fixedSize().buttonStyle(.borderedProminent)
        case .offer:
            Button { close() } label: { Text("No").modifier(QuietCapsule()) }.buttonStyle(.plain).fixedSize()
            Button("Scegli…") { review() }.fixedSize().buttonStyle(.borderedProminent)
        case .similar:
            Button { close() } label: { Text("No").modifier(QuietCapsule()) }.buttonStyle(.plain).fixedSize()
            Button { review() } label: { Text("Rivedi…").modifier(QuietCapsule()) }.buttonStyle(.plain).fixedSize()
            Button("Usa") { art.flow.applyProposed() }.fixedSize().buttonStyle(.borderedProminent)
        case .confirm:
            Button { close() } label: { Text("No").modifier(QuietCapsule()) }.buttonStyle(.plain).fixedSize()
            Button { review() } label: { Text("Rivedi…").modifier(QuietCapsule()) }.buttonStyle(.plain).fixedSize()
            Button("Sostituisci") { art.flow.applyProposed() }.fixedSize().buttonStyle(.borderedProminent)
        }
    }

    private func close() { withAnimation { art.flow.expire() } }
    private func review() {
        art.flow.review()
        MainWindow.shared.show()      // l'elenco sta nella finestra: dal pannello della barra dei menu la si apre
    }
}

/// Pulsante secondario leggibile su ogni sfondo, con la finestra attiva o no.
private struct QuietCapsule: ViewModifier {
    func body(content: Content) -> some View {
        content.font(.callout).padding(.horizontal, 10).frame(height: 20)
            .foregroundStyle(.white)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.14)))
            .contentShape(Rectangle())
    }
}

/// Il banner in basso a destra, quando lo Smistamento non si vede.
struct NewGameArtToast: View {
    @ObservedObject var art = NewGameArt.shared

    var body: some View {
        if let b = art.banner {
            NewGameArtBanner(banner: b)
                .padding(.horizontal, 4).padding(.vertical, 3)
                .frame(width: 320)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.cartuccia.opacity(0.55), lineWidth: 1.5))
                .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// Riga dello Smistamento: l'interruttore, e per 20 s dopo un trasferimento la domanda.
struct NewGameArtRow: View {
    @ObservedObject var art = NewGameArt.shared

    var body: some View {
        ZStack {
            if let b = art.banner {
                NewGameArtBanner(banner: b)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cartuccia.opacity(0.2)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.cartuccia.opacity(0.6)))
                    .transition(.opacity)
            } else {
                NewGameArtToggle().transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.3), value: art.banner)
    }
}

/// Elenco dei giochi nuovi con le loro immagini: si apre dal banner o dalla notifica.
struct NewGameArtList: View {
    @ObservedObject var art = NewGameArt.shared
    @ObservedObject var store = GameArtStore.shared

    var body: some View {
        let flow = art.flow
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Giochi nuovi").font(.headline)
                if flow.working { ProgressView().controlSize(.small) }
                Spacer()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(flow.entries.filter { $0.state != .checking && $0.state != .offered }) { e in
                        HStack(spacing: 10) {
                            Group {
                                if let img = Self.preview(e) ?? store.icon(system: e.game.system, romBase: e.game.romBase) {
                                    Image(nsImage: img).resizable().scaledToFit()
                                } else {
                                    Image(systemName: "photo").foregroundStyle(.tertiary)
                                }
                            }
                            .frame(width: 34, height: 34)
                            VStack(alignment: .leading, spacing: 1) {
                                Text((GameNames.cleanName(e.game.romBase + ".x") as NSString).deletingPathExtension)
                                    .font(.callout).lineLimit(1)
                                Text(Self.status(e))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Cambia…") {
                                flow.drop(e.id)
                                flow.closeList()
                                NotificationCenter.default.post(name: .cartucciaOpenArt, object: e.game.path)
                            }
                            .controlSize(.small)
                            .disabled(e.state == .searching || e.state == .writing)
                        }
                    }
                }
            }
            .frame(maxHeight: 320)
            HStack {
                if !flow.proposed.isEmpty {
                    Text("Le immagini proposte arrivano sul Thor solo con Applica.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if flow.proposed.isEmpty && !flow.working {
                    Button("Fine") { flow.closeList() }.keyboardShortcut(.cancelAction)
                } else {
                    Button("Annulla") { flow.discardProposed() }.keyboardShortcut(.cancelAction)
                    Button("Applica") { flow.applyProposed() }
                        .buttonStyle(.borderedProminent)
                        .disabled(flow.working || flow.proposed.isEmpty)
                }
            }
        }
        .padding(16)
        .frame(width: 480)
    }

    private static func preview(_ e: NewGameArt.Flow.Entry) -> NSImage? {
        (e.art.first { $0.role == .icon } ?? e.art.first)?.image
    }

    private static func status(_ e: NewGameArt.Flow.Entry) -> String {
        let roles = e.art.map { $0.role.label }.joined(separator: " · ")
        switch e.state {
        case .checking, .offered: return ""
        case .searching: return L("Cerco le immagini…")
        case .proposed:
            if e.art.isEmpty { return L("Nessuna immagine trovata") }
            return e.hasArt ? roles + L(" · sostituisce quelle attuali") : e.similar ? roles + L(" · di un titolo simile") : roles
        case .writing: return L("Copio sul Thor…")
        case .written: return e.wrote > 0 ? L("Sul Thor: ") + roles : L("Ha già le sue immagini: non ho cambiato nulla")
        case .failed: return L("Non tutte le immagini sono arrivate sul Thor")
        }
    }
}

/// Interruttore sempre in vista nello Smistamento.
struct NewGameArtToggle: View {
    @AppStorage(NewGameArt.key) private var automatic = true

    var body: some View {
        Toggle(isOn: $automatic) {
            HStack(spacing: 9) {
                Image(systemName: automatic ? "photo.fill.on.rectangle.fill" : "photo.on.rectangle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(automatic ? Color.white : Color.secondary)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(automatic ? AnyShapeStyle(Color.cartuccia) : AnyShapeStyle(Color.primary.opacity(0.08))))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Grafiche automatiche").font(.callout.weight(.semibold))
                    Text(automatic ? "Solo ai giochi che non ne hanno" : "Te lo chiedo dopo il trasferimento")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
            }
            .contentShape(Rectangle())
        }
        .toggleStyle(.cartucciaSwitch)
        .controlSize(.small)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(automatic ? Color.cartuccia.opacity(0.14) : Color.primary.opacity(0.05)))
        .animation(.smooth(duration: 0.2), value: automatic)
        .help("Copertina, logo e sfondo per i giochi nuovi. Le grafiche già presenti non cambiano mai senza la tua conferma.")
    }
}

extension Notification.Name {
    /// Apre «Immagini…» per il percorso (sul Thor) passato come oggetto.
    static let cartucciaOpenArt = Notification.Name("cartucciaOpenArt")
}
