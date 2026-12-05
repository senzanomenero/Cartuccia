import Foundation
import CryptoKit

/// Aggiornamenti di Cartuccia dalle GitHub Releases del progetto. Solo lettura finché l'utente non conferma:
/// controllo della versione → download del .dmg → verifica SHA-256 (file `.sha256` della release, scritto da
/// Scripts/make_dmg.sh, o riga «SHA-256: …» nelle note) → solo allora l'app prepara la sostituzione.
/// Senza impronta verificabile l'aggiornamento NON si installa.
public enum AppUpdate {
    public static let repository = "senzanomenero/Cartuccia"
    public static var releasesAPI: URL { URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=10")! }
    public static var releasesPage: URL { URL(string: "https://github.com/\(repository)/releases")! }

    // MARK: versioni

    /// «0.1 beta», «v0.2», «0.2.1-beta.3», «1.0 rc1». Numeri confrontati uno per uno; una pre-release (beta/alpha/rc)
    /// viene prima della versione finale con gli stessi numeri.
    public struct Version: Comparable, Sendable, CustomStringConvertible {
        public let numbers: [Int]
        /// nil = versione finale. Altrimenti (rango: alpha 0, beta 1, rc 2; numero).
        public let pre: (rank: Int, n: Int)?
        public let raw: String

        public init?(_ s: String) {
            raw = s
            let l = s.lowercased().trimmingCharacters(in: .whitespaces)
            let body = l.hasPrefix("v") ? String(l.dropFirst()) : l
            guard let m = body.range(of: #"^\d+(\.\d+)*"#, options: .regularExpression) else { return nil }
            let digits = body[m]
            // forma compatta dei tag con lo zero davanti («v01-beta» = 0.1, «v012» = 0.1.2): mai «1»
            if !digits.contains("."), digits.count >= 2, digits.hasPrefix("0") {
                numbers = digits.compactMap { $0.wholeNumberValue }
            } else {
                numbers = digits.split(separator: ".").compactMap { Int($0) }
            }
            let rest = String(body[m.upperBound...])
            let kinds = [("alpha", 0), ("beta", 1), ("rc", 2), ("pre", 1)]
            if let k = kinds.first(where: { rest.contains($0.0) }) {
                let after = rest.components(separatedBy: k.0).last ?? ""
                let n = after.range(of: #"\d+"#, options: .regularExpression).flatMap { Int(after[$0]) } ?? 0
                pre = (k.1, n)
            } else {
                pre = nil
            }
        }

        public var description: String { raw }
        /// Scritta con i punti («0.1»), non nella forma compatta.
        public var dotted: Bool { numbers.count > 1 && raw.range(of: #"\d\.\d"#, options: .regularExpression) != nil }
        /// «0.1 beta», «0.2 rc 1»: per mostrarla.
        public var display: String {
            let n = numbers.map(String.init).joined(separator: ".")
            guard let p = pre else { return n }
            let kind = ["alpha", "beta", "rc"][min(p.rank, 2)]
            return p.n > 0 ? "\(n) \(kind) \(p.n)" : "\(n) \(kind)"
        }
        public var isPrerelease: Bool { pre != nil }

        public static func == (a: Version, b: Version) -> Bool { !(a < b) && !(b < a) }
        public static func < (a: Version, b: Version) -> Bool {
            let n = max(a.numbers.count, b.numbers.count)
            for i in 0..<n {
                let x = i < a.numbers.count ? a.numbers[i] : 0, y = i < b.numbers.count ? b.numbers[i] : 0
                if x != y { return x < y }
            }
            switch (a.pre, b.pre) {
            case (nil, nil): return false
            case (.some, nil): return true
            case (nil, .some): return false
            case let (.some(p), .some(q)): return p.rank != q.rank ? p.rank < q.rank : p.n < q.n
            }
        }
    }

    // MARK: release

    public struct Asset: Sendable, Equatable {
        public let name: String
        public let url: URL
        public let size: Int64
    }

    public struct Release: Sendable, Equatable, Identifiable {
        public var id: String { tag }
        public let tag: String
        public let name: String
        public let notes: String
        public let prerelease: Bool
        public let assets: [Asset]
        /// Versione della release: si preferisce la forma con i punti (tag, nome o nome del .dmg, es. «v0.1-beta»,
        /// «Cartuccia-0.1-beta.dmg») a quella compatta del tag («v01-beta»).
        public var version: Version? {
            let fromAssets = assets.map(\.name).filter { $0.lowercased().hasSuffix(".dmg") }.compactMap { n -> String? in
                guard let r = n.range(of: #"\d+(\.\d+)+[^/]*?(?=\.dmg$)"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
                return String(n[r])
            }
            let all = ([tag, name] + fromAssets).compactMap(Version.init)
            return all.first { $0.dotted } ?? all.first
        }
        public static func == (a: Release, b: Release) -> Bool { a.tag == b.tag && a.assets == b.assets }
    }

    public struct Candidate: Sendable, Equatable {
        public let release: Release
        public let dmg: Asset
        /// Impronta già nota (dalle note) o da scaricare (`checksumAsset`).
        public let sha256: String?
        public let checksumAsset: Asset?
        public var version: String { release.version?.display ?? release.tag }
    }

    public enum Check: Sendable, Equatable {
        case upToDate
        case available(Candidate)
        /// Versione più nuova, ma senza .dmg o senza impronta: solo la pagina delle release.
        case manualOnly(Release)
    }

    public static func parseReleases(_ data: Data) throws -> [Release] {
        guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return arr.compactMap { r in
            guard (r["draft"] as? Bool) != true, let tag = r["tag_name"] as? String else { return nil }
            let assets = (r["assets"] as? [[String: Any]] ?? []).compactMap { a -> Asset? in
                guard let n = a["name"] as? String, let s = a["browser_download_url"] as? String, let u = URL(string: s),
                      u.scheme == "https" else { return nil }
                return Asset(name: n, url: u, size: (a["size"] as? NSNumber)?.int64Value ?? 0)
            }
            return Release(tag: tag, name: r["name"] as? String ?? tag, notes: r["body"] as? String ?? "",
                           prerelease: r["prerelease"] as? Bool ?? false, assets: assets)
        }
    }

    /// «SHA-256: <64 esadecimali>» o «sha256 <hex>» nelle note della release, oppure il contenuto di un file `.sha256`
    /// («<hex>  Cartuccia-0.2.dmg»). Con il nome del file, la riga deve parlare di quel file.
    public static func sha256(in text: String, for file: String? = nil) -> String? {
        for line in text.components(separatedBy: .newlines) {
            guard let m = line.range(of: #"\b[0-9a-fA-F]{64}\b"#, options: .regularExpression) else { continue }
            let hasOtherName = line.range(of: #"[\w.-]+\.(dmg|zip)\b"#, options: .regularExpression).map { String(line[$0]) }
            if let file, let other = hasOtherName, other != file { continue }
            return line[m].lowercased()
        }
        return nil
    }

    /// Release più nuova di `current`. Le pre-release contano solo con `includePrereleases` (di base sì se anche la
    /// versione in uso è una beta).
    public static func check(current: String, releases: [Release], includePrereleases: Bool? = nil) -> Check {
        guard let cur = Version(current) else { return .upToDate }
        let pre = includePrereleases ?? cur.isPrerelease
        let newer = releases
            .filter { pre || !$0.prerelease }
            .compactMap { r in r.version.map { (r, $0) } }
            .filter { $0.1 > cur }
            .max { $0.1 < $1.1 }
        guard let (r, _) = newer else { return .upToDate }
        guard let dmg = r.assets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }) else { return .manualOnly(r) }
        let sumAsset = r.assets.first { $0.name == dmg.name + ".sha256" }
            ?? r.assets.first { $0.name.lowercased().hasSuffix(".sha256") }
        let inNotes = sha256(in: r.notes, for: dmg.name)
        guard sumAsset != nil || inNotes != nil else { return .manualOnly(r) }
        return .available(Candidate(release: r, dmg: dmg, sha256: inNotes, checksumAsset: sumAsset))
    }

    // MARK: verifica

    public enum UpdateError: Error, LocalizedError, Equatable {
        case noChecksum, checksumMismatch, incomplete
        public var errorDescription: String? {
            switch self {
            case .noChecksum: return L("La release non ha un'impronta SHA-256: per sicurezza non installo nulla.")
            case .checksumMismatch: return L("Il file scaricato non coincide con l'impronta della release: eliminato, niente installato.")
            case .incomplete: return L("Download incompleto: riprova più tardi.")
            }
        }
    }

    public static func sha256(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Scarica il .dmg (con `download`, iniettabile nei test), ricava l'impronta e la verifica. File sbagliato = eliminato.
    public static func downloadVerified(_ c: Candidate, to folder: URL,
                                        fetchText: @Sendable (URL) async throws -> String,
                                        download: @Sendable (URL, URL) async throws -> Void) async throws -> URL {
        var expected = c.sha256
        if expected == nil, let a = c.checksumAsset { expected = sha256(in: try await fetchText(a.url), for: c.dmg.name) }
        guard let want = expected else { throw UpdateError.noChecksum }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let dst = folder.appendingPathComponent(c.dmg.name.replacingOccurrences(of: "/", with: "-"))
        try? FileManager.default.removeItem(at: dst)
        try await download(c.dmg.url, dst)
        if c.dmg.size > 0, let s = (try? FileManager.default.attributesOfItem(atPath: dst.path)[.size] as? NSNumber)?.int64Value, s != c.dmg.size {
            try? FileManager.default.removeItem(at: dst)
            throw UpdateError.incomplete
        }
        guard try sha256(of: dst) == want else {
            try? FileManager.default.removeItem(at: dst)
            throw UpdateError.checksumMismatch
        }
        return dst
    }

    // MARK: sostituzione

    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Script che aspetta la chiusura di Cartuccia (pid), mette la versione vecchia nel Cestino (recuperabile), sposta la
    /// nuova al suo posto e la riapre. Se lo spostamento fallisce rimette la vecchia.
    public static func replaceScript(pid: Int32, current: String, staged: String, trashFolder: String) -> String {
        let q = shellQuote
        let backup = trashFolder + "/Cartuccia (versione precedente).app"
        return """
        #!/bin/bash
        # Scritto da Cartuccia per sostituire sé stessa con la versione verificata.
        set -u
        for i in $(seq 1 120); do kill -0 \(pid) 2>/dev/null || break; sleep 0.5; done
        kill -0 \(pid) 2>/dev/null && exit 1
        rm -rf \(q(backup))
        mv \(q(current)) \(q(backup)) || exit 1
        if mv \(q(staged)) \(q(current)); then
          xattr -dr com.apple.quarantine \(q(current)) 2>/dev/null
          open \(q(current))
        else
          mv \(q(backup)) \(q(current))
          open \(q(current))
          exit 1
        fi
        """
    }
}

/// Note della release (Markdown di GitHub) → blocchi semplici da mostrare in «Cosa c'è di nuovo»: titoli, punti
/// elenco e paragrafi. I tag HTML (immagini, spaziature) si tolgono; il grassetto/corsivo/codice resta in Markdown.
public enum ReleaseNotes {
    public enum Block: Equatable, Sendable {
        case heading(String)
        case bullet(String)
        case paragraph(String)
    }

    public static func blocks(_ text: String) -> [Block] {
        var clean = text.replacingOccurrences(of: "\r", with: "")
        clean = clean.replacingOccurrences(of: #"<[^>]*>"#, with: "", options: .regularExpression)
        for (e, r) in [("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'")] {
            clean = clean.replacingOccurrences(of: e, with: r)
        }
        var out: [Block] = [], para: [String] = []
        func flush() {
            if !para.isEmpty { out.append(.paragraph(para.joined(separator: " "))); para = [] }
        }
        for raw in clean.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.allSatisfy({ "-*_=".contains($0) }) { flush(); continue }
            if line.hasPrefix("#") {
                flush()
                let t = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { out.append(.heading(t)) }
            } else if let m = line.range(of: #"^([-*+•]|\d+[.)])\s+"#, options: .regularExpression) {
                flush()
                out.append(.bullet(String(line[m.upperBound...])))
            } else {
                para.append(line)
            }
        }
        flush()
        return out
    }
}
