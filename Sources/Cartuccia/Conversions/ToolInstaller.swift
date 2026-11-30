import SwiftUI
import AppKit
import CartucciaCore

/// Strumenti facoltativi: senza, il resto di Cartuccia funziona lo stesso.
enum OptionalTool: String, CaseIterable, Identifiable {
    case scrcpy, chdman, nsz
    var id: String { rawValue }

    /// Cosa sblocca, in una riga.
    var unlocks: String {
        switch self {
        case .scrcpy: return L("«Gioca sul Mac»: lo schermo del Thor sul Mac")
        case .chdman: return L("Dischi in CHD: un file solo e più piccolo")
        case .nsz: return L("NSZ e XCZ della tua Switch in NSP e XCI (servono le tue chiavi)")
        }
    }

    @MainActor var path: String? {
        self == .scrcpy ? ScreenMirror.scrcpyPath : ConversionCenter.shared.toolPath(rawValue)
    }
}

/// Un comando da eseguire: programma + argomenti separati, mai una riga passata a una shell.
struct ToolStep: Equatable, Sendable {
    let executable: String
    let arguments: [String]

    /// Solo per mostrarlo all'utente (non viene mai eseguito come testo).
    var display: String {
        ([executable] + arguments).map { a in
            a.range(of: "[^A-Za-z0-9_./@=:,+-]", options: .regularExpression) == nil
                ? a : "'" + a.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }.joined(separator: " ")
    }
}

/// Installazione guidata: mostra i comandi esatti, li esegue solo dopo la conferma e fa vedere il registro mentre scorre.
/// Mai `sudo`, mai script scaricati ed eseguiti: senza Homebrew si mostra solo come installarlo.
@MainActor
final class ToolInstaller: ObservableObject {
    static let shared = ToolInstaller()

    enum Phase: Equatable { case idle, checking, needsHomebrew, confirm, running, done, failed }

    @Published private(set) var tool: OptionalTool?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var steps: [ToolStep] = []
    @Published private(set) var log = ""

    private var process: Process?
    private var cancelled = false

    nonisolated static let homebrewCommand =
        "/bin/bash -c \"$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)\""
    nonisolated static let nszVersion = "5.0.0"

    nonisolated static var brew: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Ambiente Python isolato di nsz: niente `pip install` globale (PEP 668).
    nonisolated static var nszEnvironment: URL { RulesStore.directory.appendingPathComponent("strumenti/nsz", isDirectory: true) }

    /// Apre Cartuccia → Conversioni sul riquadro d'installazione.
    func open(_ t: OptionalTool) {
        UserDefaults.standard.set(CartucciaPage.Tab.conversions.rawValue, forKey: "cartucciaTab")
        MainWindow.shared.show()
        NotificationCenter.default.post(name: .cartucciaOpenTools, object: nil)
        prepare(t)
    }

    /// Prepara i comandi senza eseguire nulla (solo controlli di ciò che c'è già sul Mac).
    func prepare(_ t: OptionalTool) {
        guard phase != .running else { return }
        tool = t; log = ""; steps = []; phase = .checking
        Task {
            let found = await Task.detached { Self.steps(for: t) }.value
            guard tool == t, phase == .checking else { return }
            if let found { steps = found; phase = .confirm } else { phase = .needsHomebrew }
        }
    }

    func close() {
        guard phase != .running else { return }
        tool = nil; phase = .idle; steps = []; log = ""
    }

    func cancel() { cancelled = true; process?.terminate() }

    func run() {
        guard phase == .confirm, !steps.isEmpty else { return }
        phase = .running; log = ""; cancelled = false
        let todo = steps
        Task {
            var ok = true
            for s in todo where ok {
                append("$ " + s.display + "\n")
                ok = await execute(s) && !cancelled
            }
            process = nil
            ConversionCenter.shared.toolsChanged()
            if cancelled { append(L("Interrotto.") + "\n") }
            phase = ok && tool?.path != nil ? .done : .failed
        }
    }

    // MARK: comandi

