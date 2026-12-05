import SwiftUI
import ADBKit
import CartucciaCore

/// Il gioco come file del Thor, così l'icona è la sua copertina (come nell'esplora file).
@MainActor func savesGameItem(_ g: SavesModel.Game, serial: String) -> FileItem {
    var it = FileItem(source: .device(serial), name: RemotePath.name(g.romPath), path: g.romPath, isDirectory: false,
                      size: 0, modified: .now)
    it.isGame = true
    return it
}

// MARK: - Scheda nella panoramica (piccola, accanto al Wi‑Fi)

/// Le copertine dei giochi con un salvataggio, con le ore sotto e un puntino giallo se il Mac è più avanti.
/// Tutta cliccabile (freccetta), ↻ in basso.
struct SavesCard: View {
    @ObservedObject var saves = SavesModel.shared
    @EnvironmentObject var device: DeviceManager
    let open: () -> Void
    let rescan: () -> Void
    @State private var hover = false

    var summary: String {
        if saves.scanning { return L("cerco i salvataggi…") }
        guard saves.lastScan != nil else { return L("in attesa del Thor") }
        let n = saves.withSaves.count
        return "\(n) \(n == 1 ? L("gioco") : L("giochi"))" + (saves.macMatches > 0 ? L(" · \(saves.macMatches) sul Mac") : "")
    }

    var body: some View {
        ThorCard(L("Salvataggi"), symbol: "arrow.triangle.2.circlepath", color: ThorHome.yellow, summary: summary,
                 icon: AnyView(SavesLogo().frame(width: 34, height: 34))) {
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(hover ? 0.9 : 0.4)).offset(x: hover ? 3 : 0)
        } content: {
            if saves.lastScan == nil || saves.scanning {
                SavesLoading()
            } else if saves.withSaves.isEmpty {
                Text("Nessun salvataggio trovato.").font(.caption).foregroundStyle(.white.opacity(0.6))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(saves.withSaves.prefix(6)) { g in
                        VStack(spacing: 3) {
                            FileIcon(item: savesGameItem(g, serial: device.connectedDevice?.serial ?? ""), size: 44)
                                .overlay(alignment: .topTrailing) {
                                    if (g.macAhead ?? 0) > 0 {
                                        Circle().fill(ThorHome.yellow).frame(width: 10, height: 10)
                                            .overlay(Circle().stroke(Color(hex: 0x2A2450), lineWidth: 2)).offset(x: 3, y: -3)
                                    }
                                }
                            Text(g.current?.summary.map { "\($0.hours) h" } ?? (g.mac.isEmpty ? "—" : L("Mac")))
                                .font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.6))
                        }
                        .help(g.title)
                    }
                }
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture { if saves.lastScan != nil { open() } }
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h } }
        .overlay(alignment: .bottomTrailing) {
            Button(action: rescan) {
                // gira mentre cerca: prima il clic sembrava non fare nulla (la ricerca è rapida e il contenuto uguale)
                TimelineView(.animation(paused: !saves.scanning)) { tl in
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                        .rotationEffect(.degrees(saves.scanning ? tl.date.timeIntervalSinceReferenceDate * 360 : 0))
                }
                .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).disabled(saves.scanning)
            .iconHelp(L("Controlla di nuovo")).padding(10)
        }
    }
}

