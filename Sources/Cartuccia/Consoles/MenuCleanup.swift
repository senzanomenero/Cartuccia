import SwiftUI
import AppKit

/// Pulizia dentro il pannello della barra dei menu: stessa logica e stessi passi
/// dell'app, ridisegnata per la larghezza del pannello (niente Thor del minigioco nella scheda, niente sporgenze).

/// Scheda: logo + titolo; durante il controllo numero e passi; finito ciambella + GB + icone delle sezioni.
struct MenuCleanupCard: View {
    @ObservedObject var cleanup = CleanupModel.shared
    let width: CGFloat
    let open: () -> Void
    let rescan: () -> Void
    @State private var hover = false

    var itemsCount: Int { cleanup.recommendedCount }
    var clickable: Bool { !cleanup.scanning && cleanup.lastScan != nil }
    static let contentH: CGFloat = 96
    var inner: CGFloat { width - 24 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ToolIcon(style: .cleanup, size: 26)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Pulizia").font(.system(size: 13, weight: .semibold))
                    Text(summary).font(.caption2).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if !cleanup.scanning && cleanup.lastScan != nil {
                    Button(action: rescan) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold))
                            .frame(width: 22, height: 22).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).iconHelp(L("Controlla di nuovo"))
                }
                if clickable {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(hover ? 0.9 : 0.4))
                }
            }
            Group {
                if cleanup.scanning { scanning } else if cleanup.lastScan != nil { result } else {
                    Text("Il controllo parte da solo quando colleghi il Thor.").font(.caption).foregroundStyle(.white.opacity(0.55))
                }
            }
            // Altezza FISSA (controllo e risultato): la scheda non cambia misura durante la scansione.
            .frame(width: inner, height: Self.contentH, alignment: .leading)
            .clipped()
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(hover && clickable ? 0.11 : 0.07)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.1)))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture { if clickable { open() } }
        .onHover { hover = $0 }
        .animation(.smooth(duration: 0.3), value: cleanup.scanning)
    }

    var summary: String {
        if cleanup.scanning { return L("controllo in corso, solo lettura…") }
        guard let d = cleanup.lastScan else { return L("in attesa del Thor") }
        return L("controllato alle \(d.formatted(date: .omitted, time: .shortened))")
    }

    var scanning: some View {
        // numero e nome del passo a sinistra, i passi a destra: tutto entro l'altezza fissa
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(fmtSize(cleanup.foundSoFar)).font(.system(size: 26, weight: .bold, design: .rounded))
                    .monospacedDigit().contentTransition(.numericText()).lineLimit(1).minimumScaleFactor(0.7)
                Text("trovati").font(.caption2).foregroundStyle(.white.opacity(0.55))
                Text(cleanup.step).font(.caption2).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            .frame(width: 130, alignment: .leading)
            DockSteps(index: cleanup.stepIndex, width: inner - 142)
                .frame(height: Self.contentH, alignment: .center)
        }
    }

    /// Uguale al risultato della scheda nell'app: cerchio a mezzaluna con consigliato e resto, numero grande
    /// e sotto TUTTE le sezioni (accese quelle consigliate con i loro GB, tenui le altre con il totale).
    @ViewBuilder var result: some View {
        if cleanup.donutParts.isEmpty {
            Text("Tutto pulito: niente da liberare.").font(.callout).foregroundStyle(.white.opacity(0.8))
        } else {
            HStack(spacing: 16) {
                CompositionDonut(sections: cleanup.donutParts, lineWidth: 11, center: "\(itemsCount)", caption: itemsCount == 1 ? L("voce") : L("voci"))
                    .frame(width: Self.contentH, height: Self.contentH)
                VStack(alignment: .leading, spacing: 8) {
                    Text(fmtSize(cleanup.reclaimable)).font(.system(size: 36, weight: .bold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                    HStack(spacing: 0) {
                        ForEach(Array(cleanup.donutParts.prefix(7).enumerated()), id: \.element.id) { i, p in
                            if i > 0 { Spacer(minLength: 2) }
                            let lit = p.recommended > 0
                            VStack(spacing: 2) {
                                ToolIcon(style: .section(p.id), size: lit ? 18 : 15).opacity(lit ? 1 : 0.45)
                                Text(fmtSize(lit ? p.recommended : p.total)).font(.system(size: 8, weight: .semibold, design: .rounded))
                                    .monospacedDigit().foregroundStyle(.white.opacity(lit ? 0.6 : 0.32)).lineLimit(1).fixedSize()
                            }
                            .frame(height: 30, alignment: .bottom)
                            .help(ToolStyle.section(p.id).title)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

/// La pagina della Pulizia su misura del pannello: 8 sezioni in una griglia omogenea 2×4 (sempre allo stesso posto,
/// spente se vuote), Approfondisci e Conferma in fondo; riepilogo «per sempre», cestino che si svuota e risultato.
struct MenuCleanupPage: View {
    @ObservedObject var cleanup = CleanupModel.shared
    @ObservedObject var device: DeviceManager
    let width: CGFloat
    let height: CGFloat
    let close: () -> Void
    @State private var managing: String?

    var inner: CGFloat { width - 32 }
    var busy: Bool { cleanup.phase == .running || cleanup.phase == .done }

    var body: some View {
        ZStack {
            if let m = managing {
                CleanupManager(cleanup: cleanup, section: m, compact: true) {
                    withAnimation(.smooth(duration: 0.3)) { managing = nil }
                }
                .padding(10)
                .transition(.opacity)
            } else {
                overview.blur(radius: busy || cleanup.phase == .confirming ? 5 : 0)
                    .opacity(busy ? 0.2 : 1)
            }
            if cleanup.phase == .confirming && managing == nil { confirmPanel.padding(16).transition(.opacity) }
            if cleanup.phase == .running { running.transition(.opacity) }
            if cleanup.phase == .done { done.transition(.opacity) }
        }
        .frame(width: width, height: height)
        .animation(.smooth(duration: 0.3), value: cleanup.phase)
    }

    var allGroups: [CleanupModel.Group] {
        CleanupModel.stepIDs.map { id in
            cleanup.groups.first { $0.id == id }
                ?? CleanupModel.Group(id: id, title: ToolStyle.section(id).title, symbol: "", color: .clear,
                                      explanation: "", items: [])
        }
    }

    var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { cleanup.cancel(); close() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold))
                        Text("Indietro").font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Capsule().fill(.white.opacity(0.1)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("Pulizia").font(.system(size: 14, weight: .semibold))
                    if let d = cleanup.lastScan {
                        Text("controllato alle \(d.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2).foregroundStyle(.white.opacity(0.5))
                    }
                }
            }
            // 4 righe × 2 tessere che riempiono tutta l'altezza del pannello (stessa misura della vista principale)
            VStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { r in
                    HStack(spacing: 10) {
                        ForEach(allGroups[(r * 2)..<min(r * 2 + 2, allGroups.count)]) { g in tile(g) }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity)
            .padding(.bottom, 4)
            HStack(spacing: 10) {
                Button { withAnimation(.smooth(duration: 0.3)) { managing = cleanup.groups.first?.id } } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 12, weight: .bold))
                        Text("Approfondisci").font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 36)
                    .background(Capsule().fill(.white.opacity(0.12)))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(cleanup.groups.isEmpty)
                Button {
                    if cleanup.destructiveSelection.isEmpty { go() } else { withAnimation(.smooth(duration: 0.3)) { cleanup.phase = .confirming } }
                } label: {
                    HStack(spacing: 6) {
                        ToolIcon(style: .cleanup, size: 16)
                        Text("Conferma").font(.system(size: 13, weight: .bold))
                        if !cleanup.selection.isEmpty {
                            Text(fmtSize(cleanup.selectedSize)).font(.system(size: 11, weight: .semibold)).monospacedDigit().opacity(0.8)
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 36)
                    .background(Capsule().fill(LinearGradient(colors: [Color(hex: 0x948AE0), Color(hex: 0x5C5294)],
                                                              startPoint: .top, endPoint: .bottom)))
                    .overlay(Capsule().stroke(.white.opacity(0.2)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(cleanup.selection.isEmpty)
                .opacity(cleanup.selection.isEmpty ? 0.5 : 1)
            }
        }
        .padding(16)
    }

    /// Tessera di una sezione: tutte uguali (geometria omogenea), cliccabili → Gestione su quella sezione.
    func tile(_ g: CleanupModel.Group) -> some View {
        let style = ToolStyle.section(g.id)
        let empty = g.items.isEmpty
        let sel = cleanup.selectedSize(in: g)
        let frac = g.total > 0 ? min(1, Double(sel) / Double(g.total)) : 0
        return Button { withAnimation(.smooth(duration: 0.3)) { managing = g.id } } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    ToolIcon(style: style, size: 26, dimmed: empty)
                    Text(style.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }
                Text(empty ? "—" : fmtSize(g.total)).font(.system(size: 18, weight: .bold, design: .rounded)).monospacedDigit()
                Capsule().fill(.white.opacity(0.1)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { geo in Capsule().fill(style.top).frame(width: geo.size.width * frac) }
                    }
                Text(empty ? "niente da pulire" : "\(cleanup.selectedCount(in: g)) di \(g.items.count) scelti")
                    .font(.caption2).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(LinearGradient(colors: [style.top.opacity(0.14), .white.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.1)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .saturation(empty ? 0 : 1)
        .opacity(empty ? 0.45 : 1)
        .disabled(empty)
    }

    var confirmPanel: some View {
        let d = cleanup.destructiveSelection
        let moving = cleanup.selectedItems.count - d.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ThorHome.yellow)
                Text("\(d.count) \(d.count == 1 ? L("elemento verrà eliminato") : L("elementi verranno eliminati")) per sempre (\(fmtSize(d.map(\.size).reduce(0, +))))")
                    .font(.headline).fixedSize(horizontal: false, vertical: true)
            }
            Text(L("Su Android non c'è il cestino: non si potranno recuperare.") + (moving > 0 ? L(" Gli altri \(moving) vengono prima copiati sul Mac e verificati.") : ""))
                .font(.caption).foregroundStyle(.white.opacity(0.65)).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(d.prefix(4)) { it in
                    Text("· \(it.title) — \(fmtSize(it.size))").font(.caption2).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                if d.count > 4 { Text("e altri \(d.count - 4)…").font(.caption2).foregroundStyle(.white.opacity(0.45)) }
            }
            HStack {
                Button("Torna indietro") { withAnimation { cleanup.phase = .results } }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
                Spacer()
                Button { go() } label: {
                    Text("Elimina per sempre").font(.callout.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(ThorHome.red)).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(hex: 0x17123A).opacity(0.92)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(ThorHome.red.opacity(0.6)))
    }

    func go() {
        guard let c = device.client, let r = device.volumes.compactMap(\.romRoot).first else { return }
        Task { await cleanup.run(client: c, root: r, sounds: false) }   // barra dei menu: niente suoni della Pulizia
    }

    var running: some View {
        VStack(spacing: 12) {
            ThorTrashGame(width: 190, emptying: true)
            Text("Pulisco…").font(.title3.weight(.bold))
            Text(cleanup.runStep).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1).padding(.horizontal, 30)
            ProgressView(value: cleanup.progress).tint(Color.cartuccia).frame(width: 220)
        }
    }

    var done: some View {
        VStack(spacing: 10) {
            ToolIcon(style: .cleanup, size: 70).padding(.bottom, 6)
            ForEach(Array(cleanup.report.enumerated()), id: \.offset) { i, l in
                Text(l).font(i == 0 ? .headline : .caption)
                    .foregroundStyle(.white.opacity(i == 0 ? 1 : 0.65)).multilineTextAlignment(.center)
            }
            Button { cleanup.phase = .idle; close() } label: {
                Text("Fine").font(.callout.weight(.semibold))
                    .padding(.horizontal, 24).padding(.vertical, 7)
                    .background(Capsule().fill(Color.cartuccia)).foregroundStyle(.white)
            }
            .buttonStyle(.plain).padding(.top, 6)
        }
        .padding(.horizontal, 28)
    }
}
