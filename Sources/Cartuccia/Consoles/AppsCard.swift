import SwiftUI
import ADBKit
import CartucciaCore

/// Logo di «App e aggiornamenti» nel set di Pulizia, Salute e Salvataggi: un riquadro d'app crema con una freccia in
/// giù incisa (aggiornamento), piatto, ombra corta. Niente bagliori.
struct AppsLogo: View {
    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: s * 0.22, style: .continuous).fill(SavesLogo.cream)
                    .frame(width: s * 0.74, height: s * 0.74)
                // freccia incisa: in piccolo più spessa (si perderebbe)
                let w = s < 40 ? 0.11 : 0.085
                Path { p in
                    p.move(to: CGPoint(x: s * 0.5, y: s * 0.3))
                    p.addLine(to: CGPoint(x: s * 0.5, y: s * 0.64))
                    p.move(to: CGPoint(x: s * 0.36, y: s * 0.5))
                    p.addLine(to: CGPoint(x: s * 0.5, y: s * 0.64))
                    p.addLine(to: CGPoint(x: s * 0.64, y: s * 0.5))
                }
                .stroke(.black, style: StrokeStyle(lineWidth: s * w, lineCap: .round, lineJoin: .round))
                .blendMode(.destinationOut)
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.3), radius: s * 0.03, y: s * 0.02)
            .frame(width: g.size.width, height: g.size.height)
        }
    }
}

/// Scheda «App e aggiornamenti» (ex «Emulatori») nella veste di Salute e Pulizia: a sinistra il numero
/// grande (aggiornamenti disponibili) con sotto le icone vere delle app interessate, a destra spazio, cache e driver.
/// Tutta la scheda apre la pagina delle app (aggiorna, svuota cache, disinstalla, driver di Eden); ↻ ricontrolla.
/// Solo lettura qui: niente si installa o si toglie senza Conferma nella pagina.
struct AppsCard: View {
    @ObservedObject var apps = AppsModel.shared
    @ObservedObject var updater = EmulatorUpdater.shared
    @ObservedObject var drivers = DriverCheck.shared
    @ObservedObject var icons = AppIconStore.shared
    @EnvironmentObject var device: DeviceManager
    let open: () -> Void
    @State private var hover = false

    var checking: Bool { apps.loading || updater.checking || apps.updates.values.contains(.checking) }
    var ready: Bool { !apps.apps.isEmpty }
    var cache: Int64 { apps.apps.map(\.cache).reduce(0, +) }

    var summary: String {
        if !ready { return device.client == nil ? L("in attesa del Thor") : L("leggo le app del Thor…") }
        return L("\(apps.apps.count) app sul Thor")
    }
    /// Aggiornate per certo (versione confrontata da Cartuccia) e quelle che si verificano solo a mano nello Store/app.
    var current: Int { apps.updates.values.filter { $0 == .latest }.count }
    var manual: Int { apps.updates.values.filter { if case .unknown = $0 { return true }; return false }.count }

