import Foundation
import AppKit
import ADBKit

/// Permesso «Rete locale» di macOS (15 e successivi). Senza, ogni collegamento Wi‑Fi al Thor fallisce con «No route to host».
///
/// La richiesta di macOS compare UNA volta sola, quindi deve arrivare mentre l'utente sta usando il Wi‑Fi, mai all'avvio
/// (un rifiuto fuori contesto si può annullare solo dalle Impostazioni di Sistema). In rete parla SOLO adb: se ci prova
/// anche l'app, macOS chiede una seconda volta (visto nel registro con copie mai usate).
enum LocalNetwork {
    private static let grantedKey = "localNetworkGranted"

    /// Aspetta che adb possa raggiungere il Thor. La prima volta macOS mostra la richiesta: appena l'utente consente si
    /// prosegue da soli (anche se prima l'aveva rifiutata e l'attiva nelle Impostazioni). false = niente entro 5 minuti.
    @MainActor static func waitForAccess(to address: String, onWaiting: @MainActor (Bool) -> Void) async -> Bool {
        let known = UserDefaults.standard.bool(forKey: grantedKey)
        if !known {
            onWaiting(false)      // la spiegazione è già in vista quando macOS chiede
            try? await Task.sleep(for: .milliseconds(700))
        }
        let begin = Date()
        while Date().timeIntervalSince(begin) < 300 {
            if Task.isCancelled { return false }
            let msg = (try? await Task.detached { try ADBServer.connectNetwork(address) }.value)?.lowercased() ?? ""
            // «refused», «timed out», «connected»: la rete locale risponde. Senza permesso: «No route to host».
            if !msg.isEmpty, !msg.contains("no route to host") {
                UserDefaults.standard.set(true, forKey: grantedKey)
                return true
            }
            let waited = Date().timeIntervalSince(begin)
            // dopo pochi secondi si mostrano anche le Impostazioni (macOS non dice se la richiesta è stata rifiutata)
            if waited > 5 { onWaiting(true) }
            try? await Task.sleep(for: .seconds(1))
        }
        UserDefaults.standard.set(false, forKey: grantedKey)
        return false
    }

    static var deniedMessage: String { L("Senza il permesso per la rete locale il Wi‑Fi non può funzionare. Col cavo va tutto come prima.") }

    /// Privacy e sicurezza: per «Rete locale» macOS non offre un indirizzo diretto (provato su macOS 26.1).
    @MainActor static func openSettings() {
        if let u = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension") { NSWorkspace.shared.open(u) }
    }
}

/// Cerca in rete il «Debug wireless» del Thor. Attivo solo finché qualcuno lo usa.
@MainActor
final class ThorFinder: ObservableObject {
    static let shared = ThorFinder()
    @Published private(set) var services: [MDNSService] = []
    private var users = 0
    /// La ricerca in rete è stata chiesta in questa sessione (letta da ADBServer quando avvia adb).
    nonisolated(unsafe) static var wanted = false
    private var task: Task<Void, Never>?

    func start() {
        users += 1
        guard users == 1 else { return }
        Self.wanted = true
        task = Task {
            while !Task.isCancelled {
                let found = await Task.detached { () -> [MDNSService] in
                    try? ADBServer.enableMDNS()
                    return (try? ADBServer.mdnsServices()) ?? []
                }.value
                if Task.isCancelled { return }
                if found != services { services = found }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    func stop() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        task?.cancel(); task = nil
        services = []
    }
}
