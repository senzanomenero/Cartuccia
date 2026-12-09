import SwiftUI
import AppKit
import CryptoKit
import CartucciaCore

/// Fonti aggiuntive per le immagini dei giochi: LaunchBox Games DB (database scaricato una volta)
/// e SteamGridDB (chiave API personale).
/// Le chiavi stanno in `fonti-immagini.json` (permessi 0600) nella cartella dati di Cartuccia.
@MainActor
final class ArtSources: ObservableObject {
    static let shared = ArtSources()

    struct Keys: Codable {
        var steamGridKey = ""
        var raUser = "", raKey = ""

        init() {}
        // Lettura tollerante: i campi nuovi mancano nei file vecchi.
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            func v(_ k: CodingKeys) -> String { (try? c.decode(String.self, forKey: k)) ?? "" }
            steamGridKey = v(.steamGridKey)
            raUser = v(.raUser); raKey = v(.raKey)
        }
    }

    // MARK: RetroAchievements

    @Published private(set) var raProgress: [RetroAchievements.Progress] = []
    @Published private(set) var raError: String?
    private var raLoadedAt: Date?
    private var raLoading: Task<Void, Never>?

    var raConfigured: Bool { !keys.raUser.isEmpty && !keys.raKey.isEmpty }

    private var raLists: [Int: [RetroAchievements.GameEntry]] = [:]
    private var raGames: [Int: (Date, RetroAchievements.GameProgress)] = [:]

    /// Obiettivi del gioco (ID trovato per titolo nell'elenco della console, anche col nome inglese).
    /// nil = console non supportata, gioco non trovato o account non collegato.
    func raGame(system: String, romBase: String, force: Bool = false) async -> RetroAchievements.GameProgress? {
        guard raConfigured, let console = RetroAchievements.consoleIDs[ConsoleLibrary.systemID(system)] else { return nil }
        let user = keys.raUser.trimmingCharacters(in: .whitespaces), key = keys.raKey.trimmingCharacters(in: .whitespaces)
        if raLists[console] == nil {
            guard let u = RetroAchievements.gameListURL(console: console, user: user, key: key),
                  let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200,
                  let list = RetroAchievements.parseGameList(d) else {
                raError = L("RetroAchievements non accetta utente o chiave (o non risponde).")
                return nil
            }
            raError = nil
            raLists[console] = list
        }
        let names = [await englishName(system: system, romBase: romBase), romBase].compactMap { $0 }
        guard let game = RetroAchievements.matchGame(names: names, in: raLists[console] ?? []) else { return nil }
        if !force, let (t, g) = raGames[game.id], Date().timeIntervalSince(t) < 300 { return g }
        guard let u = RetroAchievements.gameProgressURL(game: game.id, user: user, key: key),
              let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200,
              let g = RetroAchievements.parseGameProgress(d) else { return raGames[game.id]?.1 }
        raGames[game.id] = (Date(), g)
        return g
    }

    /// Progressi dell'utente (tutti i giochi), in cache per 10 minuti.
    func loadRA(force: Bool = false) async {
        guard raConfigured else { raProgress = []; return }
        if !force, let t = raLoadedAt, Date().timeIntervalSince(t) < 600 { return }
        if let l = raLoading { await l.value; return }
        let user = keys.raUser.trimmingCharacters(in: .whitespaces), key = keys.raKey.trimmingCharacters(in: .whitespaces)
        let task = Task {
            var all: [RetroAchievements.Progress] = []
            var offset = 0
            while true {
                guard let u = RetroAchievements.progressURL(user: user, key: key, offset: offset),
                      let (d, r) = try? await URLSession.shared.data(from: u) else {
                    raError = L("RetroAchievements non risponde: controlla la connessione."); break
                }
                guard (r as? HTTPURLResponse)?.statusCode == 200, let (page, total) = RetroAchievements.parseProgress(d) else {
                    raError = L("RetroAchievements non accetta utente o chiave: controllali in Impostazioni → Fonti e account."); break
                }
                raError = nil
                all += page
                offset += page.count
                if page.isEmpty || offset >= total { break }
            }
            raProgress = all
            raLoadedAt = Date()
        }
        raLoading = task
        await task.value
        raLoading = nil
    }

    enum LaunchBoxState: Equatable {
        case missing
        case working(String)
        case ready(Date, Int)
        case failed(String)
    }

    @Published var keys = Keys() { didSet { saveKeys() } }
    @Published private(set) var launchBox: LaunchBoxState = .missing
    private var lbCache: [String: [LaunchBoxDB.Game]] = [:]

    static var keysURL: URL { RulesStore.directory.appendingPathComponent("fonti-immagini.json") }
    nonisolated static var lbDirectory: URL {
        BackupFolders.cache.appendingPathComponent("launchbox", isDirectory: true)
    }
    nonisolated static var lbInfoURL: URL { lbDirectory.appendingPathComponent("info.json") }

    struct LBInfo: Codable { let date: Date; let games: Int }

    init() {
        if let d = try? Data(contentsOf: Self.keysURL), let k = try? JSONDecoder().decode(Keys.self, from: d) { keys = k }
        Self.hideFromLog(keys)
        if let d = try? Data(contentsOf: Self.lbInfoURL), let i = try? JSONDecoder().decode(LBInfo.self, from: d) {
            launchBox = .ready(i.date, i.games)
        }
    }

    private func saveKeys() {
        Self.hideFromLog(keys)
        guard let d = try? JSONEncoder().encode(keys) else { return }
        try? PrivateFile.write(d, to: Self.keysURL)   // 0600 fin dalla creazione
    }

    /// Chiavi e nome utente non devono mai comparire nel registro diagnostico, nemmeno dentro un URL scritto per sbaglio.
    private static func hideFromLog(_ k: Keys) {
        for key in [k.steamGridKey, k.raKey] {
            let t = key.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { DiagnosticLog.shared.addSecret(t, label: "api-key") }
        }
        let user = k.raUser.trimmingCharacters(in: .whitespaces)
        if !user.isEmpty { DiagnosticLog.shared.addSecret(user, label: "user") }
    }

    var launchBoxReady: Bool { if case .ready = launchBox { return true }; return false }
    var launchBoxBusy: Bool { if case .working = launchBox { return true }; return false }

    // MARK: LaunchBox

    nonisolated static func platformFile(_ platform: String) -> URL {
        lbDirectory.appendingPathComponent(platform.replacingOccurrences(of: "/", with: "-") + ".json")
    }

    /// Scarica `Metadata.zip`, estrae l'indice delle piattaforme che Cartuccia conosce e cancella i file grandi.
    func downloadLaunchBox() {
        guard !launchBoxBusy else { return }
        launchBox = .working(L("Scarico il database LaunchBox (~110 MB)…"))
        Task {
            do {
                let (tmp, resp) = try await URLSession.shared.download(from: LaunchBoxDB.metadataURL)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw ArtSourceError.http }
                launchBox = .working(L("Preparo l'indice (circa 30 secondi)…"))
                let count = try await Task.detached(priority: .utility) { try Self.buildIndex(zip: tmp) }.value
                lbCache = [:]
                launchBox = .ready(Date(), count)
                GameArtStore.shared.webSourcesChanged()
            } catch {
                launchBox = .failed(L("Download non riuscito: controlla la connessione e riprova."))
            }
        }
    }

    nonisolated static func buildIndex(zip: URL) throws -> Int {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("cartuccia-launchbox-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work); try? fm.removeItem(at: zip) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-o", "-q", zip.path, "Metadata.xml", "-d", work.path]
        try p.run(); p.waitUntilExit()
        let xml = work.appendingPathComponent("Metadata.xml")
        guard p.terminationStatus == 0, let stream = InputStream(url: xml) else { throw ArtSourceError.unzip }
        let index = LaunchBoxDB.buildIndex(stream: stream, platforms: Set(LaunchBoxDB.platforms.values))
        try? fm.removeItem(at: lbDirectory)
        try fm.createDirectory(at: lbDirectory, withIntermediateDirectories: true)
        var total = 0
        for (platform, games) in index {
            try JSONEncoder().encode(games).write(to: platformFile(platform))
            total += games.count
        }
        try JSONEncoder().encode(LBInfo(date: Date(), games: total)).write(to: lbInfoURL)
        return total
    }

    func launchBoxGames(system: String) async -> [LaunchBoxDB.Game] {
        guard launchBoxReady, let platform = LaunchBoxDB.platforms[ConsoleLibrary.systemID(system)] else { return [] }
        if let g = lbCache[platform] { return g }
        let url = Self.platformFile(platform)
        let games = await Task.detached(priority: .utility) {
            (try? JSONDecoder().decode([LaunchBoxDB.Game].self, from: Data(contentsOf: url))) ?? []
        }.value
        lbCache[platform] = games
        return games
    }

    static let regionRank = ["Italy": 0, "Europe": 1, "World": 2, "United Kingdom": 3, "North America": 4]

    func launchBoxCandidates(system: String, romBase: String) async -> [ArtSource] {
        let games = LaunchBoxDB.match(romBase: romBase, in: await launchBoxGames(system: system))
        var out: [ArtSource] = []
        for (i, g) in games.enumerated() {
            // Per tipo: l'immagine della regione più vicina (Italia, Europa, mondo…).
            var best: [String: (Int, LaunchBoxDB.Image)] = [:]
            for img in g.images {
                let type = img.type == "Box - Front - Reconstructed" ? L("Box - Front") : img.type
                let rank = Self.regionRank[img.region ?? "World"] ?? 5
                if let cur = best[type], cur.0 <= rank { continue }
                best[type] = (rank, img)
            }
            let types = i == 0 ? LaunchBoxDB.imageTypes : ["Box - Front"]
            for t in types {
                guard let img = best[t]?.1, let u = LaunchBoxDB.imageURL(img.file) else { continue }
                out.append(.web(provider: L("LaunchBox"), kind: LaunchBoxDB.typeLabel(t), url: u.absoluteString))
            }
        }
        return out
    }

    // MARK: SteamGridDB

    private var sgCache: [String: [ArtSource]] = [:]
    /// Immagine di SteamGridDB → nome del gioco a cui appartiene.
    private var sgNames: [String: String] = [:]
    private var exactCache: [String: LaunchBoxDB.Game?] = [:]

    private func exactLaunchBox(_ title: String, system: String) async -> LaunchBoxDB.Game? {
        let k = system + "/" + title
        if let g = exactCache[k] { return g }
        let games = await launchBoxGames(system: system)
        let g = await Task.detached(priority: .utility) { LaunchBoxDB.exact(title, in: games) }.value
        if !games.isEmpty { exactCache[k] = .some(g) }
        return g
    }

    /// L'immagine è di un gioco con lo stesso titolo? (Una hack somiglia molto al gioco originale ma non è quello.)
    func isSure(_ s: ArtSource, system: String, romBase: String) async -> Bool {
        switch s {
        case .cocoon, .custom: return true
        case .online(_, let name): return CleanName.sameTitle(name, romBase)
        case .web(let provider, _, let url):
            let exact = await exactLaunchBox(romBase, system: system)
            if provider == "SteamGridDB" {
                guard let n = sgNames[url] else { return false }
                return CleanName.sameTitle(n, romBase) || exact.map { CleanName.sameTitle(n, $0.name) } == true
            }
            return exact?.images.contains { url.hasSuffix($0.file) } == true
        }
    }

    /// Nome inglese del gioco dal database LaunchBox (es. "Pokemon - Versione Bianca 2" → "Pokémon Black Version 2"):
    /// SteamGridDB trova molto meglio i titoli originali.
    func englishName(system: String, romBase: String) async -> String? {
        LaunchBoxDB.match(romBase: romBase, in: await launchBoxGames(system: system), limit: 1).first?.name
    }

    /// `exact`: il nome è stato scritto dall'utente, si cerca così com'è (niente nome inglese da LaunchBox).
    func steamGridCandidates(fileName: String, system: String? = nil, exact: Bool = false) async -> [ArtSource] {
        let key = keys.steamGridKey.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return [] }
        var term = (GameNames.cleanName(fileName) as NSString).deletingPathExtension
            .replacingOccurrences(of: " (Update)", with: "")
        if exact { term = (fileName as NSString).deletingPathExtension }
        else if let system, let en = await englishName(system: system, romBase: (fileName as NSString).deletingPathExtension) { term = en }
        if let c = sgCache[term] { return c }
        func get(_ u: URL?) async -> Data? {
            guard let u else { return nil }
            var r = URLRequest(url: u)
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            guard let (d, resp) = try? await URLSession.shared.data(for: r),
                  (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return d
        }
        guard let d = await get(SteamGridDB.searchURL(term)), let game = SteamGridDB.parseSearch(d) else { return [] }
        var out: [ArtSource] = []
        for (path, query, label, n) in SteamGridDB.kinds {
            guard let a = await get(SteamGridDB.assetsURL(path: path, query: query, gameID: game.id)) else { continue }
            for u in SteamGridDB.parseAssets(a).prefix(n) { out.append(.web(provider: L("SteamGridDB"), kind: label, url: u)); sgNames[u] = game.name }
        }
        sgCache[term] = out
        return out
    }

    nonisolated static func cacheName(_ url: String) -> String {
        let h = Insecure.SHA1.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
        let ext = URL(string: url)?.pathExtension.lowercased() ?? ""
        return h + "." + (["png", "jpg", "jpeg", "webp", "gif"].contains(ext) ? ext : "img")
    }
}

