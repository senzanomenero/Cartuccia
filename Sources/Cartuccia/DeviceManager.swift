import Foundation
import SwiftUI
import ADBKit
import CartucciaCore

/// Stato del collegamento con il Thor: segue collegamento/scollegamento e legge le memorie.
@MainActor
final class DeviceManager: ObservableObject {
    enum Status: Equatable {
        case starting
        case adbMissing
        case serverError(String)
        case noDevice
        case unauthorized(ADBDevice)
        case offline(ADBDevice)
        case connected(ADBDevice)
    }

    struct Volume: Identifiable, Equatable {
        var volume: StorageVolume
        var info: StorageInfo?
        var romRoot: String?
        var consoleFolders: Int = 0
        var id: String { volume.id }
    }

    @Published private(set) var status: Status = .starting
    @Published private(set) var devices: [ADBDevice] = []
    @Published private(set) var volumes: [Volume] = []
    @Published private(set) var androidVersion: String?
    /// Cocoon installato sul Thor (tiene i giochi per nome file: niente rinomine dei file esistenti).
    @Published private(set) var hasCocoon = false
    @Published private(set) var loading = false
    @Published var selectedSerial: String? {
        didSet {
            UserDefaults.standard.set(selectedSerial, forKey: "selectedSerial")
            if oldValue != selectedSerial { updateStatus() }
        }
    }

    /// Console Ayn sul cavo ma con il Debug USB spento (adb non la vede).
    @Published private(set) var usbDebugOff = false
    /// Si aspetta che l'utente consenta la rete locale (richiesta di macOS, o Impostazioni di Sistema se l'aveva rifiutata).
    @Published private(set) var localNetworkWaiting = false
    /// L'ultima operazione Wi‑Fi è riuscita (il messaggio non è un errore).
    private(set) var wifiOK = false
    /// Il consenso non è arrivato: probabilmente è stato rifiutato, si guida alle Impostazioni.
    @Published private(set) var localNetworkRefused = false
    private var usbTask: Task<Void, Never>?

