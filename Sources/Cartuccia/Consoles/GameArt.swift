import Foundation
import AppKit
import SwiftUI
import CoreImage
import ADBKit
import CartucciaCore

/// Da dove arriva l'immagine di un gioco.
/// Ruolo dell'immagine: icona nella griglia, logo e sfondo nel pannello Gioco.
enum ArtRole: String, CaseIterable, Identifiable, Sendable {
    case icon, logo, hero
    var id: String { rawValue }
    var suffix: String { self == .icon ? "" : "#" + rawValue }
    var label: String {
        switch self {
        case .icon: return L("Icona")
        case .logo: return L("Logo")
        case .hero: return L("Sfondo")
        }
    }
}

enum ArtSource: Codable, Hashable, Sendable {
    case online(kind: String, name: String)   // libretro-thumbnails (Thumbnails.Kind.rawValue)
    case cocoon(path: String)                 // immagine già sul Thor in /sdcard/Cocoon/downloaded_media
    case custom(file: String)                 // immagine scelta dal Mac (copiata nella cartella dati)
    case web(provider: String, kind: String, url: String)   // LaunchBox, SteamGridDB

    var label: String {
        switch self {
        case .online(let k, _): return Thumbnails.Kind(rawValue: k)?.label ?? "Online"
        case .cocoon(let p):
            let type = RemotePath.name(RemotePath.parent(p))
            return L("Cocoon · \(type)")
        case .custom: return L("Dal Mac")
        case .web(let p, let k, _): return "\(p) · \(Self.kindName(k))"
        }
    }

    /// Nome del tipo d'immagine: `kind` è un identificatore (salvato in copertine.json), si traduce solo qui.
    static func kindName(_ kind: String) -> String {
        kind == "Cartuccia" ? L("Cartuccia del gioco") : LD(kind)      // «Cartuccia» da sola è il nome dell'app
    }
}

/// Immagini dei giochi: online (libretro-thumbnails), da Cocoon o scelte dall'utente, con le cornici
/// a cartuccia/disco dei pacchetti "icon overlays" di Cocoon (es. Cartricon) già presenti sul Thor.
@MainActor
final class GameArtStore: ObservableObject {
    static let shared = GameArtStore()

    /// Icone pronte (immagine + cornice) per "sistema/rom".
    @Published private(set) var icons: [String: NSImage] = [:]
    @Published var preferOnline = UserDefaults.standard.object(forKey: "artPreferOnline2") as? Bool ?? false {
        didSet { UserDefaults.standard.set(preferOnline, forKey: "artPreferOnline2"); resetIcons() }
    }
    @Published var useFrames = UserDefaults.standard.object(forKey: "artUseFrames") as? Bool ?? true {
        didSet { UserDefaults.standard.set(useFrames, forKey: "artUseFrames"); resetIcons() }
    }
    @Published private(set) var overlayPacks: [String: Set<String>] = [:]   // pacchetto → piattaforme
    @Published var overlayPackID: String? = UserDefaults.standard.string(forKey: "overlayPack") {
        didSet { UserDefaults.standard.set(overlayPackID, forKey: "overlayPack"); resetIcons() }
    }

    /// sistema → nome ROM (minuscolo) → tipo → percorso sul Thor
    private var cocoonIndex: [String: [String: [String: String]]] = [:]
    private var onlineIndex: [String: [String]] = [:]          // repo → nomi delle copertine
    private var onlineIndexLoading = Set<String>()
    private var requested = Set<String>()
    private var choices: [String: ArtSource] = [:]
    private var frames: [String: (mask: CIImage, overlay: CIImage, window: CGRect)] = [:]
    private var framesRequested = Set<String>()
    private(set) var serial: String?
    /// La prima scansione delle immagini di Cocoon è finita (la schermata di avvio aspetta questo).
    @Published private(set) var scanned = false
    private let ciContext = CIContext()

    static let cocoonRoots = ["/sdcard/Cocoon/downloaded_media", "/sdcard/ES-DE/downloaded_media"]
    static let cocoonPreferred = ["icon", "covers", "cover", "boxart", "box2dfront", "hero", "screenshots", "titlescreens"]