enum ArtSourceError: Error { case http, unzip }

/// Impostazioni → Immagini.
struct ArtSourcesSettingsView: View {
    @ObservedObject var sources = ArtSources.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsGrid([
                AnyView(SettingsCard(title: L("RetroAchievements"), symbol: "trophy.fill", color: ThorHome.yellow,
                             summary: L("Obiettivi nel pannello Gioco e in Salute"), index: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Serve il tuo nome utente e la «Web API Key»\n(retroachievements.org → Impostazioni → Chiavi).")
                            .font(.caption).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
                        TextField("Nome utente", text: $sources.keys.raUser).thorField()
                        PasswordField(L("Web API Key"), text: $sources.keys.raKey)
                        Spacer(minLength: 0)
                        if let e = sources.raError { Text(e).font(.caption).foregroundStyle(.red) }
                        else if !sources.raProgress.isEmpty {
                            Label("Collegato: \(sources.raProgress.count) giochi con progressi", systemImage: "checkmark.circle.fill")
                                .font(.caption).foregroundStyle(.green)
                        }
                        HStack {
                            Link("Apri la pagina delle chiavi", destination: URL(string: "https://retroachievements.org/settings")!)
                            Spacer()
                            Button("Prova") { Task { await sources.loadRA(force: true) } }
                                .disabled(!sources.raConfigured).controlSize(.small)
                        }
                        .font(.caption)
                    }
                }),
                // Accanto: SteamGridDB e LaunchBox, uno sopra l'altro.
                AnyView(VStack(spacing: 14) {
                    SettingsCard(title: L("SteamGridDB"), symbol: "photo.stack", color: ThorHome.blue,
                                 summary: L("Copertine, icone e loghi della comunità"), index: 1) {
                        VStack(alignment: .leading, spacing: 8) {
                            PasswordField(L("Chiave API"), text: $sources.keys.steamGridKey)
                            Link("Dove trovo la chiave?", destination: URL(string: "https://www.steamgriddb.com/profile/preferences/api")!)
                                .font(.caption)
                        }
                    }
                    SettingsCard(title: L("LaunchBox"), symbol: "shippingbox.fill", color: ThorHome.green,
                                 summary: L("Database delle immagini · senza account"), index: 2) {
                        LaunchBoxStatusRow().font(.caption).controlSize(.small)
                    }
                }),
            ])
        }
    }
}

