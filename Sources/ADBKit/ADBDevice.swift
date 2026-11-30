import Foundation

/// Un dispositivo visto dal server adb.
public struct ADBDevice: Sendable, Hashable, Identifiable {
    public enum State: String, Sendable {
        case device, unauthorized, offline, authorizing, connecting, recovery, sideload, bootloader
        case noPermissions = "no permissions"
        case unknown
    }

    public var serial: String
    public var state: State
    public var model: String?
    public var product: String?
    public var device: String?
    public var transportID: String?

    public var id: String { serial }

    public var isReady: Bool { state == .device }

    /// Nome leggibile, es. "AYN Thor".
    public var displayName: String {
        guard let m = model, !m.isEmpty else { return serial }
        return m.replacingOccurrences(of: "_", with: " ")
    }

    public var isWireless: Bool { serial.contains(":") || serial.contains("._adb-tls-") }

    /// Può essere il Thor? Se adb dice che modello è, il nome deve contenere «thor» (così una TV, un telefono o un
    /// altro dispositivo collegato ad adb non viene scambiato per la console). Da non autorizzato o offline adb non
    /// conosce il modello: si accetta col cavo (serve per mostrare «Sul Thor tocca Consenti») e, via rete, solo
    /// all'indirizzo del Thor già usato.
    public func mayBeThor(knownAddress: String? = nil) -> Bool {
        let names = [model, product, device].compactMap { $0?.lowercased() }.filter { !$0.isEmpty }
        if names.isEmpty { return !isWireless || (knownAddress != nil && serial == knownAddress) }
        return names.contains { $0.contains("thor") }
    }

    public init(serial: String, state: State, model: String? = nil, product: String? = nil,
                device: String? = nil, transportID: String? = nil) {
        self.serial = serial
        self.state = state
        self.model = model
        self.product = product
        self.device = device
        self.transportID = transportID
    }

    /// Analizza l'output di `devices -l` / `track-devices-l`.
    /// Riga tipo: `a1b2c3d4   device usb:1048576X product:kalama model:AYN_Thor device:kalama transport_id:1`
    public static func parseList(_ text: String) -> [ADBDevice] {
        var out: [ADBDevice] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty || l.hasPrefix("*") || l.hasPrefix("List of devices") { continue }
            // Il seriale finisce al primo spazio/tab; lo stato può contenere uno spazio ("no permissions").
            guard let sep = l.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let serial = String(l[..<sep])
            let rest = l[sep...].trimmingCharacters(in: .whitespaces)
            var state: State = .unknown
            var tail = Substring(rest)
            if rest.hasPrefix("no permissions") {
                state = .noPermissions
                // "no permissions (…); see [http://…]" → salta fino ai campi chiave:valore
                tail = rest.range(of: "]").map { rest[$0.upperBound...] } ?? ""
            } else {
                let parts = rest.split(separator: " ", maxSplits: 1)
                state = State(rawValue: String(parts.first ?? "")) ?? .unknown
                tail = parts.count > 1 ? parts[1] : ""
            }
            var d = ADBDevice(serial: serial, state: state)
            for kv in tail.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
                let p = kv.split(separator: ":", maxSplits: 1).map(String.init)
                guard p.count == 2 else { continue }
                switch p[0] {
                case "model": d.model = p[1]
                case "product": d.product = p[1]
                case "device": d.device = p[1]
                case "transport_id": d.transportID = p[1]
                default: break
                }
            }
            out.append(d)
        }
        return out
    }
}