    static var cacheDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.senzanomenero.cartuccia/arte", isDirectory: true)
    }
    static var customDirectory: URL { RulesStore.directory.appendingPathComponent("Copertine", isDirectory: true) }
    static var choicesURL: URL { RulesStore.directory.appendingPathComponent("copertine.json") }

    init() {
        if let d = try? Data(contentsOf: Self.choicesURL),
           let c = try? JSONDecoder().decode([String: ArtSource].self, from: d) { choices = c }
    }

    static func key(_ system: String, _ romBase: String) -> String { "\(system.lowercased())/\(romBase.lowercased())" }

    /// `wipeDisk`: anche le icone pronte salvate (quando cambia lo stile: cornici, pacchetto, preferenza).
    private func resetIcons(wipeDisk: Bool = true) {
        icons = [:]
        requested = []
        diskIcons = [:]
        if wipeDisk { try? FileManager.default.removeItem(at: Self.readyDirectory) }
    }

    // MARK: icone pronte su disco (all'avvio si vedono subito, poi si aggiornano in silenzio se cambiano)

    private var diskIcons: [String: NSImage] = [:]

    /// «-2»: cornice riempita solo nella finestra della maschera (le icone pronte precedenti non valgono più).
    static var readyDirectory: URL { cacheDirectory.appendingPathComponent("icone-pronte-2", isDirectory: true) }

    static func readyFile(_ key: String) -> URL {
        let h = key.utf8.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        return readyDirectory.appendingPathComponent(String(h, radix: 16) + ".png")
    }

    static func saveReady(_ img: NSImage, key: String) {
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? FileManager.default.createDirectory(at: readyDirectory, withIntermediateDirectories: true)
        try? png.write(to: readyFile(key))
    }

    // MARK: scansione del Thor (immagini di Cocoon e cornici)

    func scan(client: ADBClient) async {
        serial = client.serial
        let script = Self.cocoonRoots.map { "find \(AndroidShell.quote($0)) -type f \(AndroidShell.skipNewlines) 2>/dev/null" }.joined(separator: "; ")
            + "; find /sdcard/Cocoon/assets/icon_overlays -path '*/icon_overlays/*/mask.png' \(AndroidShell.skipNewlines) 2>/dev/null; exit 0"
        guard let out = try? await client.background({ try $0.run(script) }) else { return }
        var idx: [String: [String: [String: String]]] = [:]
        var packs: [String: Set<String>] = [:]
        let exts: Set<String> = ["png", "jpg", "jpeg", "webp"]
        for line in out.split(separator: "\n").map(String.init) {
            if line.hasPrefix("/sdcard/Cocoon/assets/icon_overlays/") {
                // …/icon_overlays/<pacchetto>/icon_overlays/<piattaforma>/mask.png
                let c = line.split(separator: "/").map(String.init)
                if c.count >= 7 { packs[c[4], default: []].insert(c[c.count - 2].lowercased()) }
                continue
            }
            guard let root = Self.cocoonRoots.first(where: { line.hasPrefix($0 + "/") }) else { continue }
            let rel = line.dropFirst(root.count + 1).split(separator: "/").map(String.init)
            guard rel.count == 3, exts.contains((rel[2] as NSString).pathExtension.lowercased()) else { continue }
            var base = (rel[2] as NSString).deletingPathExtension
            if let r = base.range(of: "__cocoon") { base = String(base[..<r.lowerBound]) }
            idx[rel[0].lowercased(), default: [:]][base.lowercased(), default: [:]][rel[1].lowercased()] = line
        }
        defer { if !scanned { scanned = true } }
        let changed = idx != cocoonIndex
        cocoonIndex = idx
        if packs != overlayPacks { overlayPacks = packs }
        saveScanSnapshot(serial: client.serial, index: idx, packs: packs)
        reconcileWithCocoon()
        guard changed || overlayPackID == nil else { return }
        if overlayPackID == nil || packs[overlayPackID!] == nil {
            overlayPackID = packs.keys.first { $0.lowercased().contains("cartricon") } ?? packs.max { $0.value.count < $1.value.count }?.key
        }
        resetIcons(wipeDisk: false)
    }

    // MARK: istantanea dell'ultima scansione (avvio rapido)

    private struct ScanSnapshot: Codable { var index: [String: [String: [String: String]]]; var packs: [String: Set<String>] }
    nonisolated private static func scanSnapshotURL(_ serial: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.senzanomenero.cartuccia/libreria", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(serial.replacingOccurrences(of: "/", with: "_") + "-immagini.json")
    }

    private func saveScanSnapshot(serial: String, index: [String: [String: [String: String]]], packs: [String: Set<String>]) {
        let snap = ScanSnapshot(index: index, packs: packs)
        Task.detached { if let d = try? JSONEncoder().encode(snap) { try? d.write(to: Self.scanSnapshotURL(serial), options: .atomic) } }
    }

    /// Indice delle immagini di Cocoon dell'ultima volta: l'avvio non aspetta la scansione (che poi lo aggiorna).
    func restoreScanSnapshot(serial: String) {
        guard !scanned, cocoonIndex.isEmpty,
              let d = try? Data(contentsOf: Self.scanSnapshotURL(serial)),
              let snap = try? JSONDecoder().decode(ScanSnapshot.self, from: d) else { return }
        self.serial = serial
        cocoonIndex = snap.index
        overlayPacks = snap.packs
        scanned = true
    }

    // MARK: modifiche fatte in Cocoon → Cartuccia

    /// Per ogni scelta fatta in Cartuccia: il file di Cocoon visto in quel momento (chiave «sistema/rom#ruolo»).
    /// Quando si cambia un'immagine dal menu di Cocoon, Cocoon crea un file con un NOME nuovo: se il percorso
    /// non è più quello visto, la modifica fatta sul Thor vince e la scelta di Cartuccia per quel ruolo si toglie.
    private var cocoonSeen: [String: String] = UserDefaults.standard.dictionary(forKey: "cocoonSeen") as? [String: String] ?? [:]

    private func saveSeen() { UserDefaults.standard.set(cocoonSeen, forKey: "cocoonSeen") }

    func noteCocoonState(system: String, romBase: String, role: ArtRole) {
        let k = Self.key(system, romBase) + role.suffix
        cocoonSeen[k] = CocoonSync.shared.cocoonPath(role: role, system: system, romBase: romBase) ?? ""
        saveSeen()
    }

    /// Dopo ogni scansione: riprende le immagini cambiate direttamente in Cocoon.
    private func reconcileWithCocoon() {
        var adopted: [String] = []
        for (k, _) in choices {
            let parts = k.split(separator: "#", maxSplits: 1).map(String.init)
            let role = parts.count > 1 ? (ArtRole(rawValue: parts[1]) ?? .icon) : .icon
            let sr = parts[0].split(separator: "/", maxSplits: 1).map(String.init)
            guard sr.count == 2 else { continue }
            let imgs = cocoonIndex[sr[0]]?[sr[1]] ?? [:]
            let now: String? = {
                switch role {
                case .icon: return imgs["icon"]
                case .logo: return Self.cocoonLogoTypes.compactMap { imgs[$0] }.first
                case .hero: return Self.cocoonHeroTypes.compactMap { imgs[$0] }.first
                }
            }()
            guard let now else { continue }
            if let seen = cocoonSeen[k] {
                if !seen.isEmpty && seen != now {
                    // Cambiata sul Thor: vale quella di Cocoon.
                    choices[k] = nil
                    cocoonSeen[k] = nil
                    adopted.append(k)
                }
            } else {
                cocoonSeen[k] = now   // scelte fatte prima di questa funzione: da ora si controllano
            }
        }
        saveSeen()
        guard !adopted.isEmpty else { return }
        try? JSONEncoder().encode(choices).write(to: Self.choicesURL)
        for k in adopted {
            let base = String(k.split(separator: "#").first ?? "")
            if !k.contains("#") {
                icons[base] = nil; diskIcons[base] = nil; requested.remove(base)
                try? FileManager.default.removeItem(at: Self.readyFile(base))
            } else {
                roleImages[k] = nil; roleRequested.remove(k); roleMissing.remove(k)
            }
        }
        lastAdopted = adopted.count
    }

    /// Quante immagini sono state riprese da Cocoon all'ultima scansione (per un avviso discreto).
    @Published var lastAdopted = 0

    func cocoonImages(system: String, romBase: String) -> [String: String] {
        cocoonIndex[system.lowercased()]?[romBase.lowercased()] ?? [:]
    }

    /// Icona di Cocoon (quella che Cocoon mostra nella griglia con la cornice).
    func cocoonIconPath(system: String, romBase: String) -> String? {
        cocoonImages(system: system, romBase: romBase)["icon"]
    }

    // MARK: indice online

    func onlineNames(system: String) async -> [String] {
        guard let repo = Thumbnails.repos[ConsoleLibrary.systemID(system)] else { return [] }
        if let l = onlineIndex[repo] { return l }
        let cache = Self.cacheDirectory.appendingPathComponent("indice-\(repo).json")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: cache.path),
           let date = attrs[.modificationDate] as? Date, Date().timeIntervalSince(date) < 7 * 86400,
           let d = try? Data(contentsOf: cache), let l = try? JSONDecoder().decode([String].self, from: d) {
            onlineIndex[repo] = l
            return l
        }
        guard !onlineIndexLoading.contains(repo) else {
            while onlineIndexLoading.contains(repo) { try? await Task.sleep(for: .milliseconds(200)) }
            return onlineIndex[repo] ?? []
        }
        onlineIndexLoading.insert(repo)
        defer { onlineIndexLoading.remove(repo) }
        // Due chiamate all'API di GitHub: la radice del repository e la cartella Named_Boxarts.
        guard let root = await Self.githubTree("https://api.github.com/repos/libretro-thumbnails/\(repo)/git/trees/master"),
              let sha = root.first(where: { $0.path == "Named_Boxarts" })?.sha,
              let boxes = await Self.githubTree("https://api.github.com/repos/libretro-thumbnails/\(repo)/git/trees/\(sha)")
        else { return [] }
        let names = boxes.map(\.path).filter { $0.hasSuffix(".png") }.map { String($0.dropLast(4)) }
        onlineIndex[repo] = names
        try? FileManager.default.createDirectory(at: Self.cacheDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(names).write(to: cache)
        return names
    }

    private struct TreeEntry: Decodable { let path: String; let sha: String }
    private struct Tree: Decodable { let tree: [TreeEntry] }

    private static func githubTree(_ url: String) async -> [TreeEntry]? {
        guard let u = URL(string: url), let (d, r) = try? await URLSession.shared.data(from: u),
              (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return (try? JSONDecoder().decode(Tree.self, from: d))?.tree
    }

    // MARK: scelta dell'immagine

    func choice(system: String, romBase: String, role: ArtRole = .icon) -> ArtSource? {
        choices[Self.key(system, romBase) + role.suffix]
    }

    func setChoice(_ source: ArtSource?, system: String, romBase: String, role: ArtRole = .icon) {
        let k = Self.key(system, romBase)
        choices[k + role.suffix] = source
        if source == nil { cocoonSeen[k + role.suffix] = nil; saveSeen() }
        else { noteCocoonState(system: system, romBase: romBase, role: role) }
        try? FileManager.default.createDirectory(at: RulesStore.directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(choices).write(to: Self.choicesURL)
        if role == .icon {
            icons[k] = nil
            diskIcons[k] = nil
            try? FileManager.default.removeItem(at: Self.readyFile(k))
            requested.remove(k)
        } else {
            roleImages[k + role.suffix] = nil
            roleRequested.remove(k + role.suffix)
            roleMissing.remove(k + role.suffix)
        }
    }

    // MARK: logo e sfondo (pannello Gioco)

    @Published private(set) var roleImages: [String: NSImage] = [:]
    @Published private(set) var roleMissing = Set<String>()
    private var roleRequested = Set<String>()

    static let cocoonLogoTypes = ["logo", "logos", "wheel", "marquee", "clearlogo"]
    static let cocoonHeroTypes = ["hero", "heroes", "fanart", "background", "backgrounds"]
    static let cocoonShotTypes = ["screenshot_gameplay", "screenshots", "screenshot", "screenshot_title", "titlescreens"]

    /// Immagine (senza cornice) per logo o sfondo. nil = non ancora pronta o assente (`roleMissing`).
    func image(role: ArtRole, system: String, romBase: String) -> NSImage? {
        let k = Self.key(system, romBase) + role.suffix
        if let i = roleImages[k] { return i }
        guard !roleRequested.contains(k) else { return nil }
        roleRequested.insert(k)
        Task {
            if let src = await defaultSource(role: role, system: system, romBase: romBase),
               let img = await image(for: src, system: system, maxSize: role == .hero ? 2400 : 1024) {
                roleImages[k] = role == .hero ? Self.trimTransparent(img) : img
            } else {
                roleMissing.insert(k)
            }
        }
        return nil
    }

    // MARK: nome di ricerca personalizzato (per le fonti online)

    private var searchNames: [String: String] = UserDefaults.standard.dictionary(forKey: "artSearch") as? [String: String] ?? [:]

    /// Nome con cui cercare le immagini online: quello scritto dall'utente in «Immagini…», altrimenti il nome della ROM.
    func searchName(system: String, romBase: String) -> String {
        searchNames[Self.key(system, romBase)] ?? romBase
    }

    func hasCustomSearch(system: String, romBase: String) -> Bool { searchNames[Self.key(system, romBase)] != nil }

    func setSearchName(_ name: String?, system: String, romBase: String) {
        let k = Self.key(system, romBase)
        let clean = name?.trimmingCharacters(in: .whitespaces)
        searchNames[k] = (clean?.isEmpty ?? true) || clean == romBase ? nil : clean
        UserDefaults.standard.set(searchNames, forKey: "artSearch")
        // Le immagini scelte in automatico si ricalcolano con il nuovo nome.
        icons[k] = nil; diskIcons[k] = nil; requested.remove(k)
        try? FileManager.default.removeItem(at: Self.readyFile(k))
        for r in [ArtRole.logo, .hero] {
            roleImages[k + r.suffix] = nil; roleRequested.remove(k + r.suffix); roleMissing.remove(k + r.suffix)
        }
    }

    func defaultSource(role: ArtRole, system: String, romBase: String) async -> ArtSource? {
        if role == .icon { return await defaultSource(system: system, romBase: romBase) }
        if let c = choice(system: system, romBase: romBase, role: role) { return c }
        let cocoon = cocoonImages(system: system, romBase: romBase)
        let src = ArtSources.shared
        let custom = hasCustomSearch(system: system, romBase: romBase)
        let query = searchName(system: system, romBase: romBase)
        let fileName = query + ".rom"
        switch role {
        case .logo:
            if let p = Self.cocoonLogoTypes.compactMap({ cocoon[$0] }).first { return .cocoon(path: p) }
            if let s = await src.steamGridCandidates(fileName: fileName, system: system, exact: custom).first(where: { Self.kind($0) == "Logo" }) { return s }
            return await src.launchBoxCandidates(system: system, romBase: query).first { Self.kind($0) == "Logo" }
        case .hero:
            if let p = Self.cocoonHeroTypes.compactMap({ cocoon[$0] }).first { return .cocoon(path: p) }
            if let s = await src.steamGridCandidates(fileName: fileName, system: system, exact: custom).first(where: { Self.kind($0) == "Sfondo" }) { return s }
            let lb = await src.launchBoxCandidates(system: system, romBase: query)
            if let s = lb.first(where: { Self.kind($0) == "Sfondo" }) { return s }
            if let p = Self.cocoonShotTypes.compactMap({ cocoon[$0] }).first { return .cocoon(path: p) }
            return lb.first { Self.kind($0) == "Gioco" }
        case .icon:
            return nil
        }
    }

    static func kind(_ s: ArtSource) -> String? { if case .web(_, let k, _) = s { return k }; return nil }

    /// La fonte va bene per quel ruolo? (filtro di «Cambia immagine»)
    static func fits(_ s: ArtSource, role: ArtRole) -> Bool {
        switch role {
        case .icon: return true
        case .logo:
            switch s {
            case .cocoon(let p): return cocoonLogoTypes.contains(RemotePath.name(RemotePath.parent(p)).lowercased())
            case .web(_, let k, _): return k == "Logo"
            case .custom: return true
            case .online: return false
            }
        case .hero:
            switch s {
            case .cocoon(let p):
                let t = RemotePath.name(RemotePath.parent(p)).lowercased()
                return cocoonHeroTypes.contains(t) || cocoonShotTypes.contains(t)
            case .web(_, let k, _): return ["Sfondo", "Gioco", "Titolo"].contains(k)
            case .custom: return true
            case .online(let k, _): return k != Thumbnails.Kind.boxart.rawValue
            }
        }
    }

    /// Sorgente predefinita: scelta dell'utente, altrimenti online (se trovato) o Cocoon, secondo la preferenza.
    func defaultSource(system: String, romBase: String) async -> ArtSource? {
        if let c = choice(system: system, romBase: romBase) { return c }
        let cocoon = Self.cocoonPreferred.compactMap { cocoonImages(system: system, romBase: romBase)[$0] }.first
            .map { ArtSource.cocoon(path: $0) }
        if !preferOnline, let cocoon { return cocoon }
        let query = searchName(system: system, romBase: romBase)
        if let name = Thumbnails.candidates(for: query, in: await onlineNames(system: system), limit: 1).first {
            return .online(kind: Thumbnails.Kind.boxart.rawValue, name: name)
        }
        if let cocoon { return cocoon }
        // Ultima risorsa: la copertina di LaunchBox (se il database è stato scaricato), es. per Switch.
        return await ArtSources.shared.launchBoxCandidates(system: system, romBase: query).first
    }

    // MARK: immagini

    /// Immagine "piatta" (senza cornice) per una sorgente.
    func image(for source: ArtSource, system: String, maxSize: Int = 512) async -> NSImage? {
        switch source {
        case .custom(let file):
            return NSImage(contentsOfFile: file)
        case .web(_, _, let url):
            let cache = Self.cacheDirectory.appendingPathComponent("web/\(ArtSources.cacheName(url))")
            if let img = NSImage(contentsOf: cache) { return img }
            guard let u = URL(string: url),
                  let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200,
                  let img = NSImage(data: d) else { return nil }
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: cache)
            return img
        case .online(let kind, let name):
            guard let repo = Thumbnails.repos[ConsoleLibrary.systemID(system)], let k = Thumbnails.Kind(rawValue: kind),
                  let url = Thumbnails.url(repo: repo, kind: k, name: name) else { return nil }
            let cache = Self.cacheDirectory.appendingPathComponent("online/\(repo)/\(kind)/\(Thumbnails.fileName(for: name))")
            if let img = NSImage(contentsOf: cache) { return img }
            guard let (d, r) = try? await URLSession.shared.data(from: url), (r as? HTTPURLResponse)?.statusCode == 200,
                  let img = NSImage(data: d) else { return nil }
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: cache)
            return img
        case .cocoon(let path):
            guard let serial else { return nil }
            let cache = Self.cacheDirectory.appendingPathComponent(
                "cocoon/" + (path.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "x")
                + (maxSize == 512 ? "" : "-\(maxSize)") + ".png")
            if let img = NSImage(contentsOf: cache) { return img }
            let data: Data? = try? await Task.detached(priority: .utility) {
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-art-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: tmp) }
                try ADBClient(serial: serial).pull(path, to: tmp)
                return IconStore.thumbnail(of: tmp, size: maxSize)
            }.value
            guard let data, let img = NSImage(data: data) else { return nil }
            try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cache)
            return img
        }
    }

    /// Icona da mostrare per un gioco (con cornice). nil = non ancora pronta o nessuna immagine.
    func icon(system: String, romBase: String) -> NSImage? {
        let k = Self.key(system, romBase)
        if let i = icons[k] { return i }
        if !requested.contains(k) {
            requested.insert(k)
            if diskIcons[k] == nil, let d = NSImage(contentsOf: Self.readyFile(k)) { diskIcons[k] = d }
            Task {
                // Serve la scansione del Thor (immagini di Cocoon e cornici): si aspetta finché non c'è.
                for _ in 0..<100 where serial == nil { try? await Task.sleep(for: .milliseconds(200)) }
                guard let src = await defaultSource(system: system, romBase: romBase),
                      let flat = await image(for: src, system: system) else { return }
                let ready = await framed(flat, system: system)
                icons[k] = ready
                Self.saveReady(ready, key: k)
            }
        }
        return diskIcons[k]
    }

    // MARK: cornici (icon overlays di Cocoon)

    private func frame(for system: String) async -> (mask: CIImage, overlay: CIImage, window: CGRect)? {
        guard useFrames, let pack = overlayPackID, overlayPacks[pack]?.contains(system.lowercased()) == true,
              let serial else { return nil }
        let k = "\(pack)/\(system.lowercased())"
        if let f = frames[k] { return f }
        if framesRequested.contains(k) {
            for _ in 0..<50 where frames[k] == nil { try? await Task.sleep(for: .milliseconds(100)) }
            return frames[k]
        }
        framesRequested.insert(k)
        let dir = Self.cacheDirectory.appendingPathComponent("cornici/\(pack)/\(system.lowercased())", isDirectory: true)
        let mask = dir.appendingPathComponent("mask.png"), overlay = dir.appendingPathComponent("overlay.png")
        if !FileManager.default.fileExists(atPath: overlay.path) {
            let remote = "/sdcard/Cocoon/assets/icon_overlays/\(pack)/icon_overlays/\(system.lowercased())"
            _ = try? await Task.detached(priority: .utility) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let c = ADBClient(serial: serial)
                try c.pull(remote + "/mask.png", to: mask)
                try c.pull(remote + "/overlay.png", to: overlay)
            }.value
        }
        guard let m = CIImage(contentsOf: mask), let o = CIImage(contentsOf: overlay) else { return nil }
        frames[k] = (m, o, Self.window(of: m, context: ciContext))
        return frames[k]
    }

    /// Immagine dentro la cornice della console (come fa Cocoon): riempie la maschera, poi la cornice sopra.
    func framed(_ flat: NSImage, system: String) async -> NSImage {
        guard let f = await frame(for: system),
              let cg = flat.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return flat }
        let art = CIImage(cgImage: cg)
        let size = f.mask.extent.size
        // Come Cocoon: l'immagine riempie solo la «finestra» della cornice (la parte opaca della maschera),
        // non tutto il quadrato — altrimenti viene ingrandita e spostata (es. la scritta in alto tagliata).
        let win = f.window
        let k = max(win.width / art.extent.width, win.height / art.extent.height)
        var scaled = art.transformed(by: CGAffineTransform(scaleX: k, y: k))
        scaled = scaled.transformed(by: CGAffineTransform(translationX: win.midX - scaled.extent.width / 2 - scaled.extent.minX,
                                                          y: win.midY - scaled.extent.height / 2 - scaled.extent.minY))
        let alphaMask = f.mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 1), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1)])
        let masked = scaled.cropped(to: f.mask.extent).applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: alphaMask])
        let out = f.overlay.composited(over: masked)
        guard let result = ciContext.createCGImage(out, from: f.mask.extent) else { return flat }
        return NSImage(cgImage: result, size: NSSize(width: size.width, height: size.height))
    }

    // MARK: candidati per "Cambia immagine"

    struct Candidate: Identifiable {
        let source: ArtSource
        var id: ArtSource { source }
    }

    func candidates(system: String, romBase: String, query: String? = nil) async -> [Candidate] {
        var out: [Candidate] = []
        let names = Thumbnails.candidates(for: query ?? searchName(system: system, romBase: romBase),
                                          in: await onlineNames(system: system), limit: 2)
        for name in names {
            for kind in Thumbnails.Kind.allCases { out.append(Candidate(source: .online(kind: kind.rawValue, name: name))) }
        }
        let cocoon = cocoonImages(system: system, romBase: romBase)
        let order = Self.cocoonPreferred + Self.cocoonLogoTypes + Self.cocoonHeroTypes + Self.cocoonShotTypes
        for type in order + cocoon.keys.sorted() where !order.contains(type) || cocoon[type] != nil {
            if let p = cocoon[type] { out.append(Candidate(source: .cocoon(path: p))) }
        }
        // Tutte le immagini aggiunte dal Mac per questo gioco (non solo quelle scelte adesso).
        for f in customFiles(system: system, romBase: romBase) { out.insert(Candidate(source: .custom(file: f)), at: 0) }
        var seen = Set<ArtSource>()
        return out.filter { seen.insert($0.source).inserted }
    }

    /// Alternative dalle fonti aggiuntive (LaunchBox, SteamGridDB), cercate in parallelo.
    func webCandidates(system: String, romBase: String, fileName: String, query: String? = nil) async -> [Candidate] {
        let src = ArtSources.shared
        let q = query ?? searchName(system: system, romBase: romBase)
        let custom = q != romBase
        let ext = (fileName as NSString).pathExtension
        let searchFile = custom ? q + "." + (ext.isEmpty ? "rom" : ext) : fileName
        async let lb = src.launchBoxCandidates(system: system, romBase: q)
        async let sg = src.steamGridCandidates(fileName: searchFile, system: system, exact: custom)
        return (await lb + sg).map { Candidate(source: $0) }
    }

    /// Una fonte è stata attivata: le icone senza immagine possono riprovare.
    func webSourcesChanged() { requested = requested.filter { icons[$0] != nil } }

    /// Immagini del Mac salvate per un gioco (`Copertine/<sistema>/<rom>…`).
    func customFiles(system: String, romBase: String) -> [String] {
        let dir = Self.customDirectory.appendingPathComponent(system.lowercased(), isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return files.filter { ($0 as NSString).deletingPathExtension == romBase || $0.hasPrefix(romBase + " (") }
            .sorted().map { dir.appendingPathComponent($0).path }
    }

    /// Cancella un'immagine aggiunta dal Mac; i ruoli che la usavano tornano alla scelta automatica.
    func deleteCustom(_ source: ArtSource, system: String, romBase: String) {
        guard case .custom(let file) = source else { return }
        try? FileManager.default.removeItem(atPath: file)
        for r in ArtRole.allCases where choice(system: system, romBase: romBase, role: r) == source {
            setChoice(nil, system: system, romBase: romBase, role: r)
        }
    }

    /// Copia un'immagine del Mac nella cartella dati di Cartuccia e la rende la scelta per il gioco.
    func importCustom(_ url: URL, system: String, romBase: String, role: ArtRole = .icon) -> ArtSource? {
        let dir = Self.customDirectory.appendingPathComponent(system.lowercased(), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = romBase + (role == .icon ? "" : " (\(role.label.lowercased()))")
        let dest = dir.appendingPathComponent("\(name).\(url.pathExtension.isEmpty ? "png" : url.pathExtension)")
        try? FileManager.default.removeItem(at: dest)
        guard (try? FileManager.default.copyItem(at: url, to: dest)) != nil else { return nil }
        return .custom(file: dest.path)
    }

    /// Immagine quadrata (riempie il quadrato, centrata) in PNG o JPEG.
    static func squareData(_ img: NSImage, side: Int, jpeg: Bool) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let s = img.size
        let k = max(CGFloat(side) / s.width, CGFloat(side) / s.height)
        let w = s.width * k, h = s.height * k
        img.draw(in: NSRect(x: (CGFloat(side) - w) / 2, y: (CGFloat(side) - h) / 2, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: jpeg ? .jpeg : .png, properties: jpeg ? [.compressionFactor: 0.92] : [:])
    }
}

/// Icona del gioco (immagine + cornice), se c'è; altrimenti l'icona del tipo di file.
struct GameArtIcon<Fallback: View>: View {
    @ObservedObject var store = GameArtStore.shared
    let system: String
    let romBase: String
    let size: CGFloat
    @ViewBuilder let fallback: () -> Fallback

    var body: some View {
        if let img = store.icon(system: system, romBase: romBase) {
            Image(nsImage: img)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            fallback()
        }
    }
}


extension GameArtStore {
    /// Toglie i bordi trasparenti (alcuni hero PNG ne hanno): altrimenti nel pannello restano bande vuote.
    nonisolated static func trimTransparent(_ img: NSImage) -> NSImage {
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil), cg.alphaInfo != .none,
              cg.alphaInfo != .noneSkipLast, cg.alphaInfo != .noneSkipFirst else { return img }
        let n = 128
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return img }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        let px = data.bindMemory(to: UInt8.self, capacity: n * n * 4)
        var minX = n, minY = n, maxX = -1, maxY = -1
        for y in 0..<n { for x in 0..<n where px[(y * n + x) * 4 + 3] > 16 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX >= minX, maxX - minX < n - 2 || maxY - minY < n - 2 else { return img }
        // Le righe del contesto partono dall'alto nella memoria (riga 0 = in alto).
        let sx = CGFloat(cg.width) / CGFloat(n), sy = CGFloat(cg.height) / CGFloat(n)
        let rect = CGRect(x: CGFloat(minX) * sx, y: CGFloat(minY) * sy,
                          width: CGFloat(maxX - minX + 1) * sx, height: CGFloat(maxY - minY + 1) * sy).integral
        guard let cropped = cg.cropping(to: rect) else { return img }
        return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
    }
}


