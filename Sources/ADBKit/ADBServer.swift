import Foundation

/// Accesso al server adb locale: trova il binario, lo avvia se serve, comandi "host:".
public enum ADBServer {
    /// adb ufficiale incluso nell'app (Contents/Resources/bin, vedi Scripts/fetch_tools.sh).
    private static let bundled = Bundle.main.resourceURL?.appendingPathComponent("bin/adb").path

    /// Prima quello incluso nell'app, poi quelli del Mac (Homebrew, Android SDK).
    public static func locateBinary() -> String? {
        let home = NSHomeDirectory()
        let candidates = [bundled].compactMap { $0 } + [
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            home + "/Library/Android/sdk/platform-tools/adb",
            home + "/platform-tools/adb",
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static let startLock = NSLock()
    /// Il server deve cercare dispositivi in rete? (impostata dall'app: solo se il Debug wireless è stato usato)
    nonisolated(unsafe) public static var mdnsWanted: @Sendable () -> Bool = { false }

    nonisolated(unsafe) private static var mdnsTried = false

    /// Il server in funzione l'ha avviato Cartuccia in questa sessione? Uno avviato da altri (Android Studio, un Terminale,
    /// un'altra copia di Cartuccia) non si ferma MAI.
    nonisolated(unsafe) private(set) static var startedByUs = false
    /// Cartuccia si sta chiudendo: il server non si riavvia più.
    nonisolated(unsafe) private static var closing = false
    /// Nei test: mai avviare il server adb vero (né parlare con il Thor vero).
    nonisolated(unsafe) static var neverStart = false

    /// Accende la ricerca in rete: se il NOSTRO server è partito senza, lo riavvia (i collegamenti cadono e tornano da soli).
    /// Quello di altri si lascia com'è: il Wi‑Fi resta possibile scrivendo l'indirizzo.
    public static func enableMDNS() throws {
        startLock.lock()
        let first = !mdnsTried
        mdnsTried = true
        startLock.unlock()
        guard first else { return }      // un riavvio solo: se non basta non si insiste
        if let m = try? hostQuery("host:mdns:check"), !m.lowercased().contains("disabled"), !m.lowercased().contains("error") { return }
        guard startedByUs else { return }
        kill()
        try startServer()
    }

    /// Ferma il server e aspetta che non risponda più.
    private static func kill() {
        startLock.lock()
        defer { startLock.unlock() }
        if let s = try? ADBSocket(timeout: 2) { try? s.request("host:kill"); s.close() }
        for _ in 0..<30 {
            guard let s = try? ADBSocket(timeout: 1) else { break }
            s.close(); Thread.sleep(forTimeInterval: 0.1)
        }
        startedByUs = false
    }

    /// Alla chiusura di Cartuccia: si ferma il server solo se l'abbiamo avviato noi e nessun altro programma lo sta usando.
    public static func stopAtQuit() {
        closing = true
        guard startedByUs, let pids = clientPIDs(), mayStop(startedByUs: startedByUs, clients: pids, own: ProcessInfo.processInfo.processIdentifier) else { return }
        kill()
    }

    static func mayStop(startedByUs: Bool, clients: Set<Int32>, own: Int32) -> Bool { startedByUs && clients.subtracting([own]).isEmpty }

    /// Processi collegati al server adesso (il server stesso escluso). nil = non si sa: meglio lasciarlo acceso.
    private static func clientPIDs() -> Set<Int32>? {
        func lsof(_ state: String) -> Set<Int32>? {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            p.arguments = ["-nP", "-iTCP:\(ADBSocket.defaultPort)", "-sTCP:\(state)", "-Fp"]
            let out = Pipe()
            p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return nil }
            let d = out.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return parseLsof(String(decoding: d, as: UTF8.self))
        }
        guard let servers = lsof("LISTEN"), !servers.isEmpty, let all = lsof("ESTABLISHED") else { return nil }
        return all.subtracting(servers)
    }
    static func parseLsof(_ out: String) -> Set<Int32> {
        Set(out.split(separator: "\n").compactMap { $0.hasPrefix("p") ? Int32($0.dropFirst()) : nil })
    }

    /// Ambiente di OGNI adb avviato da Cartuccia (anche da scrcpy): se un server deve partire, parte sempre così.
    public static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        // Il modo predefinito di adb su Mac apre le interfacce di TUTTI i dispositivi USB, dischi compresi, e macOS chiede il
        // permesso per il volume rimovibile a nome di Cartuccia. Con libusb non succede (verificato nel registro dei permessi).
        env["ADB_LIBUSB"] = "1"
        // La ricerca in rete di adb farebbe comparire all'avvio la richiesta «Rete locale» di macOS: si accende solo quando serve.
        env["ADB_MDNS"] = mdnsWanted() ? "1" : "0"
        return env
    }

    /// Apre una connessione al server; se non risponde prova ad avviarlo con `adb start-server`.
    static func connect(timeout: TimeInterval = 15) throws -> ADBSocket {
        if let s = try? ADBSocket(timeout: timeout) { return s }
        try startServer()
        return try ADBSocket(timeout: timeout)
    }

    /// Avvia il server adb (bloccante, qualche secondo al primo avvio).
    public static func startServer() throws {
        startLock.lock()
        defer { startLock.unlock() }
        if (try? ADBSocket(timeout: 2)) != nil { return }
        if closing || neverStart { throw ADBError.serverUnavailable("") }
        guard let adb = locateBinary() else { throw ADBError.adbNotInstalled }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: adb)
        p.arguments = ["start-server"]
        p.environment = environment
        // adb scrive «daemon started» solo se il server l'ha avviato LUI (un altro programma può averlo fatto nel frattempo).
        // Su file, non su tubo: il server resterebbe attaccato al tubo e la lettura non finirebbe mai.
        let said = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-adb-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: said.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: said) }
        let out = try? FileHandle(forWritingTo: said)
        p.standardOutput = out ?? FileHandle.nullDevice
        p.standardError = out ?? FileHandle.nullDevice
        do { try p.run() } catch { throw ADBError.serverUnavailable(error.localizedDescription) }
        p.waitUntilExit()
        try? out?.close()
        guard p.terminationStatus == 0 else {
            throw ADBError.serverUnavailable(L("adb start-server ha restituito \(p.terminationStatus)"))
        }
        startedByUs = ((try? String(contentsOf: said, encoding: .utf8)) ?? "").contains("daemon started")
    }

    /// Esegue una richiesta host che restituisce una stringa (es. host:devices-l).
    static func hostQuery(_ request: String) throws -> String {
        let s = try connect()
        defer { s.close() }
        try s.request(request)
        return try s.readHexString()
    }

    public static func devices() throws -> [ADBDevice] {
        ADBDevice.parseList(try hostQuery("host:devices-l"))
    }

    public static func version() throws -> Int {
        Int(try hostQuery("host:version"), radix: 16) ?? 0
    }

    /// Funzionalità supportate dal dispositivo (es. ls_v2, stat_v2, shell_v2).
    public static func features(serial: String) throws -> Set<String> {
        Set(try hostQuery("host-serial:\(serial):features").split(separator: ",").map(String.init))
    }
}
