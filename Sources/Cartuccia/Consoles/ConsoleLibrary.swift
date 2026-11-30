import Foundation
import AppKit
import SwiftUI
import ADBKit
import CartucciaCore

/// Una cartella console nella cartella ROM del Thor, con le informazioni di ES-DE (`systeminfo.txt`).
struct ConsoleFolder: Identifiable, Hashable, Sendable, Codable {
    var name: String          // nome della cartella (= id ES-DE, es. "gba")
    var path: String
    var fullName: String      // "Nintendo Game Boy Advance" (da systeminfo.txt)
    var extensions: [String]  // estensioni supportate (minuscole, senza punto)
    var games: Int            // solo i giochi (estensioni della console o convertibili)
    var size: Int64           // spazio occupato dai giochi
    var otherFiles: Int       // tutto il resto (sottocartelle, chiavi, documenti, salvataggi…)
    var updates = 0
    var dlcs = 0
    /// Console letta dal nome o dai file per le cartelle SENZA systeminfo.txt (struttura non di ES-DE). nil = la
    /// cartella ha il systeminfo.txt e il suo nome è già l'id della console.
    var systemID: String?
    var id: String { path }
    /// Id della console (ES-DE) da usare per loghi, conversioni, BIOS, avvio e Smistamento.
    var system: String { (systemID ?? name).lowercased() }

    var displayName: String { fullName.isEmpty ? name : fullName }
}

/// Elenco delle cartelle console del Thor con statistiche. Si aggiorna al collegamento e dopo i trasferimenti.
@MainActor
final class ConsoleLibrary: ObservableObject {
    static let shared = ConsoleLibrary()

    @Published private(set) var folders: [ConsoleFolder] = []
    @Published private(set) var loading = false
    /// Tutti i file gioco (anche update/DLC) delle cartelle console: per duplicati e spazio.
    @Published private(set) var gameFiles: [Duplicates.File] = []
    private(set) var root: String?
    private var byName: [String: ConsoleFolder] = [:]

    /// Per nome della cartella o per id della console (le cartelle non standard si trovano anche col loro id).
    func folder(named name: String) -> ConsoleFolder? { byName[name.lowercased()] }

    /// Id della console di una cartella (per nome): «Game Boy Advance» → «gba»; sconosciuta = il nome stesso.
    func system(forFolder name: String) -> String { byName[name.lowercased()]?.system ?? name.lowercased() }

