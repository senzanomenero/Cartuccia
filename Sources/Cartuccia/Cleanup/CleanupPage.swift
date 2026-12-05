import SwiftUI
import ADBKit
import CartucciaCore

// MARK: - Scheda nella panoramica

/// Scheda «Pulizia» nella panoramica del Thor, composta al centro: a sinistra il Thor col minigioco
/// durante il controllo, poi la ciambella; a destra il numero grande e sotto la fila di icone della stessa larghezza.
struct CleanupCard: View {
    @ObservedObject var cleanup = CleanupModel.shared
    let open: () -> Void
    let rescan: () -> Void

    /// Sezioni da liberare (i file grandi no: sono giochi), dalla più pesante.
    var parts: [(id: String, size: Int64)] {
        cleanup.recommendedParts
    }

    static let leftSide: CGFloat = 118
    static let thorWidth: CGFloat = 96
    /// Ciambella alta quanto il blocco di destra (numero, icone, Rivedi).
    static let donutSide: CGFloat = 134
    /// Colonna della freccetta e del ↻ a destra (+ pochi punti di respiro).
    static let iconColumn: CGFloat = 24
    /// Larghezza della scheda decisa dalla panoramica (metà riga): da lì la larghezza del contenuto. Prima si misurava
    /// il contenuto stesso, e il numero che cresceva allargava la scheda (che allargava il numero…).
    let width: CGFloat
    /// Nel pannello della barra dei menu: niente Thor del minigioco (poco spazio) e scheda più bassa.
    var showThor = true
    var height: CGFloat = 230
    var contentW: CGFloat { max(200, width - 32 - CleanupLogo.inset(34) * 2) }
    @State private var numW: CGFloat = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ToolIcon(style: .cleanup, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Pulizia").font(.system(.headline, design: .rounded)).foregroundStyle(.white)
                    Text(summary).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                Spacer()
                // In alto la freccetta (tutta la scheda si apre col clic); il ricontrollo sta in basso.
                if clickable {
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(hover ? 0.9 : 0.4)).offset(x: hover ? 3 : 0)
                }
            }
            Spacer(minLength: 0)
            // Geometria: il contenuto parte dal bordo visibile del logo e finisce allo stesso margine a destra.
            Group {
                if cleanup.scanning { scanningLayout } else if cleanup.lastScan != nil { resultLayout }
            }
            .frame(width: contentW)
            .padding(.horizontal, CleanupLogo.inset(34))

            .transition(.opacity)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(width: width, height: height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(hover && clickable ? 0.1 : 0.07)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(hover && clickable ? 0.2 : 0.1)))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture { if clickable { open() } }
        // ↻ in basso a destra: risponde solo al clic sull'icona
        .overlay(alignment: .bottomTrailing) {
            if !cleanup.scanning && cleanup.lastScan != nil {
                Button(action: rescan) {
                    Image(systemName: "arrow.clockwise").font(.system(size: 13, weight: .semibold))
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).iconHelp(L("Controlla di nuovo"))
                .padding(10)
            }
        }
        .scaleEffect(hover && clickable ? 1.01 : 1)
        .rotationEffect(.degrees(wiggle), anchor: .center)
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h } }
        .help(clickable ? "Apri per scegliere cosa pulire" : "")
        .animation(.smooth(duration: 0.4), value: cleanup.scanning)
        // Piccoli suoni: un «pop» per ogni passo (note che salgono) e un accordo a fine controllo.
        // Piccoli suoni (solo nella scheda dell'app): un «pop» per ogni passo (note che salgono) e un accordo a fine controllo.
        .onChange(of: cleanup.stepIndex) { _, i in
            guard cleanup.scanning, NSApp?.isActive == true, i < CleanupModel.stepIDs.count else { return }
            SplashSound.play("step-\(i)", volume: 0.35, setting: "toolSounds")
        }
        .onChange(of: cleanup.scanning) { was, now in
            if was && !now && NSApp?.isActive == true { SplashSound.play("scan-done", volume: 0.3, setting: "toolSounds") }
        }
        // Bagliore che attraversa la scheda insieme al tremolio.
        .overlay {
            GeometryReader { g in
                LinearGradient(colors: [.clear, .white.opacity(0.22), .white.opacity(0.32), .white.opacity(0.22), .clear],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: g.size.width * 0.28)
                    .rotationEffect(.degrees(18))
                    .offset(x: shine * (g.size.width * 1.4) - g.size.width * 0.35)
                    .frame(height: g.size.height * 1.6)
                    .offset(y: -g.size.height * 0.3)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .allowsHitTesting(false)
            .opacity(shine > 0 && shine < 1 ? 1 : 0)
        }
        // Ogni tanto un piccolo tremolio per suggerire che si apre (mai col mouse sopra).
        .task(id: clickable) {
            while clickable && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(9))
                guard clickable, !hover, !Task.isCancelled else { continue }
                shine = 0.001
                withAnimation(.easeInOut(duration: 0.55)) { shine = 0.999 }
                for a in [1.4, -1.4, 0.9, -0.6, 0.0] {
                    withAnimation(.easeInOut(duration: 0.09)) { wiggle = a }
                    try? await Task.sleep(for: .milliseconds(90))
                }
                try? await Task.sleep(for: .milliseconds(120))
                shine = 0
            }
        }
    }

    @State private var hover = false
    @State private var wiggle: Double = 0
    @State private var shine: CGFloat = 0
    var clickable: Bool { !cleanup.scanning && cleanup.lastScan != nil && !cleanup.groups.isEmpty }

    var summary: String {
        if cleanup.scanning { return L("controllo in corso, solo lettura…") }
        guard let d = cleanup.lastScan else { return L("in attesa del Thor") }
        return L("controllato alle \(d.formatted(date: .omitted, time: .shortened))")
    }

    @State private var numRatio: CGFloat = 4.2     // larghezza del numero per punto di carattere (misurata)
    @State private var numFont: CGFloat = 60

    /// Numero grande: il carattere si sceglie perché il numero riempia ESATTAMENTE lo spazio disponibile (larghezza
    /// misurata e ricalcolata), entro un massimo che dipende dall'altezza. La sua larghezza è la misura del blocco.
    func bigNumber(_ v: Int64, available: CGFloat, cap: CGFloat) -> some View {
        let f = min(cap, max(28, available / max(numRatio, 1)))
        return Text(fmtSize(v))
            .font(.system(size: f, weight: .bold, design: .rounded)).foregroundStyle(.white)
            .contentTransition(.numericText()).monospacedDigit()
            .lineLimit(1).fixedSize()
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                numW = w
                let r = w / f
                if abs(r - numRatio) > 0.02 { numRatio = r }
            }
    }

    var donut: CGFloat { min(134, max(104, contentW - numW - 24)) }

    /// Thor più grande possibile in altezza; il numero riempie il resto (spazio tra i due = 24).
    var thorW: CGFloat { showThor ? 128 : -24 }

    /// Durante il controllo: numero a sinistra, sotto le icone dei passi larghe quanto il numero
    /// (effetto Dock sul passo in corso) e il nome del passo; il Thor col minigioco a destra.
    var scanningLayout: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                bigNumber(cleanup.foundSoFar, available: contentW - thorW - 24, cap: 72)
                DockSteps(index: cleanup.stepIndex, width: numW)
                Text(cleanup.step).font(.callout).foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1).frame(width: numW)
                    .contentTransition(.opacity).animation(.easeOut(duration: 0.2), value: cleanup.step)
            }
            Spacer(minLength: 0)
            if showThor {
                ThorTrashGame(width: thorW)
                    .help("Passa col mouse sullo schermo per muovere il cestino")
            }
        }
    }

    var itemsCount: Int { cleanup.recommendedCount }

    /// Finito: la ciambella a sinistra; a destra (fino al margine) il numero con sotto le icone compattate alla sua
    /// larghezza e Rivedi.
    @ViewBuilder var resultLayout: some View {
        if parts.isEmpty {
            HStack(spacing: 20) {
                ToolIcon(style: .cleanup, size: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Tutto pulito").font(.system(size: 40, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    Text(cleanup.groups.isEmpty ? "niente da liberare" : "niente di consigliato · apri per vedere il resto")
                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                Spacer(minLength: 0)
            }
        } else {
            // GB e icone rimpiccioliti da destra in basso tenendo fermo l'angolo in alto a sinistra: finiscono pochi
            // punti prima della colonna della freccetta e del ↻, che danno la profondità.
            let avail0 = contentW - Self.donutSide - 24
            let f0 = min(76, max(28, avail0 / max(numRatio, 1)))
            let f1 = min(76, max(28, (avail0 - Self.iconColumn) / max(numRatio, 1)))
            let k = f1 / f0
            let donutSize = min(134, max(104, contentW - f0 * numRatio - 24))
            let dropped = (f0 - f1) * 1.17 + 38 * (1 - k)      // quanto si abbassa il blocco senza compenso
            HStack(alignment: .center, spacing: 24) {
                CompositionDonut(sections: cleanup.donutParts, lineWidth: 15, center: "\(itemsCount)", caption: itemsCount == 1 ? L("voce") : L("voci"))
                    .frame(width: donutSize, height: donutSize)
                VStack(alignment: .center, spacing: 8 * k) {
                    bigNumber(cleanup.reclaimable, available: avail0 - Self.iconColumn, cap: 76)
                    // Tutte le sezioni con qualcosa: accese quelle consigliate (GB consigliati), tenui le altre (GB totali).
                    let all = cleanup.donutParts
                    let shown = all.count > 7 ? Array(all.prefix(7)) : all
                    HStack(spacing: 0) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { i, p in
                            if i > 0 { Spacer(minLength: 2) }
                            let lit = p.recommended > 0
                            VStack(spacing: 2) {
                                ToolIcon(style: .section(p.id), size: 24 * k * (lit ? 1 : 0.86)).opacity(lit ? 1 : 0.45)
                                Text(fmtSize(lit ? p.recommended : p.total)).font(.system(size: 9 * max(k, 0.85), weight: .semibold, design: .rounded))
                                    .monospacedDigit().foregroundStyle(.white.opacity(lit ? 0.6 : 0.32)).lineLimit(1).fixedSize()
                            }
                            .frame(height: 24 * k + 14, alignment: .bottom)
                            .help(ToolStyle.section(p.id).title + (lit ? "" : L(" · non scelto di base")))
                        }
                    }
                    .frame(width: numW)
                }
                .frame(width: numW)
                // la ciambella resta centrata; il blocco sale (come prima) e non scende rimpicciolendosi
                .offset(y: -16 - dropped / 2)
                Spacer(minLength: 0)
            }
        }
    }
}