    nonisolated static func steps(for t: OptionalTool) -> [ToolStep]? {
        switch t {
        case .scrcpy: return brew.map { [ToolStep(executable: $0, arguments: ["install", "scrcpy"])] }
        case .chdman: return brew.map { [ToolStep(executable: $0, arguments: ["install", "rom-tools"])] }
        case .nsz:
            var out: [ToolStep] = []
            let python: String
            if let p = workingPython() { python = p }
            else if let brew {
                out.append(ToolStep(executable: brew, arguments: ["install", "python@3.12"]))
                python = (brew as NSString).deletingLastPathComponent + "/python3.12"
            } else { return nil }
            let env = nszEnvironment.path
            out.append(ToolStep(executable: python, arguments: ["-m", "venv", "--clear", env]))
            out.append(ToolStep(executable: env + "/bin/python3",
                                arguments: ["-m", "pip", "install", "--disable-pip-version-check", "--no-input",
                                            "--only-binary=pycryptodome,zstandard", "nsz==\(nszVersion)"]))
            return out
        }
    }

    /// Un Python già sul Mac che sappia davvero creare ambienti (alcune installazioni hanno moduli rotti).
    /// `/usr/bin/python3` si prova solo con i Command Line Tools: senza, macOS aprirebbe la richiesta d'installazione.
    nonisolated private static func workingPython() -> String? {
        var list = ["/opt/homebrew/bin", "/usr/local/bin"].flatMap { d in
            ["python3.12", "python3.13", "python3.11", "python3.14"].map { "\(d)/\($0)" }
        }
        if FileManager.default.isExecutableFile(atPath: "/Library/Developer/CommandLineTools/usr/bin/python3") {
            list.append("/usr/bin/python3")
        }
        return list.first { path in
            guard FileManager.default.isExecutableFile(atPath: path) else { return false }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: path)
            p.arguments = ["-c", "import venv, ensurepip, pyexpat, ssl"]
            p.environment = environment
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return false }
            p.waitUntilExit()
            return p.terminationStatus == 0
        }
    }

    /// Solo le variabili che servono: niente di ciò che c'è nell'ambiente dell'app.
    nonisolated private static var environment: [String: String] {
        let e = ProcessInfo.processInfo.environment
        var out = ["PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                   "HOME": NSHomeDirectory(), "USER": NSUserName(), "LANG": "en_US.UTF-8",
                   "NONINTERACTIVE": "1", "HOMEBREW_NO_COLOR": "1", "HOMEBREW_NO_ENV_HINTS": "1",
                   "PYTHONUNBUFFERED": "1", "PIP_NO_COLOR": "1"]
        if let t = e["TMPDIR"] { out["TMPDIR"] = t }
        if let b = brew {
            // Homebrew vuole la propria cartella per prima
            let dir = (b as NSString).deletingLastPathComponent
            out["PATH"] = dir + ":" + (out["PATH"] ?? "")
        }
        return out
    }

    private func execute(_ s: ToolStep) async -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: s.executable)
        p.arguments = s.arguments
        p.environment = Self.environment
        p.standardInput = FileHandle.nullDevice      // niente domande: se servisse una password, il comando si ferma
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            let text = String(decoding: d, as: UTF8.self)
            Task { @MainActor in ToolInstaller.shared.append(text) }
        }
        process = p
        return await withCheckedContinuation { done in
            p.terminationHandler = { done.resume(returning: $0.terminationStatus == 0) }
            do { try p.run() } catch {
                p.terminationHandler = nil
                append(error.localizedDescription + "\n")
                done.resume(returning: false)
            }
        }
    }

    private func append(_ t: String) {
        log = String((log + t.replacingOccurrences(of: "\r", with: "\n")).suffix(20_000))
    }
}

extension Notification.Name {
    /// Apre la pagina Cartuccia (scheda Conversioni) sugli strumenti.
    static let cartucciaOpenTools = Notification.Name("cartucciaOpenTools")
}

/// Scheda «Strumenti»: quelli inclusi, quelli facoltativi col pulsante Installa, e l'installazione al loro posto.
struct ToolsCardContent: View {
    @ObservedObject var installer = ToolInstaller.shared
    @ObservedObject var center = ConversionCenter.shared