// MARK: - Applicare le immagini anche in Cocoon

/// Cocoon tiene le immagini in cache solo in memoria: rilegge i file quando riparte (es. al riavvio del Thor).
/// Cartuccia sostituisce il file che Cocoon già usa (stesso percorso) e tiene l'elenco delle modifiche in attesa del prossimo riavvio.
@MainActor
final class CocoonSync: ObservableObject {
    static let shared = CocoonSync()

    /// `via`: "esde" = immagine scritta nella cartella ES-DE (basta riavviare Cocoon); nil = file di Cocoon sostituito
    /// (serve svuotare la cache).
    struct Pending: Codable, Hashable { let game: String; let role: String; let path: String; var via: String? = nil }

    static let esdeRoot = "/sdcard/ES-DE/downloaded_media"
    static func esdeFolder(_ role: ArtRole) -> String {
        switch role { case .icon: return "covers"; case .hero: return "fanart"; case .logo: return "marquees" }
    }

    /// Solo immagini ES-DE in attesa: basta riavviare Cocoon, niente cache da svuotare.
    var onlyESDE: Bool { !pending.isEmpty && pending.allSatisfy { $0.via == "esde" } }

    /// Scrive l'immagine dove Cocoon la prende: sul suo file se il gioco ha una modifica manuale, altrimenti nella
    /// cartella ES-DE (per nome della ROM). Così ogni gioco usa il metodo che funziona.
    /// Con `replace` falso si aggiunge soltanto: un'immagine che c'è già non si tocca (e si risponde falso).
    @discardableResult
    func applyAuto(_ image: NSImage, role: ArtRole, system: String, romBase: String, client: ADBClient,
                   replace: Bool = true) async throws -> Bool {
        if cocoonPath(role: role, system: system, romBase: romBase) != nil {
            guard replace else { return false }
            try await apply(image, role: role, system: system, romBase: romBase, client: client)
            return true
        }
        return try await applyESDE(image, role: role, system: system, romBase: romBase, client: client, replace: replace)
    }