    private func reindex(_ list: [ConsoleFolder]) {
        var map = Dictionary(list.map { ($0.name.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        // con la cartella dell'id già presente vince quella (struttura di ES-DE)
        for f in list where f.systemID != nil && map[f.system] == nil { map[f.system] = f }
        byName = map
        Self.mapLock.lock()
        Self.folderSystems = Dictionary(list.compactMap { f in f.systemID.map { (f.name.lowercased(), $0.lowercased()) } },
                                        uniquingKeysWith: { a, _ in a })
        Self.mapLock.unlock()
    }

    nonisolated(unsafe) private static var folderSystems: [String: String] = [:]
    nonisolated private static let mapLock = NSLock()
    /// Come `system(forFolder:)`, utilizzabile da qualsiasi thread (immagini online, obiettivi, LaunchBox).
    nonisolated static func systemID(_ folder: String) -> String {
        mapLock.lock(); defer { mapLock.unlock() }
        return folderSystems[folder.lowercased()] ?? folder.lowercased()
    }

    /// Vere cartelle console (hanno systeminfo.txt di ES-DE).
    var consoles: [ConsoleFolder] { folders.filter { !$0.fullName.isEmpty } }

    /// Console con almeno un gioco, in ordine di nome esteso.
    var nonEmpty: [ConsoleFolder] { consoles.filter { $0.games > 0 } }

    func load(client: ADBClient, root: String) async {
        loading = true
        defer { loading = false }
        self.root = root
        let script = LibraryScan.script(root: root)
        guard let out = try? await client.background({ try $0.run(script) }) else { return }
        let config = ConversionCenter.shared.config
        let fallback = Set(RulesStore.load().systems.flatMap { $0.extensions.map { $0.lowercased() } })
        // 1) righe raggruppate per cartella
        var raw: [(head: [String], entries: [[String]])] = []
        for line in out.split(separator: "\n").map(String.init) {
            if line.hasPrefix("D|") {
                let p = line.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
                if p.count == 4 { raw.append((p, [])) }
                continue
            }
            // "regular file|123|gba/Gioco.gba" oppure "directory|3452|nds/backup"
            let p = line.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            if p.count == 3, !raw.isEmpty { raw[raw.count - 1].entries.append([p[0], p[1], LibraryScan.relative(p[2])]) }
        }
        // 2) cartelle senza systeminfo.txt: console dal nome o dai file (niente viene spostato sul Thor)
        let infos = GameLauncher.catalog.infos
        let aliases = FolderSystems.ruleAliases(RulesStore.load())
        var list: [ConsoleFolder] = []
        var files: [Duplicates.File] = []
        for (p, entries) in raw {
            let exts = p[3].split(separator: " ")
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased() }.filter { !$0.isEmpty }
            var cur = ConsoleFolder(name: p[1], path: RemotePath.join(root, p[1]),
                                    fullName: p[2].trimmingCharacters(in: .whitespaces),
                                    extensions: Array(Set(exts)).sorted(), games: 0, size: 0, otherFiles: 0)
            if cur.fullName.isEmpty {
                let fileExts = entries.filter { $0[0].contains("regular") }
                    .map { (($0[2] as NSString).pathExtension).lowercased() }
                // dal nome; dai soli file solo se manca la cartella standard di quella console (es. «updates» con
                // dentro .nsp accanto a «switch» NON diventa una seconda Switch)
                let standard = Set(raw.filter { !$0.head[2].isEmpty }.map { $0.head[1].lowercased() })
                let byName = FolderSystems.resolve(folder: p[1], fileExtensions: [], systems: infos, aliases: aliases)
                let byFiles = byName == nil
                    ? FolderSystems.resolve(folder: p[1], fileExtensions: fileExts, systems: infos, aliases: aliases)
                        .flatMap { standard.contains($0.id) ? nil : $0 }
                    : nil
                if let info = byName ?? byFiles {
                    cur.systemID = info.id
                    cur.fullName = info.fullName
                    cur.extensions = info.extensions.sorted()
                }
            }
            let convertible = GameFilter.convertibleExtensions(for: cur.system, config: config)
            for p in entries {
                let name = (p[2] as NSString).lastPathComponent
                if name == "systeminfo.txt" { continue }
                if p[0].contains("regular"),
                   GameFilter.isGame(name, supported: cur.extensions, convertible: convertible, fallback: fallback) {
                    switch GameNames.kind(of: name) {
                    case .game: cur.games += 1
                    case .update: cur.updates += 1
                    case .dlc: cur.dlcs += 1
                    }
                    cur.size += Int64(p[1]) ?? 0
                    files.append(Duplicates.File(path: RemotePath.join(root, p[2]), folder: cur.name, size: Int64(p[1]) ?? 0))
                } else {
                    cur.otherFiles += 1
                }
            }
            list.append(cur)
        }
        list.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        folders = list
        gameFiles = files
        reindex(list)
        saveSnapshot(serial: client.serial, root: root)
    }

    // MARK: istantanea dell'ultima scansione (avvio rapido)

    private struct Snapshot: Codable { var root: String; var folders: [ConsoleFolder]; var files: [Duplicates.File] }
    nonisolated private static func snapshotURL(_ serial: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.senzanomenero.cartuccia/libreria", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(serial.replacingOccurrences(of: "/", with: "_") + ".json")
    }

    private func saveSnapshot(serial: String, root: String) {
        let snap = Snapshot(root: root, folders: folders, files: gameFiles)
        Task.detached { if let d = try? JSONEncoder().encode(snap) { try? d.write(to: Self.snapshotURL(serial), options: .atomic) } }
    }

    /// Mostra subito le console dell'ultima volta (poi `load` le aggiorna). Solo se non c'è già niente.
    func restoreSnapshot(serial: String, root: String) {
        guard folders.isEmpty,
              let d = try? Data(contentsOf: Self.snapshotURL(serial)),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: d), snap.root == root else { return }
        self.root = root
        let list = snap.folders
        folders = list
        gameFiles = snap.files
        reindex(list)
    }

    /// Il file `name` dentro la cartella console `folder` è un gioco?
    func isGame(_ name: String, inFolder folder: String) -> Bool {
        let f = self.folder(named: folder)
        return GameFilter.isGame(name, supported: f?.extensions ?? [],
                                 convertible: GameFilter.convertibleExtensions(for: f?.system ?? folder, config: ConversionCenter.shared.config),
                                 fallback: Self.ruleExtensions)
    }

    private static let ruleExtensions = Set(RulesStore.load().systems.flatMap { $0.extensions.map { $0.lowercased() } })
}

// MARK: - Icone delle console

@MainActor
final class IconStore: ObservableObject {
    static let shared = IconStore()