/// Le icone dei passi in una fila di larghezza FISSA (quella del numero), come il Dock del Mac: il passo in corso è più
/// grande, i vicini un po' meno; le icone si ridimensionano per restare sempre nella stessa larghezza.
struct DockSteps: View {
    let index: Int
    let width: CGFloat
    var gap: CGFloat = 4

    var body: some View {
        let ids = CleanupModel.stepIDs
        let weights = ids.indices.map { i -> CGFloat in
            guard index < ids.count else { return 1 }
            let d = CGFloat(i - index)
            return 1 + 0.6 * exp(-(d * d) / 1.4)
        }
        let base = max(8, (width - gap * CGFloat(ids.count - 1)) / weights.reduce(0, +))
        HStack(alignment: .bottom, spacing: gap) {
            ForEach(Array(ids.enumerated()), id: \.offset) { i, id in
                ToolIcon(style: .section(id), size: base * weights[i], dimmed: i > index)
            }
        }
        .frame(width: width, alignment: .leading)
        .animation(.spring(response: 0.4, dampingFraction: 0.65), value: index)
    }
}

// MARK: - Pagina (come Ayn Thor)

/// Pagina della Pulizia impaginata come Ayn Thor: intestazione con il logo, il nome e Conferma; sotto una pillola per
/// sezione con le sue informazioni e «Approfondisci», che apre la Gestione (chiara o scura come il tema).
struct CleanupPage: View {
    @ObservedObject var cleanup = CleanupModel.shared
    @EnvironmentObject var device: DeviceManager
    let close: () -> Void
    /// Testo del pulsante per tornare («Ayn Thor» nella panoramica, «Indietro» nella barra dei menu).
    var backLabel = L("AYN Thor")
    @State private var managing: String?
    @State private var shown = false
    @ObservedObject var chd = ChdModel.shared