    var body: some View {
        ThorCard(L("App e aggiornamenti"), symbol: "arrow.down.app", color: ThorHome.blue, summary: summary,
                 icon: AnyView(AppsLogo().frame(width: 34, height: 34))) {
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(hover ? 0.9 : 0.4)).offset(x: hover ? 3 : 0)
        } content: {
            if !ready {
                // caricamento: l'anello vuoto con il raggio di luce che gira (niente rotellina di sistema)
                HStack(spacing: 22) {
                    AppsRing(current: 0, ready: 0, manual: 0, total: 0, scanning: true).frame(width: 122, height: 122)
                    Text(device.client == nil ? "in attesa del Thor" : "leggo le app del Thor…")
                        .font(.callout).foregroundStyle(.white.opacity(0.5))
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
            } else {
                // («più personalità») A sinistra l'anello delle app nello stile della Pulizia: verde le
                // aggiornate, giallo quelle da aggiornare, sottile e trasparente quelle da verificare a mano; mentre si
                // confrontano le versioni un raggio luminoso gira sull'anello. Mai «tutto aggiornato».
                // Composta come la Pulizia: anello grande a sinistra, a destra il numero grande che
                // riempie lo spazio e sotto UNA fila di colonne distribuite su tutta la larghezza (legenda con i tratti
                // dell'anello, poi spazio, cache e driver), come le icone sotto i GB della Pulizia.
                let n = apps.updatableCount
                HStack(alignment: .center, spacing: 22) {
                    AppsRing(current: current, ready: n, manual: manual,
                             total: apps.apps.count, scanning: checking, carousel: carousel)
                        .frame(width: 122, height: 122)
                    VStack(alignment: .leading, spacing: 8) {
                        // Il numero poggia sulla riga di «controllate da Cartuccia» (ultima riga del testo
                        // accanto) e sale fino alla cima di «aggiornate»: un blocco compatto.
                        HStack(alignment: .lastTextBaseline, spacing: 10) {
                            Text("\(n > 0 ? n : current)").font(.system(size: 74, weight: .bold, design: .rounded))
                                .foregroundStyle(n > 0 ? ThorHome.yellow : .white).contentTransition(.numericText())
                            VStack(alignment: .leading, spacing: 1) {
                                Text(n > 0 ? L("da aggiornare") : (current == 1 ? L("aggiornata") : L("aggiornate")))
                                    .font(.system(.title2, design: .rounded).weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                                if !checking && n > 0 {
                                    // con aggiornamenti pronti le aggiornate diventano un'etichetta compatta qui, così
                                    // sotto restano al massimo quattro colonne
                                    Label { Text(verbatim: "\(current) ") + Text(current == 1 ? L("aggiornata") : L("aggiornate")) } icon: {
                                        Image(systemName: "checkmark.circle.fill")
                                    }
                                    .font(.caption.weight(.semibold)).foregroundStyle(ThorHome.green)
                                    .help(L("App già all'ultima versione, controllate da Cartuccia"))
                                } else {
                                    Text(checking ? L("confronto le versioni…") : L("controllate da Cartuccia"))
                                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                                }
                            }
                            .lineLimit(1).minimumScaleFactor(0.7)
                        }
                        // Una fila se c'entra, altrimenti due righe ordinate da due colonne.
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: 0) {
                                ForEach(Array(stats.enumerated()), id: \.offset) { i, st in
                                    if i > 0 { Spacer(minLength: 14) }
                                    column(icon: st.icon, st.value, st.label, help: st.help, color: st.color)
                                }
                            }
                            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                                ForEach(Array(stride(from: 0, to: stats.count, by: 2)), id: \.self) { i in
                                    GridRow {
                                        compactStat(stats[i])
                                        if i + 1 < stats.count { compactStat(stats[i + 1]) }
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.trailing, 26)
                .frame(maxHeight: .infinity)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture { if ready { open() } }
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h } }
        .overlay(alignment: .bottomTrailing) {
            Button { recheck(force: true) } label: {
                Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).disabled(checking || updater.busy)
            .iconHelp(L("Controlla di nuovo")).padding(10)
        }
        .task(id: device.client?.serial) { recheck(force: false) }
    }

    /// Statistiche sotto il numero: al massimo quattro (le aggiornate, se servono, stanno accanto al numero).
    struct Stat { let icon: String; let value: String; let label: String; let help: String; var color: Color? = nil }
    var stats: [Stat] {
        var v = [
            Stat(icon: "hand.tap", value: "\(manual)", label: L("a mano"),
                 help: L("Per queste app la versione nuova non si legge da fuori (Play Store, Obtainium, APK): nella pagina «Verifica» apre sul Thor il posto dove aggiornarle")),
            Stat(icon: "internaldrive", value: fmtSize(apps.totalSize), label: L("occupate"), help: L("Spazio occupato dalle app")),
            Stat(icon: "clock.arrow.2.circlepath", value: fmtSize(cache), label: L("di cache"), help: L("Cache delle app")),
        ]
        if let d = drivers.status {
            v.append(Stat(icon: "cpu", value: d.newer ? d.latest : d.installed, label: d.newer ? L("Turnip nuovo") : L("Turnip"),
                          help: d.newer ? L("Driver nuovo per Eden: si aggiunge dalla pagina") : L("Driver grafico di Eden"),
                          color: d.newer ? ThorHome.yellow : nil))
        }
        return v
    }

    /// Versione compatta per le schede strette: icona, valore ed etichetta su una riga.
    func compactStat(_ s: Stat) -> some View {
        HStack(spacing: 5) {
            Image(systemName: s.icon).font(.system(size: 11, weight: .semibold)).frame(width: 14)
                .foregroundStyle(s.color ?? .white.opacity(0.6))
            Text(s.value).font(.system(.callout, design: .rounded).weight(.semibold)).monospacedDigit()
                .foregroundStyle(s.color ?? .white)
            Text(s.label).font(.caption).foregroundStyle(.white.opacity(0.5))
        }
        .lineLimit(1).fixedSize()
        .help(s.help)
    }

    /// Una colonna della fila sotto il numero: segno (tratto dell'anello o icona), valore, etichetta.
    func column(mark: AnyView? = nil, icon: String? = nil, _ value: String, _ label: String, help: String = "", color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Group {
                if let mark { mark } else if let icon { Image(systemName: icon).font(.system(size: 12, weight: .semibold)) }
            }
            .frame(height: 14, alignment: .leading)
            .foregroundStyle(color ?? .white.opacity(0.6))
            Text(value).font(.system(.headline, design: .rounded)).monospacedDigit().foregroundStyle(color ?? .white)
            Text(label).font(.caption2).foregroundStyle(.white.opacity(0.5))
        }
        .lineLimit(1).fixedSize()
        .help(help)
    }

    /// Voce della legenda: un trattino come quello dell'anello (pieno o sottile e trasparente), numero e parola.
    func legend(_ color: Color, full: Bool, _ value: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(full ? color : color.opacity(0.42)).frame(width: 14, height: full ? 6 : 3.5)
            Text(value).font(.system(.callout, design: .rounded).weight(.bold)).monospacedDigit().foregroundStyle(.white)
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .lineLimit(1).fixedSize()
    }

    /// Icone che passano al centro dell'anello: prima quelle da aggiornare, poi gli emulatori, poi le altre.
    var carousel: [AppsModel.App] {
        let up = apps.apps.filter { apps.hasUpdate($0.id) }
        let emu = apps.apps.filter { $0.kind == .emulator && !apps.hasUpdate($0.id) }
        let rest = apps.apps.filter { $0.kind != .emulator && !apps.hasUpdate($0.id) }
        return (up + emu + rest).filter { icons.images[$0.id] != nil }
    }

    func chip(_ text: String, icon: String, help: String, color: Color? = nil) -> some View {
        Label(text, systemImage: icon)
            .font(.system(size: 11, weight: .semibold, design: .rounded)).monospacedDigit()
            .foregroundStyle(color ?? .white.opacity(0.75)).lineLimit(1).fixedSize()
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(Capsule().fill((color ?? .white).opacity(color == nil ? 0.08 : 0.15)))
            .help(help)
    }

    /// Solo lettura: versioni degli emulatori e del driver, poi elenco delle app (che ricontrolla gli aggiornamenti).
    func recheck(force: Bool) {
        guard let c = device.client else { return }
        // in parallelo: l'elenco delle app (dal Thor) e le versioni degli emulatori (dalla rete); poi il confronto
        Task {
            async let emu: Void = updater.check(c, force: force)
            async let drv: Void = drivers.check(c)
            if force || apps.apps.isEmpty { await apps.load(client: c) }
            _ = await (emu, drv)
            await apps.checkUpdates()
        }
    }
}

/// Driver Turnip di Eden nella pagina delle app (prima stava nella scheda Emulatori): installato e ultimo pubblicato,
/// «Metti in Eden…» con conferma (aggiunge il file nella cartella dei driver di Eden, non tocca quello attuale).
struct DriverRow: View {
    @ObservedObject var drivers = DriverCheck.shared
    @EnvironmentObject var device: DeviceManager
    @State private var confirm = false

    var body: some View {
        if let d = drivers.status {
            HStack(spacing: 12) {
                Image(systemName: "cpu.fill").font(.system(size: 20)).foregroundStyle(SavesLogo.cream).frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Driver grafico Turnip (Eden)").font(.callout.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    Text(d.newer ? "installato \(d.installed) · nuovo \(d.latest)" : "\(d.installed) · il più recente")
                        .font(.caption).foregroundStyle(d.newer ? ThorHome.yellow : .white.opacity(0.5)).lineLimit(1)
                    if let n = drivers.note {
                        Text(n).font(.caption).foregroundStyle(Color(hex: 0x9BE7B4)).lineLimit(3).fixedSize(horizontal: false, vertical: true).help(n)
                    }
                }
                Spacer()
                if d.newer, d.asset != nil {
                    if drivers.working { ProgressView().controlSize(.small) }
                    else if confirm {
                        Button("No") { confirm = false }.controlSize(.small)
                        Button("Aggiungi") {
                            confirm = false
                            if let c = device.client { Task { await drivers.install(c) } }
                        }
                        .controlSize(.small).buttonStyle(.borderedProminent).tint(Color.cartuccia)
                    } else {
                        Button("Metti in Eden…") { confirm = true }.controlSize(.small)
                            .help("Scarica \(d.latest) e lo aggiunge alla cartella dei driver di Eden (non tocca quello attuale)")
                    }
                } else {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(ThorHome.green)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(d.newer ? ThorHome.yellow.opacity(0.08) : .white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(d.newer ? ThorHome.yellow.opacity(0.4) : .white.opacity(0.08)))
        }
    }
}

/// Anello delle app (stessa grammatica del cerchio della Pulizia): tratti pieni per ciò che Cartuccia sa (aggiornate in
/// verde, da aggiornare in giallo), tratto sottile e trasparente per ciò che si verifica a mano, con il raccordo
/// graduale tra i due. Al centro il numero delle app. Durante il controllo un raggio di luce gira sull'anello.
struct AppsRing: View {
    let current: Int, ready: Int, manual: Int, total: Int
    var scanning = false
    /// App le cui icone vere passano al centro (una alla volta, in dissolvenza).
    var carousel: [AppsModel.App] = []
    var lineWidth: CGFloat = 15
    @State private var drawn = false

    var body: some View {
        let parts: [(Color, Int, Bool)] = [(ThorHome.yellow, ready, true), (ThorHome.green, current, true),
                                            (Color(hex: 0xB4ADDC), manual, false)].filter { $0.1 > 0 }
        let sum = max(1, parts.map(\.1).reduce(0, +))
        let thin = lineWidth * 0.42
        let hasThin = parts.contains { !$0.2 }
        let arcs: [(id: Int, color: Color, from: Double, to: Double, lit: Bool, ts: Bool, te: Bool)] = {
            var a = 0.0, out: [(Int, Color, Double, Double, Bool, Bool, Bool)] = []
            let litCount = parts.filter(\.2).count
            var litSeen = 0
            for (i, p) in parts.enumerated() {
                let f = Double(p.1) / Double(sum)
                var ts = false, te = false
                if p.2 { ts = hasThin && litSeen == 0; te = hasThin && litSeen == litCount - 1; litSeen += 1 }
                out.append((i, p.0, a, a + f, p.2, ts, te)); a += f
            }
            return out
        }()
        ZStack {
            Circle().inset(by: lineWidth / 2).stroke(.white.opacity(0.07), lineWidth: lineWidth)
            ZStack {
                ForEach(arcs, id: \.id) { a in
                    TaperedArc(from: a.from, to: a.to, full: a.lit ? lineWidth : thin, thin: thin,
                               swell: a.lit && hasThin ? 0...(arcs.filter(\.lit).map(\.to).max() ?? 0) : nil, track: lineWidth)
                        .fill(a.lit ? AnyShapeStyle(LinearGradient(colors: [a.color.opacity(0.85), a.color], startPoint: .top, endPoint: .bottom))
                                    : AnyShapeStyle(a.color.opacity(0.42)))
                }
            }
            .mask(
                Circle().inset(by: lineWidth / 2).trim(from: 0, to: drawn ? 1 : 0)
                    .stroke(.white, style: StrokeStyle(lineWidth: lineWidth + 2, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            )
            if scanning {
                // raggio di luce che gira (confronto delle versioni in corso)
                TimelineView(.animation) { tl in
                    let t = tl.date.timeIntervalSinceReferenceDate
                    Circle().inset(by: lineWidth / 2)
                        .trim(from: 0, to: 0.18)
                        .stroke(AngularGradient(colors: [.white.opacity(0), .white.opacity(0.7)], center: .center,
                                                startAngle: .degrees(0), endAngle: .degrees(65)),
                                style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                        .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 1.6) / 1.6 * 360))
                        .blendMode(.plusLighter)
                }
            }
            // Al centro le icone VERE delle app, una alla volta (puntino giallo se da aggiornare), e il numero sotto.
            TimelineView(.periodic(from: .now, by: 2.4)) { tl in
                let i = carousel.isEmpty ? 0 : Int(tl.date.timeIntervalSinceReferenceDate / 2.4) % carousel.count
                VStack(spacing: 2) {
                    if !carousel.isEmpty {
                        let a = carousel[i]
                        AppIconView(pkg: a.id, name: a.name, tint: Color.cartuccia)
                            .scaleEffect(0.82).frame(width: 32, height: 32)
                            .overlay(alignment: .topTrailing) {
                                if ready > 0 && i < ready {
                                    Circle().fill(ThorHome.yellow).frame(width: 8, height: 8)
                                        .overlay(Circle().stroke(Color(hex: 0x2A2450), lineWidth: 1.5)).offset(x: 2, y: -2)
                                }
                            }
                            .id(a.id)
                            .transition(.asymmetric(insertion: .scale(scale: 0.6).combined(with: .opacity),
                                                    removal: .scale(scale: 1.2).combined(with: .opacity)))
                    }
                    if total > 0 {
                        Text("\(total) app").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.7))
                    }
                }
                .animation(.spring(response: 0.45, dampingFraction: 0.75), value: i)
            }
        }
        .onAppear { withAnimation(.smooth(duration: 0.9)) { drawn = true } }
        .help("\(current) aggiornate · \(ready) da aggiornare · \(manual) da verificare a mano")
    }
}
