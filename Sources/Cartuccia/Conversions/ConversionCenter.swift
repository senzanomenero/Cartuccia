import Foundation
import AppKit
import ADBKit
import CartucciaCore

/// Regole, preferenze, strumenti e chiavi per le conversioni.
@MainActor
final class ConversionCenter: ObservableObject {
    static let shared = ConversionCenter()

    @Published private(set) var config = ConversionStore.loadConfig()
    @Published var settings = ConversionStore.loadSettings() {
        didSet { if settings != oldValue && !testing { ConversionStore.save(settings) } }
    }
    /// Aumenta quando cambia qualcosa che influisce sulle scelte (per ricalcolare lo Smistamento).
    @Published private(set) var revision = 0

    /// Solo per l'autotest: usa regole e preferenze in memoria (non tocca i file dell'utente).
    func useForTesting(_ c: ConversionConfig, _ s: ConversionSettings) {
        testing = true
        config = c
        settings = s
        revision += 1
    }
    private var testing = false

    func reloadConfig() {
        config = ConversionStore.loadConfig()
        revision += 1
    }

    func setEnabled(_ rule: ConversionRule, folder: String, _ on: Bool) {
        settings.set(rule, folder: folder, enabled: on)
        revision += 1
    }

    // MARK: strumenti

    func toolPath(_ name: String) -> String? {
        guard let t = config.tool(name) else { return nil }
        // quelli inclusi nell'app vengono prima di tutto (7zz, vedi Scripts/fetch_tools.sh)
        if let included = BundledTools.resolve(t.executables, bundleBin: BundledTools.bundleBinDirectory, systemDirs: [],
                                               isExecutable: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return included
        }
        var dirs = [ToolInstaller.nszEnvironment.appendingPathComponent("bin").path] + t.extraPaths + ConversionConfig.searchPaths
        if let extra = settings.extraToolPath, !extra.isEmpty { dirs.insert(extra, at: 0) }
        // pip --user installa in ~/Library/Python/3.x/bin
        let py = NSHomeDirectory() + "/Library/Python"
        if let vs = try? FileManager.default.contentsOfDirectory(atPath: py) {
            dirs += vs.map { "\(py)/\($0)/bin" }
        }
        for d in dirs {
            for exe in t.executables {
                let p = (d as NSString).appendingPathComponent(exe)
                if FileManager.default.isExecutableFile(atPath: p) { return p }
            }
        }
        return nil
    }

    func toolsChanged() { revision += 1 }

    /// Strumento mancante per una regola (nil = disponibile).
    func missingTool(for rule: ConversionRule) -> ConversionTool? {
        toolPath(rule.tool) == nil ? config.tool(rule.tool) : nil
    }

    // MARK: chiavi Switch

    static var appKeysURL: URL { RulesStore.directory.appendingPathComponent("prod.keys") }

    /// prod.keys da usare: quella scelta, quella importata, oppure ~/.switch/prod.keys.
    var keysPath: String? {
        let candidates: [String] = [settings.keysPath, Self.appKeysURL.path, NSHomeDirectory() + "/.switch/prod.keys"]
            .compactMap { $0 }
        return candidates.first(where: { FileManager.default.fileExists(atPath: $0) })
    }

    func chooseKeys() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.prompt = L("Usa queste chiavi")
        p.message = L("Scegli il file prod.keys estratto dalla tua Switch")
        if p.runModal() == .OK, let u = p.url {
            settings.keysPath = u.path
            revision += 1
        }
    }

    /// Cerca prod.keys sul Thor (per esempio nella cartella switch, dove lo tiene l'emulatore) e lo copia
    /// nella cartella dati di Cartuccia con permessi riservati. Solo su richiesta dell'utente.
    func importKeysFromThor(_ client: ADBClient) async throws -> String {
        let raw: String = try await client.background { c in
            try c.run("find /sdcard/ROMs /sdcard/Android/data /sdcard/Download /sdcard/eden /sdcard/Eden -maxdepth 4 -name prod.keys \(AndroidShell.skipNewlines) 2>/dev/null | head -1")
        }
        let found = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !found.isEmpty else {
            throw ADBError.failed(L("Non ho trovato prod.keys sul Thor. Sceglilo dal Mac con «Scegli file…»."))
        }
        // Scaricato in una cartella temporanea privata, poi scritto al suo posto con permessi 0600 fin dalla creazione.
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-keys-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: work) }
        let pulled = work.appendingPathComponent("prod.keys")
        try await client.background { try $0.pull(found, to: pulled) }
        try PrivateFile.write(try Data(contentsOf: pulled), to: Self.appKeysURL)
        settings.keysPath = nil
        revision += 1
        return found
    }

    // MARK: cartella temporanea

    static var workRoot: URL {
        BackupFolders.cache.appendingPathComponent("conversioni", isDirectory: true)
    }

    static func freeSpace(at url: URL) -> Int64 {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? 0
    }
}

