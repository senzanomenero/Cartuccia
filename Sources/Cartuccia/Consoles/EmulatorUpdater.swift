import SwiftUI
import ADBKit
import CartucciaCore

/// Aggiornamenti degli emulatori del Thor: controlla le fonti ufficiali (`EmulatorUpdates.catalog`), scarica l'APK sul Mac
/// e lo installa via ADB con `pm install -r` (dati e impostazioni restano; Android rifiuta firme diverse e versioni più vecchie).
@MainActor
final class EmulatorUpdater: ObservableObject {
    static let shared = EmulatorUpdater()

    enum State: Equatable {
        case checking
        case update(EmulatorUpdates.Release)
        case current
        case newer(String)          // installata più nuova dell'ultima stabile
        case dev(String?)           // build di sviluppo; ultima stabile, se nota
        case unavailable(String)    // nessuna fonte controllabile
        case failed(String)
        case working(String, Double?)
        case done(String)
    }

    struct Item: Identifiable, Equatable {
        let entry: EmulatorUpdates.Entry
        var installed: String
        var state: State
        var id: String { entry.package }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var lastCheck: Date?
    @Published private(set) var checking = false
    private var checkedSerial: String?

    var updatable: [Item] { items.filter { if case .update = $0.state { return true } else { return false } } }
    var busy: Bool { items.contains { if case .working = $0.state { return true } else { return false } } }

    /// Controlla le versioni (al massimo ogni 6 ore per lo stesso Thor, salvo `force`).
    func check(_ c: ADBClient, force: Bool = false) async {
        if checking || busy { return }
        if !force, checkedSerial == c.serial, let l = lastCheck, Date().timeIntervalSince(l) < 6 * 3600 { return }
        checking = true
        defer { checking = false }
        let installed = await installedVersions(c)
        var list = EmulatorUpdates.catalog.compactMap { e -> Item? in
            installed[e.package].map { Item(entry: e, installed: $0, state: .checking) }
        }
        // Un solo emulatore per nome (es. due pacchetti di Azahar)
        var seen = Set<String>()
        list = list.filter { seen.insert($0.entry.name).inserted }
        items = list

        let sources = list.map(\.entry.source)
        let results = await withTaskGroup(of: (Int, Result<EmulatorUpdates.Release, Error>).self) { g in
            for (i, s) in sources.enumerated() {
                if case .none = s { continue }
                g.addTask { do { return (i, .success(try await EmulatorUpdates.latest(for: s))) } catch { return (i, .failure(error)) } }
            }
            var out: [Int: Result<EmulatorUpdates.Release, Error>] = [:]
            for await (i, r) in g { out[i] = r }
            return out
        }
        for i in items.indices {
            let it = items[i]
            if case .none(let reason) = it.entry.source { items[i].state = .unavailable(reason); continue }
            switch results[i] {
            case .success(let r):
                switch EmulatorUpdates.compare(installed: it.installed, latest: r.version) {
                case .update: items[i].state = .update(r)
                case .current: items[i].state = .current
                case .newer: items[i].state = .newer(r.version)
                case .devBuild: items[i].state = .dev(r.version)
                case .unknown: items[i].state = .dev(r.version)
                }
            case .failure(let e):
                if case EmulatorUpdates.FetchError.badResponse(let code) = e, code == 403 || code == 429 {
                    items[i].state = .failed(L("Troppi controlli: riprova più tardi"))
                } else {
                    items[i].state = .failed(L("Fonte non raggiungibile"))
                }
            case .none:
                items[i].state = .failed(L("Fonte non raggiungibile"))
            }
        }
        // Prima gli aggiornamenti, poi gli aggiornati, infine il resto
        items.sort { rank($0.state) < rank($1.state) }
        lastCheck = Date()
        checkedSerial = c.serial
    }

    private func rank(_ s: State) -> Int {
        switch s {
        case .update: 0
        case .working, .done: 0
        case .failed: 1
        case .current, .newer: 2
        case .dev: 3
        case .checking: 4
        case .unavailable: 5
        }
    }

    private func installedVersions(_ c: ADBClient) async -> [String: String] {
        let pkgs = EmulatorUpdates.catalog.map(\.package).joined(separator: " ")
        let script = """
        for p in \(pkgs); do v=$(dumpsys package $p 2>/dev/null | grep -m1 versionName= | cut -d= -f2); [ -n "$v" ] && echo "$p|$v"; done; exit 0
        """
        guard let out = try? await c.background({ try $0.run(script) }) else { return [:] }
        var r: [String: String] = [:]
        for line in out.split(separator: "\n") {
            let p = line.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if p.count == 2, !p[1].isEmpty { r[p[0]] = p[1] }
        }
        return r
    }