struct LaunchBoxStatusRow: View {
    @ObservedObject var sources = ArtSources.shared

    var body: some View {
        HStack {
            switch sources.launchBox {
            case .missing:
                Text("Non scaricato").foregroundStyle(.secondary)
                Spacer()
                Button("Scarica database") { sources.downloadLaunchBox() }
            case .working(let s):
                ProgressView().controlSize(.small)
                Text(s).foregroundStyle(.secondary)
                Spacer()
            case .ready(let date, let n):
                Text("Pronto: \(n.formatted()) giochi · \(date.formatted(date: .abbreviated, time: .omitted))")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Aggiorna") { sources.downloadLaunchBox() }
            case .failed(let s):
                Text(s).foregroundStyle(.red)
                Spacer()
                Button("Riprova") { sources.downloadLaunchBox() }
            }
        }
    }
}


/// Pillola in vetro (Liquid Glass su macOS 26).
struct GlassPill: ViewModifier {
    @AppStorage(GlassLook.clearKey) private var clear = false
    @AppStorage(GlassLook.tintKey) private var tint = 0.0

    func body(content: Content) -> some View {
        let p = content.padding(.horizontal, 12).padding(.vertical, 7)
        if #available(macOS 26.0, *) {
            p.glassEffect(GlassLook.glass(clear: clear, tint: tint), in: Capsule())
        } else {
            p.background(.ultraThinMaterial, in: Capsule()).background(Color.black.opacity(tint), in: Capsule())
        }
    }
}

