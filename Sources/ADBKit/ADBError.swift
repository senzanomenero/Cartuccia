import Foundation

/// Errori del layer ADB, con messaggi in italiano pensati per l'utente finale.
public enum ADBError: Error, LocalizedError, Sendable, Equatable {
    case adbNotInstalled
    case serverUnavailable(String)
    case connectionClosed
    case timeout
    case protocolError(String)
    case deviceNotFound(String)
    case unauthorized
    case offline
    case failed(String)
    case remote(path: String, errno: Int32)
    case shellFailed(command: String, exitCode: Int32, output: String)
    case localFile(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .adbNotInstalled:
            return L("adb non è installato. Apri il Terminale e lancia: brew install android-platform-tools")
        case .serverUnavailable(let d):
            return L("Non riesco ad avviare il server adb (\(d)).")
        case .connectionClosed:
            return L("Il collegamento con il Thor si è interrotto. Controlla il cavo USB.")
        case .timeout:
            return L("Il Thor non risponde (tempo scaduto).")
        case .protocolError(let d):
            return L("Risposta inattesa da adb: \(d)")
        case .deviceNotFound:
            return L("Thor non collegato: collega il cavo USB e attiva il Debug USB.")
        case .unauthorized:
            return L("Sul Thor tocca «Consenti» al debug USB (spunta «Consenti sempre»).")
        case .offline:
            return L("Il Thor risulta offline: scollega e ricollega il cavo.")
        case .failed(let msg):
            return Self.translate(msg)
        case .remote(let path, let e):
            return "\(Self.errnoText(e)): \(path)"
        case .shellFailed(_, let code, let out):
            let o = out.trimmingCharacters(in: .whitespacesAndNewlines)
            return o.isEmpty ? L("Comando non riuscito (codice \(code)).") : Self.translate(o)
        case .localFile(let d):
            return L("Errore sul file del Mac: \(d)")
        case .cancelled:
            return L("Operazione annullata.")
        }
    }

    static func errnoText(_ e: Int32) -> String {
        switch e {
        case 2: return L("File o cartella inesistente")
        case 13: return L("Permesso negato")
        case 17: return L("Esiste già")
        case 20: return L("Non è una cartella")
        case 21: return L("È una cartella")
        case 28: return L("Spazio esaurito sul Thor")
        case 30: return L("Memoria in sola lettura")
        case 36: return L("Nome troppo lungo")
        default: return L("Errore \(e)")
        }
    }

    /// Traduce i messaggi più comuni del server adb.
    static func translate(_ msg: String) -> String {
        let m = msg.lowercased()
        if m.contains("unauthorized") { return ADBError.unauthorized.errorDescription! }
        if m.contains("not found") && m.contains("device") { return ADBError.deviceNotFound("").errorDescription! }
        if m.contains("offline") { return ADBError.offline.errorDescription! }
        if m.contains("no space left") { return L("Spazio esaurito sul Thor.") }
        if m.contains("permission denied") { return L("Permesso negato sul Thor: \(msg)") }
        if m.contains("no such file") { return L("File o cartella inesistente: \(msg)") }
        if m.contains("read-only") { return L("Memoria in sola lettura: \(msg)") }
        return msg
    }
}