    private func set(_ id: String, _ s: State) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].state = s }
    }

    /// Scarica e installa l'ultima versione stabile. L'emulatore, se aperto, viene chiuso da Android.
    func update(_ id: String, client c: ADBClient) async {
        guard let it = items.first(where: { $0.id == id }), case .update(let rel) = it.state else { return }
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.senzanomenero.cartuccia/apk", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let local = dir.appendingPathComponent("\(id)-\(UUID().uuidString.prefix(6)).apk")
        defer { try? FileManager.default.removeItem(at: local) }

        // 1. Scarica sul Mac
        set(id, .working(L("Scarico…"), 0))
        do {
            try await APKDownload.run(rel.apk, to: local) { f in Task { @MainActor in self.set(id, .working(L("Scarico…"), f)) } }
        } catch {
            set(id, .failed(L("Scaricamento non riuscito"))); return
        }
        // Controllo minimo: un APK è un archivio zip di almeno 1 MB
        let head = (try? FileHandle(forReadingFrom: local).read(upToCount: 2)) ?? Data()
        let size = (try? FileManager.default.attributesOfItem(atPath: local.path)[.size] as? Int64) ?? 0
        guard head == Data([0x50, 0x4B]), size > 1_000_000 else {
            set(id, .failed(L("Il file scaricato non è un'app Android"))); return
        }

        // 2. Copia sul Thor e installa
        let remote = "/data/local/tmp/cartuccia-update.apk"
        set(id, .working(L("Copio sul Thor…"), 0))
        do {
            try await c.background { cl in
                try cl.push(local, to: remote, existing: .replace) { done, total in
                    let f = total > 0 ? Double(done) / Double(total) : 0
                    Task { @MainActor in EmulatorUpdater.shared.set(id, .working(L("Copio sul Thor…"), f)) }
                    return true
                }
            }
        } catch {
            set(id, .failed(L("Copia sul Thor non riuscita"))); return
        }
        set(id, .working(L("Installo…"), nil))
        let out = (try? await c.background { cl in
            let r = try cl.shell("pm install -r \(remote); rm -f \(remote)", timeout: 600)
            return r.output
        }) ?? "Failure [\(L("nessuna risposta"))]"
        let res = EmulatorUpdates.installMessage(out)
        if res.ok {
            if let i = items.firstIndex(where: { $0.id == id }) {
                items[i].installed = (await installedVersions(c))[id] ?? rel.version
                items[i].state = .done(L("Aggiornato a \(rel.version)"))
            }
            ThorStatus.shared.objectWillChange.send()
        } else {
            set(id, .failed(res.message))
        }
    }

    func updateAll(client c: ADBClient) async {
        for it in updatable { await update(it.id, client: c) }
    }
}

/// Scaricamento con avanzamento (delegate di URLSession).
final class APKDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let dest: URL
    private let progress: @Sendable (Double) -> Void
    private var cont: CheckedContinuation<Void, Error>?
    private var lastReport = Date.distantPast

    private init(dest: URL, progress: @escaping @Sendable (Double) -> Void) { self.dest = dest; self.progress = progress }

    static func run(_ url: URL, to dest: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let d = APKDownload(dest: dest, progress: progress)
        let session = URLSession(configuration: .default, delegate: d, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var req = URLRequest(url: url)
        req.setValue("Cartuccia", forHTTPHeaderField: "User-Agent")
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            d.cont = c
            session.downloadTask(with: req).resume()
        }
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten w: Int64, totalBytesExpectedToWrite t: Int64) {
        guard t > 0, Date().timeIntervalSince(lastReport) > 0.2 else { return }
        lastReport = Date()
        progress(Double(w) / Double(t))
    }

    func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let code = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { cont?.resume(throwing: EmulatorUpdates.FetchError.badResponse(code)); cont = nil; return }
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            cont?.resume()
        } catch { cont?.resume(throwing: error) }
        cont = nil
    }

    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { cont?.resume(throwing: error); cont = nil }
    }
}

// Scheda: `AppsCard` (AppsCard.swift), «App e aggiornamenti».


