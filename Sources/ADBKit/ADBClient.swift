import Foundation

/// Client per un singolo dispositivo (identificato dal seriale).
/// Tutti i metodi sono bloccanti: chiamarli da un contesto in background
/// (per esempio `Task.detached` o le varianti `async` in fondo al file).
public struct ADBClient: Sendable {
    public let serial: String

    public init(serial: String) { self.serial = serial }

    // MARK: shell

    public struct ShellResult: Sendable {
        public var stdout: String
        public var stderr: String
        public var exitCode: Int32
        public var output: String { stdout + stderr }
    }

    /// Esegue un comando con il protocollo shell v2 (stdout/stderr separati, codice di uscita).
    /// - Parameter timeout: silenzio massimo; senza, dipende dal comando (`defaultTimeout`).
    public func shell(_ command: String, timeout: TimeInterval? = nil) throws -> ShellResult {
        let s = try ADBServer.connect(timeout: timeout ?? Self.defaultTimeout(command))
        defer { s.close() }
        try s.request("host:transport:\(serial)")
        try s.request("shell,v2,raw:\(command)")
        // Chiude subito lo stdin remoto: nessun comando deve restare in attesa di input.
        var close = Data([4])
        close.appendLE32(0)
        try s.write(close)

        var out = Data(), err = Data()
        var code: Int32 = -1
        while true {
            let h: Data
            do { h = try s.read(5) } catch ADBError.connectionClosed { break }
            let id = h[h.startIndex]
            let len = Int(h.le32(at: 1))
            let payload = len > 0 ? try s.read(len) : Data()
            switch id {
            case 1: out.append(payload)
            case 2: err.append(payload)
            case 3:
                code = payload.isEmpty ? 0 : Int32(payload[payload.startIndex])
                return ShellResult(stdout: String(decoding: out, as: UTF8.self),
                                   stderr: String(decoding: err, as: UTF8.self), exitCode: code)
            default: break
            }
        }
        return ShellResult(stdout: String(decoding: out, as: UTF8.self),
                           stderr: String(decoding: err, as: UTF8.self), exitCode: code)
    }

    /// Cancellare e calcolare impronte su una microSD può richiedere minuti di silenzio: non è un errore. Gli altri comandi no.
    static func defaultTimeout(_ command: String) -> TimeInterval {
        let words = command.split { !($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "/" || $0 == ".") }
        let slow: Set<Substring> = ["rm", "rmdir", "sha1sum", "md5sum", "-delete", "du", "cp", "mv"]
        return words.contains(where: slow.contains) ? longTimeout : 60
    }

    /// Come `shell`, ma lancia un errore se il codice di uscita non è 0.
    @discardableResult
    public func run(_ command: String, timeout: TimeInterval? = nil) throws -> String {
        let r = try shell(command, timeout: timeout)
        guard r.exitCode == 0 else {
            throw ADBError.shellFailed(command: command, exitCode: r.exitCode, output: r.output)
        }
        return r.stdout
    }

    /// Il dispositivo risponde adesso? (per capire se una lettura fallita è dovuta a uno scollegamento)
    public func isAlive() async -> Bool {
        ((try? await background { try $0.run("echo ok") }) ?? "").contains("ok")
    }

    // MARK: file (sync)

    public func session() throws -> SyncSession { try SyncSession(serial: serial) }

    public func list(_ dir: String) throws -> [RemoteEntry] {
        let s = try session()
        defer { s.close() }
        return try s.list(dir)
    }

    public func stat(_ path: String) throws -> RemoteEntry? {
        let s = try session()
        defer { s.close() }
        return try s.stat(path)
    }

    public func exists(_ path: String) throws -> Bool { try stat(path) != nil }

    public func pull(_ remote: String, to local: URL, progress: TransferProgress? = nil) throws {
        let s = try session()
        defer { s.close() }
        try s.pull(remote, to: local, progress: progress)
    }

    // MARK: operazioni sui file

    public func makeDirectory(_ path: String) throws {
        try run("mkdir -p \(AndroidShell.quote(path))")
    }

    /// Elimina un file o una cartella (ricorsivamente). L'app deve chiedere conferma prima di chiamarlo.
    public func remove(_ path: String) throws {
        // Il percorso è quello esatto: togliere gli spazi finali eliminerebbe un ALTRO file.
        guard !Self.isProtected(path) else { throw ADBError.failed(L("Per sicurezza Cartuccia non elimina «\(path)».")) }
        try run(Self.removeCommand(path), timeout: Self.longTimeout)
    }