/// Caricamento dei Salvataggi: la cartuccia della Cartella ROM (`FinalCartridge`), grande al centro,
/// che si COMPONE come nell'avvio — il contorno si traccia e il corpo sale dal basso (dai contatti) — seguendo
/// l'avanzamento VERO della ricerca (`SavesModel.scanProgress`), non un giro che si ripete. Piena solo a ricerca finita.
struct SavesLoading: View {
    @ObservedObject var saves = SavesModel.shared
    var body: some View {
        let p = saves.scanning ? saves.scanProgress : 0
        let full = p >= 1
        VStack(spacing: 6) {
            ZStack {
                // sagoma in attesa
                FinalCartridge.Fit(path: FinalCartridge.piece).stroke(.white.opacity(0.1), lineWidth: 1.5)
                // corpo che sale dal basso (tenue finché non è completo, pieno alla fine)
                ZStack {
                    FinalCartridge.Fit(path: FinalCartridge.piece)
                        .fill(LinearGradient(colors: [Color(hex: 0xF5F4EF), Color(hex: 0xD3D0C6)], startPoint: .top, endPoint: .bottom))
                    FinalCartridge.Fit(path: FinalCartridge.pins)
                        .fill(LinearGradient(colors: [Color(hex: 0xF8DC7A), Color(hex: 0xC4941C)], startPoint: .top, endPoint: .bottom))
                }
                .opacity(full ? 1 : 0.35)
                .mask(alignment: .bottom) {
                    GeometryReader { g in
                        Rectangle().frame(height: g.size.height * CGFloat(p)).frame(maxHeight: .infinity, alignment: .bottom)
                    }
                }
                // contorno che si traccia lungo la forma
                FinalCartridge.Fit(path: FinalCartridge.piece)
                    .trim(from: 0, to: CGFloat(p))
                    .stroke(Color(hex: 0xF5F4EF), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .opacity(full ? 0 : 1)
            }
            .aspectRatio(FinalCartridge.bounds.width / FinalCartridge.bounds.height, contentMode: .fit)
            .frame(height: 96)
            .scaleEffect(full ? 1.06 : 1)
            .shadow(color: .black.opacity(full ? 0.28 : 0), radius: 2, y: 1)
            .animation(.smooth(duration: 0.45), value: p)
            .animation(.spring(response: 0.3, dampingFraction: 0.55), value: full)
            Text(full ? L("pronto") : "\(Int((p * 100).rounded()))%")
                .font(.system(size: 13, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.7))
                .contentTransition(.numericText())
                .animation(.smooth(duration: 0.3), value: p)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Sagoma di una cartuccia senza etichetta: angolo in alto a destra smussato, tacca in basso.
struct CartridgeBlank: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height, x = r.minX, y = r.minY, c = w * 0.16
        var p = Path()
        p.move(to: CGPoint(x: x + c * 0.5, y: y))
        p.addLine(to: CGPoint(x: x + w - c, y: y))
        p.addLine(to: CGPoint(x: x + w, y: y + c))
        p.addLine(to: CGPoint(x: x + w, y: y + h - c * 0.5))
        p.addQuadCurve(to: CGPoint(x: x + w - c * 0.5, y: y + h), control: CGPoint(x: x + w, y: y + h))
        p.addLine(to: CGPoint(x: x + c * 0.5, y: y + h))
        p.addQuadCurve(to: CGPoint(x: x, y: y + h - c * 0.5), control: CGPoint(x: x, y: y + h))
        p.addLine(to: CGPoint(x: x, y: y + c * 0.5))
        p.addQuadCurve(to: CGPoint(x: x + c * 0.5, y: y), control: CGPoint(x: x, y: y))
        p.closeSubpath()
        // finestra dell'etichetta
        p.addRoundedRect(in: CGRect(x: x + w * 0.18, y: y + h * 0.18, width: w * 0.64, height: h * 0.46), cornerSize: CGSize(width: 3, height: 3))
        return p
    }
}

// MARK: - Pagina (come la Pulizia)

/// Pillole dei giochi con la scelta sempre in vista («Tieni Thor» | «Usa Mac»), sotto Approfondisci e Conferma.
/// Niente parte senza Conferma; le sostituzioni passano da un riepilogo e da una copia di sicurezza.
struct SavesPage: View {
    @ObservedObject var saves = SavesModel.shared
    @EnvironmentObject var device: DeviceManager
    let close: () -> Void
    @State private var confirming = false
    @State private var managing = false

    var serial: String { device.connectedDevice?.serial ?? "" }

    var body: some View {
        ZStack {
            overview
            if saves.phase == .running {
                ProgressView("Sostituisco i salvataggi…").tint(.white).foregroundStyle(.white)
            }
        }
        .fontDesign(.rounded)
    }

    var overview: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Button { saves.useMacFor = [:]; saves.orphanPick = []; close() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: 15, weight: .bold))
                        Text("AYN Thor").font(.system(.title3, design: .rounded).weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(.white.opacity(0.08))).contentShape(Capsule())
                }
                .buttonStyle(.plain).keyboardShortcut(.cancelAction)
                Text("Salvataggi · giochi portatili (GBA, GB, DS)").font(.callout).foregroundStyle(.white.opacity(0.5))
                Spacer()
            }
            .padding(.horizontal, 28)
            if SavesModel.demo {
                Label("Anteprima: i salvataggi del Mac qui sono FINTI, per mostrare come funziona. Niente verrà cambiato.", systemImage: "eye")
                    .font(.callout.weight(.semibold)).foregroundStyle(Color(hex: 0xFFD27A)).padding(.horizontal, 28)
            } else if saves.macMatches == 0 {
                Text("Sul Mac non ci sono salvataggi di questi giochi (cercati in OpenEmu e DeSmuME).")
                    .font(.callout).foregroundStyle(.white.opacity(0.55)).padding(.horizontal, 28)
            }
            if case .done(let msg) = saves.phase {
                Text(msg).font(.callout).foregroundStyle(Color(hex: 0x9BE7B4))
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.06)))
                    .padding(.horizontal, 28)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 14, alignment: .top)], spacing: 14) {
                    ForEach(saves.withSaves) { g in GamePill(game: g, saves: saves, serial: serial) }
                }
                .padding(.horizontal, 28).padding(.bottom, 8)
                if !saves.orphans.isEmpty { orphanSection.padding(.horizontal, 28).padding(.bottom, 8) }
            }
            .scrollIndicators(.never)
            if confirming { confirmPanel.padding(.horizontal, 28).transition(.move(edge: .bottom).combined(with: .opacity)) }
            else { actionBar.padding(.horizontal, 28) }
        }
        .padding(.bottom, 18)
    }

    /// Solo Conferma (Approfondisci era la stessa cosa con un altro aspetto): apre il riepilogo delle modifiche.
    var actionBar: some View {
        HStack {
            Spacer()
            ConfirmButton(count: saves.totalChosen, size: 0, enabled: saves.totalChosen > 0, unit: L("salvataggi"), unitOne: L("salvataggio"), showSize: false,
                          icon: AnyView(SavesLogo().frame(width: 30, height: 30))) {
                withAnimation(.smooth(duration: 0.3)) { confirming = true }
            }
        }
    }

    /// Salvataggi senza gioco: nessuna ROM con quel nome. Scelti a mano, si possono solo spostare sul Mac.
    var orphanSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Salvataggi senza gioco").font(.headline).foregroundStyle(.white)
                Text("\(saves.orphans.count)").font(.callout.weight(.semibold)).foregroundStyle(.white.opacity(0.5))
                Spacer()
                Button(saves.orphanPick.count == saves.orphans.count ? "Deseleziona tutto" : "Seleziona tutto") {
                    saves.orphanPick = saves.orphanPick.count == saves.orphans.count ? [] : Set(saves.orphans.map(\.id))
                }
                .buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
            }
            Text("Salvataggi e salvataggi di stato di RetroArch: sul Thor non c'è più un gioco con questo nome (forse cancellato o rinominato). Quelli scelti vanno sul Mac, in \(BackupFolders.Part.moved.shownPath): niente viene eliminato.")
                .font(.caption).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 10, alignment: .top)], spacing: 10) {
                ForEach(saves.orphans) { s in OrphanPill(save: s, saves: saves) }
            }
        }
        .padding(.top, 8)
    }

    /// Riepilogo: quali salvataggi del Thor verranno sostituiti (sovrascrittura: va confermata).
    var confirmPanel: some View {
        let list = saves.useMacFor.compactMap { gid, pick -> (String, String)? in
            guard let g = saves.games.first(where: { $0.id == gid }), let t = g.thor.first(where: { $0.id == pick.target }) else { return nil }
            return (g.shortTitle, t.place)
        }
        return VStack(alignment: .leading, spacing: 10) {
            if !list.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(ThorHome.yellow)
                    Text("\(list.count) \(list.count == 1 ? L("salvataggio del Thor verrà sostituito") : L("salvataggi del Thor verranno sostituiti")) da quelli del Mac")
                        .font(.headline).foregroundStyle(.white)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(list, id: \.0) { t, place in
                    Text("· \(t) — su \(place)").font(.caption).foregroundStyle(.white.opacity(0.65))
                }
            }
            if !list.isEmpty {
                Text("Prima una copia di ognuno va sul Mac (\(BackupFolders.Part.saves.shownPath)). Chiudi i giochi sul Thor.")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            if !saves.orphanPick.isEmpty {
                let n = saves.orphanPick.count
                HStack(spacing: 8) {
                    Image(systemName: "laptopcomputer").foregroundStyle(Color.cartuccia)
                    Text("\(n) \(n == 1 ? L("salvataggio senza gioco verrà spostato") : L("salvataggi senza gioco verranno spostati")) sul Mac")
                        .font(.headline).foregroundStyle(.white)
                }
                Text("Copia verificata (SHA‑1) in \(BackupFolders.Part.moved.shownPath), poi tolti dal Thor.")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            HStack {
                Button("Torna indietro") { withAnimation { confirming = false } }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.85))
                Spacer()
                Button {
                    confirming = false
                    guard let c = device.client, let root = device.volumes.compactMap(\.romRoot).first else { return }
                    Task { await saves.runChosen(client: c, root: root) }
                } label: {
                    Text(list.isEmpty ? "Sposta sul Mac" : "Sostituisci").font(.callout.weight(.semibold))
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background(Capsule().fill(list.isEmpty ? Color.cartuccia : ThorHome.red)).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.black.opacity(0.35)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke((list.isEmpty ? Color.cartuccia : ThorHome.red).opacity(0.6)))
    }
}