    var body: some View {
        Group { if let t = installer.tool { ToolInstallPanel(tool: t, installer: installer) } else { list } }
            #if DEBUG   // `--prova-strumento nsz [--esegui]`: apre il riquadro d'installazione
            .onAppear {
                let a = CommandLine.arguments
                guard let i = a.firstIndex(of: "--prova-strumento"), i + 1 < a.count, let t = OptionalTool(rawValue: a[i + 1]),
                      installer.tool == nil else { return }
                installer.prepare(t)
                if a.contains("--esegui") { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { installer.run() } }
            }
            #endif
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 10) {
            row(ok: true, name: "adb · 7zz", note: L("Inclusi in Cartuccia: collegamento al Thor e archivi"), action: nil)
            ForEach(OptionalTool.allCases) { t in
                row(ok: t.path != nil, name: t.rawValue, note: t.unlocks,
                    action: t.path == nil ? { installer.prepare(t) } : nil)
            }
            if center.toolPath("dolphin-tool") != nil {
                row(ok: true, name: "dolphin-tool", note: L("GameCube e Wii in RVZ"), action: nil)
            }
            Spacer(minLength: 0)
            Text("Sono facoltativi: se mancano, il resto di Cartuccia funziona lo stesso.")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
    }

    private func row(ok: Bool, name: String, note: String, action: (() -> Void)?) -> some View {
        HStack(alignment: .center) {
            Image(systemName: ok ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(ok ? ThorHome.green : .white.opacity(0.5))
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.callout.monospaced())
                Text(note).font(.caption).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let action {
                Button("Installa…", action: action).buttonStyle(CartucciaButtonStyle()).controlSize(.small)
                    .accessibilityLabel(L("Installa \(name)"))
            }
        }
    }
}

private struct ToolInstallPanel: View {
    let tool: OptionalTool
    @ObservedObject var installer: ToolInstaller

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.callout.weight(.semibold))
                Spacer()
                if installer.phase == .running || installer.phase == .checking { ProgressView().controlSize(.small) }
            }
            switch installer.phase {
            case .idle, .checking: EmptyView()
            case .needsHomebrew: homebrew
            case .confirm:
                Text("Cartuccia eseguirà esattamente questi comandi, senza password e senza toccare il Thor:")
                    .font(.caption).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
                box(installer.steps.map(\.display).joined(separator: "\n"))
            case .running, .done, .failed:
                ScrollView {
                    Text(installer.log).font(.caption2.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom)
                .scrollIndicators(.never)
                .frame(minHeight: 110, maxHeight: 170)
                .padding(8).background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
            }
            Spacer(minLength: 0)
            buttons
        }
    }

    private var title: String {
        switch installer.phase {
        case .idle, .checking: return L("Controllo cosa c'è sul Mac…")
        case .needsHomebrew: return L("Prima serve Homebrew")
        case .confirm: return L("Installare \(tool.rawValue)?")
        case .running: return L("Installo \(tool.rawValue)…")
        case .done: return L("\(tool.rawValue) è pronto")
        case .failed: return L("Installazione non riuscita")
        }
    }

    private var homebrew: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Homebrew è il programma gratuito con cui si installano questi strumenti. Cartuccia non lo installa al posto tuo:")
                .font(.caption).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            Text("1. Copia il comando ufficiale.\n2. Apri il Terminale, incollalo e segui le istruzioni.\n3. Torna qui e premi Ricontrolla.")
                .font(.caption).fixedSize(horizontal: false, vertical: true)
            box(ToolInstaller.homebrewCommand)
            HStack {
                Button("Copia") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ToolInstaller.homebrewCommand, forType: .string)
                }
                Button("Apri brew.sh") { NSWorkspace.shared.open(URL(string: "https://brew.sh")!) }
            }
            .buttonStyle(CartucciaButtonStyle()).controlSize(.small)
        }
    }

    private func box(_ t: String) -> some View {
        Text(t).font(.caption.monospaced()).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8).background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 8))
    }

    private var buttons: some View {
        HStack {
            Spacer()
            switch installer.phase {
            case .idle, .checking: Button("Annulla") { installer.close() }
            case .needsHomebrew:
                Button("Annulla") { installer.close() }
                Button("Ricontrolla") { installer.prepare(tool) }
            case .confirm:
                Button("Annulla") { installer.close() }
                Button("Installa") { installer.run() }
            case .running: Button("Interrompi") { installer.cancel() }
            case .done: Button("Fine") { installer.close() }
            case .failed:
                Button("Chiudi") { installer.close() }
                Button("Riprova") { installer.prepare(tool) }
            }
        }
        .buttonStyle(CartucciaButtonStyle()).controlSize(.small)
    }
}
