import Foundation
import Darwin
@testable import ADBKit
@testable import CartucciaCore

/// Un «Thor» finto: un server adb vero (protocollo host, shell v2 e sync) su una porta locale, che lavora in una cartella
/// temporanea del Mac. Il codice dell'app gira senza modifiche. Come la memoria del Thor, il disco non distingue le maiuscole.
/// Percorsi: `/sdcard` e `/storage` diventano `<lab>/sdcard` e `<lab>/storage` (nei comandi e nelle risposte).
final class FakeThor: @unchecked Sendable {
    let lab: URL
    let mac: URL
    let serial = "thorfinto"
    private let listener: Int32
    private let lock = NSLock()
    private var _log: [String] = []
    private var _dropAfter: Int?
    private var _unreadable = Set<String>()
    private var _freeKB: Int?
    private var _closing: String?

    /// Comandi shell e percorsi SEND ricevuti.
    var log: [String] { lock.withLock { _log } }
    /// Stacca il «cavo» durante l'invio dopo tanti byte.
    var dropAfter: Int? { get { lock.withLock { _dropAfter } } set { lock.withLock { _dropAfter = newValue } } }
    /// Cartelle (percorsi Android) di cui non si riesce a leggere l'elenco.
    var unreadable: Set<String> { get { lock.withLock { _unreadable } } set { lock.withLock { _unreadable = newValue } } }
    /// Spazio libero dichiarato da `df`.
    var freeKB: Int? { get { lock.withLock { _freeKB } } set { lock.withLock { _freeKB = newValue } } }
    /// I comandi shell che contengono questo testo falliscono (collegamento chiuso).
    var failing: String? { get { lock.withLock { _closing } } set { lock.withLock { _closing = newValue } } }
    /// Eseguito una volta appena prima di un comando che contiene `trigger` (per far comparire un file all'ultimo momento).
    var before: (trigger: String, action: @Sendable () -> Void)?

