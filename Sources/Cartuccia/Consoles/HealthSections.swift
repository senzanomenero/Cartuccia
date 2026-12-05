import SwiftUI
import CartucciaCore

/// Le 8 sezioni della Salute: sempre negli stessi posti della composizione della Pulizia, una pillola per
/// sezione (icona del set, stato, numero, prime righe) e «Gestione Salute» (Approfondisci) con l'elenco completo.
struct HealthSection: Identifiable {
    enum Level: Int { case ok = 0, hint = 1, problem = 2 }
    let id: String               // h-…
    let title: String
    let explanation: String
    let lines: [String]
    let level: Level
    let issues: [HealthModel.Issue]     // per le azioni (Sposta in, Crea, Converti…)
    var style: ToolStyle { ToolStyle.section(id) }
    var statusText: String {
        switch level {
        case .ok where !checked: return L("non ancora controllato")
        case .ok: return L("tutto a posto")
        case .hint: return "\(lines.count) \(lines.count == 1 ? L("suggerimento") : L("suggerimenti"))"
        case .problem: return L("\(lines.count) da sistemare")
        }
    }
    var statusColor: Color { level == .ok && !checked ? .white.opacity(0.55) : level == .ok ? Color(hex: 0x9BE7B4) : level == .hint ? Color(hex: 0xFFD27A) : Color(hex: 0xFF8A8A) }

    /// Posto fisso nella composizione (stessi rettangoli della Pulizia).
    static let slotKey: [String: String] = [
        "h-integrity": "apk", "h-bios": "cache", "h-emu": "switch", "h-folders": "shader",
        "h-extras": "big", "h-discs": "media", "h-ra": "dup", "h-covers": "unplayed",
    ]
    static let order = ["h-integrity", "h-bios", "h-emu", "h-folders", "h-extras", "h-discs", "h-ra", "h-covers"]

