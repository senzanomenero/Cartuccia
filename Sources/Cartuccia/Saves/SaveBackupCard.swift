import SwiftUI
import AppKit
import CartucciaCore

/// Blocco «Storico dei salvataggi» nella scheda Backup di Cartuccia: preferenze, copia a mano, elenco delle copie con
/// fissa / ripristina / Cestino. Stessa grammatica di `MacStorageCard` (righe in riquadri bianchi 3–6 %, raggio 12,
/// testi .caption, icone bianche al 60 %, conferma nel riquadro indaco).
struct SaveBackupCard: View {
    @ObservedObject var model = SaveBackupModel.shared
    @EnvironmentObject var device: DeviceManager
    @State private var pendingRestore: (snapshot: BackupSnapshot, scope: RestoreScope, title: String)?
    @State private var pendingTrash: BackupSnapshot?

    var serial: String? { device.client?.serial }
    var romRoot: String? { device.volumes.compactMap(\.romRoot).first }

    var summary: String {
        guard let last = model.snapshots.first else { return L("Nessuna copia ancora") }
        let when = last.date.formatted(date: .abbreviated, time: .shortened)
        return model.snapshots.count == 1
            ? L("1 copia · \(fmtSize(model.totalSize)) · ultima \(when)")
            : L("\(model.snapshots.count) copie · \(fmtSize(model.totalSize)) · ultima \(when)")
    }

