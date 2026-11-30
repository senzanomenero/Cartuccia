import Foundation

/// Avanzamento di un trasferimento: byte trasferiti, byte totali.
/// Restituisce `false` per annullare.
public typealias TransferProgress = @Sendable (_ done: Int64, _ total: Int64) -> Bool

/// Sessione del protocollo "sync" di adb su una singola connessione.
/// Più operazioni (LIST/STAT/SEND/RECV) possono essere fatte in sequenza sulla stessa sessione.
/// Bloccante: usarla da un thread in background.
public final class SyncSession {
    private let socket: ADBSocket
    private var open = true
    static let maxChunk = 64 * 1024

    public init(serial: String) throws {
        socket = try ADBServer.connect(timeout: 30)
        do {
            try socket.request("host:transport:\(serial)")
            try socket.request("sync:")
        } catch {
            socket.close()
            throw error
        }
    }

    deinit { close() }

    public func close() {
        guard open else { return }
        open = false
        // QUIT: chiusura ordinata della sessione.
        var d = Data("QUIT".utf8)
        d.appendLE32(0)
        try? socket.write(d)
        socket.close()
    }

    private func sendCommand(_ id: String, _ arg: String) throws {
        let a = Data(arg.utf8)
        var d = Data(id.utf8)
        d.appendLE32(UInt32(a.count))
        d.append(a)
        try socket.write(d)
    }

    private func readFail() throws -> Never {
        let len = Int(try socket.readLE32())
        let msg = len > 0 ? try socket.readString(len) : L("errore sconosciuto")
        throw ADBError.failed(msg)
    }

    // MARK: LIST v2

    /// Elenca una cartella (escluse `.` e `..`). Dimensioni a 64 bit.
    /// - Parameter strict: una voce non leggibile è un errore (per le verifiche), invece di essere saltata.
    public func list(_ dir: String, strict: Bool = false) throws -> [RemoteEntry] {
        try sendCommand("LIS2", dir)
        var out: [RemoteEntry] = []
        while true {
            let id = try socket.readString(4)
            if id == "FAIL" { try readFail() }
            guard id == "DNT2" || id == "DONE" else { throw ADBError.protocolError("LIS2: \(id)") }
            // error u32, dev u64, ino u64, mode u32, nlink u32, uid u32, gid u32,
            // size u64, atime i64, mtime i64, ctime i64, namelen u32  → 72 byte
            let h = try socket.read(72)
            let namelen = Int(h.le32(at: 68))
            if id == "DONE" { break }
            let name = namelen > 0 ? try socket.readString(namelen) : ""
            let err = h.le32(at: 0)
            if name == "." || name == ".." || name.isEmpty { continue }
            // un nome non può contenere «/»: un dispositivo ostile potrebbe farci scrivere fuori dalla cartella scelta
            if name.contains("/") { throw ADBError.protocolError("LIS2: \(name)") }
            if err != 0 {    // voce non leggibile (es. permessi)
                if strict { throw ADBError.remote(path: RemotePath.join(dir, name), errno: Int32(err)) }
                continue
            }
            out.append(RemoteEntry(
                name: name,
                path: RemotePath.join(dir, name),
                mode: h.le32(at: 20),
                size: Int64(bitPattern: h.le64(at: 36)),
                modified: Date(timeIntervalSince1970: TimeInterval(Int64(bitPattern: h.le64(at: 52))))
            ))
        }
        return out
    }

    // MARK: STAT v2

    /// `nil` se il percorso non esiste. Segue i link simbolici.
    public func stat(_ path: String) throws -> RemoteEntry? {
        try sendCommand("STA2", path)
        let id = try socket.readString(4)
        if id == "FAIL" { try readFail() }
        guard id == "STA2" else { throw ADBError.protocolError("STA2: \(id)") }
        // error u32, dev u64, ino u64, mode u32, nlink u32, uid u32, gid u32,
        // size u64, atime i64, mtime i64, ctime i64 → 68 byte
        let h = try socket.read(68)
        let err = h.le32(at: 0)
        if err == 2 { return nil } // ENOENT
        if err != 0 { throw ADBError.remote(path: path, errno: Int32(err)) }
        return RemoteEntry(
            name: RemotePath.name(path),
            path: path,
            mode: h.le32(at: 20),
            size: Int64(bitPattern: h.le64(at: 36)),
            modified: Date(timeIntervalSince1970: TimeInterval(Int64(bitPattern: h.le64(at: 52))))
        )
    }