extension View { func glassPill() -> some View { modifier(GlassPill()) } }

/// Popover degli obiettivi RetroAchievements; se l'account non è collegato, chiede utente e chiave.
struct RAAchievementsView: View {
    @ObservedObject var sources = ArtSources.shared
    let system: String
    let romBase: String
    @Binding var game: RetroAchievements.GameProgress?
    @State private var loading = false
    @State private var user = ""
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !sources.raConfigured {
                login
            } else if let g = game {
                HStack {
                    VStack(alignment: .leading) {
                        Text(g.title).font(.headline)
                        Text(L("\(g.awarded)/\(g.total) obiettivi") + (g.awardedHardcore > 0 ? L(" · \(g.awardedHardcore) in hardcore") : ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link(destination: g.url) { Image(systemName: "safari") }.iconHelp(L("Apri su RetroAchievements"))
                }
                ProgressView(value: Double(g.awarded), total: Double(max(g.total, 1)))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(g.achievements) { a in row(a) }
                    }
                }
                .frame(maxHeight: 420)
            } else if loading {
                ProgressView("Cerco gli obiettivi…").frame(maxWidth: .infinity)
            } else {
                Text(sources.raError ?? L("Questo gioco non ha obiettivi su RetroAchievements (o non l'ho trovato col suo nome)."))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 360)
        .task { if game == nil && sources.raConfigured { await reload() } }
    }

