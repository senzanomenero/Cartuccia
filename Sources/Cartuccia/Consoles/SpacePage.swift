import SwiftUI
import ADBKit
import CartucciaCore

/// Spazio sul Thor: pagina DENTRO il riquadro delle cartelle (stesso foglio, chiaro o
/// scuro), con «‹ Indietro». Selettore «Tutto | Memoria interna | microSD» («Tutto» somma le memorie). Panoramica per
/// categorie (giochi, app, dati delle app, cache, Cocoon, RetroArch, Download, foto…, dal `dumpsys diskstats` di Android e
/// da `du`), barra continua; le sezioni con una cartella la aprono in vista «Tutti» e Indietro riporta qui.
struct SpacePage: View {
    @ObservedObject var model: ExplorerModel
    @ObservedObject var library = ConsoleLibrary.shared
    @ObservedObject var details = SpaceDetails.shared
    @EnvironmentObject var device: DeviceManager
    @State private var scope = "all"
    @State private var shown = false

    var volumes: [DeviceManager.Volume] { device.volumes.filter { $0.info != nil } }
    var selected: [DeviceManager.Volume] { scope == "all" ? volumes : volumes.filter { $0.id == scope } }

    var folders: [ConsoleFolder] {
        let roots = selected.compactMap(\.romRoot)
        return library.folders.filter { f in f.size > 0 && roots.contains { f.path.hasPrefix($0) } }
            .sorted { $0.size > $1.size }
    }

    var total: Int64 { selected.compactMap(\.info).map(\.total).reduce(0, +) }
    var used: Int64 { selected.compactMap(\.info).map(\.used).reduce(0, +) }
    var free: Int64 { selected.compactMap(\.info).map(\.free).reduce(0, +) }

    /// Categorie della memoria scelta (somma per «Tutto»), «Altro» = quello che resta dell'usato.
    var categories: [SpaceDetails.Category] {
        var byID: [String: SpaceDetails.Category] = [:]
        for v in selected { for c in details.categories(for: v, games: gameBytes(in: v), serial: model.serial) {
            if var e = byID[c.id] { e.size += c.size; byID[c.id] = e } else { byID[c.id] = c }
        } }
        var list = SpaceDetails.order.compactMap { byID[$0] }.filter { $0.size > 0 }
        let known = list.map(\.size).reduce(0, +)
        if used > known { list.append(.init(id: "other", title: L("Other"), detail: L("File di sistema e tutto il resto"), size: used - known, color: SpaceDetails.palette["other"]!, place: nil)) }
        return list
    }

    func gameBytes(in v: DeviceManager.Volume) -> Int64 {
        guard let r = v.romRoot else { return 0 }
        return library.folders.filter { $0.path.hasPrefix(r) }.map(\.size).reduce(0, +)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            summary.modifier(ThorHome.Appear(index: 1, shown: shown))
            HStack(alignment: .top, spacing: 14) {
                categoryList.frame(maxWidth: .infinity)
                consoleList.frame(maxWidth: .infinity)
            }
            .modifier(ThorHome.Appear(index: 2, shown: shown))
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .fontDesign(.rounded)
        .onAppear {
            withAnimation(.smooth(duration: 0.35)) { shown = true }
            if let c = device.client { details.load(client: c, volumes: device.volumes) }
        }
    }