    // MARK: SEND (Mac → dispositivo)

    /// Copia un file locale sul dispositivo. Le cartelle intermedie vengono create dal dispositivo.
    /// Scrive DIRETTAMENTE su `remote`: si usa solo su un nome temporaneo (`ADBClient.push(_:to:existing:)`).
    /// Se annullato, la sessione diventa inutilizzabile e il file parziale va rimosso dal chiamante.
    func push(_ local: URL, to remote: String, mode: UInt32 = 0o644,
                     progress: TransferProgress? = nil) throws {
        guard let fh = try? FileHandle(forReadingFrom: local) else {
            throw ADBError.localFile(L("impossibile leggere \(local.path)"))
        }
        defer { try? fh.close() }
        let attrs = try? FileManager.default.attributesOfItem(atPath: local.path)
        let total = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs?[.modificationDate] as? Date) ?? Date()

        try sendCommand("SEND", "\(remote),\(0o100000 | mode)")
        var done: Int64 = 0
        while true {
            let chunk: Data
            do { chunk = try fh.read(upToCount: Self.maxChunk) ?? Data() }
            catch { throw ADBError.localFile(error.localizedDescription) }
            if chunk.isEmpty { break }
            var d = Data(capacity: chunk.count + 8)
            d.append(contentsOf: Array("DATA".utf8))
            d.appendLE32(UInt32(chunk.count))
            d.append(chunk)
            try socket.write(d)
            done += Int64(chunk.count)
            if let progress, !progress(done, total) {
                socket.close()
                open = false
                throw ADBError.cancelled
            }
        }
        var d = Data("DONE".utf8)
        d.appendLE32(UInt32(truncatingIfNeeded: Int(mtime.timeIntervalSince1970)))
        try socket.write(d)

        // La risposta arriva quando il dispositivo ha finito di scrivere: tempo più lungo per file grandi.
        let id = try socket.readString(4)
        if id == "FAIL" { try readFail() }
        guard id == "OKAY" else { throw ADBError.protocolError("SEND: \(id)") }
        _ = try socket.readLE32()
    }

    // MARK: RECV (dispositivo → Mac)

    /// Scarica un file dal dispositivo. Scrive in un file temporaneo accanto alla destinazione
    /// e lo rinomina solo a trasferimento completato.
    public func pull(_ remote: String, to local: URL, progress: TransferProgress? = nil) throws {
        let total = (try stat(remote))?.size ?? 0
        let tmp = local.deletingLastPathComponent()
            .appendingPathComponent(".\(local.lastPathComponent).cartuccia-part")
        let fm = FileManager.default
        try? fm.removeItem(at: tmp)
        guard fm.createFile(atPath: tmp.path, contents: nil),
              let fh = try? FileHandle(forWritingTo: tmp) else {
            throw ADBError.localFile(L("impossibile scrivere \(local.path)"))
        }
        var ok = false
        defer {
            try? fh.close()
            if !ok { try? fm.removeItem(at: tmp) }
        }

        try sendCommand("RECV", remote)
        var done: Int64 = 0
        while true {
            let id = try socket.readString(4)
            if id == "FAIL" { try readFail() }
            if id == "DONE" { _ = try socket.readLE32(); break }
            guard id == "DATA" else { throw ADBError.protocolError("RECV: \(id)") }
            let len = Int(try socket.readLE32())
            let data = try socket.read(len)
            do { try fh.write(contentsOf: data) } catch { throw ADBError.localFile(error.localizedDescription) }
            done += Int64(len)
            if let progress, !progress(done, total) {
                socket.close()
                open = false
                throw ADBError.cancelled
            }
        }
        try? fh.close()
        if fm.fileExists(atPath: local.path) { try fm.removeItem(at: local) }
        try fm.moveItem(at: tmp, to: local)
        ok = true
    }
}