/// Riga di un salvataggio senza gioco: casella, nome, dove sta, dimensione e data. Tutta cliccabile.
private struct OrphanPill: View {
    let save: SavesModel.SaveFile
    @ObservedObject var saves: SavesModel
    @State private var hover = false

    var body: some View {
        let on = saves.orphanPick.contains(save.id)
        Button {
            if on { saves.orphanPick.remove(save.id) } else { saves.orphanPick.insert(save.id) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17)).foregroundStyle(on ? Color.cartuccia : .white.opacity(0.4))
                VStack(alignment: .leading, spacing: 1) {
                    Text(RemotePath.name(save.path)).font(.callout.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    Text("\(save.place) · \(save.summary?.line ?? (save.empty ? L("vuoto") : fmtSize(save.size))) · \(save.modified.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if on {
                    Text("Sul Mac").font(.caption2.weight(.bold)).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Color.cartuccia))
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? Color.cartuccia.opacity(0.16) : .white.opacity(hover ? 0.09 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(on ? Color.cartuccia.opacity(0.7) : .white.opacity(0.08)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .help(save.path)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// Pillola di un gioco, sempre della stessa misura: copertina, salvataggio del Thor, quello del Mac e la scelta
/// «Tieni Thor | Usa Mac» sempre in vista.
private struct GamePill: View {
    let game: SavesModel.Game
    @ObservedObject var saves: SavesModel
    let serial: String
    @State private var hover = false

    var body: some View {
        let g = game, t = saves.target(g), useMac = saves.useMacFor[g.id] != nil
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                FileIcon(item: savesGameItem(g, serial: serial), size: 46)
                VStack(alignment: .leading, spacing: 1) {
                    Text(g.shortTitle).font(.headline).foregroundStyle(.white).lineLimit(1)
                    Text(g.system.uppercased()).font(.caption2).foregroundStyle(.white.opacity(0.45))
                }
                Spacer(minLength: 4)
                // Sempre visibile (anche senza salvataggio del Mac): la scelta attiva è verde.
                HStack(spacing: 2) {
                    choice(L("Tieni Thor"), thor: true, on: !useMac, color: ThorHome.green) { saves.choose(useMac: false, for: g) }
                    choice(L("Usa Mac"), thor: false, on: useMac, color: ThorHome.green) { saves.choose(useMac: true, for: g) }
                        .disabled(g.bestMac == nil || !saves.canUseMac(g))
                        .help(g.bestMac == nil ? "Sul Mac non c'è un salvataggio di questo gioco" : "")
                }
                .padding(2).background(Capsule().fill(.white.opacity(0.08)))
            }
            row(icon: "thor", tint: .white.opacity(useMac ? 0.35 : 1),
                title: (t?.place ?? "Thor") + (g.thor.count > 1 ? L("  ·  \(g.thor.count) salvataggi") : ""), line: line(t), dim: useMac)
            if let m = g.bestMac {
                row(icon: "laptopcomputer", tint: .white.opacity(useMac ? 1 : 0.35), title: m.place, line: line(m), dim: !useMac,
                    badge: g.macAhead.flatMap { $0 > 0 ? "+\($0 / 3600) h" : ($0 < 0 ? L("indietro") : nil) })
            } else {
                row(icon: "laptopcomputer", tint: .white.opacity(0.3), title: L("Mac"), line: L("nessun salvataggio"), dim: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 150, maxHeight: 150, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(useMac ? Color.cartuccia.opacity(0.18) : .white.opacity(hover ? 0.1 : 0.07)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(useMac ? Color.cartuccia.opacity(0.8) : .white.opacity(0.1), lineWidth: useMac ? 1.2 : 1))
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h } }
    }

    func choice(_ label: String, thor: Bool, on: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if thor { MiniThor().frame(width: 10, height: 12) }
                else { Image(systemName: "laptopcomputer").font(.system(size: 10, weight: .semibold)) }
                Text(label).font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 9).padding(.vertical, 4)
            .foregroundStyle(on ? .white : .white.opacity(0.55))
            .background(Capsule().fill(on ? color : .clear))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    func row(icon: String, tint: Color, title: String, line: String, dim: Bool, badge: String? = nil) -> some View {
        HStack(spacing: 8) {
            Group {
                if icon == "thor" { MiniThor().frame(width: 11, height: 13).foregroundStyle(tint) }
                else { Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint) }
            }
            .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.semibold)).foregroundStyle(.white.opacity(dim ? 0.55 : 0.95)).lineLimit(1)
                Text(line).font(.caption).foregroundStyle(.white.opacity(dim ? 0.4 : 0.65)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let badge {
                Text(badge).font(.caption2.weight(.bold)).foregroundStyle(Color(hex: 0xFFD27A))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().stroke(Color(hex: 0xFFD27A).opacity(0.6)))
            }
        }
    }

    func line(_ s: SavesModel.SaveFile?) -> String {
        guard let s else { return "—" }
        let what = s.empty ? L("vuoto (mai salvato)") : (s.summary?.line ?? L("non riconosciuto"))
        return what + " · " + s.modified.formatted(date: .abbreviated, time: .omitted)
    }
}

/// Ayn Thor in miniatura (a conchiglia, due schermi): poche linee nello stile dei simboli di sistema, accanto al portatile
/// del Mac. Prende il colore del testo. (L'icona dell'app non si abbinava al portatile.)
struct MiniThor: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            VStack(spacing: h * 0.08) {
                RoundedRectangle(cornerRadius: w * 0.18, style: .continuous)
                    .overlay(RoundedRectangle(cornerRadius: w * 0.08).fill(.black.opacity(0.45)).padding(w * 0.14))
                    .frame(height: h * 0.44)
                RoundedRectangle(cornerRadius: w * 0.18, style: .continuous)
                    .overlay(RoundedRectangle(cornerRadius: w * 0.06).fill(.black.opacity(0.45))
                        .frame(width: w * 0.42, height: h * 0.28))
                    .frame(height: h * 0.44)
            }
            .frame(width: w, height: h)
        }
    }
}

