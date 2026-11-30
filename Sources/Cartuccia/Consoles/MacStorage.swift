import SwiftUI
import AppKit

/// Tutto quello che Cartuccia tiene sul Mac. Niente si cancella da solo: ogni voce ha «Mostra nel Finder» e «Sposta nel Cestino» con conferma
/// (il Cestino del Mac resta recuperabile).
@MainActor final class MacStorage: ObservableObject {
    static let shared = MacStorage()

    struct Entry: Identifiable, Equatable {
        let url: URL
        let name: String
        let size: Int64
        let date: Date
        var id: String { url.path }
    }
    struct Section: Identifiable, Equatable {
        let id: String
        let title: String
        let explanation: String
        let symbol: String
        let root: URL
        var entries: [Entry]
        /// Si può rifare da sola (cache): la si svuota tutta in un colpo.
        let regenerable: Bool
        var total: Int64 { entries.map(\.size).reduce(0, +) }
    }

    @Published private(set) var sections: [Section] = []
    @Published private(set) var loading = false

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Cartuccia", isDirectory: true)
    }
    static var caches: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("com.senzanomenero.cartuccia", isDirectory: true)
    }

    var total: Int64 { sections.map(\.total).reduce(0, +) }

    func refresh() {
        guard !loading else { return }
        loading = true
        Task.detached(priority: .utility) {
            let doc = await MacStorage.documents, cache = await MacStorage.caches
            let defs: [(String, String, String, String, URL, Bool)] = [
                ("saves", L("Backup dei salvataggi"), L("Copie fatte prima di sostituire o rinominare un salvataggio sul Thor."),
                 "arrow.triangle.2.circlepath", doc.appendingPathComponent("Backup salvataggi"), false),
                ("moved", L("Spostati dal Thor"), L("File tolti dal Thor con la Pulizia («Sposta sul Mac»): sono TUOI file, non copie."),
                 "laptopcomputer.and.arrow.down", doc.appendingPathComponent("Spostati dal Thor"), false),
                ("cache", L("Cache"), L("Copertine, loghi, miniature, indice LaunchBox, download: si riscaricano da soli se servono."),
                 "internaldrive", cache, true),
            ]
            var out: [Section] = []
            for d in defs {
                out.append(Section(id: d.0, title: d.1, explanation: d.2, symbol: d.3, root: d.4,
                                   entries: Self.entries(in: d.4), regenerable: d.5))
            }
            await MainActor.run {
                self.sections = out
                self.loading = false
            }
        }
    }

    /// Una voce per ogni elemento al primo livello (le cartelle datate dei backup), dalla più recente.
    nonisolated static func entries(in root: URL) -> [Entry] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey],
                                                      options: [.skipsHiddenFiles]) else { return [] }
        return items.map { u in
            Entry(url: u, name: u.lastPathComponent, size: size(of: u),
                  date: (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast)
        }
        .filter { $0.size > 0 }
        .sorted { $0.date > $1.date }
    }

    nonisolated static func size(of url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .isDirectoryKey]
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true {
            let v = try? url.resourceValues(forKeys: Set(keys))
            return Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
        }
        var total: Int64 = 0
        let en = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys, options: [])
        while let u = en?.nextObject() as? URL {
            let v = try? u.resourceValues(forKeys: Set(keys))
            total += Int64(v?.totalFileAllocatedSize ?? v?.fileAllocatedSize ?? 0)
        }
        return total
    }

    /// Nel Cestino del Mac (recuperabile), mai cancellato per sempre.
    func trash(_ urls: [URL]) {
        for u in urls { try? FileManager.default.trashItem(at: u, resultingItemURL: nil) }
        refresh()
    }
}

/// Blocco nella scheda «Altro»: le voci con totale, elenco delle cartelle datate e i pulsanti.
struct MacStorageCard: View {
    @ObservedObject var store = MacStorage.shared
    /// Scheda «Backup»: tutte le voci aperte.
    var allOpen = false
    @State private var open: Set<String> = []
    @State private var seeded = false
    @State private var confirm: (title: String, urls: [URL])?

