import Foundation
import ADBKit
import CartucciaCore

/// Conversioni eseguite SUL THOR: il convertitore (binario ARM64 statico) viene copiato in
/// /data/local/tmp/cartuccia e lavora direttamente su /sdcard, usando /sdcard/CartucciaTmp come
/// cartella temporanea. Così i file non passano dal disco del Mac.
enum ThorConverter {
    static let remoteDir = "/data/local/tmp/cartuccia"
    static let remoteTool = remoteDir + "/nszrs"
    static let tempRoot = "/sdcard/CartucciaTmp"

    /// Binario `nszrs` per il Thor (Scripts/build_thor_tools.sh), incluso nel pacchetto dell'app.
    static var localTool: URL? {
        var candidates: [URL] = []
        if let u = Bundle.main.url(forResource: "nszrs", withExtension: nil, subdirectory: "thor") { candidates.append(u) }
        #if DEBUG   // sviluppo: la cartella Resources del progetto. L'app distribuita usa SOLO quello nel suo pacchetto.
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        var dir = exe.deletingLastPathComponent()
        for _ in 0..<6 {
            candidates.append(dir.appendingPathComponent("Resources/thor/nszrs"))
            dir = dir.deletingLastPathComponent()
        }
        #endif
        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    static var isAvailable: Bool { localTool != nil }

    struct Failure: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Copia il convertitore sul Thor se manca o è cambiato.
    static func ensureTool(_ c: ADBClient) throws {
        guard let local = localTool else {
            throw Failure(message: L("Manca il convertitore per il Thor: lancia Scripts/build_thor_tools.sh."))
        }
        try install(c, local)
    }

    /// Impronta, non solo dimensione: un file diverso, anche lungo uguale, si sostituisce prima di eseguirlo.
    static func install(_ c: ADBClient, _ local: URL) throws {
        let want = try CleanupModel.sha1(local)
        if try c.stat(remoteTool) != nil, try c.sha1(remoteTool) == want {
            try c.run("chmod 755 \(remoteTool)")
            return
        }
        try c.run("mkdir -p \(remoteDir)")
        try c.push(local, to: remoteTool, existing: .replace, verifySHA1: want)
        try c.run("chmod 755 \(remoteTool)")
    }

    /// prod.keys sul Thor (lo stesso che usa l'emulatore).
    static func findKeys(_ c: ADBClient) throws -> String {
        let out = try c.run("find /sdcard/ROMs /sdcard/Android/data /sdcard/Download -maxdepth 4 -name prod.keys \(AndroidShell.skipNewlines) 2>/dev/null | head -1")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !out.isEmpty else { throw Failure(message: L("Non trovo prod.keys sul Thor (serve per decomprimere gli NSZ).")) }
        return out
    }

    /// Converte un .nsz in .nsp sul Thor. Il risultato (verificato SHA-256 da nszrs) finisce in `destDir`;
    /// la cartella temporanea viene sempre eliminata; l'originale solo se `deleteOriginal`.
    /// - Returns: percorso dell'.nsp prodotto.
    @discardableResult
    static func convertNSZ(_ c: ADBClient, input: String, inputSize: Int64, destDir: String, deleteOriginal: Bool,
                           progress: TransferProgress?) throws -> String {
        try ensureTool(c)
        let keys = try findKeys(c)
        let job = RemotePath.join(tempRoot, UUID().uuidString)
        let q = AndroidShell.quote
        try c.run("mkdir -p \(q(job))")
        // Cartella temporanea sempre eliminata; anche CartucciaTmp se resta vuota.
        defer { _ = try? c.shell("rm -rf \(q(job)); rmdir \(q(tempRoot)) 2>/dev/null", timeout: 30) }

        // Avvio staccato dalla connessione: se il cavo si stacca, il Thor finisce comunque il lavoro.
        let launch = "cd \(q(job)) && (\(remoteTool) -k \(q(keys)) -o \(q(job)) \(q(input)) > \(q(job))/log 2>&1; "
            + "echo $? > \(q(job))/exit) < /dev/null > /dev/null 2>&1 & echo $! > \(q(job))/pid"
        try c.run(launch)

        // Stima della dimensione finale (l'NSP è di solito 1,1-1,6 volte l'NSZ): serve solo per la barra.
        let estimate = max(Int64(Double(inputSize) * 1.3), 1)
        var lastReported: Int64 = 0
        while true {
            Thread.sleep(forTimeInterval: 1)
            let s = try c.shell("cat \(q(job))/exit 2>/dev/null; echo '|'; "
                                + "stat -c %s \(q(job))/*.part \(q(job))/*.nsp 2>/dev/null | head -1", timeout: 30).stdout
            let parts = s.split(separator: "|", omittingEmptySubsequences: false)
            let exitText = parts.first.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
            let written = Int64(parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : "") ?? 0
            if !exitText.isEmpty {
                guard exitText == "0" else {
                    let log = (try? c.run("tail -c 600 \(q(job))/log")) ?? ""
                    throw Failure(message: L("Conversione sul Thor non riuscita (codice \(exitText)): ")
                                  + log.split(whereSeparator: \.isNewline).suffix(2).joined(separator: " "))
                }
                break
            }
            let shown = min(written, estimate - 1)
            if shown > lastReported { lastReported = shown }
            if let progress, !progress(lastReported, estimate) {
                _ = try? c.shell("kill $(cat \(q(job))/pid) 2>/dev/null; pkill -f \(q(job)) 2>/dev/null", timeout: 10)
                throw ADBError.cancelled
            }
        }
        let target = try finish(c, job: job, input: input, destDir: destDir, deleteOriginal: deleteOriginal)
        _ = progress?(estimate, estimate)
        return target
    }

    /// Mette l'NSP al suo posto (mai sopra un altro file) e, solo se l'utente l'ha scelto, elimina l'NSZ: sempre dopo aver
    /// ricontrollato che l'NSP sia arrivato intero.
    static func finish(_ c: ADBClient, job: String, input: String, destDir: String, deleteOriginal: Bool) throws -> String {
        let produced = try c.list(job).filter { $0.fileExtension == "nsp" }
        guard let nsp = produced.first, nsp.size > 0 else {
            throw Failure(message: L("La conversione non ha prodotto l'NSP."))
        }
        let base = (nsp.name as NSString).deletingPathExtension
        var target = RemotePath.join(destDir, nsp.name), n = 1
        while try c.exists(target) {
            target = RemotePath.join(destDir, n == 1 ? L("\(base) (convertito).nsp") : L("\(base) (convertito \(n)).nsp"))
            n += 1
        }
        try c.run("mkdir -p \(AndroidShell.quote(destDir))")
        try c.move(nsp.path, to: target)
        guard try c.stat(target)?.size == nsp.size else { throw Failure(message: L("L'NSP non è arrivato intero: l'NSZ resta al suo posto.")) }
        if deleteOriginal, RemotePath.key(input) != RemotePath.key(target) { try c.run("rm -f -- \(AndroidShell.quote(input))") }
        return target
    }

    /// Rimuove eventuali cartelle temporanee rimaste da conversioni interrotte.
    static func cleanLeftovers(_ c: ADBClient) {
        _ = try? c.shell("rm -rf \(AndroidShell.quote(tempRoot))", timeout: 30)
    }
}