    init() throws {
        let base = realpath(NSTemporaryDirectory(), nil).map { p in defer { free(p) }; return String(cString: p) }!
        lab = URL(fileURLWithPath: base).appendingPathComponent("ctst-\(UUID().uuidString.prefix(8))")
        mac = lab.appendingPathComponent("mac")
        let fm = FileManager.default
        for d in ["sdcard/ROMs", "storage/emulated", "storage/self", "bin", "support", "mac"] {
            try fm.createDirectory(at: lab.appendingPathComponent(d), withIntermediateDirectories: true)
        }
        AppFolders.testBase = lab.appendingPathComponent("support")
        // toybox ha `stat -c` e `sha1sum`; il Mac no
        let tools = ["stat": "#!/bin/sh\nshift; f=$(printf %s \"$1\" | sed 's/%s/%z/g;s/%n/%N/g;s/%Y/%m/g;s/%F/%HT/g'); shift; exec /usr/bin/stat -f \"$f\" \"$@\"\n",
                     "sha1sum": "#!/bin/sh\n/usr/bin/shasum -a 1 | sed 's/ .*/  -/'\n"]
        for (n, t) in tools {
            let u = lab.appendingPathComponent("bin/" + n)
            try t.write(to: u, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path)
        }
        listener = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size); addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        listen(listener, 64)
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(listener, $0, &len) } }
        ADBSocket.defaultPort = UInt16(bigEndian: addr.sin_port)
        ADBServer.neverStart = true
        let fd = listener
        Thread.detachNewThread { [weak self] in
            while true {
                let c = accept(fd, nil, nil)
                if c < 0 { return }
                var on: Int32 = 1
                setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                Thread.detachNewThread { self?.serve(c); Darwin.close(c) }
            }
        }
    }

    func close() {
        Darwin.close(listener)
        AppFolders.testBase = nil
        try? FileManager.default.removeItem(at: lab)
    }

    var client: ADBClient { ADBClient(serial: serial) }

    // MARK: file

    func real(_ p: String) -> String {
        for r in ["/sdcard", "/storage", "/data/local"] where p == r || p.hasPrefix(r + "/") { return lab.path + p }
        return p
    }
    func put(_ p: String, _ text: String) throws {
        let u = URL(fileURLWithPath: real(p))
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: u)
    }
    func read(_ p: String) -> String? { (try? Data(contentsOf: URL(fileURLWithPath: real(p)))).map { String(decoding: $0, as: UTF8.self) } }
    func names(_ p: String) -> Set<String> { Set((try? FileManager.default.contentsOfDirectory(atPath: real(p))) ?? []) }
    func macFile(_ name: String, _ text: String) throws -> URL {
        let u = mac.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: u)
        return u
    }

    // MARK: protocollo

    private func readN(_ c: Int32, _ n: Int) -> Data? {
        var out = Data(count: n), got = 0
        while got < n {
            let r = out.withUnsafeMutableBytes { recv(c, $0.baseAddress! + got, n - got, 0) }
            if r <= 0 { return nil }
            got += r
        }
        return out
    }
    private func send(_ c: Int32, _ d: Data) {
        d.withUnsafeBytes { b in
            var s = 0
            while s < b.count { let r = Darwin.send(c, b.baseAddress! + s, b.count - s, 0); if r <= 0 { return }; s += r }
        }
    }
    private func text(_ c: Int32, _ s: String) { send(c, Data(s.utf8)) }

    private func serve(_ c: Int32) {
        while let h = readN(c, 4), let n = Int(String(decoding: h, as: UTF8.self), radix: 16), let d = n == 0 ? Data() : readN(c, n) {
            let req = String(decoding: d, as: UTF8.self)
            if req.hasPrefix("host:"), !req.hasPrefix("host:transport") { lock.withLock { _log.append(req) } }
            text(c, "OKAY")
            if req.hasPrefix("host:mdns:check") { text(c, "001cmdns disabled in this server"); return }
            if req.hasPrefix("host:transport:") { continue }
            if req == "sync:" { sync(c); return }
            if let r = req.range(of: "shell,v2,raw:") { shell(c, String(req[r.upperBound...])); return }
            text(c, "0000"); return
        }
    }

    private func shell(_ c: Int32, _ cmd: String) {
        _ = readN(c, 5)
        lock.withLock { _log.append(cmd) }
        if let f = failing, cmd.contains(f) { return }          // collegamento chiuso senza risposta
        if let b = before, cmd.contains(b.trigger) { before = nil; b.action() }
        var out = Data(), err = Data(), code: Int32 = 0
        if cmd.hasPrefix("df -k"), let kb = freeKB {
            out = Data("Filesystem 1K-blocks Used Available Use% Mounted\nfinto 1000000000 1 \(kb) 1% /sdcard\n".utf8)
        } else {
            var script = cmd
            for r in ["/sdcard", "/storage", "/data/local"] { script = script.replacingOccurrences(of: r, with: "\u{1}" + r) }
            script = script.replacingOccurrences(of: "\u{1}", with: lab.path)
            // un percorso già reale non si traduce due volte
            script = script.replacingOccurrences(of: lab.path + lab.path, with: lab.path)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/dash")
            p.arguments = ["-c", "PATH=\(lab.path)/bin:/usr/bin:/bin:/usr/sbin:/sbin\n" + script]
            p.currentDirectoryURL = lab
            p.standardInput = FileHandle.nullDevice
            let o = Pipe(), e = Pipe()
            p.standardOutput = o; p.standardError = e
            try? p.run()
            out = o.fileHandleForReading.readDataToEndOfFile()
            err = e.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            code = p.terminationStatus
            out = Data(String(decoding: out, as: UTF8.self).replacingOccurrences(of: lab.path, with: "").utf8)
        }
        func packet(_ id: UInt8, _ d: Data) { var h = Data([id]); h.appendLE32(UInt32(d.count)); send(c, h + d) }
        if !out.isEmpty { packet(1, out) }
        if !err.isEmpty { packet(2, err) }
        packet(3, Data([UInt8(truncatingIfNeeded: code)]))
    }

    private func sync(_ c: Int32) {
        while let h = readN(c, 8) {
            let id = String(decoding: h.prefix(4), as: UTF8.self), n = Int(h.le32(at: 4))
            if id == "QUIT" { return }
            guard let a = n == 0 ? Data() : readN(c, n) else { return }
            let arg = String(decoding: a, as: UTF8.self)
            switch id {
            case "STA2":
                var d = Data("STA2".utf8); d.append(stat(real(arg)).prefix(68)); send(c, d)
            case "LIS2":
                if unreadable.contains(arg) { fail(c, "elenco non leggibile"); continue }
                for f in (try? FileManager.default.contentsOfDirectory(atPath: real(arg))) ?? [] {
                    var d = Data("DNT2".utf8)
                    d.append(stat(real(arg) + "/" + f, follow: false))
                    let name = Data(f.utf8); d.appendLE32(UInt32(name.count)); d.append(name)
                    send(c, d)
                }
                send(c, Data("DONE".utf8) + Data(count: 72))
            case "RECV":
                guard let d = try? Data(contentsOf: URL(fileURLWithPath: real(arg))) else { fail(c, "No such file"); continue }
                var h = Data("DATA".utf8); h.appendLE32(UInt32(d.count)); send(c, h + d)
                send(c, Data("DONE".utf8) + Data(count: 4))
            case "SEND":
                let path = real(String(arg[..<arg.lastIndex(of: ",")!]))
                lock.withLock { _log.append("SEND " + arg) }
                // come adbd: crea le cartelle che mancano
                try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
                FileManager.default.createFile(atPath: path, contents: nil)     // come adbd: si tronca subito
                let fh = FileHandle(forWritingAtPath: path)
                var got = 0
                while let h = readN(c, 8) {
                    let kind = String(decoding: h.prefix(4), as: UTF8.self)
                    if kind == "DONE" { try? fh?.close(); send(c, Data("OKAY".utf8) + Data(count: 4)); break }
                    guard let chunk = readN(c, Int(h.le32(at: 4))) else { break }
                    fh?.write(chunk); got += chunk.count
                    if let m = dropAfter, got >= m { try? fh?.close(); return }   // cavo staccato: resta il pezzo scritto
                }
            default: return
            }
        }
    }

    private func fail(_ c: Int32, _ m: String) {
        var d = Data("FAIL".utf8); d.appendLE32(UInt32(m.utf8.count)); d.append(Data(m.utf8)); send(c, d)
    }

    /// error u32, dev u64, ino u64, mode u32, nlink u32, uid u32, gid u32, size u64, atime, mtime, ctime i64
    private func stat(_ p: String, follow: Bool = true) -> Data {
        var s = Darwin.stat()
        let r = fstatat(AT_FDCWD, p, &s, follow ? 0 : AT_SYMLINK_NOFOLLOW)
        func le64(_ v: UInt64) -> Data { var x = v.littleEndian; return withUnsafeBytes(of: &x) { Data($0) } }
        var d = Data()
        d.appendLE32(r == 0 ? 0 : 2)
        d.append(le64(UInt64(bitPattern: Int64(s.st_dev)))); d.append(le64(s.st_ino))
        d.appendLE32(UInt32(s.st_mode)); d.appendLE32(1); d.appendLE32(0); d.appendLE32(0)
        d.append(le64(UInt64(bitPattern: s.st_size)))
        for t in [s.st_atimespec, s.st_mtimespec, s.st_ctimespec] { d.append(le64(UInt64(bitPattern: Int64(t.tv_sec)))) }
        return d
    }
}