    static func removeCommand(_ path: String) -> String { "rm -rf -- \(AndroidShell.quote(path))" }

    /// Percorsi che Cartuccia non cancella MAI, da nessuno strumento (ripasso della sicurezza): radici di sistema
    /// e delle memorie (anche microSD `/storage/XXXX-XXXX`), le cartelle standard di Android e quelle dell'emulazione
    /// (ROMs, Cocoon, RetroArch, ES-DE). Confronto senza maiuscole (il FUSE del Thor non le distingue).
    public static func isProtected(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.contains("*"), !path.contains("\0") else { return true }   // solo percorsi assoluti
        let parts = path.lowercased().split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "." }      // «//», «/./» e «/.» sono lo stesso percorso
        if parts.isEmpty || parts.contains("..") { return true }
        let p = "/" + parts.joined(separator: "/")
        let roots = ["/sdcard", "/storage/emulated/0", "/storage/emulated/legacy", "/storage/self/primary", "/mnt/sdcard",
                     "/mnt/user/0/primary", "/data/media/0"]
        let system: Set<String> = ["/storage", "/storage/emulated", "/storage/self", "/data", "/data/data", "/data/local",
                                   "/data/local/tmp", "/data/media", "/data/app", "/data/user", "/system", "/vendor",
                                   "/product", "/mnt", "/mnt/user", "/mnt/user/0", "/proc", "/dev", "/sys"]
        if system.contains(p) || roots.contains(p) { return true }
        // radice di una microSD: /storage/XXXX-XXXX
        let comps = p.split(separator: "/")
        if comps.count == 2, comps[0] == "storage" { return true }
        let named = ["android", "android/data", "android/obb", "android/media", "dcim", "download", "documents", "music",
                     "pictures", "movies", "roms", "cocoon", "retroarch", "es-de"]
        for r in roots + (comps.count >= 2 && comps[0] == "storage" ? ["/" + comps[0] + "/" + comps[1]] : []) {
            for n in named where p == r + "/" + n { return true }
        }
        return false
    }

    /// Sposta o rinomina. Fallisce se la destinazione esiste già (nessuna sovrascrittura silenziosa).
    public func move(_ from: String, to: String) throws { try move(from, to: to, existing: .fail) }

    /// Copia sul dispositivo (anche cartelle). Fallisce se la destinazione esiste già.
    public func copy(_ from: String, to: String) throws { try copy(from, to: to, existing: .fail) }

    // MARK: memorie

    /// Memoria interna + eventuali microSD (`/storage/XXXX-XXXX`).
    public func volumes() throws -> [StorageVolume] {
        var out = [StorageVolume(kind: .internalStorage, path: "/sdcard", name: L("Memoria interna"))]
        let entries = (try? list("/storage")) ?? []
        for e in entries where e.isDirectory && e.name != "emulated" && e.name != "self" {
            out.append(StorageVolume(kind: .sdCard, path: e.path, name: "microSD"))
        }
        return out
    }

    /// Spazio totale/usato/libero (via `df -k`).
    public func storageInfo(_ path: String) throws -> StorageInfo {
        let o = try run("df -k \(AndroidShell.quote(path))")
        return try Self.parseDF(o, mountPoint: path)
    }

    static func parseDF(_ text: String, mountPoint: String) throws -> StorageInfo {
        // Filesystem 1K-blocks Used Available Use% Mounted on
        for line in text.split(whereSeparator: \.isNewline).dropFirst() {
            let f = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard f.count >= 4, let t = Int64(f[1]), let u = Int64(f[2]), let a = Int64(f[3]) else { continue }
            return StorageInfo(mountPoint: mountPoint, total: t * 1024, used: u * 1024, free: a * 1024)
        }
        throw ADBError.protocolError("df: \(text)")
    }

    // MARK: proprietà del dispositivo

    public func property(_ name: String) throws -> String {
        try run("getprop \(AndroidShell.quote(name))").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Varianti async (eseguono in background)

extension ADBClient {
    public func background<T: Sendable>(_ work: @escaping @Sendable (ADBClient) throws -> T) async throws -> T {
        let c = self
        return try await Task.detached(priority: .userInitiated) { try work(c) }.value
    }
}
