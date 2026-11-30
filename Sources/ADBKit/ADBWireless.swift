import Foundation

/// ADB via Wi‑Fi: modalità TCP attivata dal cavo (`adb tcpip`), abbinamento con codice di Android 11+
/// (`adb pair`), connessione/disconnessione e servizi scoperti via mDNS.
public struct MDNSService: Sendable, Hashable, Identifiable {
    public var name: String
    public var type: String      // _adb-tls-connect._tcp, _adb-tls-pairing._tcp, _adb._tcp
    public var address: String   // ip:porta
    public var id: String { name + type + address }
    public var isPairing: Bool { type.contains("pairing") }
    public var isConnect: Bool { type.contains("connect") || type == "_adb._tcp" }

    public init(name: String, type: String, address: String) { self.name = name; self.type = type; self.address = address }

    /// Righe "nome\ttipo\tip:porta".
    public static func parse(_ text: String) -> [MDNSService] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let f = line.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) }
            guard f.count >= 3 else { return nil }
            return MDNSService(name: f[0], type: f[1].trimmingCharacters(in: CharacterSet(charactersIn: ".")), address: f[2])
        }
    }
}

extension ADBServer {
    /// `adb connect`: restituisce il messaggio del server ("connected to …", "failed to connect …").
    public static func connectNetwork(_ address: String) throws -> String {
        try hostQuery("host:connect:\(normalize(address))")
    }

    public static func disconnectNetwork(_ address: String) throws -> String {
        try hostQuery("host:disconnect:\(normalize(address))")
    }

    /// `adb pair` (Debug wireless di Android 11+): indirizzo e codice a 6 cifre mostrati sul dispositivo.
    public static func pair(address: String, code: String) throws -> String {
        try hostQuery("host:pair:\(code.trimmingCharacters(in: .whitespaces)):\(address.trimmingCharacters(in: .whitespaces))")
    }

    public static func mdnsServices() throws -> [MDNSService] {
        MDNSService.parse(try hostQuery("host:mdns:services"))
    }

    /// Aggiunge la porta 5555 se manca.
    public static func normalize(_ address: String) -> String {
        let a = address.trimmingCharacters(in: .whitespaces)
        return a.contains(":") ? a : a + ":5555"
    }

    /// Il messaggio di `connect`/`pair` indica un successo?
    public static func isSuccess(_ message: String) -> Bool {
        let m = message.lowercased()
        return (m.contains("connected to") || m.contains("successfully paired")) && !m.contains("failed")
            && !m.contains("cannot") && !m.contains("unable")
    }
}

extension ADBClient {
    /// Indirizzo IPv4 del Wi‑Fi del dispositivo (wlan0), se collegato a una rete.
    public func wifiAddress() throws -> String? {
        let out = try shell("ip -f inet addr show wlan0").stdout
        return Self.parseInet(out)
    }

    static func parseInet(_ text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let f = line.split(separator: " ")
            if let i = f.firstIndex(of: "inet"), i + 1 < f.count {
                return String(f[i + 1].split(separator: "/")[0])
            }
        }
        return nil
    }

    /// `adb tcpip <porta>`: adbd si riavvia e ascolta anche in rete (fino al prossimo riavvio del dispositivo).
    @discardableResult
    public func enableTCPIP(port: Int = 5555) throws -> String {
        let s = try ADBServer.connect()
        defer { s.close() }
        try s.request("host:transport:\(serial)")
        try s.request("tcpip:\(port)")
        return String(decoding: (try? s.readToEnd()) ?? Data(), as: UTF8.self)
    }
}

extension ADBClient {
    /// `adb usb`: adbd si riavvia e smette di ascoltare in rete.
    @discardableResult
    public func enableUSBMode() throws -> String {
        let s = try ADBServer.connect()
        defer { s.close() }
        try s.request("host:transport:\(serial)")
        try s.request("usb:")
        return String(decoding: (try? s.readToEnd()) ?? Data(), as: UTF8.self)
    }

    /// Riavvia il dispositivo (`adb reboot`).
    public func reboot() throws {
        let s = try ADBServer.connect()
        defer { s.close() }
        try s.request("host:transport:\(serial)")
        try s.request("reboot:")
    }

    /// Identificativo dell'avvio corrente: cambia a ogni riavvio.
    public func bootID() throws -> String {
        try run("cat /proc/sys/kernel/random/boot_id").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