    @MainActor static func all() -> [HealthSection] {
        let h = HealthModel.shared, integ = IntegrityModel.shared, lib = ConsoleLibrary.shared
        func issues(_ ids: [String]) -> [HealthModel.Issue] { h.issues.filter { ids.contains($0.id) } }
        func make(_ id: String, _ title: String, _ expl: String, _ iss: [HealthModel.Issue], extra: [String] = []) -> HealthSection {
            let lines = iss.flatMap(\.lines) + extra
            let level: Level = lines.isEmpty ? .ok : (iss.contains { !$0.info } || !extra.isEmpty ? .problem : .hint)
            return HealthSection(id: id, title: title, explanation: iss.first?.explanation ?? expl, lines: lines, level: level, issues: iss)
        }
        var out: [HealthSection] = []
        // Integrità: file rovinati + file vuoti
        let broken = integ.broken.compactMap { r -> String? in if case .broken(let w) = r.verdict { return "\(r.file.name) · \(w)" }; return nil }
        out.append(make("h-integrity", L("Integrità delle ROM"),
                        L("Intestazione e dimensione di ogni gioco: trova copie rovinate e trasferimenti interrotti. \(integ.okCount) integre."),
                        issues(["empty"]), extra: broken))
        // BIOS
        var biosLines: [String] = []
        var biosGroups: [BIOSGroup] = []
        if let scan = h.biosScan {
            let have = Set(lib.nonEmpty.map { $0.system })
            // raggruppate per emulatore (dove l'emulatore cerca i BIOS): RetroArch, NetherSX2, Eden…
            for g in BIOSCatalog.groupedByEmulator(BIOSCatalog.consoles.filter { have.contains($0.id) }) {
                var consoles: [BIOSGroup.Console] = []
                for c in g.consoles {
                    let name = lib.folder(named: c.id)?.displayName ?? c.id
                    // TUTTI i file attesi (presenti e mancanti), uno per riga; le console senza file (PS2, Switch) con le
                    // righe di sempre
                    let rows: [BIOSGroup.Row]
                    switch c.location {
                    case .retroarchSystem, .folder:
                        rows = BIOSCatalog.report(c, files: scan.files, all: scan.all).map { BIOSGroup.Row(item: $0) }
                    default:
                        rows = ConsoleBIOSRow(console: c, scan: scan).lines.map { BIOSGroup.Row(line: $0) }
                    }
                    consoles.append(.init(id: c.id, name: name, rows: rows))
                    let ok = rows.filter(\.ok).count
                    biosLines.append(rows.count > 1 ? L("\(g.emulator) · \(name) · \(ok) di \(rows.count) presenti")
                                                    : "\(g.emulator) · \(name) · \(rows.first?.text ?? c.note)")
                }
                biosGroups.append(.init(emulator: g.emulator, consoles: consoles))
            }
        }
        let missing = h.biosMissing ?? []
        out.append(HealthSection(id: "h-bios", title: "BIOS", explanation: L("Cartuccia controlla i BIOS che hai già sul Thor: non li scarica né li fornisce."),
                                 lines: missing.isEmpty ? [] : missing.map { L("\($0) · BIOS mancante") }, level: missing.isEmpty ? .ok : .problem,
                                 issues: issues(["bios"])).withInfo(biosLines).withBIOS(biosGroups))
        out.append(make("h-emu", L("Emulatori"), L("Per ogni console con giochi c'è un'app che li apre."), issues(["noemu"])))
        out.append(make("h-folders", L("Cartelle e formati"), L("Ogni gioco è nella cartella giusta e in un formato che l'emulatore legge."), issues(["wrongfolder", "format"])))
        out.append(make("h-extras", L("Update e DLC"), L("Nessun update o DLC Switch mescolato ai giochi."), issues(["switch"])))
        out.append(make("h-discs", L("Giochi a più dischi"), L("Ogni gioco a più dischi ha la sua playlist .m3u."), issues(["m3u"])))
        out.append(make("h-ra", L("Obiettivi RetroAchievements"), h.raNote ?? L("Tutti i giochi controllati hanno gli obiettivi."), issues(["ra"])))
        out.append(make("h-covers", L("Copertine in Cocoon"), L("Ogni gioco ha un'immagine in Cocoon."), issues(["nocover"])))
        for i in out.indices {
            out[i].checked = out[i].id == "h-integrity" ? h.fullRun != nil : out[i].id == "h-bios" ? h.biosScan != nil : h.lastRun != nil
        }
        return out
    }

    /// BIOS: con tutto a posto l'elenco delle console resta come informazione.
    func withInfo(_ info: [String]) -> HealthSection {
        guard lines.isEmpty else { return self }
        return HealthSection(id: id, title: title, explanation: explanation, lines: [], level: .ok, issues: issues, info: info)
    }
    var info: [String] = []
    /// Solo «h-bios»: ogni file atteso per console, raggruppato per emulatore.
    var bios: [BIOSGroup] = []
    func withBIOS(_ g: [BIOSGroup]) -> HealthSection { var s = self; s.bios = g; return s }
    /// Prima del controllo non si dice «tutto a posto».
    var checked = true
    init(id: String, title: String, explanation: String, lines: [String], level: Level, issues: [HealthModel.Issue], info: [String] = []) {
        self.id = id; self.title = title; self.explanation = explanation; self.lines = lines; self.level = level; self.issues = issues; self.info = info
    }
}

/// Pillola di una sezione (come quelle della Pulizia): grande, larga o piccola secondo il posto.
struct HealthSectionCard: View {
    let section: HealthSection
    let open: () -> Void
    @State private var hover = false