/// Avanzamento condiviso con il thread della conversione.
final class ConversionProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var _fraction: Double = 0
    private var _cancelled = false
    private var _process: Process?

    var fraction: Double { lock.lock(); defer { lock.unlock() }; return _fraction }
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return _cancelled }
    func set(_ f: Double) { lock.lock(); _fraction = max(_fraction, min(1, f)); lock.unlock() }
    func attach(_ p: Process?) { lock.lock(); _process = p; lock.unlock() }
    func cancel() {
        lock.lock(); _cancelled = true; let p = _process; lock.unlock()
        if p?.isRunning == true { p?.terminate() }
    }
}

/// Esegue una regola su un file. Bloccante: chiamarla in background.
enum ConversionExecutor {
    struct Failure: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// - Returns: i file prodotti (nella cartella `workdir`).
    static func run(rule: ConversionRule, tool: String, input: URL, workdir: URL, keys: String?,
                    progress: ConversionProgress) throws -> [URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: workdir, withIntermediateDirectories: true)
        let output = workdir.appendingPathComponent(ConversionPlanner.outputName(for: input.lastPathComponent, rule: rule))
        if rule.needsKeys && (keys ?? "").isEmpty {
            throw Failure(message: L("Serve il file prod.keys (Impostazioni → Conversioni)."))
        }
        let args = rule.expand(rule.arguments, input: input.path, output: output.path, outdir: workdir.path, keys: keys)
        try execute(tool, args, progress: progress)
        if progress.cancelled { throw ADBError.cancelled }

        // Risultati: il file atteso, oppure (estrazione / nomi decisi dallo strumento) i file nuovi in workdir.
        var results: [URL] = []
        if !rule.output.isEmpty, fm.fileExists(atPath: output.path) {
            results = [output]
        } else {
            let en = fm.enumerator(at: workdir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])
            while let u = en?.nextObject() as? URL {
                if (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                   rule.output.isEmpty || u.pathExtension.lowercased() == rule.output {
                    results.append(u)
                }
            }
            // Estrazione: sul Thor vanno solo i file del gioco (niente leggimi, immagini, .nfo…).
            if rule.output.isEmpty {
                let games = results.filter { !Detector.ignoredExtensions.contains($0.pathExtension.lowercased()) }
                if !games.isEmpty { results = games }
            }
        }
        guard !results.isEmpty, results.allSatisfy({ ((try? fm.attributesOfItem(atPath: $0.path)[.size] as? Int64) ?? 0) > 0 }) else {
            throw Failure(message: L("La conversione non ha prodotto il file atteso."))
        }
        if let v = rule.verify {
            progress.set(0.99)
            do { try execute(tool, rule.expand(v, input: input.path, output: output.path, outdir: workdir.path, keys: keys),
                             progress: ConversionProgress()) }
            catch { throw Failure(message: L("Verifica non riuscita: \((error as? LocalizedError)?.errorDescription ?? "\(error)")")) }
        }
        progress.set(1)
        return results
    }

    /// Avvia lo strumento, legge l'avanzamento ("45.3%") dall'output e attende la fine.
    static func execute(_ tool: String, _ args: [String], progress: ConversionProgress) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (ConversionConfig.searchPaths + [env["PATH"] ?? ""]).joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        let tail = TailBuffer()
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            guard !d.isEmpty else { return }
            let text = String(decoding: d, as: UTF8.self)
            tail.append(text)
            if let f = lastPercent(in: text) { progress.set(f / 100) }
        }
        do { try p.run() } catch { throw Failure(message: L("Impossibile avviare \(tool): \(error.localizedDescription)")) }
        progress.attach(p)
        p.waitUntilExit()
        pipe.fileHandleForReading.readabilityHandler = nil
        progress.attach(nil)
        if progress.cancelled { throw ADBError.cancelled }
        guard p.terminationStatus == 0 else {
            let last = tail.text.split(whereSeparator: { $0 == "\n" || $0 == "\r" }).suffix(3).joined(separator: " ")
            throw Failure(message: L("\((tool as NSString).lastPathComponent) è terminato con errore \(p.terminationStatus): \(last)"))
        }
    }

    static func lastPercent(in text: String) -> Double? {
        var result: Double?
        let scalars = Array(text)
        var i = 0
        while i < scalars.count {
            if scalars[i] == "%" {
                var j = i - 1
                while j >= 0, scalars[j].isNumber || scalars[j] == "." || scalars[j] == "," { j -= 1 }
                let num = String(scalars[(j + 1)..<i]).replacingOccurrences(of: ",", with: ".")
                if let v = Double(num), v <= 100 { result = v }
            }
            i += 1
        }
        return result
    }
}

/// Ultime righe dell'output di uno strumento (per i messaggi d'errore).
final class TailBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var s = ""
    func append(_ t: String) { lock.lock(); s = String((s + t).suffix(2000)); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return s }
}