    var header: some View {
        HStack(spacing: 12) {
            Button { withAnimation(.smooth(duration: 0.25)) { model.showSpace = false } } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold))
                    Text("Indietro").font(.system(size: 14, weight: .semibold))
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            Text("Spazio sul Thor").font(.system(size: 18, weight: .bold)).lineLimit(1).fixedSize()
            if details.loading { ProgressView().controlSize(.small) }
            Spacer()
            if volumes.count > 1 {
                Picker("", selection: $scope) {
                    Text("Tutto").tag("all")
                    ForEach(volumes) { v in Text(v.volume.kind == .sdCard ? "microSD" : "Memoria interna").tag(v.id) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            } else if let v = volumes.first {
                Text(v.volume.kind == .sdCard ? "microSD" : "Memoria interna").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    var summary: some View {
        let t = Double(max(total, 1))
        let cats = categories
        return HStack(spacing: 22) {
            ZStack {
                GaugeArc(fraction: 1).stroke(Color.primary.opacity(0.1), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                GaugeArc(fraction: max(0.02, Double(free) / t))
                    .stroke(ThorHome.levelColors[ThorHome.freeLevel(free)], style: StrokeStyle(lineWidth: 10, lineCap: .round))
                VStack(spacing: 2) {
                    Text(fmtSize(free)).font(.system(size: 20, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    Text("liberi").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
            }
            .frame(width: 126, height: 126)
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(fmtSize(used)).font(.system(size: 28, weight: .bold)).monospacedDigit()
                    Text("usati su \(fmtSize(total))").font(.callout).foregroundStyle(.secondary)
                    if scope == "all", volumes.count > 1 {
                        Text("· memoria interna + microSD").font(.caption).foregroundStyle(.secondary)
                    }
                }
                // Barra CONTINUA: segmenti attaccati dentro una sola capsula
                GeometryReader { g in
                    HStack(spacing: 0) {
                        ForEach(cats) { c in Rectangle().fill(c.color).frame(width: g.size.width * Double(c.size) / t) }
                        Rectangle().fill(Color.primary.opacity(0.08))
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 12)
                // legenda compatta
                FlowLegend(items: cats.map { ($0.color, $0.title, $0.size) } + [(Color.primary.opacity(0.15), L("Libero"), free)])
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.primary.opacity(0.08)))
    }

    /// Categorie: quelle con una cartella si aprono (in vista «Tutti»; Indietro riporta qui).
    var categoryList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cosa occupa spazio").font(.headline)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(categories) { c in
                        row(color: c.color, title: c.title, detail: c.detail, size: c.size, fraction: Double(c.size) / Double(max(used, 1)),
                            icon: nil, action: c.place.map { p in { open(p) } })
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    var consoleList: some View {
        let fs = folders
        let top = Double(max(fs.first?.size ?? 1, 1))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Giochi per console").font(.headline)
                Spacer()
                let dup = Duplicates.find(library.gameFiles).map(\.reclaimable).reduce(0, +)
                if dup > 0 {
                    Button { model.showSpace = false; model.showDuplicates = true } label: {
                        Label("Duplicati: \(fmtSize(dup))", systemImage: "square.on.square").font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(Color.cartuccia)
                }
            }
            if fs.isEmpty {
                Text("Nessun gioco in questa memoria.").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 60)
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(fs) { f in
                        row(color: SpaceDetails.palette["games"]!, title: f.displayName,
                            detail: "\(f.games) \(f.games == 1 ? L("gioco") : L("giochi"))", size: f.size, fraction: Double(f.size) / top,
                            icon: AnyView(ConsoleIcon(folderName: f.name, size: 26))) {
                            if let s = model.serial { open(Place(source: .device(s), path: f.path)) }
                        }
                    }
                }
            }
            .scrollIndicators(.never)
        }
    }

    func row(color: Color, title: String, detail: String, size: Int64, fraction: Double, icon: AnyView?, action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            HStack(spacing: 12) {
                if let icon { icon } else { RoundedRectangle(cornerRadius: 5).fill(color).frame(width: 14, height: 14).padding(.horizontal, 6) }
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(title).font(.callout.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.85)
                        Spacer()
                        Text(fmtSize(size)).font(.callout.monospacedDigit().weight(.semibold))
                    }
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    GeometryReader { g in
                        Capsule().fill(Color.primary.opacity(0.07))
                            .overlay(alignment: .leading) { Capsule().fill(color).frame(width: max(4, g.size.width * min(1, fraction))) }
                    }
                    .frame(height: 5)
                }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary).opacity(action == nil ? 0 : 1)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .allowsHitTesting(action != nil)      // senza cartella: non si apre, ma non sembra spenta
    }

    func open(_ p: Place) {
        model.showSpace = false
        model.openFromSpace(p)
    }
}

/// Legenda che va a capo da sola.
struct FlowLegend: View {
    let items: [(Color, String, Int64)]
    var body: some View {
        let cols = [GridItem(.adaptive(minimum: 150), spacing: 10, alignment: .leading)]
        LazyVGrid(columns: cols, alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                HStack(spacing: 6) {
                    Circle().fill(it.0).frame(width: 9, height: 9)
                    Text(it.1).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(fmtSize(it.2)).font(.caption.weight(.semibold)).monospacedDigit()
                }
            }
        }
    }
}

/// Misure del Thor per categorie (sola lettura): `dumpsys diskstats` per app/dati/cache/foto e `du -sk` delle cartelle.
@MainActor final class SpaceDetails: ObservableObject {
    static let shared = SpaceDetails()

    struct Category: Identifiable {
        let id: String
        let title: String
        let detail: String
        var size: Int64
        let color: Color
        let place: Place?
    }

    /// Colori dalla palette di Cartuccia (indaco/lavanda, tasti del logo, crema).
    static let palette: [String: Color] = [
        "games": Color(hex: 0x8A80D8), "romsOther": Color(hex: 0xB4ADDC), "appData": ThorHome.blue, "apps": Color(hex: 0x5AA8E6),
        "cache": ThorHome.green, "cocoon": ThorHome.yellow, "retroarch": ThorHome.red, "downloads": Color(hex: 0xC9781E),
        "media": Color(hex: 0xF5F4EF), "other": Color(hex: 0x8E8A80),
    ]
    static let order = ["games", "romsOther", "appData", "apps", "cache", "cocoon", "retroarch", "downloads", "media", "other"]