    var body: some View {
        let st = section.style
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            Group {
                if h >= 250 && w >= 280 { large(st, h: h) } else if w >= h * 1.7 { wide(st, h: h) } else { small(st, h: h) }
            }
            .frame(width: w, height: h, alignment: .topLeading)
        }
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(LinearGradient(colors: [st.top.opacity(hover ? 0.22 : 0.12), .white.opacity(0.05)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(hover ? 0.2 : 0.1)))
        .scaleEffect(hover ? 1.012 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onHover { h in withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { hover = h } }
        .onTapGesture { open() }
        .help("Apri per il resoconto completo")
    }

    var chevron: some View {
        Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white.opacity(hover ? 0.9 : 0.35)).offset(x: hover ? 3 : 0)
    }
    func icon(_ st: ToolStyle, _ size: CGFloat) -> some View {
        ToolIcon(style: st, size: size).rotationEffect(.degrees(hover ? -6 : 0)).scaleEffect(hover ? 1.08 : 1)
    }
    func status(_ size: CGFloat) -> some View {
        HStack(spacing: 6) {
            Image(systemName: section.level == .ok && !section.checked ? "circle.dashed" : section.level == .ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
            Text(section.statusText).lineLimit(1)
        }
        .font(.system(size: size, weight: .bold, design: .rounded))
        .foregroundStyle(section.statusColor)
    }
    var list: some View {
        ThorScroll {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array((section.lines.isEmpty ? section.info : section.lines).enumerated()), id: \.offset) { _, l in
                    HStack(spacing: 6) {
                        Circle().fill(section.lines.isEmpty ? Color.white.opacity(0.2) : section.statusColor).frame(width: 6, height: 6)
                        Text(l).font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1).truncationMode(.middle)
                    }
                }
            }
        }
    }

    func large(_ st: ToolStyle, h: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) { icon(st, min(110, h * 0.3)); Spacer(); chevron }
            Text(section.title).font(.system(.title2, design: .rounded).weight(.semibold)).foregroundStyle(.white)
            status(20)
            Text(section.explanation).font(.callout).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
            list
        }
        .padding(22)
    }
    func wide(_ st: ToolStyle, h: CGFloat) -> some View {
        HStack(spacing: 18) {
            icon(st, min(84, h * 0.55))
            VStack(alignment: .leading, spacing: 6) {
                Text(section.title).font(.system(.title3, design: .rounded).weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                status(15)
                if !(section.lines.isEmpty && section.info.isEmpty) { list }
            }
            Spacer(minLength: 0)
            chevron
        }
        .padding(18)
    }
    func small(_ st: ToolStyle, h: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) { icon(st, min(60, h * 0.32)); Spacer(); chevron }
            Spacer(minLength: 0)
            Text(st.title).font(.system(.headline, design: .rounded)).foregroundStyle(.white).lineLimit(1)
            status(12)
        }
        .padding(16)
    }
}

/// «Gestione Salute» (Approfondisci), come la Gestione Pulizia: sezioni a sinistra, resoconto completo a destra.
struct HealthManager<Action: View>: View {
    /// Sempre ricalcolate dai modelli: dopo «Copia BIOS dal Mac…» il controllo rifatto si vede subito.
    @ObservedObject private var health = HealthModel.shared
    @ObservedObject private var integrity = IntegrityModel.shared
    var sections: [HealthSection] { _ = health.biosScan; return HealthSection.all() }
    @State var current: String
    let back: () -> Void
    @ViewBuilder let action: (HealthModel.Issue) -> Action
    @ObservedObject var look = SystemAppearance.shared

