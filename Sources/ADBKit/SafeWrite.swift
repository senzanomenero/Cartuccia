import Foundation

/// Scritture sul Thor che non possono rovinare ciò che c'è già: si scrive SEMPRE su un nome temporaneo accanto alla
/// destinazione, si verifica, e solo alla fine un `mv` lo mette al suo posto. Se qualcosa va storto si toglie il temporaneo
/// e basta: il file finale resta com'era.
public enum OnExisting: Sendable, Equatable {
    /// L'utente ha scelto di sostituire: il file che c'è viene scambiato in un colpo solo.
    case replace
    /// Non si tocca: errore «Esiste già» (errno 17).
    case fail
}

/// Nomi di file come li vede la memoria del Thor, che non distingue le maiuscole (né la forma Unicode degli accenti).
public enum NameKey {
    public static func fold(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping.folding(options: .caseInsensitive, locale: nil)
    }
}

extension RemotePath {
    /// Chiave di confronto di un percorso del Thor: stessi nomi senza maiuscole, stessa memoria anche se scritta in un altro modo.
    public static func key(_ path: String) -> String {
        var p = "/" + path.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
        for alias in ["/storage/emulated/0", "/storage/self/primary", "/mnt/sdcard"] where p == alias || p.hasPrefix(alias + "/") {
            p = "/sdcard" + p.dropFirst(alias.count)
            break
        }
        return NameKey.fold(p)
    }
}

extension ADBClient {
    public static let temporarySuffix = ".cartuccia-tmp"

