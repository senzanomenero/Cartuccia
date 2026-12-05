import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ADBKit
import CartucciaCore

/// Copie degli APK sul Mac (`Application Support/Cartuccia/Backup APK/<pacchetto>/<versione> (<codice>)/`) e
/// installazione di .apk/.apks/.xapk/.apkm via ADB. Copia = solo lettura sul Thor; installazione = dopo conferma.
@MainActor
final class ApkManager: ObservableObject {
    static let shared = ApkManager()

    @Published private(set) var busy = false
    @Published private(set) var step = ""
    @Published var message: String?
    /// Cambia a ogni copia: le righe rileggono le versioni salvate.
    @Published private(set) var revision = 0
    /// La cartella delle copie è cambiata (scheda Backup): gli elenchi si rileggono.
    func foldersChanged() { revision += 1 }

    static var root: URL { BackupFolders.location(.apk) }

    func backups(_ pkg: String) -> [URL] {
        _ = revision
        return ApkInstall.backups(in: Self.root, package: pkg)
    }

    // MARK: copia sul Mac

    /// Chiave della scelta «copia dell'APK prima di disinstallare / aggiornare» (accesa di base).
    static let beforeUninstallKey = "apkBackupBeforeUninstall"
    static let beforeUpdateKey = "apkBackupBeforeUpdate"
    static func wanted(_ key: String) -> Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Copia sul Mac dell'APK installato. true = la copia c'è (fatta ora o già presente).
    @discardableResult
    func backup(_ pkg: String, name: String, client c: ADBClient) async -> Bool {
        guard !busy, let cmd = ApkInstall.pmPathCommand(pkg) else { return false }
        busy = true; step = L("Copio l'APK di \(name)…"); message = nil
        defer { busy = false; step = ""; revision += 1 }
        do {
            let paths = ApkInstall.parsePmPath(try await c.background { try $0.run(cmd) })
            guard !paths.isEmpty else { throw ADBError.failed(L("Android non dice dove si trova l'app.")) }
            let dump = try await c.background { try $0.run("dumpsys package \(pkg) | grep -E 'versionName=|versionCode=' | head -4 ; true") }
            let v = ApkInstall.parseVersion(dump) ?? ("?", 0)
            let dest = Self.root.appendingPathComponent(pkg, isDirectory: true)
                .appendingPathComponent(ApkInstall.backupFolderName(versionName: v.name, versionCode: v.code), isDirectory: true)
            if FileManager.default.fileExists(atPath: dest.path), !ApkInstall.backups(in: Self.root, package: pkg).filter({ $0.lastPathComponent == dest.lastPathComponent }).isEmpty {
                message = L("La versione \(v.name) di \(name) è già sul Mac.")
                return true
            }
            let tmp = Self.root.appendingPathComponent(".\(UUID().uuidString.prefix(8)).partial", isDirectory: true)
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            do {
                for p in paths {
                    let local = tmp.appendingPathComponent(RemotePath.name(p))
                    try await c.background { try $0.pull(p, to: local) }
                    let remoteSize = try await c.background { try $0.stat(p)?.size }
                    let size = (try FileManager.default.attributesOfItem(atPath: local.path)[.size] as? NSNumber)?.int64Value
                    guard remoteSize == size else { throw ADBError.failed(L("Copia incompleta di \(RemotePath.name(p)).")) }
                }
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: tmp, to: dest)
            } catch {
                try? FileManager.default.removeItem(at: tmp)
                throw error
            }
            message = L("Copiato sul Mac: \(name) \(v.name) (\(paths.count) file).")
            DiagnosticLog.shared.info("apk", "backup \(pkg) \(v.code)")
            return true
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            return false
        }
    }

    // MARK: APK salvati (app non più sul Thor)

    struct Saved: Identifiable {
        let id: String          // pacchetto
        let latest: URL         // copia della versione più alta
        let copies: Int
        let size: Int64         // della copia più recente
        let date: Date?
        var version: String { latest.lastPathComponent }
    }

    /// App con copie sul Mac ma non più installate sul Thor.
    func savedNotInstalled(installed: Set<String>) -> [Saved] {
        _ = revision
        return ApkInstall.savedNotInstalled(in: Self.root, installed: installed).compactMap { pkg in
            let all = ApkInstall.backups(in: Self.root, package: pkg)
            guard let latest = all.first else { return nil }
            let files = (try? FileManager.default.contentsOfDirectory(at: latest, includingPropertiesForKeys: [.fileSizeKey])) ?? []
            let size = files.reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
            let date = (try? latest.resourceValues(forKeys: [.creationDateKey]))?.creationDate
            return Saved(id: pkg, latest: latest, copies: all.count, size: size, date: date)
        }
    }

    /// Toglie dal Mac TUTTE le copie di un pacchetto (nel Cestino, dopo conferma).
    func trashBackups(_ pkg: String, name: String) {
        let copies = ApkInstall.backups(in: Self.root, package: pkg)
        guard !copies.isEmpty else { return }
        let a = NSAlert()
        a.messageText = L("Spostare nel Cestino le copie di «\(name)»?")
        a.informativeText = copies.count == 1 ? L("1 copia dell'APK sul Mac. Sul Thor non cambia nulla.")
                                              : L("\(copies.count) copie dell'APK sul Mac. Sul Thor non cambia nulla.")
        a.addButton(withTitle: L("Sposta nel Cestino"))
        a.addButton(withTitle: L("Annulla"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        do {
            try FileManager.default.trashItem(at: Self.root.appendingPathComponent(pkg, isDirectory: true), resultingItemURL: nil)
            message = L("Copie di \(name) nel Cestino.")
        } catch {
            message = error.localizedDescription
        }
        revision += 1
    }

    func reveal(_ pkg: String? = nil) {
        let u = pkg.map { Self.root.appendingPathComponent($0) } ?? Self.root
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([backups(pkg ?? "").first ?? u])
    }

    // MARK: installazione

    /// Scelta dei file (.apk/.apks/.xapk/.apkm) e installazione, uno alla volta.
    func chooseAndInstall(client c: ADBClient) async {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = ApkInstall.extensions.compactMap { UTType(filenameExtension: $0) }
        panel.message = L("Scegli le app Android da installare sul Thor")
        guard panel.runModal() == .OK else { return }
        await install(panel.urls, client: c)
    }

    func install(_ urls: [URL], client c: ADBClient) async {
        for u in urls where ApkInstall.kind(of: u) != nil { await installOne(u, client: c) }
    }

    /// Una copia salvata (cartella con base.apk e split).
    func reinstall(_ folder: URL, name: String, client c: ADBClient) async {
        // copia più vecchia di quella installata: Android la rifiuterebbe, si spiega prima come tornare indietro
        let pkg = folder.deletingLastPathComponent().lastPathComponent
        if AndroidShell.isValidPackage(pkg), let backup = ApkInstall.backupCode(folder.lastPathComponent) {
            let out = (try? await c.background { try $0.run("dumpsys package \(AndroidShell.quote(pkg)) ; true") }) ?? ""
            if ApkInstall.isDowngrade(backup: backup, installed: ApkInstall.parseVersion(out)?.code) {
                let a = NSAlert()
                a.messageText = L("Questa copia di \(name) è più vecchia di quella sul Thor")
                a.informativeText = ApkInstall.downgradeExplanation
                a.addButton(withTitle: L("OK"))
                a.runModal()
                return
            }
        }
        await installOne(folder, client: c, title: "\(name) \(folder.lastPathComponent)")
    }

    private func step_(_ t: String) { step = t }

    private func installOne(_ url: URL, client c: ADBClient, title: String? = nil) async {
        guard !busy else { return }
        busy = true; message = nil
        defer { busy = false; step = "" }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-apk-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let label = title ?? url.lastPathComponent
        do {
            // 1. file da installare
            step = L("Preparo \(label)…")
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            let base: URL
            if isFolder { base = url }
            else if ApkInstall.kind(of: url) == .apk { base = url.deletingLastPathComponent() }
            else {
                base = work
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                let ok = (try? await Task.detached { try AppUpdater.run("/usr/bin/ditto", ["-x", "-k", url.path, work.path]) }.value) != nil
                if !ok { throw ApkInstall.kind(of: url) == .apkm ? ApkInstall.InstallError.encrypted : ApkInstall.InstallError.noApk }
            }
            let entries: [String]
            if !isFolder && ApkInstall.kind(of: url) == .apk { entries = [url.lastPathComponent] }
            else {
                let all = (FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)?.allObjects as? [URL]) ?? []
                let prefix = base.standardizedFileURL.path + "/"
                entries = all.map { $0.standardizedFileURL.path }.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
            }
            let plan: ApkInstall.Plan
            do { plan = try ApkInstall.plan(entries: entries) }
            catch { throw ApkInstall.kind(of: url) == .apkm ? ApkInstall.InstallError.encrypted : error }

            // 2. conferma
            let a = NSAlert()
            a.messageText = L("Installare «\(label)» sul Thor?")
            var info = L("\(plan.apks.count) file APK. Se l'app c'è già viene aggiornata e i suoi dati restano; Android rifiuta firme diverse e versioni più vecchie.")
            if !plan.obb.isEmpty { info += "\n" + L("Anche \(plan.obb.count) file di dati (OBB) in Android/obb: quelli con lo stesso nome vengono sostituiti.") }
            a.informativeText = info
            a.addButton(withTitle: L("Installa"))
            a.addButton(withTitle: L("Annulla"))
            busy = false
            guard a.runModal() == .alertFirstButtonReturn else { return }
            busy = true

            // visibile anche in Trasferimenti (in alto), come i trasferimenti delle ROM
            let job = TransferJob(kind: .apkInstall, title: L("Installa «\(label)»"), sources: [],
                                  destination: Place(source: .device(c.serial), path: "/data/local/tmp"), policy: .skip)
            let planned = plan.apks.map { base.appendingPathComponent($0) } + plan.obb.map { base.appendingPathComponent($0.entry) }
            job.bytesTotal = planned.reduce(Int64(0)) { $0 + ((try? FileManager.default.attributesOfItem(atPath: $1.path)[.size] as? NSNumber)?.int64Value ?? 0) }
            job.stepsTotal = plan.apks.count + plan.obb.count
            job.currentName = L("Preparo \(label)…")
            ActiveWork.queue?.track(job)
            let box = job.box
            box.reset(done: 0)
            let poll = Task { [weak job] in
                while !Task.isCancelled, let job {
                    try? await Task.sleep(for: .milliseconds(200))
                    if Task.isCancelled { break }
                    let s = box.snapshot()
                    job.bytesDone = s.done
                    if !s.current.isEmpty { job.currentName = s.current }
                }
            }
            defer { poll.cancel() }
            let progress: TransferProgress = { done, _ in box.setFileProgress(done); return !box.cancelled }
            func mark(_ text: String, step: Int) {
                step_(text); job.currentName = text; job.stepsDone = step
                if job.state == .preparing { job.state = .running }
            }
            do {
            // 3. sul Thor: temporanei, sessione, scrittura, conferma della sessione
            var temps: [String] = []
            defer {
                let t = temps
                Task.detached { for p in t { _ = try? c.run("rm -f -- \(AndroidShell.quote(p))") } }
            }
            var sizes: [Int64] = []
            for (i, e) in plan.apks.enumerated() {
                mark(L("Copio sul Thor \(i + 1)/\(plan.apks.count)…"), step: i)
                let local = base.appendingPathComponent(e)
                // file di lavoro come quello degli aggiornamenti degli emulatori: tolto alla fine in ogni caso
                let remote = "/data/local/tmp/cartuccia-install-\(i).apk"
                temps.append(remote)
                let size = (try FileManager.default.attributesOfItem(atPath: local.path)[.size] as? NSNumber)?.int64Value ?? 0
                box.startFile(RemotePath.name(e), size: size)
                try await c.background { try $0.push(local, to: remote, existing: .replace, progress: progress) }
                box.setFileProgress(size); box.add(0)
                sizes.append(size)
                if box.cancelled { throw ADBError.cancelled }
            }
            mark(L("Installo…"), step: plan.apks.count)
            let created = try await c.background { try $0.shell(ApkInstall.createCommand).output }
            guard let session = ApkInstall.sessionID(created) else { throw ApkInstall.InstallError.sessionFailed(created) }
            do {
                for (i, e) in plan.apks.enumerated() {
                    let cmd = ApkInstall.writeCommand(session: session, index: i, entry: e, size: sizes[i], remote: temps[i])
                    let out = try await c.background { try $0.shell(cmd, timeout: 600).output }
                    guard out.contains("Success") else { throw ApkInstall.InstallError.sessionFailed(out) }
                }
                let out = try await c.background { try $0.shell(ApkInstall.commitCommand(session: session), timeout: 600).output }
                guard out.contains("Success") else { throw ApkInstall.InstallError.commitFailed(out) }
            } catch {
                _ = try? await c.background { try $0.shell(ApkInstall.abandonCommand(session: session)) }
                throw error
            }
            for (i, o) in plan.obb.enumerated() {
                mark(L("Copio i dati \(i + 1)/\(plan.obb.count)…"), step: plan.apks.count + i)
                let size = (try? FileManager.default.attributesOfItem(atPath: base.appendingPathComponent(o.entry).path)[.size] as? NSNumber)?.int64Value ?? 0
                box.startFile(RemotePath.name(o.remote), size: size)
                try await c.background { cl in
                    try cl.makeDirectory(RemotePath.parent(o.remote))
                    try cl.push(base.appendingPathComponent(o.entry), to: o.remote, existing: .replace, progress: progress)
                }
                box.setFileProgress(size)
            }
            message = L("Installato: \(label).")
            DiagnosticLog.shared.info("apk", "installed \(plan.apks.count) apk")
            ActiveWork.queue?.finishTracked(job, .done)
            await AppsModel.shared.load(client: c)
            } catch {
                let cancelled = box.cancelled || (error as? ADBError) == .cancelled
                ActiveWork.queue?.finishTracked(job, cancelled ? .cancelled
                    : .failed((error as? LocalizedError)?.errorDescription ?? "\(error)"))
                throw error
            }
        } catch {
            message = (error as? ADBError) == .cancelled ? L("Installazione annullata.")
                : (error as? LocalizedError)?.errorDescription ?? "\(error)"
            DiagnosticLog.shared.warning("apk", "install failed: \(error)")
        }
    }
}

