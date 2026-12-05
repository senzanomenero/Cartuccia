import SwiftUI
import AppKit
import CartucciaCore

/// Aggiornamenti di Cartuccia (GitHub Releases). Controllo: a mano, o da solo una volta al giorno se acceso (solo
/// lettura). Download, verifica SHA-256, montaggio del .dmg e sostituzione: SOLO dopo la conferma dell'utente.
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()
    static let autoKey = "updateAutoCheck"
    static let lastKey = "updateLastCheck"

    enum State: Equatable {
        case idle, checking, upToDate, available(AppUpdate.Candidate), manualOnly(AppUpdate.Release), downloading, ready, failed(String)
    }

    @Published private(set) var state: State = .idle

    var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    nonisolated private static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.setValue("Cartuccia/0.1", forHTTPHeaderField: "User-Agent")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        return r
    }

    /// All'avvio: una volta al giorno, solo se l'utente non l'ha spento. Non scarica nulla.
    func checkAtLaunchIfDue() {
        guard UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true else { return }
        let last = UserDefaults.standard.object(forKey: Self.lastKey) as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 20 * 3600 else { return }
        Task { await check(silent: true) }
    }

    func check(silent: Bool = false) async {
        guard state != .checking, state != .downloading else { return }
        state = .checking
        do {
            let (data, resp) = try await URLSession.shared.data(for: Self.request(AppUpdate.releasesAPI))
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            UserDefaults.standard.set(Date(), forKey: Self.lastKey)
            switch AppUpdate.check(current: currentVersion, releases: try AppUpdate.parseReleases(data)) {
            // anche il controllo automatico mostra l'esito (si vede solo nell'intestazione di Cartuccia)
            case .upToDate: state = .upToDate
            case .available(let c):
                state = .available(c)
                DiagnosticLog.shared.info("update", "available \(c.version)")
            case .manualOnly(let r): state = .manualOnly(r)
            }
        } catch {
            DiagnosticLog.shared.warning("update", "check failed: \(error.localizedDescription)")
            state = silent ? .idle : .failed(L("Non riesco a controllare gli aggiornamenti adesso. Riprova più tardi."))
        }
    }

    /// Download verificato, poi conferma, poi sostituzione e riapertura.
    func install(_ c: AppUpdate.Candidate) async {
        guard ActiveWork.now.isEmpty else {
            state = .failed(L("Aspetta che finiscano trasferimenti e conversioni, poi riprova."))
            return
        }
        state = .downloading
        let folder = BackupFolders.cache.appendingPathComponent("aggiornamento", isDirectory: true)
        do {
            let dmg = try await AppUpdate.downloadVerified(c, to: folder,
                fetchText: { @Sendable url in
                    let (d, _) = try await URLSession.shared.data(for: Self.request(url))
                    return String(decoding: d, as: UTF8.self)
                },
                download: { @Sendable url, dst in
                    let (tmp, resp) = try await URLSession.shared.download(for: Self.request(url))
                    guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                    try FileManager.default.moveItem(at: tmp, to: dst)
                })
            DiagnosticLog.shared.info("update", "downloaded and verified \(dmg.lastPathComponent)")
            let staged = try await Task.detached { try Self.stage(dmg: dmg, in: folder) }.value
            state = .ready
            let a = NSAlert()
            a.messageText = L("Cartuccia \(c.version) è pronta")
            a.informativeText = L("Il file è stato verificato (SHA-256). Cartuccia si chiude, mette la versione attuale nel Cestino e si riapre aggiornata.")
            a.addButton(withTitle: L("Aggiorna e riapri"))
            a.addButton(withTitle: L("Più tardi"))
            guard a.runModal() == .alertFirstButtonReturn else { state = .available(c); return }
            try relaunch(with: staged)
        } catch {
            DiagnosticLog.shared.error("update", "install failed: \(error.localizedDescription)")
            state = .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
    }

    /// Monta il .dmg in sola lettura, copia Cartuccia.app accanto e smonta. La copia deve essere firmata correttamente.
    nonisolated static func stage(dmg: URL, in folder: URL) throws -> URL {
        let mount = folder.appendingPathComponent("montaggio", isDirectory: true)
        try? FileManager.default.removeItem(at: mount)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, dmg.path])
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mount.path, "-force"]) }
        let app = mount.appendingPathComponent("Cartuccia.app")
        guard FileManager.default.fileExists(atPath: app.path) else {
            throw NSError(domain: "Cartuccia", code: 1, userInfo: [NSLocalizedDescriptionKey: L("Nel file scaricato non c'è Cartuccia.app.")])
        }
        let staged = folder.appendingPathComponent("Cartuccia.app")
        try? FileManager.default.removeItem(at: staged)
        try run("/usr/bin/ditto", [app.path, staged.path])
        try run("/usr/bin/codesign", ["--verify", "--strict", staged.path])
        return staged
    }

    @discardableResult
    nonisolated static func run(_ tool: String, _ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard p.terminationStatus == 0 else {
            throw NSError(domain: "Cartuccia", code: Int(p.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: "\((tool as NSString).lastPathComponent): \(text.trimmingCharacters(in: .whitespacesAndNewlines))"])
        }
        return text
    }

    private func relaunch(with staged: URL) throws {
        let current = Bundle.main.bundleURL.path
        let trash = FileManager.default.urls(for: .trashDirectory, in: .userDomainMask).first?.path ?? (NSHomeDirectory() + "/.Trash")
        let script = AppUpdate.replaceScript(pid: ProcessInfo.processInfo.processIdentifier, current: current,
                                             staged: staged.path, trashFolder: trash)
        let url = staged.deletingLastPathComponent().appendingPathComponent("sostituisci.sh")
        try script.write(to: url, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [url.path]
        try p.run()
        DiagnosticLog.shared.info("update", "relaunching to update")
        NSApp.terminate(nil)
    }

    // MARK: registro

    static func exportLog() {
        let panel = NSSavePanel()
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm"
        panel.nameFieldStringValue = "cartuccia \(f.string(from: Date())).log"
        panel.allowedContentTypes = [.log, .plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let info = ProcessInfo.processInfo
        var arch = "arm64"
        #if arch(x86_64)
        arch = "x86_64"
        #endif
        let header = [
            "Version": AppUpdater.shared.currentVersion,
            "macOS": info.operatingSystemVersionString,
            "Architecture": arch,
            "Language": Locale.current.identifier,
        ]
        do {
            try DiagnosticLog.shared.export(to: url, header: header)
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}

/// Versione e aggiornamenti in alto a destra nell'intestazione di Cartuccia, accanto al logo: sempre in vista.
/// Stato su una riga (con l'icona), sotto i pulsanti; «Cosa c'è di nuovo» apre le note della release.
struct UpdateBadge: View {
    @ObservedObject var updater = AppUpdater.shared
    @State private var notes: AppUpdate.Release?

    var status: (icon: String, text: String, color: Color) {
        let quiet = Color.white.opacity(0.75)
        switch updater.state {
        case .idle: return ("info.circle", L("Versione \(updater.currentVersion)"), quiet)
        case .checking: return ("hourglass", L("Controllo…"), quiet)
        // ultima disponibile: la versione stessa in verde (il dettaglio nel suggerimento)
        case .upToDate: return ("checkmark.seal.fill", L("Versione \(updater.currentVersion)"), ThorHome.mint)
        case .available(let c): return ("arrow.down.circle.fill", L("Disponibile Cartuccia \(c.version)"), ThorHome.yellow)
        case .manualOnly(let r): return ("arrow.down.circle.fill", L("Disponibile Cartuccia \(r.version?.display ?? r.tag)"), ThorHome.yellow)
        case .downloading: return ("arrow.down.circle", L("Scarico e verifico…"), quiet)
        case .ready: return ("checkmark.circle", L("Pronta da installare."), quiet)
        case .failed(let m): return ("exclamationmark.triangle.fill", m, Color(hex: 0xFF8A8A))
        }
    }

    var release: AppUpdate.Release? {
        switch updater.state {
        case .available(let c): return c.release
        case .manualOnly(let r): return r
        default: return nil
        }
    }

    var body: some View {
        let st = status
        // Riga di stato CENTRATA sopra i pulsanti; il blocco intero resta allineato a destra nell'intestazione.
        VStack(alignment: .center, spacing: 8) {
            HStack(spacing: 6) {
                if updater.state == .checking || updater.state == .downloading { ProgressView().controlSize(.mini).tint(.white) }
                else { Image(systemName: st.icon).foregroundStyle(st.color) }
                Text(st.text).font(.system(.callout, design: .rounded).weight(.semibold)).foregroundStyle(st.color)
                    .lineLimit(2).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .help(updater.state == .upToDate ? L("Hai già l'ultima versione disponibile di Cartuccia") : "")
            HStack(spacing: 8) {
                if let r = release, !ReleaseNotes.blocks(r.notes).isEmpty {
                    Button("Cosa c'è di nuovo") { notes = r }.buttonStyle(CartucciaButtonStyle())
                }
                switch updater.state {
                case .available(let c):
                    Button("Scarica e installa…") { Task { await updater.install(c) } }.buttonStyle(CartucciaButtonStyle())
                case .manualOnly:
                    Button("Apri la pagina") { NSWorkspace.shared.open(AppUpdate.releasesPage) }.buttonStyle(CartucciaButtonStyle())
                default:
                    Button("Controlla aggiornamenti") { Task { await updater.check() } }
                        .buttonStyle(CartucciaButtonStyle())
                        .disabled(updater.state == .checking || updater.state == .downloading)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: 320, alignment: .trailing)
        .sheet(item: $notes) { r in ReleaseNotesSheet(release: r).cartucciaSheet() }
    }
}

/// Cartuccia → Altro: controllo automatico degli aggiornamenti (barra compatta accanto agli avvisi).
struct AutoUpdateCard: View {
    @AppStorage(AppUpdater.autoKey) private var auto = true
    var body: some View {
        AltroBar(symbol: "arrow.triangle.2.circlepath", title: L("Aggiornamenti automatici")) {
            Toggle(isOn: $auto) { Text(L("Ogni giorno")).lineLimit(1).fixedSize() }
                .toggleStyle(.cartucciaSwitch)
        }
        .help(L("Una volta al giorno, all'avvio: legge solo l'elenco delle versioni. Non scarica nulla senza chiedere."))
    }
}

/// «Cosa c'è di nuovo»: note della release in titoli, punti e paragrafi (Markdown in linea: grassetto, link…).
struct ReleaseNotesSheet: View {
    let release: AppUpdate.Release
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var updater = AppUpdater.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cosa c'è di nuovo").font(.title2.weight(.bold))
                    Text("Cartuccia \(release.version?.display ?? release.tag)").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(ReleaseNotes.blocks(release.notes).enumerated()), id: \.offset) { _, b in
                        switch b {
                        case .heading(let t): Text(md(t)).font(.headline).padding(.top, 6)
                        case .bullet(let t):
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(Color.cartuccia).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                                Text(md(t)).fixedSize(horizontal: false, vertical: true)
                            }
                        case .paragraph(let t): Text(md(t)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .frame(maxHeight: 420)
            HStack {
                Button("Pagina della release") { NSWorkspace.shared.open(AppUpdate.releasesPage) }
                Spacer()
                Button("Chiudi") { dismiss() }.keyboardShortcut(.cancelAction)
                if case .available(let c) = updater.state, c.release == release {
                    Button("Scarica e installa…") { dismiss(); Task { await updater.install(c) } }
                        .buttonStyle(.borderedProminent).tint(Color.cartuccia).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 520)
    }

    func md(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

/// Riga del registro diagnostico: ultima barra della scheda «Altro», stessa veste delle altre barre.
struct DiagnosticLogRow: View {
    var body: some View {
        AltroBar(symbol: "doc.text.magnifyingglass", title: L("Registro diagnostico per le segnalazioni")) {
            Button(L("Mostra nel Finder")) {
                let f = DiagnosticLog.shared.folder
                try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
                NSWorkspace.shared.activateFileViewerSelecting([DiagnosticLog.shared.files().last ?? f])
            }
            .buttonStyle(CartucciaButtonStyle())
            Button(L("Esporta…")) { AppUpdater.exportLog() }.buttonStyle(CartucciaButtonStyle())
        }
        .help(L("Senza seriale, indirizzi né cartella Inizio."))
    }
}