    /// ES-DE: `/sdcard/ES-DE/downloaded_media/<sistema>/<covers|fanart|marquees>/<rom>.png`.
    func applyESDE(_ image: NSImage, role: ArtRole, system: String, romBase: String, client: ADBClient, replace: Bool) async throws -> Bool {
        let dir = "\(Self.esdeRoot)/\(system.lowercased())/\(Self.esdeFolder(role))"
        let path = "\(dir)/\(romBase).png"
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-esde-\(UUID().uuidString).png")
        let written = try await client.background { c -> Bool in
            defer { try? FileManager.default.removeItem(at: tmp) }
            let px = image.representations.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) }
                .max { $0.width * $0.height < $1.width * $1.height } ?? image.size
            let maxSide: CGFloat = role == .hero ? 2560 : 1024
            let k = min(1, maxSide / max(px.width, px.height, 1))
            let size = NSSize(width: max(1, (px.width * k).rounded()), height: max(1, (px.height * k).rounded()))
            guard let data = Self.render(image, size: size, fit: true, jpeg: false) else {
                throw ADBError.failed(L("Non riesco a preparare l'immagine."))
            }
            try data.write(to: tmp)
            try c.run("mkdir -p \(AndroidShell.quote(dir))")
            let there = { () throws -> [String] in
                var out: [String] = []
                for ext in ["png", "jpg", "jpeg", "webp", "gif"] {
                    let f = "\(dir)/\(romBase).\(ext)"
                    if try c.run("[ -f \(AndroidShell.quote(f)) ] && echo si; true").contains("si") { out.append(f) }
                }
                return out
            }
            if !replace, try !there().isEmpty { return false }
            // Temporaneo accanto e poi al suo posto: un'interruzione non lascia un'immagine a metà.
            do {
                if replace {
                    try c.push(tmp, to: path, existing: .replace)
                    // Una sola immagine per gioco e ruolo: le versioni con altre estensioni si tolgono alla fine.
                    for old in try there() where old != path { _ = try? c.run("rm -f \(AndroidShell.quote(old))") }
                } else {
                    guard try there().isEmpty else { throw ADBError.failed("") }        // comparsa nel frattempo: resta quella
                    try c.push(tmp, to: path, existing: .fail)
                }
            } catch {
                if !replace, (try? there().isEmpty) == false { return false }
                throw error
            }
            _ = try? c.run("touch \(AndroidShell.quote(path))")
            return true
        }
        guard written else { return false }
        let p = Pending(game: "\(system)/\(romBase)", role: role.rawValue, path: path, via: "esde")
        if !pending.contains(p) { pending.append(p) }
        if bootID == nil { bootID = try? await client.background { try $0.bootID() } }
        save()
        return true
    }

    /// Riavvia solo Cocoon (basta per le immagini ES-DE).
    nonisolated static func restartCocoon(_ c: ADBClient) throws {
        _ = try? c.run("input keyevent HOME")
        Thread.sleep(forTimeInterval: 1)
        try c.run("am force-stop rip.moth.cocoonshell")
        Thread.sleep(forTimeInterval: 1)
        _ = try? c.run("am start -a android.intent.action.MAIN -c android.intent.category.HOME")
    }

    @Published var pending: [Pending] = []
    /// L'utente ha detto «più tardi»: il promemoria resta discreto finché non arriva una nuova modifica.
    @Published var snoozedCount = 0
    @Published var applyByDefault = UserDefaults.standard.object(forKey: "cocoonApply") as? Bool ?? true {
        didSet { UserDefaults.standard.set(applyByDefault, forKey: "cocoonApply") }
    }
    var bootID: String? = UserDefaults.standard.string(forKey: "cocoonPendingBoot")

    init() {
        if let d = UserDefaults.standard.data(forKey: "cocoonPending"),
           let p = try? JSONDecoder().decode([Pending].self, from: d) { pending = p }
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(pending), forKey: "cocoonPending")
        UserDefaults.standard.set(bootID, forKey: "cocoonPendingBoot")
    }

    var needsRestart: Bool { !pending.isEmpty }
    var showReminder: Bool { pending.count > snoozedCount }

    /// Percorso del file di Cocoon per quel ruolo (nil = Cocoon non ha un'immagine da sostituire).
    func cocoonPath(role: ArtRole, system: String, romBase: String) -> String? {
        // Solo i file di Cocoon (modifiche manuali): quelli della cartella ES-DE si aggiornano con applyESDE.
        let imgs = GameArtStore.shared.cocoonImages(system: system, romBase: romBase)
            .filter { $0.value.hasPrefix("/sdcard/Cocoon/") }
        switch role {
        case .icon: return imgs["icon"]
        case .logo: return GameArtStore.cocoonLogoTypes.compactMap { imgs[$0] }.first
        case .hero: return GameArtStore.cocoonHeroTypes.compactMap { imgs[$0] }.first
        }
    }

    /// Sostituisce il file di Cocoon con l'immagine scelta. Lancia un errore leggibile se qualcosa non va.
    func apply(_ image: NSImage, role: ArtRole, system: String, romBase: String, client: ADBClient) async throws {
        guard let path = cocoonPath(role: role, system: system, romBase: romBase) else { return }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-cocoon-\(UUID().uuidString)")
        try await client.background { c in
            defer { try? FileManager.default.removeItem(at: tmp) }
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            // Proporzioni dell'immagine scelta (NON quelle del file di Cocoon: un'icona 240×160 tagliava e
            //    ingrandiva) e sempre PNG con trasparenza: Cocoon stesso salva PNG anche nei file «.jpg»,
            //    e i decoder di Android riconoscono il formato dal contenuto, non dall'estensione.
            let px = image.representations.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) }
                .max { $0.width * $0.height < $1.width * $1.height } ?? image.size
            let maxSide: CGFloat = role == .hero ? 2560 : 1024
            let k = min(1, maxSide / max(px.width, px.height, 1))
            let size = NSSize(width: max(1, (px.width * k).rounded()), height: max(1, (px.height * k).rounded()))
            guard let data = Self.render(image, size: size, fit: true, jpeg: false) else {
                throw ADBError.failed(L("Non riesco a preparare l'immagine."))
            }
            let out = tmp.appendingPathComponent("new")
            try data.write(to: out)
            // Temporaneo accanto e sostituzione in un colpo solo (qui è voluta: l'ha chiesta l'utente).
            try c.push(out, to: path, existing: .replace)
            // Data di modifica = adesso: Cocoon riconosce le immagini della griglia per percorso + data,
            // con la data vecchia continuerebbe a mostrare la sua copia anche dopo il riavvio.
            _ = try? c.run("touch \(AndroidShell.quote(path))")
        }
        let p = Pending(game: "\(system)/\(romBase)", role: role.rawValue, path: path)
        if !pending.contains(p) { pending.append(p) }
        if bootID == nil { bootID = try? await client.background { try $0.bootID() } }
        save()
    }

    /// Dopo un collegamento: se il Thor si è riavviato, Cocoon ha già riletto le immagini.
    func checkBoot(client: ADBClient) async {
        guard !pending.isEmpty, let saved = bootID,
              let now = try? await client.background({ try $0.bootID() }), now != saved else { return }
        pending = []
        snoozedCount = 0
        bootID = nil
        save()
    }

    func later() { snoozedCount = pending.count }

    /// Giochi con modifiche in attesa: nome pulito e ruoli («icona, sfondo, logo»), nell'ordine di modifica.
    var games: [(game: String, title: String, roles: String)] {
        var order: [String] = []
        var roles: [String: [String]] = [:]
        for p in pending {
            if roles[p.game] == nil { order.append(p.game) }
            let label = (ArtRole(rawValue: p.role)?.label ?? p.role).lowercased()
            if !(roles[p.game] ?? []).contains(label) { roles[p.game, default: []].append(label) }
        }
        return order.map { g in
            let rom = RemotePath.name(g)
            let title = (GameNames.cleanName(rom + ".x") as NSString).deletingPathExtension
            return (g, title, roles[g, default: []].joined(separator: ", "))
        }
    }

    func isPending(system: String, romBase: String) -> Bool {
        pending.contains { $0.game == "\(system)/\(romBase)" }
    }

    func rebootNow(client: ADBClient) async throws {
        try await client.background { try $0.reboot() }
    }

    nonisolated static func render(_ img: NSImage, size: NSSize, fit: Bool, jpeg: Bool) -> Data? {
        let w = Int(size.width), h = Int(size.height)
        guard w > 0, h > 0, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        let s = img.size
        let k = fit ? min(CGFloat(w) / s.width, CGFloat(h) / s.height) : max(CGFloat(w) / s.width, CGFloat(h) / s.height)
        let dw = s.width * k, dh = s.height * k
        img.draw(in: NSRect(x: (CGFloat(w) - dw) / 2, y: (CGFloat(h) - dh) / 2, width: dw, height: dh))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: jpeg ? .jpeg : .png, properties: jpeg ? [.compressionFactor: 0.92] : [:])
    }
}