    @Published private(set) var images: [String: NSImage] = [:]

    // MARK: loghi ufficiali (tema «Canvas» di Siddy212, CC0, da GitHub; scaricati a richiesta, mai nel progetto)

    /// Usa i loghi ufficiali delle console come icone delle cartelle (viste grandi).
    @Published var useOfficialLogos = UserDefaults.standard.object(forKey: "officialLogos") as? Bool ?? true {
        didSet { UserDefaults.standard.set(useOfficialLogos, forKey: "officialLogos") }
    }
    /// Colore dei LOGHI (versioni di Canvas): bianco («clear») o a colori.
    enum LogoTheme: String, CaseIterable, Identifiable {
        case white, color
        var id: String { rawValue }
        var label: String { self == .white ? L("Bianco") : L("A colori") }
        var variant: String { self == .white ? "clear" : "color" }
    }
    /// Colore della CARTELLA o del BLOCCO (indipendente dal logo).
    enum IconFill: String, CaseIterable, Identifiable {
        case indigo, console, graphite, light
        var id: String { rawValue }
        var label: String {
            switch self {
            case .indigo: return L("Indaco")
            case .console: return L("Console")
            case .graphite: return L("Grafite")
            case .light: return L("Chiaro")
            }
        }
    }
    /// Forma delle icone: cartella col logo sopra o blocco (riquadro).
    enum IconShape: String, CaseIterable, Identifiable {
        case folder, block
        var id: String { rawValue }
        var label: String { self == .folder ? L("Cartella") : L("Blocco") }
    }
    private func resetLogos() { logoMemo = [:]; logos = [:]; logoRequested = []; logoWaiting = [] }

    @Published var iconShape = IconShape(rawValue: UserDefaults.standard.string(forKey: "iconShape") ?? "") ?? .folder {
        didSet { UserDefaults.standard.set(iconShape.rawValue, forKey: "iconShape"); resetLogos() }
    }
    @Published var iconFill = IconStore.initialFill() {
        didSet { UserDefaults.standard.set(iconFill.rawValue, forKey: "iconFill") }
    }
    /// Predefinito: cartella nel colore della console con il logo bianco sopra.
    @Published var logoTheme = IconStore.initialLogo() {
        didSet { UserDefaults.standard.set(logoTheme.rawValue, forKey: "logoStyle"); resetLogos() }
    }

