import Foundation
import SwiftUI
import ADBKit
import CartucciaCore

/// Rinomina "pulita" dei giochi sul Thor. Insieme alla ROM vengono rinominati i file che
/// gli emulatori e il frontend legano al suo nome: salvataggi (.sav/.srm/stati), backup di PokeDaisy,
/// salvataggi di RetroArch e immagini di Cocoon/ES-DE. Prima si mostra un'anteprima.
struct RenameEntry: Identifiable {
    let id = UUID()
    var item: FileItem
    var newName: String
    /// File collegati: (percorso attuale, nuovo percorso).
    var companions: [(from: String, to: String)]
    var include = true
    var conflict: String?
}

enum CleanRenamePlanner {
    /// Dove cercare i file legati al nome di una ROM, oltre alla sua cartella.
    static func companionRoots(system: String) -> [String] {
        ["/sdcard/RetroArch/saves", "/sdcard/RetroArch/states",
         "/sdcard/Cocoon/downloaded_media/\(system)", "/sdcard/ES-DE/downloaded_media/\(system)"]
    }

    /// Prepara il piano (in background). `items` = giochi della stessa cartella console.
    static func plan(_ c: ADBClient, items: [FileItem], folderListing: [FileItem]) throws -> [RenameEntry] {
        guard let first = items.first else { return [] }
        let dir = RemotePath.parent(first.path)
        let system = RemotePath.name(dir)

        // Tutti i file "vicini": cartella del gioco (anche sottocartelle, es. pokedaisy-backups) e le radici note.
        let roots = [dir] + companionRoots(system: system)
        let script = roots.map { "find \(AndroidShell.quote($0)) -maxdepth 4 -type f \(AndroidShell.skipNewlines) 2>/dev/null" }.joined(separator: "; ") + "; exit 0"
        let candidates = try c.run(script).split(separator: "\n").map(String.init)

        var taken = Set(folderListing.map { $0.name.lowercased() })
        var entries: [RenameEntry] = []
        for it in items {
            var newName = GameNames.cleanName(it.name)
            if newName == it.name { continue }
            // Nomi uguali (es. due aggiornamenti dello stesso gioco): si aggiunge la versione o un numero.
            if taken.contains(newName.lowercased()) {
                let ext = (newName as NSString).pathExtension
                let base = (newName as NSString).deletingPathExtension
                var candidate = GameNames.version(in: it.name).map { "\(base) \($0).\(ext)" } ?? newName
                var n = 2
                while taken.contains(candidate.lowercased()) { candidate = "\(base) (\(n)).\(ext)"; n += 1 }
                newName = candidate
            }
            taken.remove(it.name.lowercased())
            taken.insert(newName.lowercased())

            let oldBase = (it.name as NSString).deletingPathExtension
            let newBase = (newName as NSString).deletingPathExtension
            var comps: [(String, String)] = []
            for path in candidates where path != it.path {
                let file = RemotePath.name(path)
                // Stesso nome + "." (es. .sav, .backup-….srm, .state1) oppure immagini di Cocoon ("__cocoon_edit_…").
                guard file.hasPrefix(oldBase + ".") || file.hasPrefix(oldBase + "__cocoon") else { continue }
                let rest = file.dropFirst(oldBase.count)
                comps.append((path, RemotePath.join(RemotePath.parent(path), newBase + rest)))
            }
            entries.append(RenameEntry(item: it, newName: newName, companions: comps))
        }
        return entries
    }

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif", "bmp"]

    /// Salvataggi da proteggere: i file collegati che non sono immagini.
    static func saveFiles(_ entries: [RenameEntry]) -> [(from: String, to: String)] {
        entries.filter(\.include).flatMap(\.companions)
            .filter { !imageExtensions.contains(($0.from as NSString).pathExtension.lowercased()) }
    }

    /// Cartella di backup sul Mac: ~/Documents/Cartuccia/Backup salvataggi/<data ora>
    static func newBackupFolder() -> URL {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return BackupFolders.location(.saves)
            .appendingPathComponent("\(f.string(from: Date()))", isDirectory: true)
    }

