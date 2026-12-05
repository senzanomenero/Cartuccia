import Foundation
import Compression

/// Lettura di un APK SENZA scaricarlo tutto: bastano la coda dell'archivio (indice zip), il manifest e il blocco
/// delle firme (v2/v3). Funziona sia su un file locale sia su un URL con richieste `Range`.
/// Serve a sapere, prima di proporre un aggiornamento, pacchetto, versionCode e firma dell'APK ufficiale.
public enum ApkInspect {

    /// Lettore di byte: un file, una Data in memoria o un URL remoto.
    public protocol Reader: Sendable {
        func size() async throws -> Int64
        func read(_ offset: Int64, _ count: Int) async throws -> Data
    }

    public struct Info: Sendable, Equatable, Codable {
        public var package: String
        public var versionCode: Int?
        public var versionName: String?
        /// Impronta del certificato come la stampa Android in `dumpsys package` («signatures:[c87e6b1f]»).
        public var signature: String?
        public init(package: String, versionCode: Int?, versionName: String?, signature: String?) {
            self.package = package; self.versionCode = versionCode; self.versionName = versionName; self.signature = signature
        }
    }

    public enum InspectError: Error { case notZip, noManifest, badManifest }

    public static func inspect(_ r: Reader) async throws -> Info {
        let total = try await r.size()
        let tailLen = Int(min(total, 70_000))
        let tail = try await r.read(total - Int64(tailLen), tailLen)
        guard let eocd = lastIndex(of: [0x50, 0x4B, 0x05, 0x06], in: tail), eocd + 22 <= tail.count else { throw InspectError.notZip }
        let cdSize = Int(u32(tail, eocd + 12)), cdOffset = Int64(u32(tail, eocd + 16))
        guard cdSize > 0, cdOffset + Int64(cdSize) <= total else { throw InspectError.notZip }
        let cd = try await r.read(cdOffset, cdSize)

        // manifest
        var p = 0
        var manifestData: Data?
        while p + 46 <= cd.count, u32(cd, p) == 0x0201_4B50 {
            let method = u16(cd, p + 10)
            let csize = Int(u32(cd, p + 20)), usize = Int(u32(cd, p + 24))
            let nl = Int(u16(cd, p + 28)), el = Int(u16(cd, p + 30)), cl = Int(u16(cd, p + 32))
            let lho = Int64(u32(cd, p + 42))
            let name = String(decoding: cd.subdata(in: (p + 46)..<min(cd.count, p + 46 + nl)), as: UTF8.self)
            if name == "AndroidManifest.xml" {
                let lh = try await r.read(lho, 30)
                guard lh.count == 30, u32(lh, 0) == 0x0403_4B50 else { throw InspectError.notZip }
                let start = lho + 30 + Int64(u16(lh, 26)) + Int64(u16(lh, 28))
                let body = try await r.read(start, csize)
                manifestData = method == 8 ? inflate(body, expected: usize) : body
                break
            }
            p += 46 + nl + el + cl
        }
        guard let md = manifestData else { throw InspectError.noManifest }
        guard let m = AXML.manifest(md) else { throw InspectError.badManifest }

        // firma (blocco «APK Sig Block 42» subito prima dell'indice)
        var sig: String?
        if cdOffset >= 24 {
            let foot = try await r.read(cdOffset - 24, 24)
            if foot.count == 24, foot.subdata(in: 8..<24) == Data("APK Sig Block 42".utf8) {
                let blockSize = Int64(u64(foot, 0))
                if blockSize > 24, blockSize < 4_000_000, cdOffset - blockSize - 8 >= 0 {
                    let block = try await r.read(cdOffset - blockSize - 8, Int(blockSize + 8))
                    sig = signingCertificates(block: block).first.map(signatureHash)
                }
            }
        }
        return Info(package: m.package, versionCode: m.versionCode, versionName: m.versionName, signature: sig)
    }

    /// Certificati del primo firmatario: prima lo schema v3 (rotazione), poi v2.
    public static func signingCertificates(block: Data) -> [Data] {
        var pairs: [UInt32: Data] = [:]
        var p = 8
        while p + 12 <= block.count - 24 {
            let len = Int(u64(block, p))
            guard len >= 4, p + 8 + len <= block.count else { break }
            let id = u32(block, p + 8)
            pairs[id] = block.subdata(in: (p + 12)..<(p + 8 + len))
            p += 8 + len
        }
        for id in [UInt32(0xF053_68C0), 0x7109_871A] {
            guard let v = pairs[id],
                  let signers = lp(v, 0), let signer = lp(signers.data, 0),
                  let signed = lp(signer.data, 0),
                  let digests = lp(signed.data, 0), let certs = lp(signed.data, digests.next) else { continue }
            var out: [Data] = []
            var o = 0
            while let c = lp(certs.data, o) { out.append(c.data); o = c.next }
            if !out.isEmpty { return out }
        }
        return []
    }

    /// `Signature.hashCode()` di Android = `Arrays.hashCode(byte[])` del certificato, in esadecimale senza zeri iniziali.
    public static func signatureHash(_ cert: Data) -> String {
        var h: Int32 = 1
        for b in cert { h = h &* 31 &+ Int32(Int8(bitPattern: b)) }
        return String(UInt32(bitPattern: h), radix: 16)
    }

