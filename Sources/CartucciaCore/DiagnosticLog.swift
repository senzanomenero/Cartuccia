import Foundation

/// Registro diagnostico per i beta tester: `~/Library/Logs/Cartuccia/cartuccia.log`, ruotato quando supera `maxBytes`
/// (cartuccia.1.log … cartuccia.<keep>.log). Mai dati personali: la cartella Inizio diventa «~», indirizzi IP e
/// seriali adb vengono mascherati prima di scrivere. Esportazione = un file unico con l'intestazione (versioni).
public final class DiagnosticLog: @unchecked Sendable {
    public enum Level: String, Sendable { case info = "INFO", warning = "WARN", error = "ERROR" }

    public static let shared = DiagnosticLog(
        folder: FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/Cartuccia", isDirectory: true))

    public let folder: URL
    public let maxBytes: Int
    public let keep: Int
    private let lock = NSLock()
    private let formatter: DateFormatter
    /// Testi da mascherare in più (es. il seriale del Thor collegato, le chiavi API), impostati dall'app: testo → etichetta.
    private var secrets: [String: String] = [:]

    public init(folder: URL, maxBytes: Int = 1_000_000, keep: Int = 3) {
        self.folder = folder; self.maxBytes = maxBytes; self.keep = max(1, keep)
        formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
    }

    public var current: URL { folder.appendingPathComponent("cartuccia.log") }
    func rotated(_ i: Int) -> URL { folder.appendingPathComponent("cartuccia.\(i).log") }

    /// `label` è ciò che compare al posto del testo: `<serial>`, `<api-key>`…
    public func addSecret(_ s: String, label: String = "serial") {
        guard s.count >= 4 else { return }
        lock.lock(); secrets[s] = label; lock.unlock()
    }

    /// Toglie dal testo ciò che identifica la persona o il dispositivo.
    public func redact(_ text: String) -> String {
        var t = text.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        t = t.replacingOccurrences(of: #"\b(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?\b"#, with: "<ip>", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, with: "<email>", options: .regularExpression)
        lock.lock(); let s = secrets; lock.unlock()
        // prima i testi più lunghi: un segreto che ne contiene un altro non resta a metà
        for (x, label) in s.sorted(by: { $0.key.count > $1.key.count }) { t = t.replacingOccurrences(of: x, with: "<\(label)>") }
        return t
    }

    public func log(_ level: Level = .info, _ category: String, _ message: String, date: Date = Date()) {
        let line = "\(formatter.string(from: date)) [\(level.rawValue)] \(category): \(redact(message))\n"
        lock.lock()
        defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: current.path)[.size] as? NSNumber)?.intValue, size + line.utf8.count > maxBytes {
            rotate()
        }
        if let h = try? FileHandle(forWritingTo: current) {
            h.seekToEndOfFile()
            h.write(Data(line.utf8))
            try? h.close()
        } else {
            try? Data(line.utf8).write(to: current)
        }
    }

    public func info(_ category: String, _ message: String) { log(.info, category, message) }
    public func warning(_ category: String, _ message: String) { log(.warning, category, message) }
    public func error(_ category: String, _ message: String) { log(.error, category, message) }

    /// cartuccia.log → .1, .1 → .2 … l'ultimo va via. (Chiamare con il lucchetto preso.)
    private func rotate() {
        let fm = FileManager.default
        try? fm.removeItem(at: rotated(keep))
        if keep > 1 {
            for i in stride(from: keep - 1, through: 1, by: -1) where fm.fileExists(atPath: rotated(i).path) {
                try? fm.moveItem(at: rotated(i), to: rotated(i + 1))
            }
        }
        try? fm.moveItem(at: current, to: rotated(1))
    }

    /// File del registro dal più vecchio al più recente.
    public func files() -> [URL] {
        let fm = FileManager.default
        return (stride(from: keep, through: 1, by: -1).map(rotated) + [current]).filter { fm.fileExists(atPath: $0.path) }
    }

    /// Un file unico da mandare: intestazione (versioni, sistema, architettura) + tutto il registro in ordine.
    public func export(to url: URL, header: [String: String]) throws {
        var out = "Cartuccia — diagnostic log\n"
        for k in header.keys.sorted() { out += "\(k): \(redact(header[k]!))\n" }   // prima del lucchetto: redact lo prende
        lock.lock()
        defer { lock.unlock() }
        out += String(repeating: "-", count: 60) + "\n"
        for f in files() {
            if let d = try? Data(contentsOf: f) { out += String(decoding: d, as: UTF8.self) }
        }
        try Data(out.utf8).write(to: url, options: .atomic)
    }
}