    var body: some View {
        SettingsCard(title: L("Storico dei salvataggi"), symbol: "clock.arrow.circlepath", color: ThorHome.green,
                     summary: summary, index: 2,
                     accessory: AnyView(backupButton)) {
            VStack(spacing: 6) {
                preferences
                if model.busy { progressRow }
                if let m = model.message, !model.busy { messageRow(m) }
                if let r = pendingRestore { restoreBox(r) }
                if let t = pendingTrash { trashBox(t) }
                if model.snapshots.isEmpty {
                    Text("Le copie compaiono qui: salvataggi, stati e impostazioni di RetroArch, Eden, NetherSX2, PokeDaisy e degli altri emulatori.")
                        .font(.caption).foregroundStyle(.white.opacity(0.45))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8).padding(.vertical, 6)
                }
                ForEach(model.snapshots) { s in row(s) }
            }
        }
        .onAppear { model.reload() }
    }

    var backupButton: some View {
        Button {
            guard let serial else { return }
            Task { await model.backup(serial: serial, romRoot: romRoot) }
        } label: {
            Label("Copia ora", systemImage: "arrow.down.doc")
                .font(.callout.weight(.semibold))
        }
        .disabled(serial == nil || model.busy)
        .help(serial == nil ? L("Collega il Thor per fare una copia") : L("Copia sul Mac salvataggi e impostazioni degli emulatori (sul Thor non cambia nulla)"))
    }

    // MARK: preferenze

    @ViewBuilder var preferences: some View {
        HStack(spacing: 14) {
            Toggle(isOn: $model.settings.automatic) { Text("Ogni giorno al collegamento").font(.caption) }
                .toggleStyle(.cartucciaSwitch).controlSize(.mini)
            Spacer(minLength: 6)
            Stepper(value: $model.settings.keep, in: BackupSettings.keepRange) {
                Text("Tieni \(model.settings.keep) copie").font(.caption.monospacedDigit())
            }
            .controlSize(.small)
            .help(L("Le più vecchie vanno via da sole; quelle fissate restano sempre"))
            Button { model.reveal() } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).iconHelp(L("Mostra nel Finder"))
        }
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.03)))
        // percorso attivo: in cima alla scheda Backup; qui solo l'avviso se il disco non c'è
        if model.folderMissing {
        HStack(spacing: 5) {
            Image(systemName: model.folderMissing ? "exclamationmark.triangle.fill" : "externaldrive")
            Text(model.folderMissing ? L("Cartella non raggiungibile: \(RemotePathLabel.home(model.store.root.path))")
                                     : RemotePathLabel.home(model.store.root.path))
                .lineLimit(1).truncationMode(.middle)
        }
        .font(.caption2).foregroundStyle(model.folderMissing ? ThorHome.yellow : .white.opacity(0.4))
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 8)
        }
    }

    var progressRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(model.phase == .restoring ? L("Ripristino sul Thor…") : model.phase == .migrating ? L("Sposto lo storico…") : L("Copia dal Thor…"))
                .font(.caption.weight(.semibold))
            ProgressView(value: model.progress).tint(Color.cartuccia)
            Text(model.currentFile.isEmpty ? " " : model.currentFile).font(.caption2).foregroundStyle(.white.opacity(0.5))
                .lineLimit(1).truncationMode(.middle)
        }
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06)))
    }

    func messageRow(_ m: String) -> some View {
        HStack(spacing: 10) {
            Text(m).font(.caption).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if model.lastRestore != nil, let serial {
                Button("Annulla il ripristino") { Task { await model.undoLastRestore(serial: serial, romRoot: romRoot) } }
                    .font(.caption)
            }
            Button { model.message = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.5)).iconHelp(L("Chiudi"))
        }
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06)))
    }

    // MARK: copie

    func row(_ s: BackupSnapshot) -> some View {
        HStack(spacing: 8) {
            Button { model.setPinned(s, !s.pinned) } label: {
                Image(systemName: s.pinned ? "pin.fill" : "pin")
                    .foregroundStyle(s.pinned ? ThorHome.yellow : .white.opacity(0.6))
            }
            .buttonStyle(.plain)
            .iconHelp(s.pinned ? L("Fissata: non va mai via da sola. Clic per sbloccarla") : L("Fissa: la copia non va mai via da sola"))
            VStack(alignment: .leading, spacing: 1) {
                Text(s.date.formatted(date: .abbreviated, time: .shortened)).font(.caption.weight(.semibold))
                Text("\(SaveBackupModel.triggerLabel(s.trigger)) · \(s.sources.map(SaveBackupModel.sourceName).joined(separator: ", "))")
                    .font(.caption2).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.tail)
            }
            Spacer(minLength: 6)
            Text(L("\(s.entries.count) file")).font(.caption2).foregroundStyle(.white.opacity(0.5))
            Text(fmtSize(s.totalSize)).font(.caption.monospacedDigit()).frame(width: 70, alignment: .trailing)
            restoreMenu(s)
            Button { model.reveal(s) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).iconHelp(L("Mostra nel Finder"))
            Button { pendingTrash = s; pendingRestore = nil } label: { Image(systemName: "trash") }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.6)).iconHelp(L("Sposta nel Cestino"))
        }
        .padding(.vertical, 6).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.03)))
    }

    func restoreMenu(_ s: BackupSnapshot) -> some View {
        Menu {
            Button(L("Tutto")) { ask(s, .all, L("tutto")) }
            if s.entries.contains(where: { $0.kind == .settings }) {
                Button(L("Solo le impostazioni")) { ask(s, .settingsOnly(source: nil), L("solo le impostazioni")) }
            }
            Divider()
            ForEach(s.sources, id: \.self) { src in
                let name = SaveBackupModel.sourceName(src)
                Button(L("Solo \(name)")) { ask(s, .source(src), name) }
                if s.entries.contains(where: { $0.source == src && $0.kind == .settings }) {
                    Button(L("Solo le impostazioni di \(name)")) { ask(s, .settingsOnly(source: src), L("impostazioni di \(name)")) }
                }
            }
        } label: {
            Image(systemName: "arrow.uturn.backward.circle")
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .tint(.white.opacity(0.6))
        .foregroundStyle(.white.opacity(0.6))
        .disabled(serial == nil || model.busy)
        .help(serial == nil ? L("Collega il Thor per ripristinare") : L("Ripristina sul Thor…"))
    }

    func ask(_ s: BackupSnapshot, _ scope: RestoreScope, _ what: String) {
        pendingTrash = nil
        pendingRestore = (s, scope, what)
    }

    func restoreBox(_ r: (snapshot: BackupSnapshot, scope: RestoreScope, title: String)) -> some View {
        let n = model.plan(r.snapshot, r.scope).count
        return VStack(alignment: .leading, spacing: 8) {
            Text("Ripristinare \(r.title) dalla copia del \(r.snapshot.date.formatted(date: .abbreviated, time: .shortened))?")
                .font(.callout.weight(.semibold))
            Text("\(n) file sul Thor verranno sostituiti con quelli della copia. Prima Cartuccia copia sul Mac quelli di adesso: potrai annullare. Chiudi l'emulatore sul Thor prima di continuare.")
                .font(.caption).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Annulla") { pendingRestore = nil }
                Spacer()
                Button("Ripristina") {
                    guard let serial else { return }
                    pendingRestore = nil
                    Task { await model.restore(r.snapshot, scope: r.scope, serial: serial, romRoot: romRoot) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(n == 0 || serial == nil)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cartuccia.opacity(0.18)))
    }

    func trashBox(_ s: BackupSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Spostare nel Cestino la copia del \(s.date.formatted(date: .abbreviated, time: .shortened)) (\(fmtSize(s.totalSize)))?")
                .font(.callout.weight(.semibold))
            Text("Finisce nel Cestino del Mac: si può ancora recuperare finché non lo svuoti.")
                .font(.caption).foregroundStyle(.white.opacity(0.6))
            HStack {
                Button("Annulla") { pendingTrash = nil }
                Spacer()
                Button("Sposta nel Cestino") { model.trash(s); pendingTrash = nil }.buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.cartuccia.opacity(0.18)))
    }
}

/// Percorso del Mac con la cartella Inizio abbreviata in «~».
enum RemotePathLabel {
    static func home(_ p: String) -> String {
        let h = NSHomeDirectory()
        return p.hasPrefix(h + "/") ? "~" + p.dropFirst(h.count) : p
    }
}
