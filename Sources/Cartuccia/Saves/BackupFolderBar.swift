import SwiftUI
import AppKit
import CartucciaCore

/// Cartella unica della scheda «Backup»: scelta, conferma con il riepilogo e spostamento sicuro di tutte le parti.
@MainActor
final class BackupFoldersModel: ObservableObject {
    static let shared = BackupFoldersModel()

    /// Spostamento in attesa di conferma (foglio).
    struct Pending: Identifiable {
        let id = UUID()
        /// nil = di nuovo i posti predefiniti di Cartuccia sul Mac.
        let root: URL?
        let kind: BackupFolders.VolumeKind
        var includeCache: Bool
    }

    @Published var pending: Pending?
    @Published private(set) var running = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var current = ""
    @Published var message: String?
    @Published private(set) var sizes: [BackupFolders.Part: Int64] = [:]
    @Published private(set) var revision = 0

    var root: URL? { BackupFolders.root }

    func choose() {
        guard !running else { return }
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        p.canCreateDirectories = true
        p.prompt = L("Scegli")
        p.message = L("Dove tenere i backup di Cartuccia (anche un disco esterno). Dentro nascono le cartelle «Storico salvataggi», «Backup salvataggi», «Spostati dal Thor» e «Backup APK».")
        p.directoryURL = root
        guard p.runModal() == .OK, let u = p.url else { return }
        let kind = BackupFolders.volumeKind(u)
        // disco esterno: la cache resta sul Mac salvo scelta diversa
        ask(Pending(root: u, kind: kind, includeCache: kind == .internalDisk))
    }

    /// Di nuovo i posti predefiniti (Libreria e Documenti del Mac).
    func chooseDefault() {
        guard !running, root != nil else { return }
        ask(Pending(root: nil, kind: .internalDisk, includeCache: true))
    }

    private func ask(_ p: Pending) {
        message = nil
        pending = p
        sizes = [:]
        Task.detached(priority: .utility) {
            var out: [BackupFolders.Part: Int64] = [:]
            for part in BackupFolders.Part.allCases {
                let u = BackupFolders.location(part)
                out[part] = FileManager.default.fileExists(atPath: u.path) ? MacStorage.size(of: u) : 0
            }
            await MainActor.run { self.sizes = out }
        }
    }

    func moves(_ p: Pending) -> [BackupFolders.Move] { BackupFolders.plan(newRoot: p.root, includeCache: p.includeCache) }

    func run(_ p: Pending) {
        guard !running else { return }
        let saves = SaveBackupModel.shared
        guard !saves.busy, !ApkManager.shared.busy else {
            message = L("Aspetta che finisca la copia in corso, poi riprova.")
            pending = nil
            return
        }
        let plan = moves(p)
        pending = nil
        guard !plan.isEmpty else { BackupFolders.commit(newRoot: p.root, includeCache: p.includeCache); revision += 1; return }
        let cacheMoves = plan.contains { $0.part == .cache }
        running = true; progress = 0; current = ""; message = nil
        Task {
            let total = Double(plan.count)
            let order = plan.map(\.part)
            let result = await Task.detached(priority: .userInitiated) { () -> Result<[BackupFolders.Part: BackupFolders.Mode], Error> in
                do {
                    return .success(try BackupFolders.migrate(plan) { part, p, f in
                        let i = Double(order.firstIndex(of: part) ?? 0)
                        Task { @MainActor in
                            BackupFoldersModel.shared.progress = (i + p) / total
                            BackupFoldersModel.shared.current = f
                        }
                    })
                } catch { return .failure(error) }
            }.value
            running = false
            switch result {
            case .success(let modes):
                BackupFolders.commit(newRoot: p.root, includeCache: p.includeCache)
                saves.rootChanged()
                ApkManager.shared.foldersChanged()
                MacStorage.shared.refresh()
                revision += 1
                let copied = modes.values.filter { $0 == .copied }.count
                DiagnosticLog.shared.info("backup", "backup folders moved (\(modes.count) parts, \(copied) copied)")
                message = p.root == nil ? L("I backup sono di nuovo nelle cartelle di Cartuccia sul Mac.")
                                        : L("Backup spostati in «\(p.root!.lastPathComponent)».")
                if cacheMoves { askRelaunch() }
            case .failure(let e):
                message = (e as? LocalizedError)?.errorDescription ?? e.localizedDescription
                DiagnosticLog.shared.warning("backup", "backup folders move failed: \(e)")
            }
        }
    }

    /// La cache spostata si usa dal prossimo avvio (le copertine e le miniature già in memoria puntano a quella di prima).
    private func askRelaunch() {
        let a = NSAlert()
        a.messageText = L("Riavviare Cartuccia?")
        a.informativeText = L("La cache è nella cartella nuova: Cartuccia la usa dal prossimo avvio.")
        a.addButton(withTitle: L("Riavvia"))
        a.addButton(withTitle: L("Più tardi"))
        if a.runModal() == .alertFirstButtonReturn { AppLanguage.relaunch() }
    }
}