    var client: ADBClient? { device.client }
    var root: String? { device.volumes.compactMap(\.romRoot).first }
    var busy: Bool { cleanup.phase == .running || cleanup.phase == .done }

    var body: some View {
        ZStack {
            if chd.pageOpen {
                ChdPage { withAnimation(.smooth(duration: 0.35)) { chd.pageOpen = false } }
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else if let m = managing {
                CleanupManager(cleanup: cleanup, section: m) { withAnimation(.smooth(duration: 0.35)) { managing = nil } }
                    .padding(.horizontal, 28).padding(.bottom, 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                overview
                    .blur(radius: busy ? 6 : 0).opacity(busy ? 0.25 : 1)
                    .transition(.opacity)
            }
            if cleanup.phase == .running { runningView.transition(.opacity) }
            if cleanup.phase == .done { doneView.transition(.opacity) }
        }
        .animation(.smooth(duration: 0.3), value: cleanup.phase)
        .fontDesign(.rounded)
        .onAppear { withAnimation(.smooth(duration: 0.4)) { shown = true } }
    }

    /// Tutte le sezioni possibili, sempre allo stesso posto: quelle senza risultati restano spente.
    var allGroups: [CleanupModel.Group] {
        CleanupModel.stepIDs.map { id in
            cleanup.groups.first { $0.id == id }
                ?? CleanupModel.Group(id: id, title: ToolStyle.section(id).title, symbol: "", color: .clear,
                                      explanation: L("Niente da pulire qui."), items: [])
        }
    }

    var overview: some View {
        VStack(spacing: 14) {
            // In alto a sinistra: freccia per tornare (non fa nulla, come Annulla)
            HStack(spacing: 10) {
                Button { cleanup.cancel(); close() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: 15, weight: .bold))
                        Text(backLabel).font(.system(.title3, design: .rounded).weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(.white.opacity(0.08)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                Text(cleanup.lastScan.map { "Pulizia · controllato alle \($0.formatted(date: .omitted, time: .shortened)) · solo lettura" } ?? "Pulizia")
                    .font(.callout).foregroundStyle(.white.opacity(0.5))
                Spacer()
            }
            .padding(.horizontal, 28)
            // Composizione fissa: ogni sezione ha il suo posto, così la pagina non cambia forma tra un controllo e l'altro.
            GeometryReader { geo in
                let gap: CGFloat = 14
                let W = geo.size.width + gap, H = geo.size.height + gap
                ZStack(alignment: .topLeading) {
                    ForEach(Array(allGroups.enumerated()), id: \.element.id) { i, g in
                        let r = Self.slot(g.id)
                        SectionCard(group: g, cleanup: cleanup) { withAnimation(.smooth(duration: 0.35)) { managing = g.id } }
                            .frame(width: r.width * W - gap, height: r.height * H - gap)
                            .offset(x: r.minX * W, y: r.minY * H)
                            .modifier(ThorHome.Appear(index: i, shown: shown))
                    }
                    // Strumento a parte nella stessa composizione: ISO già sul Thor → CHD (lento, passa dal Mac).
                    let r = Self.slot("chd")
                    ChdTile(chd: chd) { withAnimation(.smooth(duration: 0.35)) { chd.pageOpen = true } }
                        .frame(width: r.width * W - gap, height: r.height * H - gap)
                        .offset(x: r.minX * W, y: r.minY * H)
                        .modifier(ThorHome.Appear(index: allGroups.count, shown: shown))
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
            .padding(.horizontal, 28)
            .disabled(cleanup.phase == .confirming)
            .opacity(cleanup.phase == .confirming ? 0.4 : 1)
            if cleanup.phase == .confirming {
                confirmPanel.padding(.horizontal, 28).transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                actionBar.padding(.horizontal, 28)
            }
        }
        .padding(.bottom, 18)
    }

    /// Posto fisso di ogni sezione nella composizione (frazioni dell'area). In alto a destra il posto di
    /// «Comprimi in CHD»: Installazioni 0,40, Cache 0,36, CHD 0,24; sotto la Cache Switch e Shader a metà.
    static func slot(_ id: String) -> CGRect {
        switch id {
        case "apk":    return CGRect(x: 0, y: 0, width: 0.40, height: 0.70)
        case "cache":  return CGRect(x: 0.40, y: 0, width: 0.36, height: 0.36)
        case "chd":    return CGRect(x: 0.76, y: 0, width: 0.24, height: 0.36)
        case "switch": return CGRect(x: 0.40, y: 0.36, width: 0.30, height: 0.34)
        case "shader": return CGRect(x: 0.70, y: 0.36, width: 0.30, height: 0.34)
        case "big":    return CGRect(x: 0, y: 0.70, width: 0.28, height: 0.30)
        case "media":  return CGRect(x: 0.28, y: 0.70, width: 0.24, height: 0.30)
        case "dup":    return CGRect(x: 0.52, y: 0.70, width: 0.24, height: 0.30)
        default:       return CGRect(x: 0.76, y: 0.70, width: 0.24, height: 0.30)   // unplayed (prima: resti di app)
        }
    }

    /// Composizione della Salute: quella della Pulizia PRIMA del posto per «Comprimi in CHD» — la Salute ha
    /// 8 sezioni e nessuna pillola in più, quindi la sezione larga (BIOS) torna a tutta riga.
    static func healthSlot(_ id: String) -> CGRect {
        switch id {
        case "apk":    return CGRect(x: 0, y: 0, width: 0.52, height: 0.70)
        case "cache":  return CGRect(x: 0.52, y: 0, width: 0.48, height: 0.36)
        case "switch": return CGRect(x: 0.52, y: 0.36, width: 0.24, height: 0.34)
        case "shader": return CGRect(x: 0.76, y: 0.36, width: 0.24, height: 0.34)
        default:       return slot(id)
        }
    }

    /// Approfondisci e Conferma sotto le pillole, con più personalità.
    var actionBar: some View {
        HStack(spacing: 14) {
            Button { withAnimation(.smooth(duration: 0.35)) { managing = cleanup.groups.first?.id } } label: {
                HStack(spacing: 12) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.cartuccia)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(.white))
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Approfondisci").font(.system(.title3, design: .rounded).weight(.bold))
                        Text("scegli voce per voce").font(.caption).opacity(0.75)
                    }
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).opacity(0.7)
                }
                .foregroundStyle(.white)
                .padding(.leading, 10).padding(.trailing, 20).padding(.vertical, 9)
                .background(Capsule().fill(.white.opacity(0.18)))
                .overlay(Capsule().strokeBorder(.white.opacity(0.45), lineWidth: 1.2))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(cleanup.groups.isEmpty)
            Spacer()
            ConfirmButton(count: cleanup.selection.count, size: cleanup.selectedSize, enabled: !cleanup.selection.isEmpty) {
                if cleanup.destructiveSelection.isEmpty { go() } else { withAnimation(.smooth(duration: 0.3)) { cleanup.phase = .confirming } }
            }
        }
    }

    /// Riepilogo finale (solo se ci sono cancellazioni): cosa sparisce per sempre dal Thor.
    var confirmPanel: some View {
        let d = cleanup.destructiveSelection
        let moving = cleanup.selectedItems.count - d.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ThorHome.yellow)
                Text("\(d.count) \(d.count == 1 ? L("elemento verrà eliminato") : L("elementi verranno eliminati")) per sempre (\(fmtSize(d.map(\.size).reduce(0, +))))")
                    .font(.headline).foregroundStyle(.white)
            }
            Text(L("Su Android non c'è il cestino: non si potranno recuperare.") + (moving > 0 ? L(" Gli altri \(moving) vengono prima copiati sul Mac e verificati.") : ""))
                .font(.callout).foregroundStyle(.white.opacity(0.65))
            VStack(alignment: .leading, spacing: 2) {
                ForEach(d.prefix(5)) { it in
                    Text("· \(it.title) — \(fmtSize(it.size))").font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                if d.count > 5 { Text("e altri \(d.count - 5)…").font(.caption).foregroundStyle(.white.opacity(0.45)) }
            }
            HStack {
                Button("Torna indietro") { withAnimation { cleanup.phase = .results } }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
                Spacer()
                Button { go() } label: {
                    Text("Elimina per sempre").font(.callout.weight(.semibold))
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background(Capsule().fill(ThorHome.red)).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(ThorHome.red.opacity(0.6)))
    }

    func go() {
        guard let c = client, let r = root else { return }
        Task { await cleanup.run(client: c, root: r) }
    }

    var runningView: some View {
        VStack(spacing: 16) {
            ThorTrashGame(width: 240, emptying: true)
            Text("Pulisco…").font(.title2.weight(.bold)).foregroundStyle(.white)
            Text(cleanup.runStep).font(.callout).foregroundStyle(.white.opacity(0.7)).lineLimit(1).padding(.horizontal, 60)
            ProgressView(value: cleanup.progress).tint(Color.cartuccia).frame(width: 260)
        }
    }

    var doneView: some View {
        VStack(spacing: 14) {
            ToolIcon(style: .cleanup, size: 96).padding(.bottom, 8)
            ForEach(Array(cleanup.report.enumerated()), id: \.offset) { i, l in
                Text(l).font(i == 0 ? .title2.weight(.bold) : .callout)
                    .foregroundStyle(.white.opacity(i == 0 ? 1 : 0.65)).multilineTextAlignment(.center)
            }
            Button { cleanup.phase = .idle; close() } label: {
                Text("Fine").font(.callout.weight(.semibold))
                    .padding(.horizontal, 26).padding(.vertical, 8)
                    .background(Capsule().fill(Color.cartuccia)).foregroundStyle(.white)
            }
            .buttonStyle(.plain).keyboardShortcut(.defaultAction).padding(.top, 8)
        }
        .padding(.horizontal, 40)
    }
}

/// Pillola di una sezione. Si adatta al suo formato nella composizione: grande (icona grande, totale e le voci più
/// pesanti), larga (in orizzontale) o piccola (in verticale, essenziale). Tutta cliccabile: apre la Gestione su questa
/// sezione; al passaggio del mouse si solleva.
private struct SectionCard: View {
    let group: CleanupModel.Group
    @ObservedObject var cleanup: CleanupModel
    let manage: () -> Void
    @State private var hover = false