// MARK: - Approfondisci (non più usato nella pagina: tenuto per un eventuale ritorno)

struct SavesManager: View {
    @ObservedObject var saves: SavesModel
    @ObservedObject var look = SystemAppearance.shared
    let serial: String
    let back: () -> Void
    @State private var selected: String?

    var game: SavesModel.Game? { saves.withSaves.first { $0.id == (selected ?? saves.withSaves.first?.id) } }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack {
                    Button(action: back) { Label("Indietro", systemImage: "chevron.left").font(.title3) }
                        .buttonStyle(.plain).foregroundStyle(Color.cartuccia)
                    Spacer()
                }
                Text("Gestione Salvataggi").font(.title3.weight(.semibold))
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
            Divider()
            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Giochi").font(.title2.weight(.bold)).padding(.bottom, 10)
                        ForEach(saves.withSaves) { g in
                            let on = g.id == game?.id
                            Button { selected = g.id } label: {
                                HStack(spacing: 12) {
                                    FileIcon(item: savesGameItem(g, serial: serial), size: 36)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(g.shortTitle).font(.callout.weight(.semibold)).lineLimit(1)
                                        Text("\(g.thor.count) sul Thor · \(g.mac.count) sul Mac").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 4)
                                    if saves.useMacFor[g.id] != nil {
                                        Text("Usa Mac").font(.caption.weight(.bold)).foregroundStyle(.white)
                                            .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(Color.cartuccia))
                                    }
                                }
                                .padding(.horizontal, 12).padding(.vertical, 9)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(on ? Color.cartuccia.opacity(look.dark ? 0.28 : 0.14) : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(20)
                }
                .frame(width: 320)
                Divider()
                if let g = game { detail(g) } else { Spacer() }
            }
            Divider()
            HStack {
                Spacer()
                Text("\(saves.chosenCount) \(saves.chosenCount == 1 ? L("salvataggio da sostituire") : L("salvataggi da sostituire"))")
                    .font(.title3.weight(.semibold))
                Spacer()
            }
            .overlay(alignment: .trailing) {
                Button(action: back) {
                    Text("Fine").font(.title3.weight(.semibold))
                        .padding(.horizontal, 22).padding(.vertical, 8)
                        .background(Capsule().fill(Color.cartuccia)).foregroundStyle(.white)
                }
                .buttonStyle(.plain).padding(.trailing, 18)
            }
            .padding(.vertical, 14)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
        .environment(\.colorScheme, look.dark ? .dark : .light)
    }

    /// Tutti i salvataggi del gioco: sul Thor si sceglie quello da sostituire, sul Mac quello da usare.
    func detail(_ g: SavesModel.Game) -> some View {
        let pick = saves.useMacFor[g.id]
        return ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text(g.title).font(.title2.weight(.bold))
                Text("Sul Thor scegli quale salvataggio sostituire; sul Mac quale usare. Senza scelta resta tutto com'è.")
                    .font(.callout).foregroundStyle(.secondary).padding(.bottom, 10)
                Text("SUL THOR").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                ForEach(g.thor) { t in
                    let on = (pick?.target ?? saves.target(g)?.id) == t.id
                    radioRow(on: on, enabled: !t.empty, title: t.place + (t == g.current ? L(" · attuale") : ""), line: line(t), path: t.path) {
                        saves.picked[g.id] = t.id
                        if let p = pick { saves.useMacFor[g.id] = (p.mac, t.id) }
                    }
                }
                Text("SUL MAC").font(.caption.weight(.bold)).foregroundStyle(.secondary).padding(.top, 12)
                if g.mac.isEmpty {
                    Text("Nessun salvataggio di questo gioco sul Mac.").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(g.mac) { m in
                    radioRow(on: pick?.mac == m.id, enabled: saves.canUseMac(g), title: m.place, line: line(m),
                             path: m.path.hasPrefix("demo:") ? L("(anteprima)") : m.path) {
                        if pick?.mac == m.id { saves.useMacFor[g.id] = nil }
                        else if let t = saves.target(g), !t.empty { saves.useMacFor[g.id] = (m.id, t.id) }
                    }
                }
            }
            .padding(22)
        }
        .scrollIndicators(.never)
    }

    func radioRow(on: Bool, enabled: Bool, title: String, line: String, path: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").font(.system(size: 16))
                    .foregroundStyle(on ? Color.cartuccia : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.semibold))
                    Text(line).font(.callout).foregroundStyle(.secondary)
                    Text(path).font(.caption.monospaced()).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    func line(_ s: SavesModel.SaveFile) -> String {
        (s.empty ? L("vuoto (mai salvato)") : (s.summary?.line ?? L("non riconosciuto"))) + " · "
            + s.modified.formatted(date: .abbreviated, time: .shortened)
    }
}