    var body: some View {
        SettingsCard(title: L("File di Cartuccia sul Mac"), symbol: "externaldrive", color: ThorHome.blue,
                     summary: store.loading && store.sections.isEmpty ? L("calcolo…") : L("In tutto \(fmtSize(store.total)) · nulla si cancella da solo"),
                     index: 3,
                     accessory: AnyView(Button { store.refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).iconHelp(L("Ricalcola")))) {
            VStack(spacing: 6) {
                ForEach(store.sections) { s in section(s) }
                if let c = confirm { confirmBox(c) }
            }
        }
        .onAppear { store.refresh() }
        .onChange(of: store.sections.map(\.id)) { _, ids in
            if allOpen && !seeded && !ids.isEmpty { open = Set(ids); seeded = true }
        }
    }

    @ViewBuilder func section(_ s: MacStorage.Section) -> some View {
        let isOpen = open.contains(s.id)
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.smooth(duration: 0.2)) { if isOpen { open.remove(s.id) } else { open.insert(s.id) } } } label: {
                HStack(spacing: 10) {
                    CreamGlyph(symbol: s.symbol, size: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(s.title).font(.callout.weight(.semibold))
                        Text(s.explanation).font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                    Spacer()
                    Text(fmtSize(s.total)).font(.callout.monospacedDigit().weight(.semibold))
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                        .rotationEffect(.degrees(isOpen ? 90 : 0)).foregroundStyle(.white.opacity(0.5))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isOpen {
                HStack(spacing: 10) {
                    Button("Mostra nel Finder") { NSWorkspace.shared.activateFileViewerSelecting([s.root]) }
                    if s.regenerable && s.total > 0 {
                        Button("Svuota la cache…") { confirm = (L("Spostare nel Cestino tutta la cache (\(fmtSize(s.total)))?"), s.entries.map(\.url)) }
                    }
                    Spacer()
                }
                .font(.caption).padding(.leading, 34)
                if !s.regenerable {
                    if s.entries.isEmpty {
                        Text("Vuota").font(.caption).foregroundStyle(.white.opacity(0.45)).padding(.leading, 34)
                    }
                    ForEach(s.entries) { e in row(e, old: e.date < Date().addingTimeInterval(-30 * 86_400)) }
                }
            }
        }
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(isOpen ? 0.06 : 0.03)))
    }

    func row(_ e: MacStorage.Entry, old: Bool) -> some View {
        HStack(spacing: 8) {
            Text(e.name).font(.caption).lineLimit(1).truncationMode(.middle)
            if old {
                Text("oltre 30 giorni").font(.caption2.weight(.semibold)).foregroundStyle(ThorHome.yellow)
            }
            Spacer()
            Text(e.date.formatted(date: .abbreviated, time: .omitted)).font(.caption2).foregroundStyle(.white.opacity(0.5))
            Text(fmtSize(e.size)).font(.caption.monospacedDigit()).frame(width: 70, alignment: .trailing)
            Button { NSWorkspace.shared.activateFileViewerSelecting([e.url]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).iconHelp(L("Mostra nel Finder"))
            Button { confirm = (L("Spostare «\(e.name)» nel Cestino (\(fmtSize(e.size)))?"), [e.url]) } label: { Image(systemName: "trash") }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).iconHelp(L("Sposta nel Cestino"))
        }
        .padding(.leading, 34)
    }

    func confirmBox(_ c: (title: String, urls: [URL])) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(c.title).font(.callout.weight(.semibold))
            Text("Finisce nel Cestino del Mac: si può ancora recuperare finché non lo svuoti.")
                .font(.caption).foregroundStyle(.white.opacity(0.6))
            HStack {
                Button("Annulla") { confirm = nil }
                Spacer()
                Button("Sposta nel Cestino") { store.trash(c.urls); confirm = nil }.buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cartuccia.opacity(0.18)))
    }
}