    /// Dal vecchio tema unico («logoTheme»: folder/indigo/clear/color/dark) a contenitore + logo.
    static func initialFill() -> IconFill {
        if let f = IconFill(rawValue: UserDefaults.standard.string(forKey: "iconFill") ?? "") { return f }
        switch UserDefaults.standard.string(forKey: "logoTheme") {
        case "clear", "dark": return .console
        case "color": return .graphite
        case "folder", "indigo": return .indigo
        default: return .console
        }
    }
    static func initialLogo() -> LogoTheme {
        if let l = LogoTheme(rawValue: UserDefaults.standard.string(forKey: "logoStyle") ?? "") { return l }
        return UserDefaults.standard.string(forKey: "logoTheme") == "color" ? .color : .white
    }
    /// Logo nella versione del tema + colore del sistema (ricavato dal logo a colori) per il gradiente.
    @Published private(set) var logos: [String: (image: NSImage, color: NSColor)] = [:]
    private var logoRequested = Set<String>()
    private var logoFetching = 0
    private var logoWaiting: [String] = []

    static var logoCredit: String { L("Loghi: tema «Canvas» di Siddy212 (CC0); i marchi appartengono ai rispettivi proprietari.") }

    static var logoCache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.senzanomenero.cartuccia/loghi-canvas", isDirectory: true)
    }

    static func canvasURL(_ variant: String, _ id: String) -> URL? {
        URL(string: "https://raw.githubusercontent.com/Siddy212/canvas-es-de/main/_inc/carousel-icons-logo/\(variant)/\(id).webp")
    }

    /// Loghi già letti dal disco (non pubblicati: si leggono durante il disegno senza ridisegnare tutto).
    private var logoMemo: [String: (image: NSImage, color: NSColor)] = [:]

    func logo(for folderName: String) -> (image: NSImage, color: NSColor)? {
        let id = ConsoleLibrary.shared.system(forFolder: folderName)
        let theme = logoTheme
        if let l = logos[id] ?? logoMemo["\(id)-\(theme.rawValue)-\(iconShape.rawValue)"] { return l }
        // Dalla cache su disco subito, così all'avvio e al cambio di tema non si vede nulla di provvisorio.
        if let l = Self.cachedLogo(id, theme, trim: iconShape == .folder) {
            logoMemo["\(id)-\(theme.rawValue)-\(iconShape.rawValue)"] = l
            return l
        }
        if !logoRequested.contains(id) {
            logoRequested.insert(id)
            logoWaiting.append(id)
            pumpLogos()
        }
        return nil
    }

    /// Loghi già letti (e ritagliati): le anteprime non rileggono il disco a ogni ridisegno.
    private static var cachedMemo: [String: (image: NSImage, color: NSColor)] = [:]

    static func cachedLogo(_ id: String, _ theme: LogoTheme, trim: Bool = false) -> (image: NSImage, color: NSColor)? {
        let key = "\(id)-\(theme.rawValue)-\(trim)"
        if let m = cachedMemo[key] { return m }
        guard let r = readCachedLogo(id, theme, trim: trim) else { return nil }
        cachedMemo[key] = r
        return r
    }

    private static func readCachedLogo(_ id: String, _ theme: LogoTheme, trim: Bool) -> (image: NSImage, color: NSColor)? {
        let dir = logoCache
        guard let raw = NSImage(contentsOf: dir.appendingPathComponent("\(id)-\(theme.variant).webp")) else { return nil }
        // Sulla cartella il logo deve riempire il fronte: via i margini trasparenti dei file di Canvas.
        let img = trim ? GameArtStore.trimTransparent(raw) : raw
        let hex = (try? String(contentsOf: dir.appendingPathComponent("\(id).color"), encoding: .utf8)) ?? "505060"
        return (img, NSColor(hex: hex))
    }

    /// Al massimo 4 scaricamenti insieme; prima gli ultimi richiesti (le cartelle visibili).
    private func pumpLogos() {
        while logoFetching < 4, let id = logoWaiting.popLast() {
            logoFetching += 1
            let theme = logoTheme
            Task {
                await fetchLogo(id, theme)
                logoFetching -= 1
                pumpLogos()
            }
        }
    }

    @discardableResult
    private func showCachedLogo(_ id: String, _ theme: LogoTheme) -> Bool {
        let dir = Self.logoCache
        guard theme == logoTheme,
              let raw = NSImage(contentsOf: dir.appendingPathComponent("\(id)-\(theme.variant).webp")) else { return false }
        let img = iconShape == .folder ? GameArtStore.trimTransparent(raw) : raw
        let hex = (try? String(contentsOf: dir.appendingPathComponent("\(id).color"), encoding: .utf8)) ?? "505060"
        logos[id] = (img, NSColor(hex: hex))
        return true
    }