/// Driver grafici Turnip di Eden: legge quelli in `files/gpu_drivers` sul Thor e confronta il numero con l'ultima
/// versione pubblicata dallo stesso autore su GitHub (oggi: mrpurple, `MrPurple666/purple-turnip`). Solo lettura:
/// niente viene scaricato o installato (l'installazione si fa in Eden).
@MainActor
final class DriverCheck: ObservableObject {
    static let shared = DriverCheck()
    struct Status { let installed: String; let latest: String; let newer: Bool; let page: URL?; var asset: URL? = nil; var assetName: String? = nil }
    @Published private(set) var status: Status?
    @Published private(set) var working = false
    @Published var note: String?

    /// Scarica l'ultimo driver e lo AGGIUNGE nella cartella dei driver di Eden (dove c'è già quello attuale): niente si
    /// sovrascrive né si cancella. In Eden poi si sceglie: Impostazioni → GPU → Driver. Solo dopo conferma.
    func install(_ c: ADBClient) async {
        guard let st = status, let url = st.asset, let name = st.assetName.flatMap(Self.safeName), !working else { return }
        working = true
        defer { working = false }
        do {
            let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("com.senzanomenero.cartuccia/driver", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let local = dir.appendingPathComponent(name)
            let (tmp, resp) = try await URLSession.shared.download(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw ADBError.failed(L("Scaricamento non riuscito")) }
            try? FileManager.default.removeItem(at: local)
            try FileManager.default.moveItem(at: tmp, to: local)
            let head = (try? FileHandle(forReadingFrom: local).read(upToCount: 2)) ?? Data()
            guard head == Data("PK".utf8) else { throw ADBError.failed(L("Il file scaricato non è uno zip valido.")) }
            let remote = RemotePath.join(Self.edenDrivers, name)
            // un controllo che non riesce NON vale come «non c'è»: errore, e niente si scrive
            if try await c.background({ try $0.exists(remote) }) {
                note = L("\(name) è già nella cartella di Eden: sceglilo in Eden → Impostazioni → GPU → Driver.")
                return
            }
            try await c.background { try $0.push(local, to: remote, existing: .fail) }
            note = L("Fatto: \(name) è nella cartella dei driver di Eden. Ora apri Eden → Impostazioni → GPU → Driver e scegli \(st.latest).")
        } catch {
            note = L("Non riuscito: \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
        }
    }

    /// Nome del file pubblicato: solo l'ultima parte e solo caratteri innocui (arriva dalla rete).
    nonisolated static func safeName(_ raw: String) -> String? {
        let n = (raw as NSString).lastPathComponent
        guard n.range(of: #"^[A-Za-z0-9][A-Za-z0-9._ ()+-]{0,120}\.zip$"#, options: .regularExpression) != nil else { return nil }
        return n
    }

    static let edenDrivers = "/sdcard/Android/data/dev.eden.eden_emulator/files/gpu_drivers"

    static func number(_ s: String) -> Int? {
        guard let r = s.range(of: #"[Tt](\d+)"#, options: .regularExpression) else { return nil }
        return Int(s[r].dropFirst())
    }

    func check(_ c: ADBClient) async {
        let cmd = "ls \(AndroidShell.quote(Self.edenDrivers)) 2>/dev/null; true"
        let list = ((try? await c.background { try $0.run(cmd) }) ?? "")
            .split(separator: "\n").map(String.init).filter { $0.lowercased().contains("mrpurple") }
        guard let best = list.max(by: { (Self.number($0) ?? 0) < (Self.number($1) ?? 0) }), let inst = Self.number(best) else { status = nil; return }
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/MrPurple666/purple-turnip/releases?per_page=10")!)
        req.setValue("Cartuccia", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            status = Status(installed: "T\(inst)", latest: "?", newer: false, page: nil); return
        }
        let releases = arr.compactMap { r -> (Int, URL?, URL?, String?)? in
            guard (r["draft"] as? Bool) != true, (r["prerelease"] as? Bool) != true,
                  let tag = r["tag_name"] as? String, let n = Self.number(tag) else { return nil }
            let asset = (r["assets"] as? [[String: Any]])?.first { ($0["name"] as? String)?.hasSuffix(".zip") == true }
            return (n, (r["html_url"] as? String).flatMap(URL.init(string:)),
                    (asset?["browser_download_url"] as? String).flatMap(URL.init(string:)), asset?["name"] as? String)
        }
        guard let latest = releases.max(by: { $0.0 < $1.0 }) else { return }
        status = Status(installed: "T\(inst)", latest: "T\(latest.0)", newer: latest.0 > inst, page: latest.1,
                        asset: latest.2, assetName: latest.3)
    }
}
