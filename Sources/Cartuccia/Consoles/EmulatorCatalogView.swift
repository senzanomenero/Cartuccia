import SwiftUI
import AppKit
import ADBKit
import CartucciaCore

/// Scheda «Emulatori» di «App e aggiornamenti»: tre sezioni, dall'alto in basso
/// 1. «Installati sul Thor» (emulatori del catalogo, con stato, Beta e i comandi di sempre);
/// 2. «Altri installati» (emulatori e compagni fuori catalogo: PokeDaisy, NetherSX2…);
/// 3. «Catalogo disponibile» (non installati: pillole delle famiglie di console e griglia unica a 3 colonne).
struct EmulatorsTab<Row: View>: View {
    @ObservedObject var model: AppsModel
    @ObservedObject var emu = EmulatorUpdater.shared
    let columns: Int
    @ViewBuilder let row: (AppsModel.App) -> Row
    @AppStorage("emuSectionInstalled") private var openInstalled = true
    @AppStorage("emuSectionCatalog") private var openCatalog = true
    /// Filtro del catalogo (famiglia di console); vuoto = tutte.
    @AppStorage("emuCatalogFamily") private var family = ""

    func currentFamily(_ s: EmulatorUpdates.Sections) -> EmulatorUpdates.Family? {
        guard let f = EmulatorUpdates.Family(rawValue: family), s.families.contains(where: { $0.family == f }) else { return nil }
        return f
    }

    var sections: EmulatorUpdates.Sections {
        let emulatorLike = Set(model.apps.filter { $0.kind == .emulator }.map(\.id))
        return EmulatorUpdates.sections(installed: Set(model.apps.map(\.id)), emulatorLike: emulatorLike)
    }
    var grid: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: columns) }

    var body: some View {
        let s = sections
        let apps = Dictionary(model.apps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        VStack(alignment: .leading, spacing: 14) {
            EmuSectionHeader(title: L("Installati sul Thor"), count: s.installed.count, open: $openInstalled)
            if openInstalled {
                LazyVGrid(columns: grid, spacing: 10) {
                    ForEach(s.installed) { e in if let a = apps[e.package] { row(a) } }
                }
                .transition(.opacity)
            }
            if !s.others.isEmpty {
                EmuSectionHeader(title: L("Altri installati"), count: s.others.count, open: nil,
                                 note: L("Fuori dal catalogo: si aggiornano dalla loro fonte"))
                LazyVGrid(columns: grid, spacing: 10) {
                    ForEach(s.others, id: \.self) { p in if let a = apps[p] { row(a) } }
                }
            }
            EmuSectionHeader(title: L("Catalogo disponibile"), count: s.available.reduce(0) { $0 + $1.entries.count }, open: $openCatalog,
                             note: L("Solo fonti ufficiali dei progetti"))
            if openCatalog {
                VStack(alignment: .leading, spacing: 12) {
                    CatalogFilterBar(families: s.families, total: s.availableEntries.count, selection: $family)
                    // griglia unica: niente intestazioni per console (lasciavano due terzi di riga vuoti)
                    // stessa griglia delle sezioni sopra: le schede del catalogo si allineano alle righe installate
                    LazyVGrid(columns: grid, spacing: 10) {
                        ForEach(s.available(in: currentFamily(s))) { e in CatalogCard(entry: e) }
                    }
                    .animation(.smooth(duration: 0.25), value: family)
                }
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.25), value: openInstalled)
        .animation(.smooth(duration: 0.25), value: openCatalog)
    }
}

/// Titolo di sezione: richiudibile se `open` non è nil.
struct EmuSectionHeader: View {
    let title: String
    let count: Int
    let open: Binding<Bool>?
    var note: String? = nil