    private func fetchLogo(_ id: String, _ theme: LogoTheme) async {
        let dir = Self.logoCache
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("\(id)-\(theme.variant).webp")
        if !FileManager.default.fileExists(atPath: file.path) {
            guard let u = Self.canvasURL(theme.variant, id), let (data, r1) = try? await URLSession.shared.data(from: u),
                  (r1 as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else {
                logoRequested.remove(id)   // si riproverà alla prossima visualizzazione
                return
            }
            try? data.write(to: file)
        }
        // Colore del sistema dal logo a colori (una volta sola per console).
        let colorFile = dir.appendingPathComponent("\(id).color")
        if !FileManager.default.fileExists(atPath: colorFile.path) {
            var hex = "505060"
            let colorLogo = dir.appendingPathComponent("\(id)-color.webp")
            var data = try? Data(contentsOf: colorLogo)
            if data == nil, let ou = Self.canvasURL("color", id), let (d, r2) = try? await URLSession.shared.data(from: ou),
               (r2 as? HTTPURLResponse)?.statusCode == 200 {
                data = d
                try? d.write(to: colorLogo)
            }
            if let data, let c = NSImage(data: data)?.dominantColor() { hex = c.hexString }
            try? hex.write(to: colorFile, atomically: true, encoding: .utf8)
        }
        showCachedLogo(id, theme)
    }

    func clearLogos() {
        try? FileManager.default.removeItem(at: Self.logoCache)
        logoMemo = [:]
        logos = [:]
        logoRequested = []
        logoWaiting = []
    }

    private var requested = Set<String>()

    /// Cartella con le icone personali (es. `gba.png`): hanno la precedenza su tutto.
    static var userIconsDirectory: URL {
        let d = RulesStore.directory.appendingPathComponent("Icone", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static var cacheDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.senzanomenero.cartuccia/icone", isDirectory: true)
    }

    private var userMemo: [String: NSImage?] = [:]

    /// Icona personale (`Icone/<id>.png` nella cartella dati): ha la precedenza sui loghi.
    func userImage(for folderName: String) -> NSImage? {
        let id = ConsoleLibrary.shared.system(forFolder: folderName)
        if let m = userMemo[id] { return m }
        let img = userIcon(id).flatMap { NSImage(contentsOf: $0) }
        userMemo[id] = img
        return img
    }

    /// Icona per una cartella console (nome della cartella = id). `nil` = usa l'icona generica.
    func image(for folderName: String) -> NSImage? {
        let id = ConsoleLibrary.shared.system(forFolder: folderName)
        if let img = images[id] { return img }
        if !requested.contains(id) && userIcon(id) != nil {
            requested.insert(id)
            Task { load(id) }
        }
        return nil
    }

    func hasIcon(for folderName: String) -> Bool {
        let id = ConsoleLibrary.shared.system(forFolder: folderName)
        return images[id] != nil || userIcon(id) != nil
    }

    private func userIcon(_ id: String) -> URL? {
        for ext in ["png", "jpg", "jpeg", "webp", "svg"] {
            let u = Self.userIconsDirectory.appendingPathComponent("\(id).\(ext)")
            if FileManager.default.fileExists(atPath: u.path) { return u }
        }
        return nil
    }

    private func load(_ id: String) {
        if let u = userIcon(id), let img = NSImage(contentsOf: u) { images[id] = img }
    }

    /// Ridimensiona (le icone dei temi sono da 1-4 MB).
    nonisolated static func thumbnail(of url: URL, size: Int) -> Data? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: size,
                kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary)
        else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: Self.cacheDirectory)
        images = [:]
        requested = []
    }
}