    /// Impronte lette da `dumpsys package <p>`: attuale e passate (rotazione della chiave).
    public static func installedSignatures(_ dumpsys: String) -> [String] {
        guard let line = dumpsys.split(separator: "\n").first(where: { $0.contains("signatures=PackageSignatures") }) else { return [] }
        func list(after marker: String, in s: Substring) -> [String] {
            guard let a = s.range(of: marker), let b = s[a.upperBound...].firstIndex(of: "]") else { return [] }
            return s[a.upperBound..<b].split(separator: ",").compactMap { item in
                let w = item.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""
                return !w.isEmpty && w.count <= 8 && w.allSatisfy(\.isHexDigit) ? w.lowercased() : nil
            }
        }
        // «signatures:[…]» attuali, poi «past signatures:[…]»
        let current = list(after: ", signatures:[", in: line)
        let past = list(after: "past signatures:[", in: line)
        var out: [String] = []
        for s in current + past where !out.contains(s) { out.append(s) }
        return out
    }

    // MARK: lettori

    public struct DataReader: Reader {
        let data: Data
        public init(_ d: Data) { data = d }
        public func size() async throws -> Int64 { Int64(data.count) }
        public func read(_ o: Int64, _ n: Int) async throws -> Data {
            let a = Int(max(0, o)), b = min(data.count, a + n)
            return a < b ? data.subdata(in: a..<b) : Data()
        }
    }

    public struct FileReader: Reader {
        let url: URL
        public init(_ u: URL) { url = u }
        public func size() async throws -> Int64 {
            (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        }
        public func read(_ o: Int64, _ n: Int) async throws -> Data {
            let h = try FileHandle(forReadingFrom: url)
            defer { try? h.close() }
            try h.seek(toOffset: UInt64(max(0, o)))
            return try h.read(upToCount: n) ?? Data()
        }
    }

    /// URL remoto con richieste `Range` (GitHub, Forgejo e i siti ufficiali le accettano). Nessun download completo.
    public final class HTTPReader: Reader, @unchecked Sendable {
        let url: URL
        private var total: Int64?
        public init(_ u: URL) { url = u }
        public func size() async throws -> Int64 {
            if let total { return total }
            let (_, resp) = try await get(0, 1)
            guard let cr = resp.value(forHTTPHeaderField: "Content-Range"), let t = cr.split(separator: "/").last.flatMap({ Int64($0) })
            else { throw InspectError.notZip }
            total = t
            return t
        }
        public func read(_ o: Int64, _ n: Int) async throws -> Data {
            guard n > 0 else { return Data() }
            return try await get(o, n).0
        }
        private func get(_ o: Int64, _ n: Int) async throws -> (Data, HTTPURLResponse) {
            var req = URLRequest(url: url, timeoutInterval: 30)
            req.setValue("bytes=\(o)-\(o + Int64(n) - 1)", forHTTPHeaderField: "Range")
            req.setValue("Cartuccia", forHTTPHeaderField: "User-Agent")
            let (d, r) = try await URLSession.shared.data(for: req)
            guard let h = r as? HTTPURLResponse, h.statusCode == 206 else { throw InspectError.notZip }
            return (d, h)
        }
    }

    // MARK: piccoli aiuti

    static func u16(_ d: Data, _ o: Int) -> UInt16 {
        guard o + 2 <= d.count else { return 0 }
        return UInt16(d[d.startIndex + o]) | UInt16(d[d.startIndex + o + 1]) << 8
    }
    static func u32(_ d: Data, _ o: Int) -> UInt32 {
        guard o + 4 <= d.count else { return 0 }
        return (0..<4).reduce(UInt32(0)) { $0 | UInt32(d[d.startIndex + o + $1]) << (8 * UInt32($1)) }
    }
    static func u64(_ d: Data, _ o: Int) -> UInt64 {
        guard o + 8 <= d.count else { return 0 }
        return (0..<8).reduce(UInt64(0)) { $0 | UInt64(d[d.startIndex + o + $1]) << (8 * UInt64($1)) }
    }
    /// Campo con lunghezza a 32 bit davanti (formato del blocco delle firme).
    static func lp(_ d: Data, _ o: Int) -> (data: Data, next: Int)? {
        guard o + 4 <= d.count else { return nil }
        let n = Int(u32(d, o))
        guard n >= 0, o + 4 + n <= d.count else { return nil }
        return (d.subdata(in: (d.startIndex + o + 4)..<(d.startIndex + o + 4 + n)), o + 4 + n)
    }
    static func lastIndex(of pat: [UInt8], in d: Data) -> Int? {
        let b = [UInt8](d)
        guard b.count >= pat.count else { return nil }
        var i = b.count - pat.count
        while i >= 0 {
            if b[i] == pat[0], Array(b[i..<(i + pat.count)]) == pat { return i }
            i -= 1
        }
        return nil
    }
    /// DEFLATE grezzo (metodo 8 dello zip).
    static func inflate(_ d: Data, expected: Int) -> Data? {
        let cap = max(expected, 1) + 64
        var out = Data(count: cap)
        let n = out.withUnsafeMutableBytes { dst in
            d.withUnsafeBytes { src in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, cap,
                                          src.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard n > 0 else { return nil }
        return out.prefix(n)
    }
}
