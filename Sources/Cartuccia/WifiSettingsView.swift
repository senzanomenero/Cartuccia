import SwiftUI
import ADBKit

/// Impostazioni → Wi‑Fi: collegare il Thor senza cavo.
struct WifiSettingsView: View {
    /// Cosa comporta `adb tcpip 5555`: detto ovunque si può attivare il Wi‑Fi dal cavo.
    static var tcpipNotice: String {
        L("Sicurezza: «Attiva Wi‑Fi dal cavo» usa «adb tcpip 5555», quindi il Thor resta in ascolto sulla rete locale (porta 5555) fino al riavvio o a «Spegni Wi‑Fi». Si collega solo un computer già autorizzato sul Thor (chiave RSA del debug USB): usalo solo su reti di cui ti fidi.")
    }

    @EnvironmentObject var device: DeviceManager
    @State private var address = ""
    @State private var pairAddress = ""
    @State private var pairCode = ""
    @State private var message: String?
    @State private var working = false
    @ObservedObject private var finder = ThorFinder.shared
    private var services: [MDNSService] { finder.services }

    var body: some View {
        Form {
            Section("Stato") {
                if let d = device.connectedDevice {
                    Label(d.isWireless ? L("Collegato via Wi‑Fi (\(d.serial))") : L("Collegato via cavo"),
                          systemImage: d.isWireless ? "wifi" : "cable.connector")
                    if !d.isWireless, device.wirelessDevices.contains(where: \.isReady) {
                        Text("Anche il Wi‑Fi è attivo: se scolleghi il cavo Cartuccia passa da solo al Wi‑Fi.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                } else {
                    Label("Thor non collegato", systemImage: "wifi.slash").foregroundStyle(.secondary)
                }
                // nel modulo raggruppato: testo a sinistra, interruttore a destra come le altre righe
                LabeledContent("Ricollegati da solo all'ultimo indirizzo") {
                    Toggle("Ricollegati da solo all'ultimo indirizzo", isOn: $device.wifiAutoReconnect)
                        .labelsHidden().toggleStyle(.cartucciaSwitchOnly)
                }
                if let a = device.wifiAddress {
                    HStack {
                        Text("Ultimo indirizzo: \(a)").foregroundStyle(.secondary)
                        Spacer()
                        Button("Dimentica e scollega") { Task { await device.disconnectWifi() } }
                    }
                }
            }
            Section("Il modo più semplice: dal cavo") {
                Text("Con il Thor collegato al cavo e al Wi‑Fi, Cartuccia attiva adb in rete e si collega. Poi puoi staccare il cavo. Vale fino al prossimo riavvio del Thor. Il Wi‑Fi è comodo ma molto più lento del cavo (circa 11 MB/s in invio e 3–4 MB/s in ricezione, contro 230–370 MB/s): per le ROM grandi usa il cavo.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Attiva Wi‑Fi dal cavo") { run { await device.enableWifiFromUSB() } }
                    .disabled(device.usbDevice == nil || working)
                Label(Self.tcpipNotice, systemImage: "lock.shield")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Collega a un indirizzo") {
                HStack {
                    TextField("es. 192.168.1.50", text: $address)
                    Button("Collega") { run { await device.connectWifi(address) } }
                        .disabled(address.isEmpty || working)
                }
            }
            Section("Senza cavo, con un tocco sul Thor") {
                Text("Si prepara una volta sola, poi basta toccare un riquadro sul Thor e Cartuccia si collega da solo.")
                    .font(.callout).foregroundStyle(.secondary)
                Text("Serve la modalità sviluppatore del Thor: Impostazioni → Info sul dispositivo → tocca 7 volte «Numero build» (una volta sola).")
                    .font(.callout).foregroundStyle(.secondary)
                step(1, L("Sul Thor: Impostazioni → Sistema → Opzioni sviluppatore → Debug wireless → attivalo e tocca «Abbina dispositivo con codice di abbinamento»."))
                if let p = pairing {
                    step(2, L("Trovato il Thor in attesa di abbinamento (\(p.address)). Scrivi qui il codice a 6 cifre che vedi sul Thor:"))
                    HStack {
                        TextField("Codice", text: $pairCode).frame(width: 100)
                        Button("Abbina") { run { await device.pair(address: p.address, code: pairCode) } }
                            .disabled(pairCode.count < 6 || working)
                    }
                    .padding(.leading, 26)
                } else {
                    step(2, L("Cartuccia cerca il Thor in rete… (resta su quella schermata del Thor)"))
                    DisclosureGroup("Inserisci indirizzo a mano") {
                        HStack {
                            TextField("Indirizzo e porta (es. 192.168.1.50:37123)", text: $pairAddress)
                            TextField("Codice", text: $pairCode).frame(width: 90)
                            Button("Abbina") { run { await device.pair(address: pairAddress, code: pairCode) } }
                                .disabled(pairAddress.isEmpty || pairCode.isEmpty || working)
                        }
                    }
                    .font(.callout)
                    .padding(.leading, 26)
                }
                step(3, L("Sempre in Opzioni sviluppatore: «Riquadri sviluppatore per impostazioni rapide» → attiva «Debug wireless». Poi aggiungi il riquadro alle impostazioni rapide (tendina dall'alto → matita)."))
                step(4, L("Da adesso: tendina del Thor → tocca «Debug wireless». Cartuccia lo vede in rete e si collega in pochi secondi, anche dopo un riavvio."))
                if !services.filter(\.isConnect).isEmpty {
                    ForEach(services.filter(\.isConnect)) { s in
                        HStack {
                            Text("In rete: \(s.name) · \(s.address)").font(.callout)
                            Spacer()
                            Button("Collega") { run { await device.connectWifi(s.address) } }.disabled(working)
                        }
                    }
                }
            }
            if working { ProgressView().controlSize(.small) }
            if device.localNetworkWaiting { LocalNetworkNotice(refused: device.localNetworkRefused) }
            else if let message { Text(message).font(.callout) }
        }
        .formStyle(.grouped)
        .onAppear {
            address = device.wifiAddress.map { $0.replacingOccurrences(of: ":5555", with: "") } ?? ""
            if device.connectedDevice != nil { device.expectRestart() }
            finder.start()      // cerca il Thor finché la vista è aperta (qui macOS può chiedere la rete locale)
        }
        .onDisappear { finder.stop() }
    }

    var pairing: MDNSService? { services.first(where: \.isPairing) }

    func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(n)").font(.caption.bold()).foregroundStyle(.white)
                .frame(width: 18, height: 18).background(Circle().fill(Color.cartuccia))
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }

    func run(_ op: @escaping () async -> String) {
        working = true
        message = nil
        Task {
            message = await op()
            working = false
        }
    }
}

/// In attesa del permesso «Rete locale»: cosa premere; se è stato rifiutato, i passi e il pannello giusto con un clic.
struct LocalNetworkNotice: View {
    let refused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if refused {
                Text("Serve la rete locale").font(.callout.weight(.semibold))
                Text("Premi «Consenti». Se hai rifiutato: Impostazioni → Rete locale → attiva «Cartuccia». Poi mi collego da sola.")
                    .font(.caption).opacity(0.75).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                Button("Apri Impostazioni") { LocalNetwork.openSettings() }
            } else {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Premi «Consenti»").font(.callout.weight(.semibold)) }
                Text("macOS ti chiede di usare la rete locale: poi mi collego da sola.")
                    .font(.caption).opacity(0.75).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(.primary)
    }
}
