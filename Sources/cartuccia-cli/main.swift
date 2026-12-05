// cartuccia-cli — prova ADBKit e CartucciaCore sul Thor reale, senza interfaccia grafica.
import Foundation
import ADBKit
import CartucciaCore

func fail(_ msg: String) -> Never {
    FileHandle.standardError.write(Data(("errore: " + msg + "\n").utf8))
    exit(1)
}

func describe(_ e: Error) -> String { (e as? LocalizedError)?.errorDescription ?? "\(e)" }

func fmtSize(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

func device() -> ADBClient {
    let serial = ProcessInfo.processInfo.environment["CARTUCCIA_SERIAL"]
    do {
        let ready = try ADBServer.devices().filter({ $0.isReady && $0.mayBeThor() })
        if let s = serial {
            guard ready.contains(where: { $0.serial == s }) else { fail("dispositivo \(s) non pronto") }
            return ADBClient(serial: s)
        }
        guard let d = ready.first else { fail(ADBError.deviceNotFound("").errorDescription!) }
        return ADBClient(serial: d.serial)
    } catch { fail(describe(error)) }
}

/// Progresso su una riga, con velocità.
func progressPrinter(_ label: String) -> TransferProgress {
    let start = Date()
    nonisolated(unsafe) var last = Date.distantPast
    return { done, total in
        let now = Date()
        if now.timeIntervalSince(last) > 0.25 || done == total {
            last = now
            let sec = max(now.timeIntervalSince(start), 0.001)
            let pct = total > 0 ? Double(done) / Double(total) * 100 : 100
            let line = String(format: "\r%@ %5.1f%%  %@ / %@  %@/s   ", label, pct,
                              fmtSize(done), fmtSize(total), fmtSize(Int64(Double(done) / sec)))
            FileHandle.standardError.write(Data(line.utf8))
        }
        return true
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else {
    print("""
    uso: cartuccia-cli <comando>
      devices                 elenca i dispositivi
      watch                   segue collegamento/scollegamento (Ctrl-C per uscire)
      info                    memorie e spazio libero
      ls <cartella>           elenca (sync LIS2)
      stat <percorso>
      push <file-mac> <percorso-thor>
      pull <percorso-thor> <file-mac>
      mkdir <percorso>  |  mv <da> <a>  |  rm <percorso>
      shell <comando>
      detect <file…>          riconosce la console dei file locali
      bench <cartella>        misura il tempo di elenco
    variabile CARTUCCIA_SERIAL per scegliere il dispositivo
    """)
    exit(0)
}

do {
    switch cmd {
    case "exts":      // tutte le estensioni conosciute (per i tipi di file accettati dall'app)
        var e = Set(RuleSet.default.systems.flatMap { $0.extensions.map { $0.lowercased() } })
        e.formUnion(ConversionConfig.default.rules.flatMap { $0.inputs })
        e.formUnion(["zip", "7z", "rar", "m3u", "cue", "gdi"])
        print(e.sorted().joined(separator: "\n"))
    case "save":   // save <file.sav|.srm|.dsv>…  (riepilogo del salvataggio Pokémon)
        for f in args.dropFirst() {
            if let d = FileManager.default.contents(atPath: f), let s = PokemonSave.summary(d, officialTitle: true) {
                print("Gen \(s.generation)\t\(s.line)\t\(f)")
            } else { print("non riconosciuto\t\(f)") }
        }
    case "apk":   // apk <AndroidManifest.xml binario>…  (pacchetto e versione)
        for f in args.dropFirst() {
            if let d = FileManager.default.contents(atPath: f), let m = AXML.manifest(d) {
                print("\(m.package)\t\(m.versionCode.map(String.init) ?? "?")\t\(m.versionName ?? "?")\t\(f)")
            } else { print("?\t\(f)") }
        }
    case "lbmatch":   // lbmatch <Metadata.xml> <console> <nome rom>…
        guard args.count >= 4, let platform = LaunchBoxDB.platforms[args[2]],
              let stream = InputStream(fileAtPath: args[1]) else { print("uso: lbmatch <xml> <console> <rom>…"); exit(1) }
        let t0 = Date()
        let idx = LaunchBoxDB.buildIndex(stream: stream, platforms: [platform])
        let games = idx[platform] ?? []
        print("\(games.count) giochi con immagini per \(platform) in \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
        for rom in args[3...] {
            for g in LaunchBoxDB.match(romBase: rom, in: games) {
                print("\(rom) → \(g.name): " + g.images.prefix(4).map { "\($0.type)=\($0.file)" }.joined(separator: ", "))
            }
        }
    case "wifi":      // attiva ADB via Wi‑Fi dal cavo e si collega
        let c = device()
        guard let ip = try c.wifiAddress() else { print("Il dispositivo non è collegato a una rete Wi‑Fi"); exit(1) }
        print("IP: \(ip)")
        print(try c.enableTCPIP())
        Thread.sleep(forTimeInterval: 2)
        print(try ADBServer.connectNetwork(ip))
    case "connect":
        print(try ADBServer.connectNetwork(args[1]))
    case "disconnect":
        print(try ADBServer.disconnectNetwork(args[1]))
    case "pair":      // pair <ip:porta> <codice>
        print(try ADBServer.pair(address: args[1], code: args[2]))
    case "mdns":
        for m in try ADBServer.mdnsServices() { print(m.name, m.type, m.address) }
    case "devices":
        for d in try ADBServer.devices() {
            print("\(d.serial)\t\(d.state.rawValue)\t\(d.displayName)")
        }
    case "watch":
        let tracker = DeviceTracker()
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            for await ev in tracker.events() {
                let t = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
                switch ev {
                case .devices(let l):
                    print("[\(t)] " + (l.isEmpty ? "nessun dispositivo"
                        : l.map { "\($0.displayName) (\($0.serial)) = \($0.state.rawValue)" }.joined(separator: ", ")))
                case .serverError(let e):
                    print("[\(t)] server adb: \(e)")
                }
            }
            sem.signal()
        }
        sem.wait()
    case "info":
        let c = device()
        print("Modello: \(try c.property("ro.product.model"))  Android \(try c.property("ro.build.version.release"))")
        for v in try c.volumes() {
            let s = try c.storageInfo(v.path)
            print("\(v.name) \(v.path): \(fmtSize(s.used)) usati, \(fmtSize(s.free)) liberi su \(fmtSize(s.total))")
        }
    case "ls":
        guard args.count >= 2 else { fail("manca la cartella") }
        let items = try device().list(args[1]).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        for e in items {
            print("\(e.isDirectory ? "d" : "-") \(fmtSize(e.size).padding(toLength: 10, withPad: " ", startingAt: 0)) \(df.string(from: e.modified))  \(e.name)\(e.isDirectory ? "/" : "")")
        }
        print("\(items.count) elementi")
    case "axml":
        // cartuccia-cli axml <file.xml binario>: elementi e attributi (diagnosi delle icone)
        guard args.count >= 2, let d = FileManager.default.contents(atPath: args[1]) else { fail("manca il file") }
        for e in AXML.elements(d) {
            print(String(repeating: "  ", count: e.depth) + e.name, e.attrs.map { String(format: "%@[%08x]=t%02x:%08x %@", $0.name, $0.resID, $0.dataType, $0.data, $0.string ?? "") })
        }
    case "apkremote":
        // cartuccia-cli apkremote <url|file>: pacchetto, versionCode e firma di un APK (via Range, senza scaricarlo tutto)
        guard args.count >= 2 else { fail("manca l'indirizzo") }
        let reader: ApkInspect.Reader = args[1].hasPrefix("http") ? ApkInspect.HTTPReader(URL(string: args[1])!)
            : ApkInspect.FileReader(URL(fileURLWithPath: args[1]))
        let sem = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var out = ""
        Task.detached {
            do { let i = try await ApkInspect.inspect(reader); out = "\(i.package) | \(i.versionName ?? "?") | \(i.versionCode.map(String.init) ?? "?") | firma \(i.signature ?? "?")" }
            catch { out = "errore: \(error)" }
            sem.signal()
        }
        sem.wait()
        print(out)
    case "apkinfo":
        // cartuccia-cli apkinfo <AndroidManifest.xml> <resources.arsc>: nome e icona di un'app (lettura)
        guard args.count >= 3, let m = FileManager.default.contents(atPath: args[1]) else { fail("servono manifest e arsc") }
        var t = FileManager.default.contents(atPath: args[2]).flatMap { ARSC($0) }
        for extra in args.dropFirst(3) where extra.hasPrefix("0x") {
            if let id = UInt32(extra.dropFirst(2), radix: 16) { print(extra, t?.entries(id).map { "\($0.density) \($0.value)" } ?? [], "→", t?.resolve(id, preferBitmap: true) as Any) }
        }
        for extra in args.dropFirst(3) where !extra.hasPrefix("0x") { if let d = FileManager.default.contents(atPath: extra), let x = ARSC(d) { t?.merge(x) } }
        let r = ApkResources.read(manifest: m, arsc: t, fetch: { _ in nil })
        print("nome:", r.label ?? "—"); print("icona:", r.icon.map { "\($0)" } ?? "—")
        if let app = AXML.elements(m).first(where: { $0.name == "application" }), let ia = app.attr("icon", res: 0x0101_0002), let t {
            print(String(format: "id icona %08x", ia.data))
            for e in t.entries(ia.data) { print("  dens \(e.density) \(e.value)") }
        }
    case "integrity":
        // cartuccia-cli integrity <cartella>: controllo d'integrità (sola lettura) dei file di gioco
        guard args.count >= 2 else { fail("manca la cartella") }
        let c = device()
        for e in try c.list(args[1]).filter({ !$0.isDirectory }).sorted(by: { $0.name < $1.name }) {
            let ext = (e.name as NSString).pathExtension
            let out = try c.run(RomIntegrity.readCommand(path: e.path, size: e.size, ext: ext))
            let r = RomIntegrity.parseRead(out)
            print("\(RomIntegrity.check(ext: ext, head: r.head, tail: r.tail, fileSize: e.size))  \(e.name)")
        }
    case "stat":
        guard args.count >= 2 else { fail("manca il percorso") }
        if let e = try device().stat(args[1]) {
            print("\(e.path)  \(e.kind)  \(fmtSize(e.size)) (\(e.size) byte)  modificato \(e.modified)")
        } else {
            print("non esiste")
        }
    case "push":
        guard args.count >= 3 else { fail("uso: push <file-mac> <percorso-thor>") }
        let url = URL(fileURLWithPath: args[1])
        let start = Date()
        try device().push(url, to: args[2], existing: .fail, progress: progressPrinter(url.lastPathComponent))
        let sec = Date().timeIntervalSince(start)
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        print("\nOK in \(String(format: "%.2f", sec)) s — \(fmtSize(Int64(Double(size) / max(sec, 0.001))))/s")
    case "pull":
        guard args.count >= 3 else { fail("uso: pull <percorso-thor> <file-mac>") }
        let start = Date()
        let dest = URL(fileURLWithPath: args[2])
        try device().pull(args[1], to: dest, progress: progressPrinter(RemotePath.name(args[1])))
        let sec = Date().timeIntervalSince(start)
        let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
        print("\nOK in \(String(format: "%.2f", sec)) s — \(fmtSize(Int64(Double(size) / max(sec, 0.001))))/s")
    case "mkdir":
        guard args.count >= 2 else { fail("manca il percorso") }
        try device().makeDirectory(args[1]); print("OK")
    case "mv":
        guard args.count >= 3 else { fail("uso: mv <da> <a>") }
        try device().move(args[1], to: args[2]); print("OK")
    case "rm":
        guard args.count >= 2 else { fail("manca il percorso") }
        print("Eliminare \(args[1]) dal dispositivo? Scrivi «si» per confermare: ", terminator: "")
        guard readLine()?.lowercased() == "si" else { print("annullato"); exit(0) }
        try device().remove(args[1]); print("OK")
    case "shell":
        let r = try device().shell(args.dropFirst().joined(separator: " "))
        print(r.output, terminator: "")
        exit(r.exitCode)
    case "detect":
        let rules = RulesStore.load()
        let det = Detector(rules: rules)
        for f in Detector.expand(args.dropFirst().map { URL(fileURLWithPath: $0) }) {
            let d = det.detect(f.url, size: f.size)
            let names = d.candidates.map { rules.displayName($0) }.joined(separator: " | ")
            print("\(f.url.lastPathComponent)\t\(names.isEmpty ? "?" : names)\t\(d.note)")
        }
    case "bench":
        guard args.count >= 2 else { fail("manca la cartella") }
        let c = device()
        let t0 = Date()
        let n = try c.list(args[1]).count
        print("\(n) elementi in \(String(format: "%.0f", Date().timeIntervalSince(t0) * 1000)) ms")
    default:
        fail("comando sconosciuto: \(cmd)")
    }
} catch {
    fail(describe(error))
}