    /// Un temporaneo di Cartuccia: punto, 8 cifre esadecimali e il suffisso. Nient'altro: mai un file dell'utente.
    public static func isTemporary(_ path: String) -> Bool {
        let n = RemotePath.name(path)
        guard n.hasPrefix("."), n.hasSuffix(temporarySuffix) else { return false }
        let id = n.dropFirst().dropLast(temporarySuffix.count)
        return id.utf8.count == 8 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    /// Nome breve e unico: un nome lungo quasi 255 byte non deve diventare troppo lungo.
    public static func temporaryPath(for remote: String) -> String {
        RemotePath.join(RemotePath.parent(remote), "." + UUID().uuidString.prefix(8).lowercased() + temporarySuffix)
    }

    /// - Parameter verifySHA1: confronta anche l'impronta, PRIMA di mettere il file al suo posto.
    /// Copia un file dal Mac al Thor. In caso di annullamento, errore o file del Mac illeggibile si toglie SOLO il temporaneo.
    public func push(_ local: URL, to remote: String, existing: OnExisting, verifySHA1: String? = nil, progress: TransferProgress? = nil) throws {
        let size = try Self.localSize(local)        // illeggibile: errore prima di toccare il Thor
        if existing == .fail, try stat(remote) != nil { throw ADBError.remote(path: remote, errno: 17) }
        let tmp = Self.temporaryPath(for: remote)
        do {
            let s = try session()
            defer { s.close() }
            try s.push(local, to: tmp, progress: progress)
            guard try stat(tmp)?.size == size, try Self.localSize(local) == size else {
                throw ADBError.failed(L("«\(RemotePath.name(remote))» è arrivato incompleto: niente è stato sostituito."))
            }
            if let verifySHA1, try sha1(tmp) != verifySHA1.lowercased() {
                throw ADBError.failed(L("Il file arrivato sul Thor non coincide: niente è stato sostituito."))
            }
            try place(tmp, at: remote, existing: existing)
        } catch {
            discard(tmp)
            throw error
        }
    }

    /// Copia sul Thor (file o cartella) passando da un temporaneo verificato. Le cartelle non sostituiscono mai nulla.
    public func copy(_ from: String, to: String, existing: OnExisting) throws {
        if existing == .fail, try stat(to) != nil { throw ADBError.remote(path: to, errno: 17) }
        try refuseSame(from, to)
        let tmp = Self.temporaryPath(for: to)
        do {
            try run("cp -R \(AndroidShell.quote(from)) \(AndroidShell.quote(tmp))", timeout: Self.longTimeout)
            let want = try treeSignature(from), got = try treeSignature(tmp)
            guard want == got else {
                throw ADBError.failed(L("«\(RemotePath.name(from))» è arrivato incompleto: niente è stato sostituito."))
            }
            try place(tmp, at: to, existing: existing)
        } catch {
            discard(tmp)
            throw error
        }
    }

    /// Sposta o rinomina sul Thor. Con `.replace` (solo file) il vecchio file sparisce soltanto quando il nuovo è al suo posto.
    public func move(_ from: String, to: String, existing: OnExisting) throws {
        let f = AndroidShell.quote(from), t = AndroidShell.quote(to), dir = AndroidShell.quote(RemotePath.parent(to))
        let otherVolume = "if [ -f \(f) ] && [ \"$(stat -c %d \(f))\" != \"$(stat -c %d \(dir))\" ]; then exit 5; fi; "
        let r: ShellResult
        if existing == .fail {
            if try stat(to) != nil { throw ADBError.remote(path: to, errno: 17) }
            r = try shell("if [ -e \(t) ] || [ -L \(t) ]; then exit 17; fi; " + otherVolume + "mv -n \(f) \(t) && [ ! -e \(f) ]",
                          timeout: Self.longTimeout)
        } else {
            try refuseSame(from, to)
            // stessa memoria: un solo `rename`, che sostituisce in un colpo
            r = try shell("if [ ! -f \(f) ]; then exit 2; fi; if [ -d \(t) ]; then exit 21; fi; " + otherVolume
                          + "mv -f \(f) \(t) && [ ! -e \(f) ] && [ -f \(t) ]", timeout: Self.longTimeout)
        }
        guard r.exitCode == 5 else { try placeResult(r, to); return }
        // memorie diverse: copia su un temporaneo, verifica, scambio; solo alla fine si toglie l'originale
        try copy(from, to: to, existing: existing)
        let a = try sha1(from), b = try sha1(to)
        guard a == b else { throw ADBError.failed(L("«\(RemotePath.name(from))»: la copia non coincide, l'originale resta al suo posto.")) }
        try run("rm -f -- \(f)", timeout: Self.longTimeout)
    }

    // MARK: pezzi

    /// Operazioni che su una microSD possono stare zitte a lungo (cancellare, copiare, calcolare un'impronta). Se il cavo si
    /// stacca il collegamento si chiude subito lo stesso.
    public static let longTimeout: TimeInterval = 3600

    /// SHA‑1 di un file del Thor (minuscolo). Nel comando il percorso arriva dallo standard input.
    public func sha1(_ p: String) throws -> String {
        let out = try run("sha1sum < \(AndroidShell.quote(p))", timeout: Self.longTimeout)
        let h = (out.split(separator: " ").first.map(String.init) ?? "").lowercased()
        guard h.count == 40 else { throw ADBError.failed(L("Impronta non leggibile: \(RemotePath.name(p))")) }
        return h
    }

    static func localSize(_ u: URL) throws -> Int64 {
        guard FileManager.default.isReadableFile(atPath: u.path),
              let n = (try? FileManager.default.attributesOfItem(atPath: u.resolvingSymlinksInPath().path))?[.size] as? NSNumber else {
            throw ADBError.localFile(L("impossibile leggere \(u.path)"))
        }
        return n.int64Value
    }

    /// Mette il temporaneo al suo posto. Si ricontrolla SUL THOR nell'istante prima di scrivere.
    private func place(_ tmp: String, at remote: String, existing: OnExisting) throws {
        let q = AndroidShell.quote(tmp), t = AndroidShell.quote(remote)
        let cmd = existing == .replace
            ? "if [ -d \(t) ]; then exit 21; fi; mv -f \(q) \(t) && [ ! -e \(q) ] && [ -f \(t) ]"
            : "if [ -e \(t) ] || [ -L \(t) ]; then exit 17; fi; mv -n \(q) \(t) && [ ! -e \(q) ]"
        try placeResult(shell(cmd, timeout: Self.longTimeout), remote)
    }

    private func placeResult(_ r: ShellResult, _ path: String) throws {
        switch r.exitCode {
        case 0: return
        case 17, 21, 2: throw ADBError.remote(path: path, errno: r.exitCode)
        default:
            throw ADBError.failed(r.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? L("«\(RemotePath.name(path))» non è stato scritto: ciò che c'era è rimasto com'era.") : r.output)
        }
    }

    /// Lo stesso file scritto in due modi (maiuscole, /storage/emulated/0…): mai copiarlo o spostarlo su sé stesso.
    private func refuseSame(_ a: String, _ b: String) throws {
        let same = try RemotePath.key(a) == RemotePath.key(b)
            || (shell("[ \(AndroidShell.quote(a)) -ef \(AndroidShell.quote(b)) ] && echo si; true").stdout.contains("si"))
        if same { throw ADBError.failed(L("«\(RemotePath.name(a))» è già lì: niente da spostare.")) }
    }

    /// Dimensioni di tutti i file (una per riga): la copia deve averne altrettante e uguali.
    private func treeSignature(_ p: String) throws -> [String] {
        let r = try shell("find \(AndroidShell.quote(p)) -type f -exec stat -c %s {} +", timeout: Self.longTimeout)
        guard r.exitCode == 0, r.stderr.isEmpty else { throw ADBError.failed(r.output) }
        return r.stdout.split(separator: "\n").map(String.init).sorted()
    }

    private func discard(_ tmp: String) {
        guard tmp.hasSuffix(Self.temporarySuffix) else { return }
        _ = try? shell("rm -rf -- \(AndroidShell.quote(tmp))", timeout: 60)
    }
}
