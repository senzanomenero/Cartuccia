import Foundation
import Darwin

/// Connessione TCP bloccante verso il server adb (127.0.0.1:5037).
/// Non è thread-safe: ogni operazione usa la propria connessione, su un thread in background.
final class ADBSocket {
    private var fd: Int32
    /// Porta del server adb (i test ne usano una loro, con un server finto).
    nonisolated(unsafe) static var defaultPort: UInt16 = 5037

    /// - Parameter timeout: secondi per ogni lettura/scrittura (0 = nessun limite, per track-devices).
    init(port: UInt16 = ADBSocket.defaultPort, timeout: TimeInterval = 15) throws {
        fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ADBError.serverUnavailable("socket: \(String(cString: strerror(errno)))") }

        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
        var buf: Int32 = 1 << 20
        setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &buf, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &buf, socklen_t(MemoryLayout<Int32>.size))
        if timeout > 0 { setTimeout(timeout) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let r = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if r != 0 {
            let e = errno
            Darwin.close(fd)
            fd = -1
            if e == ECONNREFUSED { throw ADBError.serverUnavailable(L("connessione rifiutata")) }
            throw ADBError.serverUnavailable(String(cString: strerror(e)))
        }
    }

    deinit { close() }

    func close() {
        if fd >= 0 { Darwin.close(fd); fd = -1 }
    }

    /// Sblocca una lettura in corso da un altro thread (la connessione si chiude, adbd ferma il comando remoto).
    func shutdownBoth() {
        if fd >= 0 { Darwin.shutdown(fd, SHUT_RDWR) }
    }

    func setTimeout(_ seconds: TimeInterval) {
        var tv = timeval(tv_sec: Int(seconds), tv_usec: Int32((seconds - floor(seconds)) * 1_000_000))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    // MARK: scrittura

    func write(_ data: Data) throws {
        try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let n = Darwin.send(fd, base + sent, raw.count - sent, 0)
                if n < 0 {
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK { throw ADBError.timeout }
                    throw ADBError.connectionClosed
                }
                sent += n
            }
        }
    }

    func write(_ s: String) throws { try write(Data(s.utf8)) }

    // MARK: lettura

    /// Legge esattamente `count` byte.
    func read(_ count: Int) throws -> Data {
        var out = Data(count: count)
        var got = 0
        try out.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            guard let base = raw.baseAddress else { return }
            while got < count {
                let n = Darwin.recv(fd, base + got, count - got, 0)
                if n == 0 { throw ADBError.connectionClosed }
                if n < 0 {
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK { throw ADBError.timeout }
                    throw ADBError.connectionClosed
                }
                got += n
            }
        }
        return out
    }

    /// Legge fino alla chiusura della connessione.
    func readToEnd() throws -> Data {
        var out = Data()
        var chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = chunk.withUnsafeMutableBytes { Darwin.recv(fd, $0.baseAddress, $0.count, 0) }
            if n == 0 { break }
            if n < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK { throw ADBError.timeout }
                throw ADBError.connectionClosed
            }
            out.append(contentsOf: chunk[0..<n])
        }
        return out
    }

    func readString(_ count: Int) throws -> String {
        String(decoding: try read(count), as: UTF8.self)
    }

    func readLE32() throws -> UInt32 { try read(4).le32(at: 0) }

    // MARK: protocollo "host"

    /// Invia una richiesta host (4 cifre esadecimali di lunghezza + payload).
    func sendRequest(_ payload: String) throws {
        let bytes = Data(payload.utf8)
        // Oltre il limite la lunghezza non sta nelle 4 cifre del protocollo: meglio un errore che un comando troncato.
        guard bytes.count <= AndroidShell.maxRequestBytes else {
            throw ADBError.failed(L("Comando troppo lungo per adb (\(bytes.count) byte)."))
        }
        try write(String(format: "%04x", bytes.count))
        try write(bytes)
    }

    /// Legge OKAY oppure FAIL+messaggio e lancia l'errore corrispondente.
    func readStatus() throws {
        let s = try readString(4)
        if s == "OKAY" { return }
        if s == "FAIL" { throw ADBError.failed(try readHexString()) }
        throw ADBError.protocolError(L("stato \(s)"))
    }

    /// Legge una stringa con prefisso di lunghezza esadecimale a 4 cifre.
    func readHexString() throws -> String {
        let lenStr = try readString(4)
        guard let len = Int(lenStr, radix: 16) else { throw ADBError.protocolError(L("lunghezza \(lenStr)")) }
        return len == 0 ? "" : try readString(len)
    }

    /// Richiesta host completa: invia + OKAY.
    func request(_ payload: String) throws {
        try sendRequest(payload)
        try readStatus()
    }
}

// MARK: - Helper binari

extension Data {
    func le32(at o: Int) -> UInt32 {
        var v: UInt32 = 0
        for i in (0..<4).reversed() { v = (v << 8) | UInt32(self[self.startIndex + o + i]) }
        return v
    }

    func le64(at o: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in (0..<8).reversed() { v = (v << 8) | UInt64(self[self.startIndex + o + i]) }
        return v
    }

    mutating func appendLE32(_ v: UInt32) {
        var x = v.littleEndian
        Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) }
    }
}