    @Published private(set) var loading = false
    private var stats: [String: Int64] = [:]                 // diskstats (memoria interna)
    private var du: [String: [String: Int64]] = [:]          // volume → cartella di primo livello → byte
    private var loadedAt: Date?

    func load(client c: ADBClient, volumes: [DeviceManager.Volume]) {
        if let t = loadedAt, Date().timeIntervalSince(t) < 120 { return }
        guard !loading else { return }
        loading = true
        let paths = volumes.map(\.volume.path)
        Task {
            let s = (try? await c.background { try $0.run("dumpsys diskstats | grep -E '^(App|App Data|App Cache|Photos|Videos|Audio|Downloads) Size:'; true") }) ?? ""
            var st: [String: Int64] = [:]
            for line in s.split(separator: "\n") {
                let parts = line.split(separator: ":", maxSplits: 1)
                if parts.count == 2, let n = Int64(parts[1].trimmingCharacters(in: .whitespaces)) { st[String(parts[0])] = n }
            }
            var d: [String: [String: Int64]] = [:]
            for p in paths {
                let out = (try? await c.background { try $0.run("du -sk \(AndroidShell.quote(p))/*/ 2>/dev/null; true") }) ?? ""
                var m: [String: Int64] = [:]
                for line in out.split(separator: "\n") {
                    let f = line.split(separator: "\t", maxSplits: 1)
                    guard f.count == 2, let kb = Int64(f[0]) else { continue }
                    let name = (String(f[1]).trimmingCharacters(in: CharacterSet(charactersIn: "/")) as NSString).lastPathComponent
                    m[name.lowercased()] = kb * 1024
                }
                d[p] = m
            }
            stats = st; du = d; loadedAt = .now; loading = false
            objectWillChange.send()
        }
    }

    func categories(for v: DeviceManager.Volume, games: Int64, serial: String?) -> [Category] {
        let root = v.volume.path
        let m = du[root] ?? [:]
        guard let serial else { return [] }
        func place(_ sub: String) -> Place { Place(source: .device(serial), path: RemotePath.join(root, sub)) }
        var out: [Category] = []
        let romDir = v.romRoot.map { ($0 as NSString).lastPathComponent.lowercased() }
        if games > 0 || v.romRoot != nil {
            out.append(.init(id: "games", title: L("Giochi"), detail: L("Le ROM nelle cartelle delle console"), size: games, color: Self.palette["games"]!,
                             place: v.romRoot.map { Place(source: .device(serial), path: $0) }))
            if let rd = romDir, let all = m[rd], all > games {
                out.append(.init(id: "romsOther", title: L("Altro nella cartella ROM"), detail: L("Update, DLC, BIOS, chiavi, file non di gioco"),
                                 size: all - games, color: Self.palette["romsOther"]!, place: v.romRoot.map { Place(source: .device(serial), path: $0) }))
            }
        }
        if v.volume.kind == .internalStorage {
            if let n = stats["App Data Size"] {
                out.append(.init(id: "appData", title: L("Dati delle app"), detail: L("Emulatori: salvataggi, shader, firmware…"),
                                 size: n, color: Self.palette["appData"]!, place: place(L("Android/data"))))
            }
            if let n = stats["App Size"] {
                out.append(.init(id: "apps", title: L("App installate"), detail: L("Emulatori, Cocoon e le altre app"), size: n, color: Self.palette["apps"]!, place: nil))
            }
            if let n = stats["App Cache Size"] {
                out.append(.init(id: "cache", title: L("Cache delle app"), detail: L("Si svuota con la Pulizia"), size: n, color: Self.palette["cache"]!, place: nil))
            }
            let media = (stats["Photos Size"] ?? 0) + (stats["Videos Size"] ?? 0) + (stats["Audio Size"] ?? 0)
            if media > 0 {
                out.append(.init(id: "media", title: L("Foto, video e audio"), detail: L("Screenshot, registrazioni, musica"), size: media,
                                 color: Self.palette["media"]!, place: place("DCIM")))
            }
        }
        if let n = m["cocoon"] {
            out.append(.init(id: "cocoon", title: L("Cocoon"), detail: L("Copertine, loghi, sfondi, temi"), size: n, color: Self.palette["cocoon"]!, place: place(L("Cocoon"))))
        }
        if let n = m["retroarch"] {
            out.append(.init(id: "retroarch", title: L("RetroArch"), detail: L("Core, salvataggi, stati, configurazioni"), size: n, color: Self.palette["retroarch"]!, place: place(L("RetroArch"))))
        }
        if let n = m["download"] {
            out.append(.init(id: "downloads", title: L("Download"), detail: L("File scaricati sul Thor"), size: n, color: Self.palette["downloads"]!, place: place(L("Download"))))
        }
        return out
    }
}
