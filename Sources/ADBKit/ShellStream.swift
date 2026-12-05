import Foundation

/// Comando shell che resta aperto e consegna l'uscita riga per riga (es. `getevent` per gli eventi di un sensore):
/// niente letture ripetute. `cancel()` chiude la connessione e adbd termina il comando sul dispositivo.
public final class ShellStream: @unchecked Sendable {
    private let lock = NSLock()
    private var socket: ADBSocket?
    private var cancelled = false
    private var finished: DispatchSemaphore?

    public init() {}

    /// Bloccante (da un thread in background): ritorna quando il comando finisce, con `cancel()` o se il Thor si
    /// scollega.
    /// `keepStdinOpen`: lo stdin remoto resta aperto (il comando può aspettare una riga con `finish`); se la connessione
    /// cade (Mac spento, Cartuccia chiusa di colpo, cavo staccato) adbd chiude lo stdin e manda SIGHUP al comando.
    public func run(serial: String, command: String, keepStdinOpen: Bool = false, onLine: (String) -> Void) {
        guard let s = try? ADBServer.connect(timeout: 0) else { return }
        lock.lock()
        if cancelled { lock.unlock(); s.close(); return }
        socket = s
        lock.unlock()
        defer { lock.lock(); socket = nil; finished?.signal(); lock.unlock(); s.close() }
        do {
            try s.request("host:transport:\(serial)")
            try s.request("shell,v2,raw:\(command)")
            // stdin remoto chiuso subito (come `ADBClient.shell`): il comando non aspetta input
            if !keepStdinOpen { try s.write(Self.packet(4, Data())) }
            var buf = Data()
            while true {
                let h = try s.read(5)
                let id = h[h.startIndex]
                let len = Int(h.le32(at: 1))
                let payload = len > 0 ? try s.read(len) : Data()
                if id == 3 { return }
                guard id == 1 else { continue }
                buf.append(payload)
                while let nl = buf.firstIndex(of: 10) {
                    onLine(String(decoding: buf[buf.startIndex..<nl], as: UTF8.self))
                    buf.removeSubrange(buf.startIndex...nl)
                }
            }
        } catch {}
    }

    /// Manda `text` sullo stdin del comando, chiude lo stdin e aspetta (al massimo `timeout`) che il comando finisca;
    /// poi chiude la connessione. Uscita ordinata di un comando avviato con `keepStdinOpen`.
    public func finish(_ text: String, timeout: TimeInterval = 2) {
        let done = DispatchSemaphore(value: 0)
        lock.lock()
        guard let s = socket else { lock.unlock(); cancel(); return }
        finished = done
        let sent = (try? s.write(Self.packet(0, Data(text.utf8)) + Self.packet(4, Data()))) != nil
        lock.unlock()
        if sent { _ = done.wait(timeout: .now() + timeout) }
        cancel()
    }

    static func packet(_ id: UInt8, _ payload: Data) -> Data {
        var d = Data([id])
        d.appendLE32(UInt32(payload.count))
        return d + payload
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        socket?.shutdownBoth()
        lock.unlock()
    }
}
