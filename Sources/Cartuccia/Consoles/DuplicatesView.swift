import SwiftUI
import ADBKit
import CartucciaCore

/// Vai → Duplicati: stesso gioco in più copie, formati o cartelle, con eliminazione confermata.
struct DuplicatesView: View {
    @Environment(\.thorStyle) private var thorStyle
    @ObservedObject var library = ConsoleLibrary.shared
    @ObservedObject var model: ExplorerModel
    @EnvironmentObject var device: DeviceManager
    let close: () -> Void

    @State private var toDelete = Set<String>()
    @State private var hashes: [String: String] = [:]
    @State private var hashing = Set<String>()
    @State private var confirm = false
    @State private var working = false
    @State private var message: String?

    var groups: [Duplicates.Group] { Duplicates.find(library.gameFiles, sha1: hashes) }

    var body: some View {
        let gs = groups
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Duplicati").thorTitle(thorStyle)
                Spacer()
                if !gs.isEmpty {
                    Text("\(gs.count) giochi · fino a \(fmtSize(gs.map(\.reclaimable).reduce(0, +))) recuperabili")
                        .foregroundStyle(.secondary)
                }
            }
            Text("Stesso gioco in più copie o formati (es. .iso e .chd), anche in cartelle diverse. Dischi diversi e tracce dei .cue non contano. Scegli cosa eliminare: almeno una copia resta sempre.")
                .font(.callout).foregroundStyle(.secondary)
            if gs.isEmpty {
                ContentUnavailableView("Nessun duplicato", systemImage: "checkmark.seal",
                                       description: Text("Nelle cartelle console non ci sono giochi ripetuti."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(gs) { g in
                        Section {
                            ForEach(g.files) { f in row(f, group: g) }
                        } header: {
                            HStack {
                                Text(g.title).font(.headline)
                                Text(g.kind == .identical ? "copie uguali" : "formati o versioni diversi")
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                hashBadge(g)
                            }
                        }
                    }
                }
                .thorList(thorStyle)
            }
            if let message { Text(message).font(.callout) }
            HStack {
                if !thorStyle { Button("Chiudi") { close() }.keyboardShortcut(.cancelAction) }
                Spacer()
                if working { ProgressView().controlSize(.small) }
                Button("Elimina selezionati…") { confirm = true }
                    .disabled(toDelete.isEmpty || working)
            }
        }
        .padding(20)
        .sectionFrame(thorStyle, width: 720, height: 560)
        .confirmationDialog("Eliminare definitivamente \(toDelete.count) file dal Thor?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button("Elimina \(toDelete.count) file (\(fmtSize(selectedSize)))", role: .destructive) { Task { await delete() } }
        } message: {
            Text("I file vengono cancellati dal Thor e non si possono recuperare. I salvataggi non vengono toccati. Se un gioco era in Cocoon, la sua voce sparisce.")
        }
    }

    var selectedSize: Int64 { library.gameFiles.filter { toDelete.contains($0.path) }.map(\.size).reduce(0, +) }

    func row(_ f: Duplicates.File, group: Duplicates.Group) -> some View {
        let others = group.files.filter { $0.path != f.path }
        let isLastKept = !toDelete.contains(f.path) && others.allSatisfy { toDelete.contains($0.path) }
        return HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { toDelete.contains(f.path) },
                                     set: { if $0 { toDelete.insert(f.path) } else { toDelete.remove(f.path) } }))
                .labelsHidden()
                .toggleStyle(.cartucciaCheckboxOnly)
                .disabled(isLastKept)
                .help(isLastKept ? "Almeno una copia resta" : "Segna da eliminare")
            ConsoleIcon(folderName: f.folder, size: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(f.name).lineLimit(1).truncationMode(.middle)
                Text("\(f.folder) · \(fmtSize(f.size))" + (hashes[f.path].map { L(" · SHA-1 \($0.prefix(8))") } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Mostra") { show(f) }.buttonStyle(.borderless)
        }
    }

    @ViewBuilder func hashBadge(_ g: Duplicates.Group) -> some View {
        let hs = g.files.compactMap { hashes[$0.path] }
        if hashing.contains(g.key) {
            ProgressView().controlSize(.mini)
        } else if hs.count == g.files.count {
            Text(Set(hs).count == 1 ? "contenuto identico" : "contenuto diverso")
                .font(.caption.bold()).foregroundStyle(Set(hs).count == 1 ? .green : .orange)
        } else {
            Button("Confronta contenuto") { Task { await hash(g) } }
                .buttonStyle(.borderless).font(.caption)
        }
    }

    func hash(_ g: Duplicates.Group) async {
        guard let c = device.client else { return }
        hashing.insert(g.key)
        let paths = g.files.map(\.path)
        let r = (try? await c.background { try CleanRenamePlanner.sha1($0, paths) }) ?? [:]
        hashes.merge(r) { _, n in n }
        hashing.remove(g.key)
    }

    func show(_ f: Duplicates.File) {
        guard let s = model.serial else { return }
        let dir = RemotePath.parent(f.path)
        let id = FileItem(source: .device(s), name: f.name, path: f.path, isDirectory: false, size: f.size, modified: Date()).id
        model.navigate(to: Place(source: .device(s), path: dir), select: id)
        close()
    }

    func delete() async {
        guard let c = device.client, let root = library.root else { return }
        working = true
        let paths = Array(toDelete)
        var failed: [String] = []
        for p in paths {
            do { try await c.background { try $0.remove(p) } } catch { failed.append((p as NSString).lastPathComponent) }
        }
        toDelete = []
        await library.load(client: c, root: root)
        await model.reload()
        working = false
        message = failed.isEmpty ? L("Eliminati \(paths.count) file.")
            : L("Non sono riuscito a eliminare: \(failed.joined(separator: ", "))")
    }
}