    /// Finché non c'è un Thor collegato guarda cosa c'è sul cavo, ogni 2 s; due letture uguali di fila prima di avvisare
    /// (appena inserito il cavo le interfacce compaiono un po' alla volta).
    private func startUSBWatch() {
        usbTask = Task { [weak self] in
            var last = false
            while !Task.isCancelled {
                guard let self else { return }
                let now = self.connectedDevice == nil && !self.devices.contains { !$0.isWireless }
                    ? await Task.detached { USBWatch.aynWithoutDebug() }.value : false
                var show = now && last
                #if DEBUG
                if CommandLine.arguments.contains("--senza-debug") { show = true }
                #endif
                if self.usbDebugOff != show { self.usbDebugOff = show }
                last = now
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private let tracker = DeviceTracker()
    private var trackTask: Task<Void, Never>?
    private var loadedSerial: String?

    var client: ADBClient? {
        if case .connected(let d) = status { return ADBClient(serial: d.serial) }
        return nil
    }

    #if DEBUG   // test: un Thor finto già collegato
    func connectForTesting(serial: String) { status = .connected(ADBDevice(serial: serial, state: .device, model: "AYN_Thor")) }
    #endif

    init() {
        selectedSerial = UserDefaults.standard.string(forKey: "selectedSerial")
    }

    // MARK: Wi‑Fi

    /// Ultimo indirizzo Wi‑Fi usato (ip:porta): Cartuccia prova a ricollegarsi da solo.
    @Published var wifiAddress: String? = UserDefaults.standard.string(forKey: "wifiAddress") {
        didSet { UserDefaults.standard.set(wifiAddress, forKey: "wifiAddress") }
    }
    @Published var wifiAutoReconnect = UserDefaults.standard.object(forKey: "wifiAuto") as? Bool ?? true {
        didSet { UserDefaults.standard.set(wifiAutoReconnect, forKey: "wifiAuto") }
    }
    private var wifiTask: Task<Void, Never>?

    var connectedDevice: ADBDevice? { if case .connected(let d) = status { return d }; return nil }
    var usbDevice: ADBDevice? { devices.first { $0.isReady && !$0.isWireless } }
    var wirelessDevices: [ADBDevice] { devices.filter(\.isWireless) }

    /// Dal cavo: legge l'IP del Thor, attiva adb in rete (porta 5555) e si collega.
    func enableWifiFromUSB() async -> String {
        wifiOK = false
        guard let d = usbDevice else { return L("Collega prima il Thor con il cavo.") }
        let c = ADBClient(serial: d.serial)
        do {
            guard let ip = try await c.background({ try $0.wifiAddress() }) else {
                return L("Il Thor non è collegato a una rete Wi‑Fi: attiva il Wi‑Fi sul Thor e riprova.")
            }
            // 1. prima il permesso: sul Thor non cambia nulla finché macOS non consente
            guard await localNetworkAllowed(ADBServer.normalize(ip)) else { return LocalNetwork.deniedMessage }
            wifiAutoReconnect = true
            // 2. il Thor riavvia per un attimo il proprio adb per ascoltare in rete: il collegamento cade e torna da solo,
            //    quindi niente schermata «scollegato» né suoni
            graceUntil = Date().addingTimeInterval(12)
            defer { endGrace() }
            _ = try await c.background { try $0.enableTCPIP() }
            // 3. appena il Thor risponde, ci si collega
            var msg = ""
            for _ in 0..<8 {
                try? await Task.sleep(for: .seconds(1))
                msg = await connectWifi(ip)
                if wirelessDevices.contains(where: \.isReady) || wifiAddress == ADBServer.normalize(ip) { break }
            }
            for _ in 0..<20 where usbDevice == nil { try? await Task.sleep(for: .milliseconds(250)) }
            return msg
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
    }

    func connectWifi(_ address: String) async -> String {
        wifiOK = false
        let a = ADBServer.normalize(address)
        // prima il permesso «Rete locale»: adb da solo non fa comparire la richiesta di macOS
        guard await localNetworkAllowed(a) else { return LocalNetwork.deniedMessage }
        let msg = (try? await Task.detached { try ADBServer.connectNetwork(a) }.value) ?? L("Il server adb non risponde.")
        if ADBServer.isSuccess(msg) {
            wifiAddress = a
            wifiUsed = true
            wifiOK = true
            if !a.hasSuffix(":5555") { wifiPaired = true }      // Debug wireless (porta che cambia ogni volta)
            return L("Collegato via Wi‑Fi (\(a)).")
        }
        return Self.wifiError(msg)
    }

    /// Spegne il collegamento Wi‑Fi: scollega ogni Thor in rete, smette di ricollegarsi da solo e (col cavo) rimette
    /// adbd in sola USB, così il Thor non ascolta più in rete. Senza cavo Cartuccia resta scollegata.
    func disableWifi() async -> String {
        wifiOK = true
        wifiAutoReconnect = false
        let wireless = wirelessDevices.map(\.serial)
        if let d = usbDevice {
            let c = ADBClient(serial: d.serial)
            _ = try? await c.background { try $0.enableUSBMode() }
        }
        for a in wireless { _ = try? await Task.detached { try ADBServer.disconnectNetwork(a) }.value }
        wifiAddress = nil
        return usbDevice != nil ? L("Wi‑Fi spento: resta il cavo.") : L("Wi‑Fi spento: collega il cavo per usare Cartuccia.")
    }

    func disconnectWifi() async {
        guard let a = wifiAddress else { return }
        _ = try? await Task.detached { try ADBServer.disconnectNetwork(a) }.value
        wifiAddress = nil
    }

    func pair(address: String, code: String) async -> String {
        wifiOK = false
        guard await localNetworkAllowed(address) else { return LocalNetwork.deniedMessage }
        let msg = (try? await Task.detached { try ADBServer.pair(address: address, code: code) }.value) ?? L("Il server adb non risponde.")
        if ADBServer.isSuccess(msg) { wifiUsed = true; wifiPaired = true; wifiAutoReconnect = true; wifiOK = true }
        return ADBServer.isSuccess(msg) ? L("Abbinato! Da ora, con il Debug wireless acceso sul Thor, Cartuccia si collega da solo.") : Self.wifiError(msg)
    }

    /// Il Wi‑Fi è già stato usato su questo Mac: solo allora Cartuccia cerca il Thor in rete da sola.
    private var wifiUsed: Bool {
        get { UserDefaults.standard.bool(forKey: "wifiUsed") || wifiAddress != nil }
        set { UserDefaults.standard.set(newValue, forKey: "wifiUsed") }
    }

    /// Abbinato col Debug wireless: il Thor si annuncia in rete quando il riquadro è acceso.
    private var wifiPaired: Bool {
        get { UserDefaults.standard.bool(forKey: "wifiPaired") }
        set { UserDefaults.standard.set(newValue, forKey: "wifiPaired") }
    }

    private func localNetworkAllowed(_ address: String) async -> Bool {
        defer { localNetworkWaiting = false; localNetworkRefused = false }
        return await LocalNetwork.waitForAccess(to: address) { [weak self] refused in
            self?.localNetworkWaiting = true
            self?.localNetworkRefused = refused
        }
    }

    /// Scollegamento atteso (il Thor riavvia il proprio adb): fino a quest'ora si resta «collegati».
    private var graceUntil = Date.distantPast
    /// Riavvio atteso di adb (ricerca in rete accesa): niente schermata «scollegato».
    func expectRestart() {
        graceUntil = Date().addingTimeInterval(8)
        Task { try? await Task.sleep(for: .seconds(8)); endGrace() }
    }
    private func endGrace() {
        graceUntil = .distantPast
        updateStatus()
    }

    static func wifiError(_ msg: String) -> String {
        let m = msg.lowercased()
        if m.contains("refused") || m.contains("timed out") || m.contains("no route") || m.contains("unreachable") {
            return L("Il Thor non risponde a quell'indirizzo: controlla che sia acceso e sulla stessa rete Wi‑Fi del Mac. Dopo un riavvio del Thor serve di nuovo il cavo (o il Debug wireless).")
        }
        if m.contains("pair") || m.contains("code") { return L("Abbinamento non riuscito: controlla codice e indirizzo (cambiano ogni volta).") }
        return msg.isEmpty ? L("Collegamento non riuscito.") : msg
    }

    private var cocoonTask: Task<Void, Never>?

    /// Ogni 30 s rilegge l'elenco delle immagini di Cocoon: le icone cambiate sul Thor compaiono anche in Cartuccia.
    /// (Un solo `find` sulla cartella delle immagini; se non cambia nulla non si ridisegna niente.)
    private func startCocoonWatch() {
        cocoonTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, self.hasCocoon, let c = self.client else { continue }
                await GameArtStore.shared.scan(client: c)
            }
        }
    }

    /// Ricollegamento automatico: se c'è un indirizzo salvato e il Thor non è collegato via Wi‑Fi, riprova ogni 20 s.
    private func startWifiWatch() {
        wifiTask = Task { [weak self] in
            var finding = false
            while !Task.isCancelled {
                if finding, self?.wifiAutoReconnect != true || self?.wifiUsed != true { finding = false; ThorFinder.shared.stop() }
                if let self, self.wifiAutoReconnect, self.wifiUsed, !self.devices.contains(where: { $0.isReady && $0.isWireless }) {
                    // 1. Debug wireless acceso sul Thor (già abbinato): il servizio _adb-tls-connect compare via mDNS.
                    if !finding, self.wifiPaired { finding = true; ThorFinder.shared.start() }
                    for s in ThorFinder.shared.services where s.type.contains("adb-tls-connect") {
                        let a = s.address
                        _ = try? await Task.detached { try ADBServer.connectNetwork(a) }.value
                    }
                    // 2. Ultimo indirizzo usato (modalità TCP attivata dal cavo).
                    if let a = self.wifiAddress, !self.devices.contains(where: { $0.serial == a && $0.isReady }) {
                        _ = try? await Task.detached { try ADBServer.connectNetwork(a) }.value
                    }
                }
                try? await Task.sleep(for: .seconds(8))
            }
        }
    }

    func start() {
        guard trackTask == nil else { return }
        let paired = wifiPaired
        ADBServer.mdnsWanted = { paired || ThorFinder.wanted }
        if ADBServer.locateBinary() == nil {
            status = .adbMissing
        }
        startWifiWatch()
        startCocoonWatch()
        startUSBWatch()
        trackTask = Task { [weak self, tracker] in
            for await ev in tracker.events() {
                guard let self else { return }
                switch ev {
                case .devices(let list):
                    self.devices = list.filter { $0.mayBeThor(knownAddress: self.wifiAddress) }   // solo il Thor: TV e telefoni in adb si ignorano
                    #if DEBUG   // prove della schermata senza Thor
                    if CommandLine.arguments.contains("--senza-thor") { self.devices = [] }
                    #endif
                    self.updateStatus()
                case .serverError(let msg):
                    if ADBServer.locateBinary() == nil {
                        self.status = .adbMissing
                    } else if self.devices.isEmpty {
                        self.status = .serverError(msg)
                    }
                }
            }
        }
    }

    /// Suono di collegamento/scollegamento: non nei primi secondi dopo l'avvio (il Thor già collegato non è una novità).
    private let launchedAt = Date()
    private func updateStatus() {
        let before = connectedDevice?.serial
        defer {
            let after = connectedDevice?.serial
            // conchiglia: impostazione rimasta da una sessione di «Gioca sul Mac» chiusa male
            if let after, before != after { ThorLid.restorePending(serial: after) }
            if Date().timeIntervalSince(launchedAt) > 8, before != after {
                SplashSound.play(after != nil ? "thor-on" : "thor-off", volume: 0.3, setting: "toolSounds")
            }
        }
        // Dispositivo scelto: quello selezionato se presente, altrimenti il primo pronto, altrimenti il primo.
        // Con cavo e Wi‑Fi insieme vince il cavo (più veloce), salvo scelta esplicita.
        let chosen = devices.first { $0.serial == selectedSerial && $0.isReady }
            ?? devices.first { $0.isReady && !$0.isWireless }
            ?? devices.first { $0.isReady }
            ?? devices.first { $0.serial == selectedSerial }
            ?? devices.first
        if Date() < graceUntil, chosen?.isReady != true, connectedDevice != nil { return }
        guard let d = chosen else {
            if connectedDevice != nil { DiagnosticLog.shared.info("adb", "Thor disconnected") }
            status = .noDevice
            volumes = []
            loadedSerial = nil
            return
        }
        switch d.state {
        case .device:
            if connectedDevice?.serial != d.serial {
                DiagnosticLog.shared.addSecret(d.serial)
                DiagnosticLog.shared.info("adb", "Thor connected (\(d.isWireless ? "Wi-Fi" : "USB"))")
            }
            status = .connected(d)
            if loadedSerial != d.serial { Task { await refresh() } }
        case .unauthorized, .authorizing:
            status = .unauthorized(d)
            volumes = []; loadedSerial = nil
        default:
            status = .offline(d)
            volumes = []; loadedSerial = nil
        }
    }

    /// Rilegge memorie, spazio libero e cartelle ROM.
    func refresh() async {
        guard let c = client else { return }
        loading = true
        defer { loading = false }
        loadedSerial = c.serial
        let chosen = UserDefaults.standard.string(forKey: Self.romRootKey(c.serial))
        do {
            let result = try await c.background { c -> ([Volume], String) in
                var out: [Volume] = []
                for v in try c.volumes() {
                    var vol = Volume(volume: v, info: try? c.storageInfo(v.path))
                    // Cartella ROM scelta a mano (se è su questa memoria ed esiste), altrimenti quella trovata da sola.
                    let manual = chosen.flatMap { ch in
                        (ch.hasPrefix(v.path + "/") && ((try? c.stat(ch))?.isDirectory ?? false)) ? ch : nil
                    }
                    if let root = manual ?? (chosen == nil ? Self.findROMRoot(c, in: v.path) : nil) {
                        vol.romRoot = root
                        vol.consoleFolders = ((try? c.list(root)) ?? []).filter { $0.isDirectory && !$0.isHidden }.count
                    }
                    out.append(vol)
                }
                #if DEBUG   // Prova senza scheda: `--simula-sd` aggiunge una microSD finta (128 GB, 61 liberi) che apre la cartella Download.
                if CommandLine.arguments.contains("--simula-sd") {
                    let fake = StorageVolume(kind: .sdCard, path: "/sdcard/Download", name: "microSD")
                    out.append(Volume(volume: fake, info: StorageInfo(mountPoint: fake.path, total: 128_000_000_000,
                                                                     used: 67_000_000_000, free: 61_000_000_000)))
                }
                #endif
                let version = (try? c.property("ro.build.version.release")) ?? ""
                return (out, version)
            }
            volumes = result.0
            if let root = result.0.compactMap(\.romRoot).first {
                // Avvio rapido: subito i dati dell'ultima volta, poi la scansione vera li aggiorna.
                ConsoleLibrary.shared.restoreSnapshot(serial: c.serial, root: root)
                GameArtStore.shared.restoreScanSnapshot(serial: c.serial)
                Task {
                    await ConsoleLibrary.shared.load(client: c, root: root)
                    // emulatori installati e registro di Cocoon: «Avvia con ›» pronto al primo tasto destro
                    Task { await GameLauncher.shared.load(c, force: true) }
                    await GameArtStore.shared.scan(client: c)
                    await CocoonSync.shared.checkBoot(client: c)
                    // Pulizia: scansione SOLO in lettura, una volta per collegamento (la scheda mostra cosa si può liberare).
                    await CleanupModel.shared.autoScan(client: c, root: root)
                    await SavesModel.shared.autoScan(client: c, root: root)
                    // storico dei salvataggi: una copia al giorno, solo lettura sul Thor
                    await SaveBackupModel.shared.autoBackupIfDue(serial: c.serial, romRoot: root)
                }
            }
            androidVersion = result.1
            hasCocoon = ((try? await c.background { try $0.run("pm list packages rip.moth.cocoonshell") }) ?? "")
                .contains("rip.moth.cocoonshell")
            await EdenContent.shared.refresh(c)       // cartelle di update e DLC che Eden legge
        } catch {
            status = .serverError((error as? LocalizedError)?.errorDescription ?? "\(error)")
            DiagnosticLog.shared.error("adb", "reading storage: \(error)")
        }
    }

    /// Cerca la cartella ROM principale (es. /sdcard/ROMs). Il FUSE di Android è case-insensitive,
    /// quindi si legge l'elenco reale per restituire il nome con le maiuscole giuste.
    /// Cartella ROM scelta dall'utente per questo Thor (nil = rilevamento automatico).
    nonisolated static func romRootKey(_ serial: String) -> String { "romRoot-\(serial)" }

    func setROMRoot(_ path: String?) async {
        guard let s = client?.serial else { return }
        if let path { UserDefaults.standard.set(path, forKey: Self.romRootKey(s)) }
        else { UserDefaults.standard.removeObject(forKey: Self.romRootKey(s)) }
        await refresh()
    }

    /// TUTTE le cartelle ROM di tutte le memorie (interna e microSD), non solo quella in uso: la Pulizia deve sapere quali
    /// giochi esistono davvero. Un elenco che non si legge è un errore, non «nessuna cartella».
    nonisolated static func allROMRoots(_ c: ADBClient, chosen: String?) throws -> (roots: [String], volumes: Int) {
        let storage = try c.list("/storage")
        // «emulated» e «self» ci sono sempre: se mancano l'elenco non è stato letto davvero
        guard storage.contains(where: { $0.name == "emulated" || $0.name == "self" }) else { throw ADBError.remote(path: "/storage", errno: 13) }
        let volumes = ["/sdcard"] + storage.filter { $0.name != "emulated" && $0.name != "self" }.map(\.path)
        var out: [String] = chosen.map { [$0] } ?? []
        for v in volumes {
            let dirs = try c.list(v).filter { $0.isDirectory || $0.kind == .symlink }
            if v == "/sdcard", dirs.isEmpty { throw ADBError.remote(path: v, errno: 13) }
            let names: Set<String> = ["roms", "rom", "games", "giochi", "retro"]
            out += dirs.filter { names.contains($0.name.lowercased()) }.map(\.path)
            for e in dirs where e.name.lowercased() == "emulation" {
                out += try c.list(e.path).filter { $0.isDirectory && names.contains($0.name.lowercased()) }.map(\.path)
            }
        }
        var seen = Set<String>()
        return (out.filter { seen.insert(RemotePath.key($0)).inserted }, volumes.count)
    }

    nonisolated static func findROMRoot(_ c: ADBClient, in base: String) -> String? {
        guard let entries = try? c.list(base) else { return nil }
        let dirs = entries.filter(\.isDirectory)
        if let r = dirs.first(where: { $0.name.lowercased() == "roms" }) { return r.path }
        // altri nomi comuni (strutture non di ES-DE; le console si leggono dai nomi delle sottocartelle)
        for n in ["rom", "games", "giochi", "retro"] {
            if let r = dirs.first(where: { $0.name.lowercased() == n }) { return r.path }
        }
        if let emu = dirs.first(where: { $0.name.lowercased() == "emulation" }),
           let inner = try? c.list(emu.path),
           let r = inner.first(where: { $0.isDirectory && $0.name.lowercased() == "roms" }) {
            return r.path
        }
        return nil
    }
}