    var body: some View {
        Button { open?.wrappedValue.toggle() } label: {
            HStack(spacing: 8) {
                if let open {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        .rotationEffect(.degrees(open.wrappedValue ? 90 : 0))
                        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: open.wrappedValue)
                }
                Text(title).font(.system(.headline, design: .rounded))
                Text("\(count)").font(.system(.caption, design: .rounded).weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 7).padding(.vertical, 1)
                    .background(Capsule().fill(.white.opacity(0.1)))
                if let note {
                    Text(note).font(.caption).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                }
                Spacer()
            }
            .foregroundStyle(.white.opacity(0.9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(open == nil)
    }
}

/// Stato di un emulatore del catalogo nella riga: badge Stabile/Beta distinti, «Probabile novità», «Da un'altra fonte»,
/// «✓ Aggiornato». nil = lo stato lo mostra la riga come per le altre app («Verifica»).
struct EmulatorStatusBadges: View {
    let item: EmulatorUpdater.Item
    let app: AppsModel.App
    @ObservedObject var model: AppsModel
    @ObservedObject var emu = EmulatorUpdater.shared
    @EnvironmentObject var device: DeviceManager

    static func handles(_ it: EmulatorUpdater.Item) -> Bool {
        switch it.state {
        case .ready(let v):
            return v.otherSource != nil || !v.updates.isEmpty || it.isUpToDate
                || { if case .likelyNew? = v.stable { return true }; if case .likelyNew? = v.beta { return true }; return false }()
        case .working, .done, .checking: return true
        default: return false
        }
    }

    var body: some View {
        switch item.state {
        case .checking:
            ProgressView().controlSize(.mini)
        case .working(let what, let f):
            Text(f.map { "\(what) \(Int($0 * 100)) %" } ?? what).font(.caption2.weight(.semibold))
                .foregroundStyle(ThorHome.yellow).lineLimit(1).monospacedDigit()
        case .done(let msg):
            Label(msg, systemImage: "checkmark.seal.fill").font(.caption2.weight(.semibold))
                .foregroundStyle(ThorHome.mint).lineLimit(1)
        case .ready(let v):
            HStack(spacing: 4) {
                if v.otherSource != nil {
                    Text("Da un'altra fonte").font(.caption2.weight(.bold)).lineLimit(1)
                        .foregroundStyle(Color(hex: 0xFF8A8A))
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().stroke(Color(hex: 0xFF8A8A).opacity(0.6)))
                        .help(L("Da un'altra fonte: per passare a questa va prima disinstallata (i dati si perdono)"))
                } else {
                    if case .update(let r)? = v.stable { channelBadge(r, beta: false) }
                    if case .update(let r)? = v.beta { channelBadge(r, beta: true) }
                    if v.updates.isEmpty, let r = likely(v) {
                        Button { if let p = r.page ?? item.entry.page { NSWorkspace.shared.open(p) } } label: {
                            Text("Probabile novità").font(.caption2.weight(.bold)).lineLimit(1)
                                .foregroundStyle(ThorHome.yellow)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().stroke(ThorHome.yellow.opacity(0.6)))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help(L("La fonte ufficiale ha pubblicato \(r.version) dopo l'ultimo aggiornamento sul Thor, ma la versione non si può confrontare: apre la pagina ufficiale sul Mac"))
                    } else if item.isUpToDate {
                        Label("Aggiornato", systemImage: "checkmark.seal.fill").font(.caption2.weight(.semibold))
                            .foregroundStyle(ThorHome.green.opacity(0.9)).lineLimit(1)
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    func likely(_ v: EmulatorUpdates.Verdict) -> EmulatorUpdates.Release? {
        if case .likelyNew(let r)? = v.beta { return r }
        if case .likelyNew(let r)? = v.stable { return r }
        return nil
    }

    /// Stabile = giallo dei tasti pieno; Beta = lavanda con il bordo tratteggiato: si distinguono a colpo d'occhio.
    func channelBadge(_ r: EmulatorUpdates.Release, beta: Bool) -> some View {
        Button {
            if let c = device.client { Task { await emu.update(item.id, release: r, client: c); await model.checkUpdates() } }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: beta ? "flask.fill" : "arrow.down.circle.fill")
                Text(beta ? L("Beta · \(r.version)") : L("Stabile · \(r.version)"))
            }
            .font(.caption2.weight(.bold)).lineLimit(1)
            .foregroundStyle(beta ? .white : Color(hex: 0x231C52))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(beta ? Color(hex: 0x8A80D8).opacity(0.85) : ThorHome.yellow))
            .overlay(Capsule().strokeBorder(.white.opacity(beta ? 0.5 : 0), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(emu.busy || device.client == nil)
        .help(beta ? L("Installa la Beta \(r.version) dalla fonte ufficiale: salvataggi e impostazioni restano")
                   : L("Installa la Stabile \(r.version) dalla fonte ufficiale: salvataggi e impostazioni restano"))
    }
}

/// Interruttore del canale Beta per un emulatore (spento di base, ricordato).
struct BetaToggle: View {
    let pkg: String
    @ObservedObject var emu = EmulatorUpdater.shared
    @EnvironmentObject var device: DeviceManager

    var body: some View {
        let on = emu.betaOn.contains(pkg)
        Button { emu.setBeta(pkg, !on, client: device.client) } label: {
            // accesa: lavanda piena, bordo luminoso e bagliore; spenta: solo un contorno tratteggiato tenue
            HStack(spacing: 3) {
                Image(systemName: on ? "flask.fill" : "flask").font(.system(size: 9, weight: .bold))
                Text("Beta").font(.caption2.weight(.bold))
            }
            .foregroundStyle(on ? .white : .white.opacity(0.38))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(on ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xA59CF0), Color(hex: 0x6F64C8)],
                                                                         startPoint: .top, endPoint: .bottom))
                                          : AnyShapeStyle(Color.clear)))
            .overlay(Capsule().strokeBorder(on ? Color(hex: 0xD3CCFF).opacity(0.9) : .white.opacity(0.16),
                                            style: StrokeStyle(lineWidth: on ? 1.2 : 1, dash: on ? [] : [3, 2])))
            .shadow(color: on ? Color(hex: 0x8A80D8).opacity(0.75) : .clear, radius: 6)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.smooth(duration: 0.2), value: on)
        .help(on ? L("Canale Beta attivo: propone anche le versioni di prova più nuove della Stabile. Clic per seguire solo la Stabile")
                 : L("Solo versioni Stabili. Clic per seguire anche le Beta di questo emulatore"))
    }
}

/// Pillole dei filtri del catalogo: «Tutte» + famiglie con il numero di emulatori.
struct CatalogFilterBar: View {
    let families: [(family: EmulatorUpdates.Family, count: Int)]
    let total: Int
    @Binding var selection: String

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                pill(L("Tutte"), total, on: EmulatorUpdates.Family(rawValue: selection) == nil
                     || !families.contains { $0.family.rawValue == selection }) { selection = "" }
                ForEach(families, id: \.family) { f in
                    pill(f.family.title, f.count, on: selection == f.family.rawValue) { selection = f.family.rawValue }
                }
            }
        }
        .scrollIndicators(.never)
    }

    func pill(_ title: String, _ n: Int, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(.system(.caption, design: .rounded).weight(.semibold))
                Text("\(n)").font(.system(.caption2, design: .rounded).weight(.bold)).monospacedDigit()
                    .opacity(on ? 0.85 : 0.5)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(on ? .white : .white.opacity(0.65))
            .background(Capsule().fill(on ? Color.cartuccia : .white.opacity(0.07)))
            .overlay(Capsule().strokeBorder(.white.opacity(on ? 0.25 : 0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.smooth(duration: 0.2), value: on)
    }
}

/// Emulatore NON installato, in riga come quelli installati (stessa griglia, stessa altezza dell'icona) ma arretrato:
/// bordo continuo più tenue (5% contro 8%), fondo appena accennato, icona quasi grigia che prende colore al passaggio del mouse.
/// Al centro nome, console e «Doppio schermo» (solo se supportato davvero), sotto il ruolo in poche parole; a destra
/// l'azione («Installa» con conferma: nome, versione, fonte ufficiale; oppure «Play Store» per le app pubblicate solo lì).
struct CatalogCard: View {
    let entry: EmulatorUpdates.Entry
    @ObservedObject var emu = EmulatorUpdater.shared
    @ObservedObject var model = AppsModel.shared
    @EnvironmentObject var device: DeviceManager
    @State private var hover = false
    @State private var preparing = false

    var body: some View {
        HStack(spacing: 12) {
            EmulatorIconView(entry: entry, size: 38)
                .saturation(hover ? 1 : 0.08).opacity(hover ? 1 : 0.75)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.name).font(.callout.weight(.semibold)).foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1).layoutPriority(1)
                    Text(entry.system.title).font(.system(.caption2, design: .rounded).weight(.semibold))
                        .foregroundStyle(.white.opacity(0.4)).lineLimit(1)
                    if entry.dualScreen {
                        Text("Doppio schermo").font(.system(size: 9, weight: .bold, design: .rounded)).lineLimit(1)
                            .foregroundStyle(Color(hex: 0xB4ADDC))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().stroke(Color(hex: 0xB4ADDC).opacity(0.5)))
                            .fixedSize()
                    }
                }
                Text(entry.blurb).font(.caption).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                    .help(entry.blurb)
            }
            Spacer(minLength: 4)
            action.fixedSize()
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(hover ? 0.045 : 0.025)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(hover ? 0.1 : 0.05)))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onHover { h in withAnimation(.easeOut(duration: 0.2)) { hover = h } }
    }

    @ViewBuilder var action: some View {
        switch emu.installing[entry.package] {
        case .working(let what, let f)?:
            Text(f.map { "\(what) \(Int($0 * 100)) %" } ?? what).font(.caption2.weight(.semibold))
                .foregroundStyle(ThorHome.yellow).lineLimit(1).monospacedDigit()
        case .done(let m)?:
            Label(m, systemImage: "checkmark.seal.fill").font(.caption2.weight(.semibold)).foregroundStyle(ThorHome.mint).lineLimit(1)
        case .failed(let m)?:
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(hex: 0xFF8A8A))
                installButton
            }
            .help(m)
        default:
            installButton
        }
    }

    @ViewBuilder var installButton: some View {
        switch entry.source {
        case .none:
            EmptyView()   // mai nel catalogo (`Entry.installable`)
        case .playStore:
            pill(L("Play Store"), icon: "arrow.up.right.square", primary: false) { openPlayStore() }
                .help(L("Pubblicato solo sul Play Store: apre la sua pagina sul Thor, l'installazione la fa il Play Store"))
        default:
            pill(preparing ? L("Controllo…") : L("Installa"), icon: "arrow.down.circle") { Task { await askAndInstall() } }
                .disabled(preparing || emu.busy || device.client == nil)
                .help(L("Scarica dalla fonte ufficiale (\(entry.origin ?? "")) e installa sul Thor, dopo la conferma"))
        }
    }

    func pill(_ t: String, icon: String, primary: Bool = true, action: @escaping () -> Void) -> some View {
        CatalogActionPill(title: t, icon: icon, primary: primary, cardHover: hover, action: action)
    }

    func openPlayStore() {
        guard let c = device.client else { return }
        let uri = AndroidShell.quote("market://details?id=" + entry.package)
        Task { _ = try? await c.background { try $0.run("input keyevent KEYCODE_WAKEUP; am start -a android.intent.action.VIEW -d \(uri) -p com.android.vending >/dev/null 2>&1 ; true") } }
    }

    /// Conferma esplicita con nome, versione e fonte ufficiale, poi scarica, controlla e installa (mai `-d`).
    func askAndInstall() async {
        guard let c = device.client else { return }
        preparing = true
        let rel = await emu.releaseToInstall(entry)
        preparing = false
        guard let rel else {
            let a = NSAlert()
            a.messageText = L("Nessuna versione da installare")
            a.informativeText = L("La fonte ufficiale di \(entry.name) non risponde o non ha un APK adatto al Thor. Riprova più tardi.")
            a.runModal()
            return
        }
        let a = NSAlert()
        let channel = rel.channel == .beta ? L(" (Beta)") : ""
        a.messageText = L("Installare \(entry.name) \(rel.version)\(channel) da \(entry.origin ?? "")?")
        a.informativeText = (rel.channel == .beta ? L("Il progetto pubblica solo versioni di prova. ") : "")
            + L("Cartuccia scarica l'APK dalla fonte ufficiale, controlla che sia un'app valida con il pacchetto atteso e lo installa sul Thor.")
        a.addButton(withTitle: L("Installa"))
        a.addButton(withTitle: L("Annulla"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if await emu.install(entry, release: rel, client: c) {
            await model.load(client: c)
            await emu.check(c, force: true)
            await model.checkUpdates()
        }
    }
}

/// Azione del catalogo. Installa (Cartuccia installa da sé) = pillola lavanda traslucida che si riempie di indaco al
/// passaggio sul pulsante o sulla scheda; Play Store (rimando esterno) = pillola neutra, un po' più chiara al passaggio.
struct CatalogActionPill: View {
    let title: String
    let icon: String
    let primary: Bool
    let cardHover: Bool
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        let lit = enabled && (hover || cardHover)
        let lavender = Color(hex: 0xB4ADDC)
        Button(action: action) {
            Label(title, systemImage: icon).font(.caption2.weight(.bold)).lineLimit(1)
                .foregroundStyle(primary ? .white.opacity(lit ? 1 : 0.9) : .white.opacity(hover && enabled ? 0.85 : 0.65))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(primary
                    ? AnyShapeStyle(lit ? Color.cartuccia.opacity(0.85) : lavender.opacity(0.14))
                    : AnyShapeStyle(.white.opacity(hover && enabled ? 0.1 : 0.06))))
                .overlay(Capsule().strokeBorder(primary
                    ? lavender.opacity(lit ? 0 : 0.35)
                    : .white.opacity(hover && enabled ? 0.18 : 0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hover = h } }
        .animation(.easeOut(duration: 0.15), value: cardHover)
    }
}