/// Icona generica disegnata da Cartuccia: quadrato colorato con la sigla della console.
struct GenericConsoleIcon: View {
    let id: String
    var size: CGFloat
    @ObservedObject var store = IconStore.shared

    var body: some View {
        if store.iconShape == .folder && size >= 30 {
            // Console senza logo: la stessa cartella delle altre, con il nome scritto sopra.
            let fill = LogoTile(image: NSImage(), color: NSColor(hex: "6A5ACD"), size: size, theme: store.logoTheme,
                                shape: .folder, fill: store.iconFill == .console ? .indigo : store.iconFill).colors
            FolderShapeView(size: size, colors: fill) {
                Text(id.lowercased())
                    .font(.system(size: size * 0.17, weight: .heavy, design: .rounded))
                    .foregroundStyle(store.iconFill == .light ? Color(hex: 0x3B3473) : .white)
                    .lineLimit(1).minimumScaleFactor(0.45)
                    .padding(.horizontal, size * 0.1).padding(.top, size * 0.06)
            }
        } else {
            tile
        }
    }

    /// Blocco: il riquadro del logo (indaco) con la sigla.
    var tile: some View {
        let g = SidebarTile<EmptyView>.indigo
        return RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(LinearGradient(colors: [g.0, g.1], startPoint: .top, endPoint: .bottom))
            .overlay {
                Text(label)
                    .font(.system(size: size * (label.count > 4 ? 0.2 : 0.28), weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                    .padding(size * 0.08)
            }
            .frame(width: size, height: size)
    }

    var label: String {
        let short: [String: String] = ["megadrive": "MD", "mastersystem": "SMS", "gamegear": "GG", "dreamcast": "DC",
                                       "saturn": "SAT", "segacd": "MCD", "sega32x": "32X", "pcengine": "PCE",
                                       "pcenginecd": "PCECD", "wonderswan": "WS", "wonderswancolor": "WSC",
                                       "virtualboy": "VB", "pokemini": "MINI", "atarilynx": "LYNX", "switch": "NSW",
                                       "psvita": "VITA", "n3ds": "3DS", "atari2600": "2600", "atari7800": "7800",
                                       "atari5200": "5200", "neogeo": "NEO", "arcade": "ARC"]
        if let s = short[id.lowercased()] { return s }
        return String(id.uppercased().prefix(6))
    }

    /// Colore stabile ricavato dall'id.
    var color: Color {
        let palette: [Color] = [.blue, .purple, .pink, .red, .orange, .teal, .indigo, .green, .mint, .cyan, .brown]
        let h = id.lowercased().unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return palette[Int(h % UInt32(palette.count))]
    }
}

/// Icona di una cartella console: immagine del pacchetto se disponibile, altrimenti generica.
struct ConsoleIcon: View {
    @ObservedObject var store = IconStore.shared
    let folderName: String
    var size: CGFloat

    var body: some View {
        Group {
            if let img = store.userImage(for: folderName) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.18, style: .continuous))
            } else if let l = store.logo(for: folderName) {
                LogoTile(image: l.image, color: l.color, size: size, theme: store.logoTheme, shape: store.iconShape, fill: store.iconFill)
            } else {
                GenericConsoleIcon(id: folderName, size: size)
            }
        }
        .frame(width: size, height: size)
    }
}

/// Menu Vista → Icone delle console.
struct IconPackMenu: View {
    @ObservedObject var store = IconStore.shared

    var body: some View {
        Menu("Icone delle console") {
            Text(IconStore.logoCredit)
            Button("Riscarica i loghi") { store.clearLogos() }
            Divider()
            Button("Apri la cartella delle mie icone…") {
                NSWorkspace.shared.open(IconStore.userIconsDirectory)
            }
        }
    }
}

/// Icona di una console: logo di Canvas (bianco o a colori) su cartella o blocco nel colore scelto.
struct LogoTile: View {
    let image: NSImage
    let color: NSColor
    let size: CGFloat
    var theme: IconStore.LogoTheme = .white
    var shape: IconStore.IconShape = .block
    var fill: IconStore.IconFill = .indigo