    /// Copia sul Mac i salvataggi coinvolti (più memory card e stati PS2, per scrupolo) mantenendo i percorsi.
    static func backup(_ c: ADBClient, files: [String], to dir: URL) throws -> Int {
        var all = files
        let ps2 = "/sdcard/Android/data/xyz.aethersx2.android/files"
        let extra = (try? c.run("find \(ps2)/memcards \(ps2)/sstates -type f \(AndroidShell.skipNewlines) 2>/dev/null; exit 0")) ?? ""
        all += extra.split(separator: "\n").map(String.init)
        var n = 0
        for remote in Set(all) {
            let local = dir.appendingPathComponent(String(remote.dropFirst()))   // /sdcard/… → <dir>/sdcard/…
            try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
            try c.pull(remote, to: local)
            n += 1
        }
        return n
    }

    /// SHA-1 di più file sul Thor in un solo comando (percorso → hash).
    static func sha1(_ c: ADBClient, _ paths: [String]) throws -> [String: String] {
        guard !paths.isEmpty else { return [:] }
        var out: [String: String] = [:]
        let commands = paths.enumerated().map { i, p in "echo \"\(i)|$(sha1sum < \(AndroidShell.quote(p)) 2>/dev/null | cut -d' ' -f1)\"" }
        for script in AndroidShell.batches(commands, maxCount: 40) {
            for line in try c.run(script, timeout: ADBClient.longTimeout).split(separator: "\n") {
                let f = line.split(separator: "|", maxSplits: 1)
                if f.count == 2, let i = Int(f[0]), paths.indices.contains(i) { out[paths[i]] = String(f[1]) }
            }
        }
        return out
    }

    struct SafeResult: Sendable {
        var done = 0, companions = 0, backedUp = 0, verified = 0
        var backupFolder: String = ""
        var errors: [String] = []
        var mismatches: [String] = []
    }

    /// Rinomina "sicura": backup sul Mac dei salvataggi, SHA-1 prima, rinomina, SHA-1 dopo sui nuovi nomi.
    static func applySafely(_ c: ADBClient, _ entries: [RenameEntry]) -> SafeResult {
        var r = SafeResult()
        let saves = saveFiles(entries)
        let dir = newBackupFolder()
        r.backupFolder = dir.path
        do {
            r.backedUp = try backup(c, files: saves.map(\.from), to: dir)
        } catch {
            r.errors.append(L("Backup non riuscito, nessun file rinominato: \((error as? LocalizedError)?.errorDescription ?? "\(error)")"))
            return r
        }
        let before = (try? sha1(c, saves.map(\.from))) ?? [:]
        let res = apply(c, entries)
        r.done = res.done
        r.companions = res.companions
        r.errors += res.errors
        let after = (try? sha1(c, saves.map(\.to))) ?? [:]
        for s in saves {
            guard let h = before[s.from] else { continue }
            if after[s.to] == h { r.verified += 1 }
            else if after[s.to] == nil, before[s.from] != nil, (try? c.exists(s.from)) == true {
                continue   // non rinominato (es. voce esclusa o conflitto): è ancora al suo posto
            } else { r.mismatches.append(RemotePath.name(s.to)) }
        }
        return r
    }

    /// Applica il piano. Non sovrascrive mai: se una destinazione esiste, quella voce viene saltata.
    static func apply(_ c: ADBClient, _ entries: [RenameEntry]) -> (done: Int, companions: Int, errors: [String]) {
        var done = 0, comps = 0
        var errors: [String] = []
        let q = AndroidShell.quote
        for e in entries where e.include {
            let target = RemotePath.join(RemotePath.parent(e.item.path), e.newName)
            do {
                if try c.exists(target) { errors.append(L("\(e.newName): esiste già")); continue }
                // Prima i file collegati, poi la ROM: se qualcosa fallisce la ROM resta col vecchio nome
                // e i salvataggi già spostati vengono riportati indietro.
                var moved: [(String, String)] = []
                for (from, to) in e.companions {
                    if try c.exists(to) { continue }
                    try c.run("mv -n \(q(from)) \(q(to))")
                    moved.append((from, to))
                }
                do {
                    try c.run("mv -n \(q(e.item.path)) \(q(target))")
                } catch {
                    for (from, to) in moved.reversed() { _ = try? c.run("mv -n \(q(to)) \(q(from))") }
                    throw error
                }
                GameOriginStore.noteRename(from: e.item.path, to: target, size: e.item.size)
                // emulatore scelto e «non mostrare più» seguono il nuovo nome
                let (old, new) = (e.item.path, target)
                Task { @MainActor in LaunchPrefsStore.shared.moved(from: old, to: new) }
                done += 1
                comps += moved.count
            } catch {
                errors.append("\(e.item.name): \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
            }
        }
        return (done, comps, errors)
    }
}

extension ExplorerModel {
    /// Prepara l'anteprima della rinomina per i giochi selezionati (o per tutti i giochi della cartella).
    func prepareCleanRename(all: Bool) {
        guard let s = serial, inConsoleFolder else { return }
        if device.hasCocoon {
            renameReport = L("Rinomina disattivata: sul Thor c'è Cocoon, che ricorda i giochi per nome del file. Rinominarli li staccherebbe dalla sua libreria (copertine sparite, giochi che non partono).\n\nIn Cartuccia vedi già i nomi puliti senza toccare i file; ai giochi nuovi il nome pulito lo dà lo Smistamento durante il trasferimento.")
            return
        }
        let targets = (all ? items : selectedItems).filter { $0.isGame == true }
        guard !targets.isEmpty else {
            errorMessage = all ? L("In questa cartella non ci sono giochi da rinominare.") : L("Seleziona uno o più giochi.")
            return
        }
        let listing = items
        renameWorking = true
        Task {
            defer { renameWorking = false }
            do {
                let plan = try await FileOps.run { try CleanRenamePlanner.plan(ADBClient(serial: s), items: targets, folderListing: listing) }
                if plan.isEmpty { errorMessage = L("I nomi sono già puliti.") } else { renamePlan = plan }
            } catch {
                errorMessage = L("Impossibile preparare la rinomina: \(describe(error))")
            }
        }
    }

