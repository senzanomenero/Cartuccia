import Foundation

/// Evento del tracker dei dispositivi.
public enum DeviceEvent: Sendable, Equatable {
    /// Elenco aggiornato dei dispositivi (anche vuoto).
    case devices([ADBDevice])
    /// Il server adb non è raggiungibile (con descrizione in italiano). Il tracker riprova da solo.
    case serverError(String)
}

/// Segue collegamento e scollegamento dei dispositivi in tempo reale
/// tramite `host:track-devices-l` (una connessione aperta che il server aggiorna a ogni cambiamento).
public final class DeviceTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var socket: ADBSocket?
    private var stopped = false

    public init() {}

    /// Flusso di eventi. Termina quando si chiama `stop()` o il consumatore smette di ascoltare.
    public func events() -> AsyncStream<DeviceEvent> {
        AsyncStream { continuation in
            let thread = Thread { [weak self] in self?.loop(continuation) }
            thread.name = "Cartuccia.DeviceTracker"
            thread.qualityOfService = .utility
            continuation.onTermination = { [weak self] _ in self?.stop() }
            thread.start()
        }
    }

    public func stop() {
        lock.lock()
        stopped = true
        let s = socket
        lock.unlock()
        s?.close()
    }

    private var isStopped: Bool {
        lock.lock(); defer { lock.unlock() }
        return stopped
    }

    private func loop(_ c: AsyncStream<DeviceEvent>.Continuation) {
        var last: [ADBDevice]? = nil
        var retryDelay: TimeInterval = 1
        while !isStopped {
            do {
                let s = try ADBServer.connect(timeout: 0)
                lock.lock(); socket = s; lock.unlock()
                try s.request("host:track-devices-l")
                retryDelay = 1
                while !isStopped {
                    let list = ADBDevice.parseList(try s.readHexString())
                    if list != last {
                        last = list
                        c.yield(.devices(list))
                    }
                }
            } catch {
                if isStopped { break }
                if last != [] { last = []; c.yield(.devices([])) }
                let msg: String
                if case ADBError.connectionClosed = error {
                    msg = L("Il server adb si è fermato: lo riavvio…")
                } else {
                    msg = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                }
                c.yield(.serverError(msg))
                last = nil    // al ritorno del server l'elenco va ripetuto anche se uguale, o l'errore resterebbe in vista
                Thread.sleep(forTimeInterval: retryDelay)
                retryDelay = min(retryDelay * 2, 10)
            }
        }
        c.finish()
    }
}