    var body: some View {
        let style = ToolStyle.section(group.id)
        let empty = group.items.isEmpty
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            Group {
                if h >= 250 && w >= 280 { large(style, w: w, h: h) }
                else if w >= h * 1.7 { wide(style, w: w, h: h) }
                else { small(style, w: w, h: h) }
            }
            .frame(width: w, height: h, alignment: .topLeading)
        }
        .saturation(empty ? 0 : 1)
        .opacity(empty ? 0.4 : 1)
        .allowsHitTesting(!empty)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [style.top.opacity(hover ? 0.22 : 0.12), .white.opacity(0.05)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(hover ? 0.2 : 0.1)))
        .scaleEffect(hover ? 1.015 : 1)
        .shadow(color: style.bottom.opacity(hover ? 0.35 : 0), radius: 16, y: 6)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        // Spente: niente effetti al passaggio (prima, uscendo, restava un piccolo bagliore) e niente suggerimento.
        .onHover { h in
            guard !group.items.isEmpty else { hover = false; return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h }
        }
        .onTapGesture { if !group.items.isEmpty { manage() } }
        .help(group.items.isEmpty ? "" : "Apri per scegliere voce per voce")
    }

    var sel: Int64 { cleanup.selectedSize(in: group) }
    var count: Int { cleanup.selectedCount(in: group) }
    var frac: Double { group.total > 0 ? Double(sel) / Double(group.total) : 0 }
    var chosenText: String {
        if group.items.isEmpty { return L("niente da pulire") }
        return count > 0 ? L("\(count) di \(group.items.count) scelti · \(fmtSize(sel))")
                  : L("\(group.items.count) \(group.items.count == 1 ? L("elemento") : L("elementi")) · niente scelto")
    }

    func icon(_ style: ToolStyle, _ size: CGFloat) -> some View {
        ToolIcon(style: style, size: size).rotationEffect(.degrees(hover ? -6 : 0)).scaleEffect(hover ? 1.08 : 1)
    }

    func bar(_ style: ToolStyle) -> some View {
        GeometryReader { b in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.08))
                Capsule().fill(style.gradient).frame(width: max(frac > 0 ? 8 : 0, b.size.width * frac))
            }
        }
        .frame(height: 6)
        .animation(.smooth(duration: 0.4), value: frac)
    }

    var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white.opacity(hover ? 0.9 : 0.35)).offset(x: hover ? 3 : 0)
    }

    func total(_ size: CGFloat) -> some View {
        Text(group.items.isEmpty ? "—" : fmtSize(group.total)).font(.system(size: size, weight: .bold, design: .rounded))
            .foregroundStyle(.white).contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.6)
    }

    func large(_ style: ToolStyle, w: CGFloat, h: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                icon(style, min(110, h * 0.3))
                Spacer()
                chevron
            }
            Text(style.title).font(.system(.title2, design: .rounded).weight(.semibold)).foregroundStyle(.white)
            total(44)
            bar(style)
            Text(chosenText).font(.callout).foregroundStyle(count > 0 ? Color(hex: 0x9BE7B4) : .white.opacity(0.55)).lineLimit(1)
            // Elenco completo che scorre dentro la pillola se non ci sta (prima il testo usciva dai bordi).
            ThorScroll {
                VStack(alignment: .leading, spacing: 6) {
                ForEach(group.items) { it in
                    HStack(spacing: 8) {
                        Circle().fill(cleanup.selection.contains(it.id) ? Color.cartuccia : Color.white.opacity(0.2)).frame(width: 7, height: 7)
                        Text(it.title).font(.callout).foregroundStyle(.white.opacity(0.8)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                        Text(fmtSize(it.size)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.5))
                    }
                }
                }
            }
        }
        .padding(22)
    }

    func wide(_ style: ToolStyle, w: CGFloat, h: CGFloat) -> some View {
        HStack(spacing: 18) {
            icon(style, min(84, h * 0.55))
            VStack(alignment: .leading, spacing: 6) {
                Text(style.title).font(.system(.title3, design: .rounded).weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                total(h > 150 ? 34 : 26)
                bar(style)
                Text(chosenText).font(.caption).foregroundStyle(count > 0 ? Color(hex: 0x9BE7B4) : .white.opacity(0.55)).lineLimit(1)
            }
            .frame(maxWidth: 240, alignment: .leading)
            // L'elenco solo se c'è spazio per leggerlo; altrimenti si vede tutto nella Gestione.
            if !group.items.isEmpty && w >= 560 {
                ThorScroll {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(group.items) { it in
                            HStack(spacing: 6) {
                                Circle().fill(cleanup.selection.contains(it.id) ? Color.cartuccia : Color.white.opacity(0.2)).frame(width: 6, height: 6)
                                Text(it.title).font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 4)
                                Text(fmtSize(it.size)).font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.45))
                            }
                        }
                    }
                }
                .padding(.vertical, 14)
            } else {
                Spacer(minLength: 0)
            }
            chevron
        }
        .padding(.horizontal, 20)
        .frame(maxHeight: .infinity)
    }

    func small(_ style: ToolStyle, w: CGFloat, h: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top) {
                icon(style, min(52, h * 0.34))
                Spacer()
                chevron
            }
            Spacer(minLength: 0)
            Text(style.title).font(.system(.headline, design: .rounded)).foregroundStyle(.white).lineLimit(1)
            total(h > 160 ? 28 : 22)
            bar(style)
            if h > 130 {
                Text(chosenText).font(.caption2).foregroundStyle(count > 0 ? Color(hex: 0x9BE7B4) : .white.opacity(0.55)).lineLimit(1)
            }
        }
        .padding(16)
    }
}