/// In cima alla scheda «Backup»: la cartella di tutti i dati di backup, con «Cambia cartella…».
struct BackupFolderBar: View {
    @ObservedObject var model = BackupFoldersModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AltroBar(symbol: "folder", title: L("Cartella dei backup")) {
                Text(pathText).font(.callout).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1).truncationMode(.middle)
                    .help(model.root?.path ?? L("Libreria e Documenti del Mac"))
                if model.running {
                    ProgressView(value: model.progress).tint(Color.cartuccia).frame(width: 90)
                } else {
                    if model.root != nil {
                        Button { model.chooseDefault() } label: { Image(systemName: "arrow.uturn.backward") }
                            .buttonStyle(CartucciaButtonStyle())
                            .iconHelp(L("Torna alle cartelle di Cartuccia sul Mac"))
                    }
                    Button(L("Cambia cartella…")) { model.choose() }.buttonStyle(CartucciaButtonStyle())
                }
            }
            if model.running {
                Text(model.current.isEmpty ? L("Sposto i backup…") : L("Sposto i backup… \(model.current)"))
                    .font(.caption2).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 14)
            } else if let m = model.message {
                Text(m).font(.caption).foregroundStyle(.white.opacity(0.7)).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
            }
        }
        .sheet(item: $model.pending) { p in BackupMoveSheet(pending: p).cartucciaSheet() }
    }

    var pathText: String {
        guard let r = model.root else { return L("Cartelle di Cartuccia sul Mac") }
        return RemotePathLabel.home(r.path)
    }
}

/// Conferma finale: dove, che disco, cosa si sposta (con le dimensioni) e la scelta per la cache.
struct BackupMoveSheet: View {
    @ObservedObject var model = BackupFoldersModel.shared
    @State var pending: BackupFoldersModel.Pending
    @Environment(\.dismiss) private var dismiss

    /// Giallo del Thor Rainbow: solo per il segno di attenzione e la pillola «Disco esterno».
    static let thorYellow = Color(hex: 0xF6D02A)
    /// Superficie dell'avviso: indaco scuro pieno, della famiglia della lista sopra (niente tinte calde sull'indaco).
    static let noteFill = Color(hex: 0x241F47)

    var external: Bool { pending.kind == .external }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                CreamGlyph(symbol: external ? "externaldrive.fill" : "internaldrive.fill", size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pending.root == nil ? L("Riportare i backup sul Mac?") : L("Spostare i backup qui?"))
                        .font(.title3.weight(.bold))
                    Text(pending.root.map { RemotePathLabel.home($0.path) } ?? L("Libreria e Documenti del Mac"))
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                diskBadge
            }
            VStack(spacing: 0) {
                ForEach(BackupFolders.Part.allCases) { part in
                    row(part)
                    if part != BackupFolders.Part.allCases.last { ThinLine() }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.06)))
            if external && pending.root != nil {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Self.thorYellow)
                    Text("Consiglio: lascia la Cache sul Mac. Su un disco esterno copertine, miniature e indice LaunchBox si caricano più lentamente, e senza il disco collegato Cartuccia li riscarica.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Self.noteFill))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.14), lineWidth: 1))
            }
            Text(summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("Annulla")) { model.pending = nil; dismiss() }
                    .buttonStyle(CartucciaButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(L("Sposta")) { model.run(pending) }
                    .buttonStyle(CartucciaPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    /// Pillola del tipo di disco: esterno = giallo Thor pieno con testo grafite (alto contrasto, si nota subito);
    /// disco del Mac = lavanda piena con testo bianco. Il foglio è sempre scuro (`cartucciaSheet`), quindi resta
    /// leggibile anche con macOS chiaro.
    var diskBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: external ? "externaldrive.fill" : "internaldrive.fill").font(.caption2.weight(.bold))
            Text(external ? L("Disco esterno") : L("Disco del Mac")).font(.caption.weight(.bold))
        }
        .foregroundStyle(external ? Color(hex: 0x1E1D22) : .white)
        .padding(.horizontal, 10).padding(.vertical, 4)
        .background(Capsule().fill(external ? Self.thorYellow : Color(hex: 0x8A80D8)))
        .overlay(Capsule().stroke(.white.opacity(external ? 0.35 : 0.2), lineWidth: 1))
        .fixedSize()
    }

    func title(_ p: BackupFolders.Part) -> String {
        switch p {
        case .history: return L("Storico dei salvataggi")
        case .saves: return L("Backup dei salvataggi")
        case .moved: return L("Spostati dal Thor")
        case .apk: return L("Backup APK")
        case .cache: return L("Cache")
        }
    }

    @ViewBuilder func row(_ p: BackupFolders.Part) -> some View {
        let moves = model.moves(pending)
        let moving = moves.contains { $0.part == p }
        HStack(spacing: 10) {
            Image(systemName: moving ? "arrow.right.circle.fill" : "checkmark.circle")
                .foregroundStyle(moving ? Color.cartuccia : Color.secondary)
            Text(title(p)).font(.callout)
            Spacer()
            Text(model.sizes[p].map { fmtSize($0) } ?? "…").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            if p == .cache && pending.root != nil {
                Toggle(isOn: $pending.includeCache) { Text(L("Sposta anche la Cache")).font(.caption).fixedSize() }
                    .toggleStyle(.cartucciaSwitch).controlSize(.small)
            }
        }
        .padding(.vertical, 7)
        .help(moving ? L("Si sposta") : L("Resta dov'è"))
    }

    var summary: String {
        let m = model.moves(pending)
        if m.isEmpty { return L("Niente da spostare: cambia solo la cartella usata d'ora in poi.") }
        let same = m.allSatisfy { SaveBackupMigration.sameVolume($0.from, $0.to.deletingLastPathComponent()) }
        return same ? L("Stesso disco: lo spostamento è immediato.")
                    : L("Altro disco: ogni file viene copiato e verificato; le cartelle di prima si tolgono solo alla fine. Se qualcosa va storto resta tutto dov'era.")
    }
}

extension BackupFolders.Part {
    /// Percorso da mostrare nei messaggi («~/Documents/Cartuccia/Backup salvataggi» o sul disco scelto).
    var shownPath: String { RemotePathLabel.home(BackupFolders.location(self).path) }
}