    func applyCleanRename() {
        guard let plan = renamePlan, let s = serial else { return }
        renamePlan = nil
        renameWorking = true
        Task {
            let r = await FileOps.runNonThrowing { CleanRenamePlanner.applySafely(ADBClient(serial: s), plan) }
            renameWorking = false
            var msg = L("Rinominati \(r.done) giochi")
            if r.companions > 0 { msg += L(" e \(r.companions) file collegati (salvataggi, immagini)") }
            msg += L(".\nSalvataggi verificati (SHA-1 identico): \(r.verified).")
            msg += L("\nBackup sul Mac (\(r.backedUp) file): \(r.backupFolder)")
            if !r.mismatches.isEmpty { msg += L("\n⚠️ Da controllare: ") + r.mismatches.joined(separator: ", ") }
            if !r.errors.isEmpty { msg += L("\nNon rinominati:\n") + r.errors.joined(separator: "\n") }
            renameReport = msg
            await reload()
            await device.refresh()
            if let c = device.client { await GameArtStore.shared.scan(client: c) }
        }
    }
}

extension FileOps {
    static func runNonThrowing<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await Task.detached(priority: .userInitiated) { work() }.value
    }
}

/// Anteprima della rinomina.
struct CleanRenameSheet: View {
    @ObservedObject var model: ExplorerModel
    @State private var plan: [RenameEntry]

    init(model: ExplorerModel, plan: [RenameEntry]) {
        self.model = model
        _plan = State(initialValue: plan)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rinomina in modo pulito").font(.title3.bold())
            Text("Insieme ai giochi rinomino anche i file legati al loro nome: salvataggi (anche quelli di RetroArch e i backup di PokeDaisy) e immagini del frontend. Nulla viene sovrascritto.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List {
                ForEach($plan) { $e in
                    HStack(alignment: .top, spacing: 10) {
                        Toggle("", isOn: $e.include).labelsHidden().toggleStyle(.cartucciaCheckboxOnly)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(e.item.name).font(.caption).foregroundStyle(.secondary).strikethrough()
                                .lineLimit(1).truncationMode(.middle)
                            Text(e.newName).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            if !e.companions.isEmpty {
                                Text(L("+ \(e.companions.count) collegati: ") + e.companions.map { RemotePath.name($0.from) }
                                    .prefix(3).joined(separator: ", ") + (e.companions.count > 3 ? "…" : ""))
                                    .font(.caption2).foregroundStyle(.green).lineLimit(2)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .frame(minHeight: 260)
            Label("Cocoon potrebbe dover riassociare preferiti e tempo di gioco dopo la rinomina.",
                  systemImage: "info.circle")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Seleziona tutti") { for i in plan.indices { plan[i].include = true } }
                Button("Nessuno") { for i in plan.indices { plan[i].include = false } }
                Spacer()
                Button("Annulla", role: .cancel) { model.renamePlan = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Rinomina \(plan.filter(\.include).count)") {
                    model.renamePlan = plan
                    model.applyCleanRename()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!plan.contains(where: \.include))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 640, height: 520)
    }
}