/// Pillola di «Comprimi in CHD» nella composizione della Pulizia: stessa veste delle sezioni, ma apre lo strumento.
private struct ChdTile: View {
    @ObservedObject var chd: ChdModel
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        let style = ToolStyle.section("chd")
        let games = chd.games
        let empty = games.isEmpty
        let ps2 = games.filter { $0.system == "ps2" }.count, psp = games.count - ps2
        GeometryReader { g in
            let h = g.size.height
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top) {
                    ToolIcon(style: style, size: min(52, h * 0.34))
                        .rotationEffect(.degrees(hover ? -6 : 0)).scaleEffect(hover ? 1.08 : 1)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(hover ? 0.9 : 0.35)).offset(x: hover ? 3 : 0)
                }
                Spacer(minLength: 0)
                Text(style.title).font(.system(.headline, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                Text(empty ? "—" : fmtSize(games.map(\.size).reduce(0, +)))
                    .font(.system(size: h > 160 ? 28 : 22, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(empty ? L("nessuna ISO PS2 o PSP")
                           : [ps2 > 0 ? "\(ps2) PS2" : nil, psp > 0 ? "\(psp) PSP" : nil].compactMap { $0 }.joined(separator: " · ") + " · ISO → CHD")
                    .font(.caption2).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            .padding(16)
            .frame(width: g.size.width, height: h, alignment: .topLeading)
        }
        .saturation(empty ? 0 : 1)
        .opacity(empty ? 0.4 : 1)
        .allowsHitTesting(!empty)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(LinearGradient(colors: [style.top.opacity(hover ? 0.22 : 0.12), .white.opacity(0.05)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(hover ? 0.2 : 0.1)))
        .scaleEffect(hover ? 1.015 : 1)
        .shadow(color: style.bottom.opacity(hover ? 0.35 : 0), radius: 16, y: 6)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onHover { h in
            guard !empty else { hover = false; return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h }
        }
        .onTapGesture { if !empty { open() } }
        .help(empty ? "" : "ISO PS2/PSP sul Thor → CHD, più piccoli: un gioco alla volta passando dal Mac")
    }
}

/// Conferma con personalità: capsula nei colori dell'app con il logo della Pulizia, il conteggio e i GB, un riflesso
/// che passa al passaggio del mouse.
struct ConfirmButton: View {
    let count: Int
    let size: Int64
    let enabled: Bool
    /// Parola contata («elementi», «salvataggi») e se mostrare i GB.
    var unit: String = L("elementi")
    /// Stessa parola al singolare (le lingue non si accordano togliendo una lettera).
    var unitOne: String = L("elemento")
    var showSize = true
    /// Logo dello strumento (di base la Pulizia).
    var icon: AnyView? = nil
    let action: () -> Void
    @State private var hover = false
    @State private var shine: CGFloat = -1

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon { icon } else { ToolIcon(style: .cleanup, size: 30) }
                VStack(alignment: .leading, spacing: 0) {
                    Text("Conferma").font(.system(.title3, design: .rounded).weight(.bold))
                    Text(enabled ? "\(count) \(count == 1 ? unitOne : unit)" + (showSize ? " · \(fmtSize(size))" : "") : L("niente scelto"))
                        .font(.caption.monospacedDigit()).opacity(0.85).contentTransition(.numericText())
                }
                Image(systemName: "arrow.right").font(.system(size: 15, weight: .bold))
                    .offset(x: hover ? 4 : 0)
            }
            .foregroundStyle(.white)
            .padding(.leading, 16).padding(.trailing, 22).padding(.vertical, 10)
            .background(
                Capsule().fill(enabled
                    ? LinearGradient(colors: [Color(hex: 0x8A80D8), Color.cartuccia, Color(hex: 0x3B3473)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    : LinearGradient(colors: [.white.opacity(0.12), .white.opacity(0.08)], startPoint: .top, endPoint: .bottom))
            )
            .overlay(
                GeometryReader { g in
                    LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 0.35)
                        .offset(x: shine * g.size.width)
                }
                .clipShape(Capsule())
                .allowsHitTesting(false)
                .opacity(enabled ? 1 : 0)
            )
            .overlay(Capsule().strokeBorder(.white.opacity(0.25)))
            .shadow(color: Color.cartuccia.opacity(enabled ? (hover ? 0.7 : 0.45) : 0), radius: hover ? 18 : 12, y: 5)
            .scaleEffect(hover && enabled ? 1.03 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .keyboardShortcut(.defaultAction)
        .onHover { h in
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h }
            if h { shine = -0.4; withAnimation(.easeInOut(duration: 0.7)) { shine = 1.1 } }
        }
    }
}

struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.title; configuration.icon.font(.caption.weight(.bold)) }
    }
}

