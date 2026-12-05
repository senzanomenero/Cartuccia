import SwiftUI
import ADBKit
import CartucciaCore

/// Emulatori del Thor: controlla le fonti ufficiali (`EmulatorUpdates.catalog`), scarica l'APK sul Mac e lo installa via
/// ADB con `pm install -r` (mai `-d`: dati e impostazioni restano; Android rifiuta firme diverse e versioni più vecchie).
/// Prima di proporre un aggiornamento legge, SENZA scaricarlo, manifest e firma dell'APK ufficiale (richieste Range):
/// versionCode per il confronto e firma per avvisare quando l'app sul Thor viene da un'altra fonte.
@MainActor
final class EmulatorUpdater: ObservableObject {
    static let shared = EmulatorUpdater()
    typealias E = EmulatorUpdates

    enum State: Equatable {
        case checking
        case ready(E.Verdict)
        case unavailable(String)    // nessuna fonte controllabile (o solo Play Store)
        case failed(String)
        case working(String, Double?)
        case done(String)
    }

    struct Item: Identifiable, Equatable {
        let entry: E.Entry
        var installed: E.Installed
        var state: State
        var id: String { entry.package }
        var verdict: E.Verdict? { if case .ready(let v) = state { return v } else { return nil } }
        /// Aggiornamento da fare con un clic: la Beta (se proposta) è più nuova della Stabile.
        /// Aggiornato: nessuna novità sui canali seguiti e stessa fonte.
        var isUpToDate: Bool {
            guard let v = verdict, v.otherSource == nil, v.updates.isEmpty else { return false }
            let ok: (E.Outcome?) -> Bool = { $0 == .current || $0 == .ahead }
            return ok(v.stable) || ok(v.beta)
        }
        var preferredUpdate: E.Release? {
            guard let v = verdict else { return nil }
            if case .update(let r)? = v.beta { return r }
            if case .update(let r)? = v.stable { return r }
            return nil
        }
    }