    /// Colore del contenitore (alto, basso).
    var colors: (Color, Color) {
        let c = color.usingColorSpace(.sRGB) ?? color
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        func col(_ sat: CGFloat, _ bri: CGFloat) -> Color { Color(nsColor: NSColor(hue: h, saturation: sat, brightness: bri, alpha: 1)) }
        switch fill {
        case .indigo: return (Color(hex: 0x948AE0), Color(hex: 0x4A4185))
        case .console:
            let sat = max(s, 0.35)
            return (col(sat, 0.62), col(min(1, sat + 0.1), 0.28))
        case .graphite: return (Color(hex: 0x4A4A50), Color(hex: 0x232327))
        case .light: return (Color(hex: 0xF5F4EF), Color(hex: 0xC9C5BA))
        }
    }

    var body: some View {
        if shape == .folder && size >= 30 {
            FolderLogoIcon(image: image, size: size, colors: colors, lightFill: fill == .light)
        } else {
            tile
        }
    }

    var tile: some View {
        // Blocco indaco = lo stesso riquadro dell'icona dell'app (come Memoria interna e Cartella ROM nella barra laterale).
        let g = fill == .indigo ? SidebarTile<EmptyView>.indigo : colors
        return RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
            .fill(LinearGradient(colors: [g.0, g.1], startPoint: .top, endPoint: .bottom))
            .overlay {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(.horizontal, size * 0.12)
                    .padding(.vertical, size * 0.2)
                    .shadow(color: .black.opacity(fill == .light ? 0.15 : 0.45), radius: size * 0.03, y: size * 0.01)
            }
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .frame(width: size, height: size)
    }
}

/// Anteprime per le impostazioni delle icone delle console.
@MainActor
enum LogoThemePicker {
    /// Forma + contenitore + logo con un logo vero (GBA) se è in cache, altrimenti una «A».
    @ViewBuilder static func preview(_ t: IconStore.LogoTheme, shape: IconStore.IconShape,
                                     fill: IconStore.IconFill, size: CGFloat = 58) -> some View {
        // Esempio: Switch (rosso), così «Console» si distingue dall'indaco; GBA se lo Switch non è in cache.
        if let l = IconStore.cachedLogo("switch", t, trim: shape == .folder) ?? IconStore.cachedLogo("gba", t, trim: shape == .folder) {
            LogoTile(image: l.image, color: l.color, size: size, theme: t, shape: shape, fill: fill)
        } else {
            let tile = LogoTile(image: NSImage(), color: NSColor(hex: "6A5ACD"), size: size, theme: t, shape: shape, fill: fill)
            if shape == .folder {
                FolderShapeView(size: size, colors: tile.colors) {
                    Text("A").font(.system(size: size * 0.34, weight: .heavy)).foregroundStyle(t == .white ? Color.white : .orange).offset(y: size * 0.08)
                }
            } else {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(LinearGradient(colors: [tile.colors.0, tile.colors.1], startPoint: .top, endPoint: .bottom))
                    .overlay(Text("A").font(.system(size: size * 0.38, weight: .heavy)).foregroundStyle(t == .white ? Color.white : .orange))
                    .frame(width: size, height: size)
            }
        }
    }
}

extension NSColor {
    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }

    convenience init(hex: String) {
        let v = UInt32(hex.trimmingCharacters(in: .whitespacesAndNewlines), radix: 16) ?? 0x808080
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}

extension NSImage {
    /// Colore dominante dei pixel opachi, pesato sulla saturazione (per il gradiente dei loghi).
    func dominantColor() -> NSColor? {
        guard let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = 48, h = 48
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var r = 0.0, g = 0.0, b = 0.0, n = 0.0
        for i in stride(from: 0, to: px.count, by: 4) {
            let a = Double(px[i + 3]) / 255
            if a < 0.6 { continue }
            let R = Double(px[i]) / 255 / a, G = Double(px[i + 1]) / 255 / a, B = Double(px[i + 2]) / 255 / a
            let mx = max(R, G, B), mn = min(R, G, B)
            let wgt = 0.15 + (mx == 0 ? 0 : (mx - mn) / mx) * 2
            r += R * wgt; g += G * wgt; b += B * wgt; n += wgt
        }
        return n > 0 ? NSColor(srgbRed: r / n, green: g / n, blue: b / n, alpha: 1) : nil
    }
}