// MARK: - Gestione (come CleanMyMac, chiara o scura come il tema)

struct CleanupManager: View {
    @ObservedObject var cleanup: CleanupModel
    @ObservedObject var look = SystemAppearance.shared
    @State var section: String
    let back: () -> Void
    @State private var open: String?
    @AppStorage("cleanupSort") private var sortBySize = true

    /// Nel pannello della barra dei menu: sezioni solo con l'icona, azioni solo con le icone, testi più piccoli.
    var compact = false

    init(cleanup: CleanupModel, section: String, compact: Bool = false, back: @escaping () -> Void) {
        self.cleanup = cleanup; _section = State(initialValue: section); self.back = back; self.compact = compact
    }

    var group: CleanupModel.Group? { cleanup.groups.first { $0.id == section } }
    var items: [CleanupModel.Item] {
        let l = group?.items ?? []
        return sortBySize ? l.sorted { $0.size > $1.size }
            : l.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            HStack(spacing: 0) {
                Group { if compact { iconList.frame(width: 58) } else { sectionList.frame(width: 320) } }
                Divider()
                detail
            }
            Divider()
            bottomBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
        // nel pannello della barra dei menu sempre scuro come il pannello
        .environment(\.colorScheme, compact || look.dark ? .dark : .light)
    }