    var login: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Collega RetroAchievements", systemImage: "trophy").font(.headline)
            Text("Serve il tuo nome utente e la «Web API Key» (retroachievements.org → Impostazioni → Chiavi). Restano solo su questo Mac.")
                .font(.caption).foregroundStyle(.secondary)
            TextField("Nome utente", text: $user)
            SecureField("Web API Key", text: $key)
            HStack {
                Link("Trova la chiave", destination: URL(string: "https://retroachievements.org/settings")!).font(.caption)
                Spacer()
                Button("Collega") {
                    sources.keys.raUser = user.trimmingCharacters(in: .whitespaces)
                    sources.keys.raKey = key.trimmingCharacters(in: .whitespaces)
                    Task { await reload() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(user.isEmpty || key.isEmpty)
            }
            if let e = sources.raError { Text(e).font(.caption).foregroundStyle(.red) }
        }
    }

    func reload() async {
        loading = true
        game = await sources.raGame(system: system, romBase: romBase, force: true)
        loading = false
    }

    func row(_ a: RetroAchievements.Achievement) -> some View {
        HStack(alignment: .top, spacing: 10) {
            AsyncImage(url: a.badgeURL) { img in img.resizable() } placeholder: { Color.secondary.opacity(0.2) }
                .frame(width: 40, height: 40).clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(a.title).font(.callout.bold()).foregroundStyle(a.unlocked ? .primary : .secondary)
                    Spacer()
                    Text("\(a.points)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Text(a.description).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let d = a.earnedHardcore ?? a.earned {
                    Text((a.earnedHardcore != nil ? L("Hardcore · ") : "") + d.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
        .opacity(a.unlocked ? 1 : 0.7)
    }
}