// MARK: - Cartella con il logo

/// Sagoma di una cartella: dorso con la linguetta in alto a sinistra.
struct FolderBackShape: Shape {
    func path(in r: CGRect) -> Path {
        let w = r.width, h = r.height
        let rad = w * 0.07
        var p = Path()
        let top = h * 0.13, tabTop = h * 0.05, tabEnd = w * 0.40, slope = w * 0.06
        p.move(to: CGPoint(x: 0, y: tabTop + rad))
        p.addQuadCurve(to: CGPoint(x: rad, y: tabTop), control: CGPoint(x: 0, y: tabTop))
        p.addLine(to: CGPoint(x: tabEnd - rad * 0.6, y: tabTop))
        p.addQuadCurve(to: CGPoint(x: tabEnd + slope * 0.4, y: tabTop + (top - tabTop) * 0.4), control: CGPoint(x: tabEnd, y: tabTop))
        p.addLine(to: CGPoint(x: tabEnd + slope, y: top))
        p.addLine(to: CGPoint(x: w - rad, y: top))
        p.addQuadCurve(to: CGPoint(x: w, y: top + rad), control: CGPoint(x: w, y: top))
        p.addLine(to: CGPoint(x: w, y: h - rad))
        p.addQuadCurve(to: CGPoint(x: w - rad, y: h), control: CGPoint(x: w, y: h))
        p.addLine(to: CGPoint(x: rad, y: h))
        p.addQuadCurve(to: CGPoint(x: 0, y: h - rad), control: CGPoint(x: 0, y: h))
        p.closeSubpath()
        return p
    }
}

/// Cartella nell'indaco di Cartuccia (dorso più scuro, fronte con la luce in alto) con un contenuto sul fronte.
struct FolderShapeView<Content: View>: View {
    let size: CGFloat
    /// Fronte (alto, basso); il dorso è lo stesso colore più scuro.
    var colors: (Color, Color) = (Color(hex: 0x948AE0), Color(hex: 0x5C5294))
    @ViewBuilder var content: Content

    var body: some View {
        let w = size, h = size * 0.82
        ZStack(alignment: .bottom) {
            FolderBackShape()
                .fill(LinearGradient(colors: [colors.0, colors.1], startPoint: .top, endPoint: .bottom))
                .overlay(FolderBackShape().fill(Color.black.opacity(0.22)))
                .frame(width: w, height: h)
            RoundedRectangle(cornerRadius: w * 0.08, style: .continuous)
                .fill(LinearGradient(colors: [colors.0, colors.1], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .top) {
                    // filo di luce sul bordo superiore del fronte
                    RoundedRectangle(cornerRadius: w * 0.08, style: .continuous)
                        .stroke(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center), lineWidth: 1)
                }
                .overlay { content }
                .frame(width: w, height: h * 0.80)
        }
        .frame(width: w, height: h)
        .shadow(color: .black.opacity(0.22), radius: size * 0.05, y: size * 0.03)
        .frame(width: size, height: size)
    }
}

/// Icona della console come cartella con sopra il logo bianco di Canvas, senza riquadro.
struct FolderLogoIcon: View {
    let image: NSImage
    let size: CGFloat
    var colors: (Color, Color) = (Color(hex: 0x948AE0), Color(hex: 0x5C5294))
    var lightFill = false

    var body: some View {
        FolderShapeView(size: size, colors: colors) {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .padding(.horizontal, size * 0.13)
                .padding(.top, size * 0.15).padding(.bottom, size * 0.12)
                .shadow(color: .black.opacity(lightFill ? 0.15 : 0.35), radius: size * 0.02, y: size * 0.01)
        }
    }
}