/// Promemoria nella barra in basso: immagini cambiate in attesa che Cocoon riparta.
struct CocoonSyncButton: View {
    @ObservedObject var sync = CocoonSync.shared
    @EnvironmentObject var device: DeviceManager
    @State private var show = false
    @State private var confirm = false
    @State private var error: String?
    @State private var step: String?

    func applyNow() {
        guard let c = device.client else { return }
        error = nil
        step = L("Preparo…")
        Task {
            do {
                if sync.onlyESDE {
                    step = L("Riavvio Cocoon…")
                    try await c.background { try CocoonSync.restartCocoon($0) }
                } else {
                    try await c.background { client in
                        try CocoonSync.clearCacheAndRestart(client) { s in Task { @MainActor in step = s } }
                    }
                }
                sync.markApplied()
                step = nil
                show = false
            } catch {
                step = nil
                self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            }
        }
    }

    var body: some View {
        if sync.needsRestart {
            Button { show = true } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                    Text("Cocoon: \(sync.games.count) in attesa").font(.caption.bold())
                }
                .padding(.horizontal, 7).padding(.vertical, 2)
                // indaco di Cartuccia pieno con testo bianco: leggibile sul foglio chiaro e su quello scuro
                .background(Capsule().fill(sync.showReminder ? AnyShapeStyle(Color.cartuccia) : AnyShapeStyle(Color.primary.opacity(0.08))))
                .foregroundStyle(sync.showReminder ? Color.white : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help("\(sync.games.count) \(sync.games.count == 1 ? L("gioco") : L("giochi")) con immagini da applicare in Cocoon")
            .popover(isPresented: $show, arrowEdge: .top) { panel }
            // Si apre da solo solo alla PRIMA immagine di un gruppo: le successive aggiornano il numero e basta.
            .onChange(of: sync.pending.count) { old, new in if old == 0 && new > 0 { show = true } }
        }
    }