    var topBar: some View {
        ZStack {
            HStack {
                Button(action: back) { Label("Indietro", systemImage: "chevron.left").font(compact ? .callout : .title3) }
                    .buttonStyle(.plain).foregroundStyle(Color.cartuccia)
                Spacer()
                Menu {
                    Button("Dimensioni") { sortBySize = true }
                    Button("Nome") { sortBySize = false }
                } label: {
                    if compact {
                        Image(systemName: "arrow.up.arrow.down").foregroundStyle(Color.cartuccia)
                    } else {
                        (Text("Ordina per: ").foregroundStyle(.primary) + Text(sortBySize ? "Dimensioni" : "Nome").foregroundStyle(Color.cartuccia))
                            .font(.title3)
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Ordina per dimensioni o per nome")
            }
            Text("Gestione Pulizia").font((compact ? Font.callout : .title3).weight(.semibold))
        }
        .padding(.horizontal, compact ? 14 : 22).padding(.vertical, compact ? 10 : 14)
    }

    var sectionList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text("Pulizia").font(.title2.weight(.bold)).padding(.bottom, 2)
                Text("File superflui che occupano spazio sul Thor. Scegli cosa togliere: nulla parte senza Conferma.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 14)
                ForEach(cleanup.groups) { g in
                    let on = g.id == section
                    let sel = cleanup.selectedSize(in: g)
                    Button { withAnimation(.smooth(duration: 0.2)) { section = g.id; open = nil } } label: {
                        HStack(spacing: 12) {
                            ToolIcon(style: .section(g.id), size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(g.title).font(.callout.weight(.semibold)).lineLimit(1)
                                Text(fmtSize(g.total)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            if sel > 0 {
                                Text(fmtSize(sel)).font(.caption.weight(.bold)).foregroundStyle(.white)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Capsule().fill(Color.cartuccia))
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(on ? Color.cartuccia.opacity(look.dark ? 0.28 : 0.14) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
        }
        .scrollIndicators(.never)
    }

    /// Sezioni solo con l'icona (il nome nel suggerimento); il pallino indaco dice che lì c'è qualcosa di scelto.
    var iconList: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(cleanup.groups) { g in
                    let on = g.id == section
                    Button { withAnimation(.smooth(duration: 0.2)) { section = g.id; open = nil } } label: {
                        ToolIcon(style: .section(g.id), size: 30)
                            .frame(width: 44, height: 44)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(on ? Color.cartuccia.opacity(look.dark ? 0.32 : 0.16) : .clear))
                            .overlay(alignment: .topTrailing) {
                                if cleanup.selectedCount(in: g) > 0 {
                                    Circle().fill(Color.cartuccia).frame(width: 8, height: 8).offset(x: -3, y: 3)
                                }
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("\(g.title) · \(fmtSize(g.total))")
                }
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
    }

    @ViewBuilder var detail: some View {
        if let g = group {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(g.title).font(compact ? .headline : .title2.weight(.bold))
                    if !compact {
                        Text(g.explanation).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                    }
                    HStack(spacing: 6) {
                        Text("Seleziona:").font(.callout.weight(.semibold))
                        Menu {
                            ForEach(CleanupModel.SmartChoice.allCases, id: \.self) { c in Button(c.label) { cleanup.choose(c, in: g) } }
                        } label: { Text(choiceLabel(g)).font(.callout).foregroundStyle(Color.cartuccia) }
                        .menuStyle(.borderlessButton).fixedSize()
                        Spacer()
                        let free = g.items.filter { $0.blocked == nil }
                        let all = !free.isEmpty && free.allSatisfy { cleanup.selection.contains($0.id) || !cleanup.canToggle($0) }
                        Button { cleanup.choose(all ? .none : .all, in: g) } label: {
                            Text(compact ? (all ? "Nessuno" : "Tutti") : (all ? "Deseleziona tutto" : "Seleziona tutto"))
                                .font(.callout.weight(.semibold)).lineLimit(1).fixedSize()
                                .padding(.horizontal, 12).padding(.vertical, 4)
                                .background(Capsule().strokeBorder(Color.cartuccia, lineWidth: 1.2))
                                .foregroundStyle(Color.cartuccia).contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(free.isEmpty)
                    }
                    .padding(.top, compact ? 8 : 18).padding(.bottom, compact ? 4 : 10)
                    ForEach(items) { it in row(it, group: g) }
                }
                .padding(compact ? 12 : 22)
            }
            .scrollIndicators(.never)
        } else {
            Spacer()
        }
    }

    /// Etichetta di «Seleziona:»: intelligente/tutto/niente solo se la scelta coincide davvero, altrimenti «a mano».
    func choiceLabel(_ g: CleanupModel.Group) -> String {
        let free = g.items.filter { $0.blocked == nil }
        let sel = Set(free.filter { cleanup.selection.contains($0.id) }.map(\.id))
        if sel.isEmpty { return CleanupModel.SmartChoice.none.label }
        if sel == Set(free.filter(\.suggested).map(\.id)) { return CleanupModel.SmartChoice.smart.label }
        if sel.count == free.count { return CleanupModel.SmartChoice.all.label }
        return L("A mano")
    }

    func currentChoice(_ g: CleanupModel.Group) -> CleanupModel.SmartChoice {
        let free = g.items.filter { $0.blocked == nil }
        let sel = Set(free.filter { cleanup.selection.contains($0.id) }.map(\.id))
        if sel.isEmpty { return .none }
        if sel == Set(free.filter(\.suggested).map(\.id)) { return .smart }
        return sel.count == free.count ? .all : .smart
    }

    @ViewBuilder func row(_ it: CleanupModel.Item, group g: CleanupModel.Group) -> some View {
        let on = cleanup.selection.contains(it.id)
        let expanded = open == it.id
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: compact ? 8 : 14) {
                CheckBox(state: on ? .on : .off, enabled: cleanup.canToggle(it)) { cleanup.toggle(it) }
                if !compact { ToolIcon(style: .section(g.id), size: 34, dimmed: it.blocked != nil) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(it.title).font(compact ? .callout : .body).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(it.blocked == nil ? .primary : .secondary)
                    if let b = it.blocked { Text(b).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: compact ? 4 : 8)
                // Cosa succede a questa voce, subito in vista (prima stava nascosto sotto la freccetta).
                if it.blocked == nil { ActionSwitch(item: it, cleanup: cleanup, compact: compact) }
                if it.suggested && !compact {
                    Image(systemName: "sparkle").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.cartuccia)
                        .frame(width: 26, height: 26).background(Circle().fill(Color.cartuccia.opacity(0.12)))
                        .help("Consigliato: si può togliere senza problemi")
                }
                Text(fmtSize(it.size)).font((compact ? Font.caption : .callout).monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: compact ? 58 : 80, alignment: .trailing)
                Button { withAnimation(.smooth(duration: 0.2)) { open = expanded ? nil : it.id } } label: {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.cartuccia)
                        .rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, compact ? 6 : 10)
            .contentShape(Rectangle())
            .onTapGesture { withAnimation(.smooth(duration: 0.2)) { open = expanded ? nil : it.id } }
            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    Text(it.detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let p = it.path {
                        Text(RemotePath.friendly(p)).font(.callout)
                        Text(p).font(.caption.monospaced()).foregroundStyle(.tertiary).textSelection(.enabled)
                    }

                }
                .padding(.leading, compact ? 30 : 84).padding(.bottom, 12)
                .transition(.opacity)
            }
            Divider().opacity(0.5)
        }
    }

    var allSelected: Bool {
        let free = cleanup.groups.flatMap(\.items).filter { $0.blocked == nil }
        return !free.isEmpty && free.allSatisfy { cleanup.selection.contains($0.id) || !cleanup.canToggle($0) }
    }

    var bottomBar: some View {
        HStack {
            Spacer()
            Text(compact ? "\(cleanup.selection.count)" : "\(cleanup.selection.count) \(cleanup.selection.count == 1 ? L("elemento selezionato") : L("elementi selezionati"))")
                .font((compact ? Font.callout : .title3).weight(.semibold))
            Rectangle().fill(.secondary.opacity(0.4)).frame(width: 1, height: 18).padding(.horizontal, 8)
            Text(fmtSize(cleanup.selectedSize)).font(compact ? .callout : .title3).foregroundStyle(.secondary).monospacedDigit()
            Spacer()
        }
        .overlay(alignment: .leading) {
            // Tutte le sezioni insieme (anche quelle mai proposte, come i file grandi): resta da confermare.
            Button {
                let none = allSelected
                for g in cleanup.groups { cleanup.choose(none ? .none : .all, in: g) }
            } label: {
                Group {
                    if compact { Image(systemName: allSelected ? "minus.square" : "checkmark.square") }
                    else { Label(allSelected ? "Deseleziona tutto" : "Seleziona tutto", systemImage: allSelected ? "minus.square" : "checkmark.square") }
                }
                .font((compact ? Font.title3 : .title3).weight(.semibold))
                .foregroundStyle(Color.cartuccia)
            }
            .buttonStyle(.plain)
            .help(allSelected ? "Deseleziona tutto" : "Seleziona tutto")
            .padding(.leading, compact ? 14 : 22)
        }
        .overlay(alignment: .trailing) {
            Button(action: back) {
                Text("Fine").font((compact ? Font.callout : .title3).weight(.semibold))
                    .padding(.horizontal, compact ? 16 : 22).padding(.vertical, compact ? 6 : 8)
                    .background(Capsule().fill(Color.cartuccia)).foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .padding(.trailing, compact ? 12 : 18)
        }
        .padding(.vertical, compact ? 10 : 14)
    }
}

/// Azione di una voce sempre visibile nella riga: due capsule (es. Elimina | Sul Mac) se si può scegliere, altrimenti
/// un'etichetta. Rosso per ciò che cancella per sempre, indaco per la copia sul Mac.
struct ActionSwitch: View {
    let item: CleanupModel.Item
    @ObservedObject var cleanup: CleanupModel
    /// Solo icone (nel pannello della barra dei menu).
    var compact = false

    /// Ordine FISSO (prima «Sul Mac», poi «Elimina»): cambia la selezione, non la posizione:
    /// colore e geometria dicono insieme che l'opzione è diversa.
    var ordered: [CleanupModel.Action] { item.actions.sorted { ($0 == .toMac ? 0 : 1) < ($1 == .toMac ? 0 : 1) } }

    static func short(_ a: CleanupModel.Action) -> String {
        switch a {
        case .delete: return L("Elimina")
        case .clear, .trim: return L("Svuota")
        case .toMac: return L("To Mac")
        }
    }
    static func color(_ a: CleanupModel.Action) -> Color { a == .toMac ? Color.cartuccia : Color(hex: 0xD9364A) }

    var body: some View {
        let current = cleanup.action(for: item)
        HStack(spacing: 2) {
            ForEach(ordered, id: \.self) { a in
                let on = a == current
                let label = HStack(spacing: 4) {
                    Image(systemName: a == .toMac ? "laptopcomputer.and.arrow.down" : "trash").font(.system(size: 10, weight: .semibold))
                    if !compact { Text(Self.short(a)).font(.caption.weight(.semibold)).lineLimit(1).fixedSize() }
                }
                .padding(.horizontal, compact ? 7 : 9).padding(.vertical, 4)
                .foregroundStyle(on ? Color.white : Color.secondary)
                .background(Capsule().fill(on ? Self.color(a) : Color.clear))
                .contentShape(Capsule())
                // Una sola azione possibile: etichetta normale (il pulsante disattivato veniva sbiadito da macOS e,
                // nel tema chiaro, «Svuota» bianco su rosa non si leggeva).
                if item.actions.count < 2 {
                    label
                } else {
                    Button { cleanup.chosen[item.id] = a } label: { label }.buttonStyle(.plain)
                }
            }
        }
        .fixedSize()
        .padding(2)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
        .help(item.actions.count > 1 ? L("Scegli cosa fare di questa voce: ") + ordered.map(Self.short).joined(separator: L(" o ")) : Self.short(current))
    }
}

struct CheckBox: View {
    enum State { case on, off, mixed }
    let state: State
    let enabled: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(state == .off ? Color.clear : Color.cartuccia)
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(state == .off ? Color.primary.opacity(0.35) : Color.cartuccia, lineWidth: 1.2)
                if state != .off {
                    Image(systemName: state == .on ? "checkmark" : "minus")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                }
            }
            .frame(width: 20, height: 20)
            .opacity(enabled ? 1 : 0.3)
            // Vuota il fondo è trasparente: senza questo si cliccava solo il bordo (si poteva togliere ma non mettere).
            .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}