    var section: HealthSection? { sections.first { $0.id == current } }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HStack {
                    Button(action: back) { Label("Indietro", systemImage: "chevron.left").font(.title3) }
                        .buttonStyle(.plain).foregroundStyle(Color.cartuccia)
                    Spacer()
                }
                Text("Gestione Salute").font(.title3.weight(.semibold))
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
            Divider()
            HStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Salute").font(.title2.weight(.bold)).padding(.bottom, 2)
                        Text("Controlli in sola lettura della libreria del Thor.").font(.callout).foregroundStyle(.secondary).padding(.bottom, 14)
                        ForEach(sections) { s in
                            Button { withAnimation(.smooth(duration: 0.2)) { current = s.id } } label: {
                                HStack(spacing: 12) {
                                    ToolIcon(style: s.style, size: 40)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.title).font(.callout.weight(.semibold)).lineLimit(1)
                                        Text(s.statusText).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 4)
                                    Circle().fill(s.level == .ok && !s.checked ? Color.secondary.opacity(0.4) : s.level == .ok ? ThorHome.green : s.level == .hint ? ThorHome.yellow : ThorHome.red).frame(width: 9, height: 9)
                                }
                                .padding(.horizontal, 12).padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(s.id == current ? Color.cartuccia.opacity(look.dark ? 0.28 : 0.14) : .clear))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(20)
                }
                .scrollIndicators(.never)
                .frame(width: 320)
                Divider()
                if let s = section {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text(s.title).font(.title2.weight(.bold))
                                Spacer()
                                ForEach(s.issues) { i in action(i) }
                                if s.id == "h-bios" { BIOSCopyButton() }
                            }
                            Text(s.explanation).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Text(s.statusText).font(.callout.weight(.semibold))
                                .foregroundStyle(s.level == .ok && !s.checked ? Color.secondary : s.level == .ok ? ThorHome.green : s.level == .hint ? Color.orange : ThorHome.red)
                            ForEach(Array((s.lines.isEmpty && s.bios.isEmpty ? s.info : s.lines).enumerated()), id: \.offset) { _, l in
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(l).font(.body).textSelection(.enabled).padding(.vertical, 8)
                                    Divider().opacity(0.5)
                                }
                            }
                            if !s.bios.isEmpty { BIOSReportList(groups: s.bios) }
                        }
                        .padding(22)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .scrollIndicators(.never)
                }
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
        .environment(\.colorScheme, look.dark ? .dark : .light)
    }
}

/// BIOS della Salute: per emulatore → console → ogni file atteso con il suo stato.
struct BIOSGroup: Identifiable {
    struct Row: Identifiable {
        enum Mark { case ok, warn, bad, none }
        let id = UUID()
        let mark: Mark
        let text: String
        var ok: Bool { mark == .ok }

        init(item r: BIOSCatalog.ItemReport) {
            switch r.state {
            case .present(let v): mark = .ok; text = "\(r.name) — \(v)"
            case .presentUnknown: mark = .ok; text = L("\(r.name) — presente, versione non riconosciuta")
            case .foundAs(let n): mark = .warn; text = L("\(r.name) — trovato come «\(n)»: rinominalo così")
            case .wrongSize(let s): mark = .bad; text = L("\(r.name) — dimensione sbagliata (\(fmtSize(s)))")
            case .missing(let optional): mark = optional ? .none : .bad
                text = optional ? L("\(r.name) — manca (facoltativo)") : L("\(r.name) — manca")
            }
        }
        init(line l: ConsoleBIOSRow.Line) {
            switch l.mark { case .ok: mark = .ok; case .warn: mark = .warn; case .bad: mark = .bad; case .none: mark = .none }
            text = l.text
        }
    }
    struct Console: Identifiable { let id: String; let name: String; let rows: [Row] }
    let emulator: String
    let consoles: [Console]
    var id: String { emulator }
}

struct BIOSReportList: View {
    let groups: [BIOSGroup]
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(groups) { g in
                VStack(alignment: .leading, spacing: 8) {
                    Text(g.emulator).font(.headline)
                    ForEach(g.consoles) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                ConsoleIcon(folderName: c.id, size: 20)
                                Text(c.name).font(.callout.weight(.semibold))
                                Spacer()
                                let ok = c.rows.filter(\.ok).count
                                Text(L("\(ok) di \(c.rows.count)")).font(.caption.monospacedDigit())
                                    .foregroundStyle(ok == c.rows.count ? ThorHome.green : .secondary)
                            }
                            ForEach(c.rows) { r in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    mark(r.mark).font(.caption)
                                    Text(r.text).font(.callout).textSelection(.enabled)
                                        .foregroundStyle(r.mark == .none ? .secondary : .primary)
                                }
                                .padding(.leading, 28)
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
                    }
                }
            }
        }
        .padding(.top, 6)
    }
    @ViewBuilder func mark(_ m: BIOSGroup.Row.Mark) -> some View {
        switch m {
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(ThorHome.green)
        case .warn: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .bad: Image(systemName: "xmark.circle.fill").foregroundStyle(ThorHome.red)
        case .none: Image(systemName: "circle.dashed").foregroundStyle(.secondary)
        }
    }
}