    /// Nella veste delle schede di Cartuccia (sfondo indaco pieno, testi bianchi): il popover di sistema traslucido sul foglio
    /// chiaro era poco leggibile.
    var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                CreamGlyph(symbol: "photo.on.rectangle.angled", size: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Da applicare in Cocoon").font(.system(.headline, design: .rounded))
                    Text("\(sync.games.count) \(sync.games.count == 1 ? L("gioco") : L("giochi")) · \(sync.pending.count) \(sync.pending.count == 1 ? L("immagine") : L("immagini"))")
                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
            }
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(sync.games, id: \.game) { g in
                        HStack(spacing: 8) {
                            Text(g.title).font(.callout.weight(.semibold)).lineLimit(1)
                            Spacer(minLength: 6)
                            Text(g.roles).font(.caption).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.08)))
                    }
                }
            }
            .frame(maxHeight: 150)
            .scrollIndicators(.never)
            Text(sync.onlyESDE ? "«Applica ora» riavvia Cocoon: le immagini arrivano dalla cartella ES-DE."
                               : "«Applica ora» svuota la cache di Cocoon (non i dati) e lo riavvia.")
                .font(.caption).foregroundStyle(.white.opacity(0.6)).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).font(.caption).foregroundStyle(Color(hex: 0xFF8A8A)) }
            if let step { HStack { ProgressView().controlSize(.small); Text(step).font(.caption) } }
            HStack(spacing: 8) {
                Button { sync.later(); show = false } label: {
                    Text("Più tardi").font(.callout.weight(.semibold)).padding(.horizontal, 14).frame(height: 30)
                        .background(Capsule().fill(.white.opacity(0.12))).contentShape(Capsule())
                }
                .buttonStyle(.plain)
                Menu {
                    Button("Riavvia il Thor…") { confirm = true }
                } label: { Image(systemName: "ellipsis").font(.callout.weight(.bold)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .frame(width: 30, height: 30).background(Circle().fill(.white.opacity(0.12)))
                .help("Altro")
                Spacer()
                Button { applyNow() } label: {
                    Text("Applica ora").font(.callout.weight(.bold)).padding(.horizontal, 16).frame(height: 30)
                        .background(Capsule().fill(LinearGradient(colors: [Color(hex: 0x948AE0), Color(hex: 0x5C5294)],
                                                                  startPoint: .top, endPoint: .bottom)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(device.client == nil || step != nil)
            }
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(width: 360)
        .background(LinearGradient(colors: [Color(hex: 0x3B3180), Color(hex: 0x231C52)], startPoint: .topLeading, endPoint: .bottomTrailing))
        .environment(\.colorScheme, .dark)
        .fontDesign(.rounded)
        .confirmationDialog("Riavviare il Thor adesso?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Riavvia") {
                guard let c = device.client else { return }
                Task {
                    do { try await sync.rebootNow(client: c); show = false }
                    catch { self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
                }
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Chiudi prima un eventuale gioco aperto: quello che non è salvato si perde. Il Thor torna disponibile da solo dopo il riavvio.")
        }
    }
}


extension GameArtStore {
    /// Rettangolo opaco della maschera (coordinate Core Image, origine in basso a sinistra).
    nonisolated static func window(of mask: CIImage, context: CIContext) -> CGRect {
        let full = mask.extent
        guard let cg = context.createCGImage(mask, from: full) else { return full }
        let w = cg.width, h = cg.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = ctx.data else { return full }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let px = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 128 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        } }
        guard maxX >= minX, maxY >= minY else { return full }
        // Nella memoria la riga 0 è quella in alto; Core Image conta dal basso.
        return CGRect(x: full.minX + CGFloat(minX), y: full.minY + CGFloat(h - 1 - maxY),
                      width: CGFloat(maxX - minX + 1), height: CGFloat(maxY - minY + 1))
    }
}
