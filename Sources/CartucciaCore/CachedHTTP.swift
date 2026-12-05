import Foundation

/// Richieste GET con cache su disco per le fonti degli emulatori:
/// - risposta tenuta 6 ore (nessuna rete in quel tempo);
/// - dopo, richiesta condizionale `If-None-Match` con l'ETag: una risposta 304 non consuma il limite di GitHub;
/// - dopo un 403/429 con `X-RateLimit-Reset` (o `Retry-After`) nessuna richiesta a quell'host fino all'ora indicata:
///   si usa la copia vecchia, se c'è.
public final class CachedHTTP: @unchecked Sendable {

    public struct Response: Sendable {
        public let status: Int
        public let headers: [String: String]
        public let body: Data
        public init(status: Int, headers: [String: String], body: Data) {
            self.status = status
            self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { a, _ in a })
            self.body = body
        }
    }
    public typealias Transport = @Sendable (URLRequest) async throws -> Response

    public enum Failure: Error, Equatable { case rateLimited(until: Date), status(Int) }

    struct Stored: Codable { var etag: String?; var fetched: Date; var body: Data }

    public let maxAge: TimeInterval
    let dir: URL
    let transport: Transport
    let now: @Sendable () -> Date
    private let lock = NSLock()
    private var blocked: [String: Date] = [:]

    public init(directory: URL, maxAge: TimeInterval = 6 * 3600,
                now: @escaping @Sendable () -> Date = { Date() },
                transport: Transport? = nil) {
        dir = directory
        self.maxAge = maxAge
        self.now = now
        self.transport = transport ?? { req in
            let (d, r) = try await URLSession.shared.data(for: req)
            let h = r as? HTTPURLResponse
            var headers: [String: String] = [:]
            for (k, v) in h?.allHeaderFields ?? [:] { headers["\(k)"] = "\(v)" }
            return Response(status: h?.statusCode ?? 0, headers: headers, body: d)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: dir.appendingPathComponent("limiti.json")),
           let b = try? JSONDecoder().decode([String: Date].self, from: d) { blocked = b }
    }

    func file(_ url: URL) -> URL {
        let safe = url.absoluteString.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "_" }.joined()
        return dir.appendingPathComponent(String(safe.suffix(180)) + ".json")
    }
    func stored(_ url: URL) -> Stored? {
        (try? Data(contentsOf: file(url))).flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
    }
    func save(_ url: URL, _ s: Stored) {
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: file(url), options: .atomic) }
    }

    /// Host bloccato dal limite fino a…
    public func blockedUntil(_ host: String) -> Date? {
        lock.lock(); defer { lock.unlock() }
        guard let d = blocked[host], d > now() else { return nil }
        return d
    }
    func block(_ host: String, until: Date) {
        lock.lock()
        blocked[host] = until
        let snapshot = blocked
        lock.unlock()
        if let d = try? JSONEncoder().encode(snapshot) { try? d.write(to: dir.appendingPathComponent("limiti.json"), options: .atomic) }
    }

    /// `force`: ignora i 6 h di validità (resta la richiesta condizionale e il rispetto del limite).
    public func get(_ url: URL, force: Bool = false) async throws -> Data {
        let host = url.host ?? ""
        let old = stored(url)
        if !force, let old, now().timeIntervalSince(old.fetched) < maxAge { return old.body }
        if let until = blockedUntil(host) {
            if let old { return old.body }
            throw Failure.rateLimited(until: until)
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Cartuccia", forHTTPHeaderField: "User-Agent")
        if url.host == "api.github.com" { req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept") }
        if let etag = old?.etag { req.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let r = try await transport(req)
        switch r.status {
        case 200:
            save(url, Stored(etag: r.headers["etag"], fetched: now(), body: r.body))
            return r.body
        case 304:
            guard var o = old else { throw Failure.status(304) }
            o.fetched = now()
            if let e = r.headers["etag"] { o.etag = e }
            save(url, o)
            return o.body
        case 403, 429:
            let until = Self.resetDate(r.headers, now: now())
            if r.status == 429 || r.headers["x-ratelimit-remaining"] == "0" || r.headers["retry-after"] != nil {
                block(host, until: until)
                if let old { return old.body }
                throw Failure.rateLimited(until: until)
            }
            if let old { return old.body }
            throw Failure.status(r.status)
        default:
            if let old { return old.body }
            throw Failure.status(r.status)
        }
    }

    /// Ora di sblocco: `X-RateLimit-Reset` (secondi epoch) o `Retry-After` (secondi); altrimenti tra un'ora.
    public static func resetDate(_ headers: [String: String], now: Date) -> Date {
        if let r = headers["x-ratelimit-reset"].flatMap(TimeInterval.init) { return Date(timeIntervalSince1970: r) }
        if let s = headers["retry-after"].flatMap(TimeInterval.init) { return now.addingTimeInterval(s) }
        return now.addingTimeInterval(3600)
    }
}