    @Published private(set) var items: [Item] = []
    @Published private(set) var lastCheck: Date?
    @Published private(set) var checking = false
    /// Installazioni dal «Catalogo disponibile» (per pacchetto).
    @Published private(set) var installing: [String: State] = [:]
    /// Emulatori con il canale Beta attivo (scelta dell'utente, per emulatore).
    @Published private(set) var betaOn: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "emulatorBetaChannel") ?? [])
    private var checkedSerial: String?
    private var releases: [String: E.Releases] = [:]

    let http = CachedHTTP(directory: BackupFolders.cache.appendingPathComponent("fonti-emulatori", isDirectory: true))
    private var infoCache: [String: ApkInspect.Info] = {
        let u = BackupFolders.cache.appendingPathComponent("fonti-emulatori/apk-info.json")
        return (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode([String: ApkInspect.Info].self, from: $0) } ?? [:]
    }()

    var updatable: [Item] { items.filter { $0.preferredUpdate != nil } }
    var busy: Bool {
        items.contains { if case .working = $0.state { return true } else { return false } }
            || installing.values.contains { if case .working = $0 { return true } else { return false } }
    }
    func item(_ pkg: String) -> Item? { items.first { $0.id == pkg } }

    func setBeta(_ pkg: String, _ on: Bool, client c: ADBClient?) {
        if on { betaOn.insert(pkg) } else { betaOn.remove(pkg) }
        UserDefaults.standard.set(betaOn.sorted(), forKey: "emulatorBetaChannel")
        if let i = items.firstIndex(where: { $0.id == pkg }) { items[i].state = .checking }
        Task { await refresh(pkg) }
    }

    /// Controlla le versioni (al massimo ogni 6 ore per lo stesso Thor, salvo `force`; la rete ha la sua cache).
    func check(_ c: ADBClient, force: Bool = false) async {
        if checking || busy { return }
        if !force, checkedSerial == c.serial, let l = lastCheck, Date().timeIntervalSince(l) < 6 * 3600 { return }
        checking = true
        defer { checking = false }
        let installed = await installedInfo(c)
        items = E.catalog.compactMap { e in installed[e.package].map { Item(entry: e, installed: $0, state: .checking) } }
        await withTaskGroup(of: Void.self) { g in
            for it in items { g.addTask { await self.refresh(it.id, force: force) } }
        }
        items.sort { rank($0) < rank($1) }
        lastCheck = Date()
        checkedSerial = c.serial
    }

    /// Stato di un emulatore: fonte (con cache) → lettura degli APK candidati → verdetto.
    private func refresh(_ pkg: String, force: Bool = false) async {
        guard let it = item(pkg) else { return }
        let e = it.entry
        switch e.source {
        case .none(let reason): set(pkg, .unavailable(reason)); return
        case .playStore: set(pkg, .unavailable(L("Si aggiorna dal Play Store"))); return
        default: break
        }
        if e.stableOnPlayStore, !betaOn.contains(pkg) {
            set(pkg, .unavailable(L("La versione Stabile si aggiorna dal Play Store"))); return
        }
        do {
            let r = try await releases(e, force: force)
            let s = await candidate(r.stable, for: e)
            let b = await candidate(r.beta, for: e)
            guard let cur = item(pkg) else { return }
            set(pkg, .ready(E.verdict(cur.installed, stable: s, beta: b, betaOn: betaOn.contains(pkg), entry: e)))
        } catch CachedHTTP.Failure.rateLimited(let until) {
            set(pkg, .failed(L("Troppi controlli: riprova dopo le \(until.formatted(date: .omitted, time: .shortened))")))
        } catch E.FetchError.notFound {
            set(pkg, .failed(L("Nessun APK adatto nell'ultima versione")))
        } catch {
            set(pkg, .failed(L("Fonte non raggiungibile")))
        }
    }

    private func releases(_ e: E.Entry, force: Bool = false) async throws -> E.Releases {
        if !force, let r = releases[e.package] { return r }
        let r = try await E.releases(for: e.source, http: http, force: force)
        releases[e.package] = r
        return r
    }

    /// Manifest e firma dell'APK ufficiale (letti a pezzi, una volta per indirizzo). Pacchetto diverso = scartato.
    private func candidate(_ r: E.Release?, for e: E.Entry) async -> E.Candidate? {
        guard let r else { return nil }
        let info = await inspect(r.apk)
        if let info, info.package != e.package { return nil }
        return E.Candidate(r, code: info?.versionCode, signature: info?.signature)
    }

    func inspect(_ url: URL) async -> ApkInspect.Info? {
        if let i = infoCache[url.absoluteString] { return i }
        guard let i = try? await ApkInspect.inspect(ApkInspect.HTTPReader(url)) else { return nil }
        infoCache[url.absoluteString] = i
        let file = BackupFolders.cache.appendingPathComponent("fonti-emulatori/apk-info.json")
        if let d = try? JSONEncoder().encode(infoCache) { try? d.write(to: file, options: .atomic) }
        return i
    }

    private func rank(_ it: Item) -> Int {
        if it.preferredUpdate != nil { return 0 }
        switch it.state {
        case .working, .done: return 0
        case .ready(let v): return v.otherSource != nil ? 1 : 2
        case .failed: return 1
        case .checking: return 3
        case .unavailable: return 4
        }
    }

    /// versionName, versionCode, data di aggiornamento e firme di tutti i pacchetti del catalogo (un solo comando).
    private func installedInfo(_ c: ADBClient) async -> [String: E.Installed] {
        let pkgs = E.catalog.map(\.package).filter(AndroidShell.isValidPackage).joined(separator: " ")
        let script = """
        for p in \(pkgs); do d=$(dumpsys package $p 2>/dev/null | grep -E 'versionName=|versionCode=|lastUpdateTime=|signatures=PackageSignatures' | head -5); [ -n "$d" ] && { echo "@@$p"; echo "$d"; }; done; exit 0
        """
        guard let out = try? await c.background({ try $0.run(script) }) else { return [:] }
        return Self.parseInstalled(out)
    }

    nonisolated static func parseInstalled(_ out: String) -> [String: E.Installed] {
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH:mm:ss"; df.locale = Locale(identifier: "en_US_POSIX")
        var r: [String: E.Installed] = [:]
        var cur = ""
        for raw in out.split(separator: "\n") {
            let l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("@@") { cur = String(l.dropFirst(2)); continue }
            guard !cur.isEmpty else { continue }
            var v = r[cur] ?? E.Installed(version: "")
            if l.hasPrefix("versionName=") { v.version = String(l.dropFirst(12)) }
            else if l.hasPrefix("versionCode=") { v.code = Int(l.dropFirst(12).prefix { $0.isNumber }) }
            else if l.hasPrefix("lastUpdateTime=") { v.updated = df.date(from: String(l.dropFirst(15))) }
            else if l.contains("signatures=PackageSignatures") { v.signatures = ApkInspect.installedSignatures(l) }
            r[cur] = v
        }
        return r.filter { !$0.value.version.isEmpty || $0.value.code != nil }
    }

    private func set(_ id: String, _ s: State) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].state = s }
    }

    // MARK: aggiornamento e installazione

    /// Aggiorna all'APK indicato (Stabile o Beta). L'emulatore, se aperto, viene chiuso da Android.
    func update(_ id: String, release rel: E.Release? = nil, client c: ADBClient) async {
        guard let it = item(id), let rel = rel ?? it.preferredUpdate else { return }
        let ok = await deliver(it.entry, rel, installed: it.installed, report: { self.set(id, $0) }, client: c)
        if ok, let i = items.firstIndex(where: { $0.id == id }) {
            if let fresh = (await installedInfo(c))[id] { items[i].installed = fresh }
            items[i].state = .done(L("Aggiornato a \(rel.version)"))
            ThorStatus.shared.objectWillChange.send()
        }
    }

    func updateAll(client c: ADBClient) async {
        for it in updatable { await update(it.id, client: c) }
    }

    /// Versione da installare per un emulatore del catalogo: la Stabile, o la Beta se è l'unica pubblicata.
    func releaseToInstall(_ e: E.Entry) async -> E.Release? {
        guard e.hasDirectAPK, let r = try? await releases(e) else { return nil }
        return r.stable ?? r.beta
    }

    /// Installa un emulatore del catalogo (dopo la conferma dell'utente).
    func install(_ e: E.Entry, release rel: E.Release, client c: ADBClient) async -> Bool {
        let ok = await deliver(e, rel, installed: nil, report: { self.installing[e.package] = $0 }, client: c)
        if ok { installing[e.package] = .done(L("Installato: \(rel.version)")) }
        return ok
    }

    /// Scarica, controlla (zip, dimensione, pacchetto, firma), copia di sicurezza se aggiorna, `pm install -r`.
    private func deliver(_ e: E.Entry, _ rel: E.Release, installed: E.Installed?,
                         report: @escaping @MainActor (State) -> Void, client c: ADBClient) async -> Bool {
        let id = e.package
        let dir = BackupFolders.cache.appendingPathComponent("apk", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let local = dir.appendingPathComponent("\(id)-\(UUID().uuidString.prefix(6)).apk")
        defer { try? FileManager.default.removeItem(at: local) }

        // 1. Scarica sul Mac
        report(.working(L("Scarico…"), 0))
        do {
            try await APKDownload.run(rel.apk, to: local) { f in Task { @MainActor in report(.working(L("Scarico…"), f)) } }
        } catch {
            report(.failed(L("Scaricamento non riuscito"))); return false
        }
        // 2. Controlli: un APK è uno zip di almeno 1 MB, con il pacchetto atteso e (se aggiorna) la stessa firma
        let head = (try? FileHandle(forReadingFrom: local).read(upToCount: 2)) ?? Data()
        let size = (try? FileManager.default.attributesOfItem(atPath: local.path)[.size] as? Int64) ?? 0
        guard head == Data([0x50, 0x4B]), size > 1_000_000 else {
            report(.failed(L("Il file scaricato non è un'app Android"))); return false
        }
        if let rs = rel.size, rs > 0, rs != size {
            report(.failed(L("Il file scaricato è incompleto"))); return false
        }
        let info = try? await ApkInspect.inspect(ApkInspect.FileReader(local))
        guard let info, info.package == id else {
            report(.failed(L("Il file scaricato è un'altra app: niente è stato installato"))); return false
        }
        if let inst = installed, let sig = info.signature, !inst.signatures.isEmpty, !inst.signatures.contains(sig) {
            report(.failed(L("Da un'altra fonte: per passare a questa va prima disinstallata (i dati si perdono)"))); return false
        }

        // 3. Copia di sicurezza della versione installata (sul Mac, Backup APK): se non riesce non si aggiorna
        if installed != nil, ApkManager.wanted(ApkManager.beforeUpdateKey) {
            report(.working(L("Copia di sicurezza…"), nil))
            guard await ApkManager.shared.backup(id, name: e.name, client: c) else {
                report(.failed(L("Copia di sicurezza non riuscita: aggiornamento fermato"))); return false
            }
        }

        // 4. Copia sul Thor e installa (mai -d)
        let remote = "/data/local/tmp/cartuccia-update.apk"
        report(.working(L("Copio sul Thor…"), 0))
        do {
            try await c.background { cl in
                try cl.push(local, to: remote, existing: .replace) { done, total in
                    let f = total > 0 ? Double(done) / Double(total) : 0
                    Task { @MainActor in report(.working(L("Copio sul Thor…"), f)) }
                    return true
                }
            }
        } catch {
            report(.failed(L("Copia sul Thor non riuscita"))); return false
        }
        report(.working(L("Installo…"), nil))
        let out = (try? await c.background { cl in
            let r = try cl.shell("pm install -r \(remote); rm -f \(remote)", timeout: 600)
            return r.output
        }) ?? "Failure [\(L("nessuna risposta"))]"
        let res = E.installMessage(out)
        if !res.ok { report(.failed(res.message)) }
        return res.ok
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
            let dir = BackupFolders.cache.appendingPathComponent("driver", isDirectory: true)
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