/// Menu «APK» nella riga di un'app: copia sul Mac, reinstalla una copia, mostra le copie.
struct ApkRowMenu: View {
    let pkg: String
    let name: String
    @ObservedObject var apk = ApkManager.shared
    @EnvironmentObject var device: DeviceManager

    var body: some View {
        let saved = apk.backups(pkg)
        Menu {
            Button(L("Copia l'APK sul Mac")) { if let c = device.client { Task { await apk.backup(pkg, name: name, client: c) } } }
            if !saved.isEmpty {
                Menu(L("Reinstalla una copia")) {
                    ForEach(saved, id: \.self) { u in
                        Button(u.lastPathComponent) { if let c = device.client { Task { await apk.reinstall(u, name: name, client: c) } } }
                    }
                }
                Button(L("Mostra le copie nel Finder")) { apk.reveal(pkg) }
            }
        } label: {
            Image(systemName: AppRowIcon.apk).font(.system(size: 12, weight: .semibold))
                .frame(width: AppRowIcon.width, height: AppRowIcon.height)
                .foregroundStyle(.white.opacity(device.client == nil ? 0.2 : 0.6))
                .contentShape(Capsule())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        // numero di copie sul Mac: piccolo distintivo in alto a destra dell'icona
        .overlay(alignment: .topTrailing) {
            if !saved.isEmpty {
                Text(verbatim: "\(saved.count)").font(.system(size: 8, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(Color(hex: 0x231C52))
                    .padding(.horizontal, 3).frame(minWidth: 11, minHeight: 11)
                    .background(Capsule().fill(SavesLogo.cream))
                    .offset(x: 1, y: -2)
                    .allowsHitTesting(false)
            }
        }
        .disabled(device.client == nil || apk.busy)
        .iconHelp(saved.isEmpty ? L("APK: copia sul Mac quello installato, o reinstalla una copia")
                                : L("APK: \(saved.count) copie sul Mac · copia, reinstalla o mostra nel Finder"))
    }
}
