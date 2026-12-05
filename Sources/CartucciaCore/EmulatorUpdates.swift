import Foundation

/// Emulatori sul Thor: catalogo delle fonti UFFICIALI (verificate a mano: repository del progetto o sito del progetto,
/// mai mirror di terzi), lettura delle ultime versioni Stabile/Beta e confronto con quella installata.
/// L'installazione (in Cartuccia) usa `pm install -r` (mai `-d`): Android tiene i dati, rifiuta firme diverse e
/// versioni più vecchie.
public enum EmulatorUpdates {

    // MARK: catalogo

    /// Console (gruppi del «Catalogo disponibile»), nell'ordine in cui si mostrano.
    public enum System: String, CaseIterable, Sendable {
        case nswitch, n3ds, nds, wiiu, gamecube, ps3, psvita, psp, psx, dreamcast, arcade
        case gba, snes, nes, megadrive, saturn, pcengine, ngp, wonderswan, atari2600, msx
        case multi, pc, adventure

        public var family: Family {
            switch self {
            case .nswitch, .n3ds, .nds, .wiiu, .gamecube, .gba, .snes, .nes: .nintendo
            case .ps3, .psvita, .psp, .psx: .playstation
            case .dreamcast, .megadrive, .saturn: .sega
            case .arcade: .arcade
            case .pcengine, .ngp, .wonderswan, .atari2600, .msx: .retro
            case .multi: .multi
            case .pc: .pc
            case .adventure: .adventure
            }
        }

        public var title: String {
            switch self {
            case .nswitch: "Nintendo Switch"
            case .n3ds: "Nintendo 3DS"
            case .nds: "Nintendo DS"
            case .wiiu: "Wii U"
            case .gamecube: "GameCube / Wii"
            case .ps3: "PlayStation 3"
            case .psvita: "PlayStation Vita"
            case .psp: "PlayStation Portable"
            case .psx: "PlayStation"
            case .dreamcast: "Dreamcast / Naomi"
            case .arcade: "Arcade"
            case .gba: "Game Boy Advance"
            case .snes: "Super Nintendo"
            case .nes: "NES"
            case .megadrive: "Mega Drive"
            case .saturn: "Sega Saturn"
            case .pcengine: "PC Engine"
            case .ngp: "Neo Geo Pocket"
            case .wonderswan: "WonderSwan"
            case .atari2600: "Atari 2600"
            case .msx: "MSX"
            case .multi: L("Multi-sistema")
            case .pc: L("PC / Windows")
            case .adventure: L("Avventure / RPG Maker")
            }
        }
    }

    /// Famiglie per i filtri del «Catalogo disponibile» (ordine delle pillole).
    public enum Family: String, CaseIterable, Sendable {
        case nintendo, playstation, sega, arcade, retro, multi, pc, adventure

        public var title: String {
            switch self {
            case .nintendo: "Nintendo"
            case .playstation: "PlayStation"
            case .sega: "Sega"
            case .arcade: "Arcade"
            case .retro: L("Altre console")
            case .multi: L("Multi-sistema")
            case .pc: "PC"
            case .adventure: L("Avventure")
            }
        }
    }

    /// Quale .apk scegliere tra gli allegati di una release (regola per voce, non un'euristica generale).
    public struct AssetRule: Sendable, Equatable {
        /// Il nome deve corrispondere (nil = qualunque .apk adatto).
        public let include: String?
        /// Versione presa dal nome dell'allegato (primo gruppo) invece che dal tag.
        public let version: String?
        public init(_ include: String? = nil, version: String? = nil) { self.include = include; self.version = version }
    }

    public enum Source: Sendable, Equatable {
        /// Release di GitHub del repository ufficiale.
        case github(repo: String, asset: AssetRule)
        /// Release di Forgejo/Gitea (stesso formato JSON di GitHub).
        case forgejo(host: String, repo: String, asset: AssetRule)
        /// Pagina di download di PPSSPP (`files/1_20_4/ppsspp.apk`).
        case ppsspp
        /// API ufficiale di Dolphin: `/update/latest/beta` = le release (le «dev» sono build per ogni commit, escluse).
        case dolphin
        /// Buildbot di libretro, cartelle `stable/<versione>/android/<apk>`.
        case retroarch(apk: String)
        /// Pagina dei download di ScummVM (APK arm64-v8a).
        case scummvm
        /// Pagina dei download di EasyRPG Player.
        case easyrpg
        /// DuckStation: la Stabile è solo sul Play Store; il sito pubblica le Beta (`android-testing`, stessa firma del Play).
        case duckstation
        /// Pubblicato solo sul Play Store: nessun APK diretto, si apre la pagina dello Store sul Thor.
        case playStore
        /// Nessuna fonte ufficiale verificabile (spiegazione per l'utente).
        case none(reason: String)
    }

    public struct Entry: Sendable, Identifiable, Equatable {
        public let package: String
        public let name: String
        /// Stesso prodotto con più pacchetti (es. AzaharPlus «sostituisce» e «convive»).
        public let product: String
        public let system: System
        /// Ruolo in poche parole (fatti, nessun giudizio).
        public let blurb: String
        /// Supporta da sé i due schermi del Thor.
        public let dualScreen: Bool
        public let source: Source
        /// Pubblica anche versioni di prova: si può attivare il canale Beta.
        public let beta: Bool
        /// Compare nel «Catalogo disponibile» (le varianti dello stesso prodotto no).
        public let listed: Bool
        /// Versione installata letta da una parte del nome (es. Vita3K «0.2.0-12» → «12»).
        public let installedPattern: String?
        public var id: String { package }

        public init(_ package: String, _ name: String, _ system: System, _ blurb: String, source: Source,
                    product: String? = nil, dualScreen: Bool = false, beta: Bool = false, listed: Bool = true,
                    installedPattern: String? = nil) {
            self.package = package; self.name = name; self.product = product ?? package; self.system = system
            self.blurb = blurb; self.dualScreen = dualScreen; self.source = source; self.beta = beta
            self.listed = listed; self.installedPattern = installedPattern
        }

        /// Dove si scarica (mostrato nella conferma: «da github.com/…»).
        public var origin: String? {
            switch source {
            case .github(let repo, _): "github.com/\(repo)"
            case .forgejo(let host, let repo, _): "\(host)/\(repo)"
            case .ppsspp: "ppsspp.org"
            case .dolphin: "dolphin-emu.org"
            case .retroarch: "buildbot.libretro.com"
            case .scummvm: "downloads.scummvm.org"
            case .easyrpg: "easyrpg.org"
            case .duckstation: "downloads.duckstation.org"
            case .playStore: "play.google.com"
            case .none: nil
            }
        }
        /// Pagina ufficiale da aprire sul Mac.
        public var page: URL? {
            switch source {
            case .github(let repo, _): URL(string: "https://github.com/\(repo)/releases")
            case .forgejo(let host, let repo, _): URL(string: "https://\(host)/\(repo)/releases")
            case .ppsspp: URL(string: "https://www.ppsspp.org/download/")
            case .dolphin: URL(string: "https://dolphin-emu.org/download/")
            case .retroarch: URL(string: "https://www.retroarch.com/?page=platforms")
            case .scummvm: URL(string: "https://www.scummvm.org/downloads/")
            case .easyrpg: URL(string: "https://easyrpg.org/player/downloads/")
            case .duckstation: URL(string: "https://www.duckstation.org/")
            case .playStore: URL(string: "https://play.google.com/store/apps/details?id=\(package)")
            case .none: nil
            }
        }
        /// Si installa/aggiorna da un APK diretto.
        public var hasDirectAPK: Bool {
            switch source { case .playStore, .none: false; default: true }
        }
        /// Ha un'azione nel catalogo: APK ufficiale o pagina del Play Store.
        public var installable: Bool {
            if case .none = source { return false }
            return true
        }
        /// La Stabile si trova solo sul Play Store (DuckStation).
        public var stableOnPlayStore: Bool {
            switch source { case .duckstation, .playStore: true; default: false }
        }
    }

    static func gh(_ repo: String, _ include: String? = nil, version: String? = nil) -> Source {
        .github(repo: repo, asset: AssetRule(include, version: version))
    }

    /// Catalogo: pacchetti VERIFICATI leggendo il manifest dell'APK ufficiale (o la pagina del Play Store).
    public static let catalog: [Entry] = [
        // Nintendo Switch
        Entry("dev.eden.eden_emulator", "Eden", .nswitch, L("Fork di yuzu, sviluppo attivo"),
              source: .forgejo(host: "git.eden-emu.dev", repo: "eden-emu/eden", asset: AssetRule(#"-standard\.apk$"#)), beta: true),
        Entry("org.kenjinx.android", "Kenji-NX", .nswitch, L("Base Ryujinx, alternativa per compatibilità"),
              source: .forgejo(host: "git.ryujinx.app", repo: "Kenji-NX/Android", asset: AssetRule(#"-standard\.apk$"#)), beta: true),
        // Nintendo 3DS
        Entry("org.azahar_emu.azahar", "Azahar", .n3ds, L("Erede ufficiale di Citra"),
              source: gh("azahar-emu/azahar", #"^azahar-android-vanilla-.*\.apk$"#), dualScreen: true, beta: true),
        Entry("io.github.azaharplus.android", "AzaharPlus", .n3ds, L("Fork Azahar con supporto .3ds decriptati"),
              source: gh("AzaharPlus/AzaharPlus", #"coexists_with_azahar\.apk$"#, version: #"azaharplus-([0-9.]+-[A-Za-z])-"#),
              product: "azaharplus", dualScreen: true, beta: true),
        Entry("io.github.lime3ds.android", "AzaharPlus", .n3ds, L("Fork Azahar con supporto .3ds decriptati"),
              source: gh("AzaharPlus/AzaharPlus", #"replaces_azahar\.apk$"#, version: #"azaharplus-([0-9.]+-[A-Za-z])-"#),
              product: "azaharplus", dualScreen: true, beta: true, listed: false),
        // Nintendo DS
        Entry("me.magnum.melonds", "melonDS", .nds, L("Port Android ufficiale di melonDS"),
              source: gh("rafaelvcaetano/melonDS-android", #"prod-release\.apk$"#)),
        Entry("me.magnum.melondualds", "melonDualDS", .nds, L("Fork melonDS per i due schermi"),
              source: gh("SapphireRhodonite/WatermelonDS"), dualScreen: true, beta: true),
        // Wii U
        Entry("info.cemu.cemu", "Cemu", .wiiu, L("Port Android di Cemu"),
              source: gh("SSimco/Cemu", #"^Cemu-.*\.apk$"#), dualScreen: true, beta: true),
        // GameCube / Wii
        Entry("org.dolphinemu.dolphinemu", "Dolphin", .gamecube, L("GameCube e Wii, progetto ufficiale"), source: .dolphin),
        // PlayStation
        Entry("net.rpcsx", "RPCSX", .ps3, L("PS3 sperimentale, serve un chip potente"),
              source: gh("RPCSX/rpcsx-ui-android"), beta: true),
        Entry("org.vita3k.emulator", "Vita3K", .psvita, L("PS Vita sperimentale, progetto ufficiale"),
              source: gh("Vita3K/Vita3K-Android", version: #"release-(\d+)\.apk$"#), installedPattern: #"-(\d+)$"#),
        Entry("org.ppsspp.ppsspp", "PPSSPP", .psp, L("PSP, versione gratuita ufficiale"), source: .ppsspp),
        Entry("org.ppsspp.ppssppgold", "PPSSPP Gold", .psp, L("PSP, versione a pagamento"), source: .playStore, listed: false),
        Entry("com.github.stenzek.duckstation", "DuckStation", .psx, L("PS1 accurato, Stabile dal Play Store"),
              source: .duckstation, beta: true),
        // Dreamcast / Arcade
        Entry("com.flycast.emulator", "Flycast", .dreamcast, L("Dreamcast, Naomi e Atomiswave"),
              source: gh("flyinghead/flycast", #"^flycast-.*\.apk$"#)),
        Entry("com.seleuco.mame4d2024", "MAME4droid", .arcade, L("MAME recente per Android"),
              source: gh("seleuco/MAME4droid-Current", version: #"-(\d+(?:\.\d+)+)-release\.apk$"#)),
        // Suite .emu (Robert Broglia): pubblicate sul Play Store; su GitHub solo build di prova in zip
        Entry("com.explusalpha.GbaEmu", "GBA.emu", .gba, L("Standalone leggero, solo GBA"), source: .playStore),
        Entry("com.explusalpha.Snes9xPlus", "Snes9x EX+", .snes, L("Standalone leggero basato su Snes9x"), source: .playStore),
        Entry("com.explusalpha.NesEmu", "NES.emu", .nes, L("Standalone leggero, NES e Famicom"), source: .playStore),
        Entry("com.explusalpha.MdEmu", "MD.emu", .megadrive, L("Mega Drive, Mega-CD e Master System"), source: .playStore),
        Entry("com.explusalpha.SaturnEmu", "Saturn.emu", .saturn, L("Standalone basato su Mednafen"), source: .playStore),
        Entry("com.explusalpha.NgpEmu", "NGP.emu", .ngp, L("Neo Geo Pocket e Color"), source: .playStore),
        Entry("com.explusalpha.SwanEmu", "Swan.emu", .wonderswan, L("WonderSwan e WonderSwan Color"), source: .playStore),
        Entry("com.explusalpha.A2600Emu", "2600.emu", .atari2600, L("Atari 2600 basato su Stella"), source: .playStore),
        Entry("com.explusalpha.MsxEmu", "MSX.emu", .msx, L("MSX, MSX2 e ColecoVision"), source: .playStore),
        // Multi-sistema
        Entry("com.retroarch.aarch64", "RetroArch", .multi, L("Multi-sistema con i core libretro"),
              source: .retroarch(apk: "RetroArch_aarch64.apk")),
        Entry("com.retroarch", "RetroArch", .multi, L("Multi-sistema con i core libretro"),
              source: .retroarch(apk: "RetroArch.apk"), listed: false),
        Entry("com.swordfish.lemuroid", "Lemuroid", .multi, L("Multi-sistema semplice, zero configurazione"),
              source: gh("Swordfish90/Lemuroid")),
        // PC / Windows
        Entry("app.gamenative", "GameNative", .pc, L("Giochi Steam su Android"),
              source: gh("utkarshdalal/GameNative", #"^gamenative-v[0-9.]+(-prerelease)?\.apk$"#), beta: true),
        Entry("com.winlator", "Winlator", .pc, L("Giochi Windows con Wine e Box64"), source: gh("brunodev85/winlator")),
        // Avventure / RPG Maker
        Entry("org.scummvm.scummvm", "ScummVM", .adventure, L("Avventure grafiche classiche"), source: .scummvm),
        Entry("org.easyrpg.player", "EasyRPG Player", .adventure, L("Giochi RPG Maker 2000 e 2003"), source: .easyrpg),
    ]

    public static func entry(_ package: String) -> Entry? { catalog.first { $0.package == package } }

    // MARK: sezioni della pagina

    public struct Sections: Sendable, Equatable {
        /// Installati e nel catalogo.
        public var installed: [Entry]
        /// Altri emulatori/compagni installati fuori dal catalogo (pacchetti).
        public var others: [String]
        /// Da installare, raggruppati per console (ordine di `System.allCases`). Solo voci con un'azione (APK ufficiale o
        /// Play Store): mai schede senza pulsante.
        public var available: [(system: System, entries: [Entry])]
        /// Tutte le voci da installare in un solo elenco (stesso ordine), per la griglia unica.
        public var availableEntries: [Entry] { available.flatMap(\.entries) }
        /// Pillole dei filtri: famiglie con almeno una voce, con il numero.
        public var families: [(family: Family, count: Int)] {
            Family.allCases.compactMap { f in
                let n = availableEntries.filter { $0.system.family == f }.count
                return n > 0 ? (f, n) : nil
            }
        }
        public func available(in family: Family?) -> [Entry] {
            guard let family else { return availableEntries }
            return availableEntries.filter { $0.system.family == family }
        }
        public static func == (a: Sections, b: Sections) -> Bool {
            a.installed == b.installed && a.others == b.others
                && a.available.map(\.system) == b.available.map(\.system) && a.available.map(\.entries) == b.available.map(\.entries)
        }
    }

    /// `installed`: pacchetti sul Thor; `emulatorLike`: quelli che l'app considera emulatori o compagni (PokeDaisy…).
    public static func sections(installed: Set<String>, emulatorLike: Set<String>) -> Sections {
        let inst = catalog.filter { installed.contains($0.package) }
            .sorted { ($0.system.order, $0.name.lowercased()) < ($1.system.order, $1.name.lowercased()) }
        let products = Set(inst.map(\.product))
        let known = Set(catalog.map(\.package))
        let others = emulatorLike.intersection(installed).subtracting(known).sorted()
        var groups: [(System, [Entry])] = []
        for s in System.allCases {
            let list = catalog.filter { $0.system == s && $0.listed && $0.installable && !products.contains($0.product) }
                .sorted { $0.name.lowercased() < $1.name.lowercased() }
            if !list.isEmpty { groups.append((s, list)) }
        }
        return Sections(installed: inst, others: others, available: groups.map { (system: $0.0, entries: $0.1) })
    }

    // MARK: release

    public enum Channel: String, Sendable, Equatable, Codable { case stable, beta }

    public struct Release: Sendable, Equatable {
        public let version: String
        public let apk: URL
        public let page: URL?
        public let size: Int64?
        public var channel: Channel = .stable
        public var date: Date? = nil
        /// versionCode dichiarato dalla fonte (DuckStation: numero nel nome del file).
        public var versionCode: Int? = nil
        public init(version: String, apk: URL, page: URL?, size: Int64?, channel: Channel = .stable,
                    date: Date? = nil, versionCode: Int? = nil) {
            self.version = version; self.apk = apk; self.page = page; self.size = size
            self.channel = channel; self.date = date; self.versionCode = versionCode
        }
    }

    /// Ultima Stabile e ultima Beta di una fonte (le nightly sono escluse sempre).
    public struct Releases: Sendable, Equatable {
        public var stable: Release?
        public var beta: Release?
        public init(stable: Release? = nil, beta: Release? = nil) { self.stable = stable; self.beta = beta }
    }

    // MARK: versioni

    public enum Comparison: Sendable, Equatable {
        case update        // c'è una versione più nuova
        case current       // installata = ultima
        case newer         // installata più nuova
        case devBuild      // build di sviluppo (codice del commit): non confrontabile
        case unknown
    }

    /// Una build di sviluppo ha come versione un codice esadecimale (es. «1f6734c», «cf9068844-vanilla»).
    public static func isDevBuild(_ v: String) -> Bool {
        let first = v.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" || $0 == " " }).first.map(String.init) ?? ""
        return first.count >= 7 && first.allSatisfy(\.isHexDigit) && first.contains(where: \.isLetter)
    }

    /// «v1.20.4» → [1,20,4]; «1.22.2_GIT» → [1,22,2]; «2609b» → [2609,2]; «0.8.0.rc3» → [0,8,0].
    public static func components(_ v: String) -> [Int]? {
        var s = Substring(v.lowercased().trimmingCharacters(in: .whitespaces))
        if s.hasPrefix("v") { s = s.dropFirst() }
        if s.hasPrefix(".") { s = s.dropFirst() }
        var out: [Int] = []
        var num = ""
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c.isASCII && c.isNumber { num.append(c) }
            else if c == ".", !num.isEmpty {
                out.append(Int(num) ?? 0); num = ""
                let n = s.index(after: i)
                if n == s.endIndex || !(s[n].isASCII && s[n].isNumber) { return out }
            } else {
                if !num.isEmpty {
                    out.append(Int(num) ?? 0); num = ""
                    // lettera di revisione subito dopo il numero («2609b»), seguita dalla fine o da un separatore
                    let n = s.index(after: i)
                    if c.isLetter, c.isASCII, n == s.endIndex || !s[n].isLetter {
                        out.append(Int(c.asciiValue! - 96))
                    }
                }
                return out.isEmpty ? nil : out
            }
            i = s.index(after: i)
        }
        if !num.isEmpty { out.append(Int(num) ?? 0) }
        return out.isEmpty ? nil : out
    }

    public static func compare(installed: String, latest: String) -> Comparison {
        if isDevBuild(installed) || isDevBuild(latest) { return .devBuild }
        guard let a = components(installed), let b = components(latest) else { return .unknown }
        let n = max(a.count, b.count)
        for k in 0..<n {
            let x = k < a.count ? a[k] : 0, y = k < b.count ? b[k] : 0
            if x < y { return .update }
            if x > y { return .newer }
        }
        return .current
    }

    /// Tag di una versione di prova (anche quando la release NON è segnata come pre-release, es. «v0.2.0-rc2»).
    public static func isBetaTag(_ tag: String) -> Bool {
        let t = tag.lowercased()
        let tokens = t.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return tokens.contains { tok in
            for w in ["rc", "alpha", "beta", "pre", "preview", "prerelease", "pr", "test", "testing", "canary"] {
                if tok == w || (tok.hasPrefix(w) && tok.dropFirst(w.count).allSatisfy(\.isNumber)) { return true }
            }
            return false
        }
    }
    public static func isNightlyTag(_ tag: String) -> Bool {
        let t = tag.lowercased()
        return t.contains("nightly") || t.contains("continuous") || t == "latest-dev"
    }

    /// Scelta dell'APK per il Thor (arm64): solo `.apk`; scartati x86, armeabi-v7a, debug, unsigned;
    /// poi la regola della voce; tra quelli rimasti prima arm64-v8a, poi universal, poi l'unico.
    public static func pickAPK(_ names: [String], include: String?) -> String? {
        let bad = try! NSRegularExpression(pattern: #"(?i)(x86|armeabi|armv7|[-_.]debug|unsigned)"#)
        func m(_ re: NSRegularExpression, _ s: String) -> Bool { re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
        var list = names.filter { $0.lowercased().hasSuffix(".apk") && !m(bad, $0) }
        if let inc = include, let re = try? NSRegularExpression(pattern: inc) { list = list.filter { m(re, $0) } }
        if let a = list.first(where: { let l = $0.lowercased(); return l.contains("arm64") || l.contains("aarch64") }) { return a }
        if let u = list.first(where: { $0.lowercased().contains("universal") }) { return u }
        return list.count == 1 ? list[0] : nil
    }

    static func firstGroup(_ pattern: String?, in s: String) -> String? {
        guard let p = pattern, let re = try? NSRegularExpression(pattern: p),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    /// Versione installata da confrontare (regola della voce, se c'è).
    public static func installedVersion(_ raw: String, entry: Entry?) -> String {
        firstGroup(entry?.installedPattern, in: raw) ?? raw
    }

    static func isoDate(_ s: String?) -> Date? {
        guard let s else { return nil }
        let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: s) { return d }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: s)
    }

    // MARK: lettura delle fonti (pura, testata)

    /// Release di GitHub/Forgejo: l'ultima Stabile e l'ultima Beta con un .apk adatto (bozze e nightly escluse).
    public static func parseReleases(_ data: Data, rule: AssetRule) -> Releases {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return Releases() }
        var out = Releases()
        for r in list {
            if (r["draft"] as? Bool) == true { continue }
            guard let tag = r["tag_name"] as? String, !isNightlyTag(tag) else { continue }
            let beta = (r["prerelease"] as? Bool) == true || isBetaTag(tag) || isBetaTag((r["name"] as? String) ?? "")
            if beta ? out.beta != nil : out.stable != nil { continue }
            let assets = (r["assets"] as? [[String: Any]]) ?? []
            guard let name = pickAPK(assets.compactMap { $0["name"] as? String }, include: rule.include),
                  let a = assets.first(where: { ($0["name"] as? String) == name }),
                  let u = (a["browser_download_url"] as? String).flatMap(URL.init(string:)) else { continue }
            let rel = Release(version: firstGroup(rule.version, in: name) ?? tag, apk: u,
                              page: (r["html_url"] as? String).flatMap(URL.init(string:)),
                              size: (a["size"] as? NSNumber)?.int64Value, channel: beta ? .beta : .stable,
                              date: isoDate(r["published_at"] as? String) ?? isoDate(r["created_at"] as? String))
            if beta { out.beta = rel } else { out.stable = rel }
            if out.beta != nil && out.stable != nil { break }
        }
        return out
    }

    /// Compatibilità: solo la Stabile.
    public static func parseReleases(_ data: Data, asset: String) -> Release? {
        parseReleases(data, rule: AssetRule(asset)).stable
    }

    static func bestVersion(_ html: String, _ pattern: String, groups: Int) -> [Int]? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        var best: [Int]?
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            let v = (1...groups).compactMap { Range(m.range(at: $0), in: html).flatMap { Int(html[$0]) } }
            guard v.count == groups else { continue }
            if best == nil || best!.lexicographicallyPrecedes(v) { best = v }
        }
        return best
    }

    public static func parsePPSSPP(_ html: String) -> Release? {
        guard let b = bestVersion(html, #"files/(\d+)_(\d+)_(\d+)/ppsspp\.apk"#, groups: 3) else { return nil }
        let folder = b.map(String.init).joined(separator: "_")
        return Release(version: b.map(String.init).joined(separator: "."),
                       apk: URL(string: "https://www.ppsspp.org/files/\(folder)/ppsspp.apk")!,
                       page: URL(string: "https://www.ppsspp.org/download/"), size: nil)
    }

    public static func parseDolphin(_ data: Data) -> Release? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let v = d["shortrev"] as? String,
              let arts = d["artifacts"] as? [[String: Any]],
              let a = arts.first(where: { ($0["system"] as? String) == "Android" }),
              let u = (a["url"] as? String).flatMap(URL.init(string:)) else { return nil }
        return Release(version: v, apk: u, page: URL(string: "https://dolphin-emu.org/download/"), size: nil,
                       date: isoDate(d["date"] as? String))
    }

    public static func parseRetroArch(_ html: String, apk: String) -> Release? {
        guard let b = bestVersion(html, #"/stable/(\d+)\.(\d+)\.(\d+)/"#, groups: 3) else { return nil }
        let ver = b.map(String.init).joined(separator: ".")
        return Release(version: ver, apk: URL(string: "https://buildbot.libretro.com/stable/\(ver)/android/\(apk)")!,
                       page: URL(string: "https://www.retroarch.com/?page=platforms"), size: nil)
    }

    /// ScummVM: link `frs/scummvm/<cartella>/scummvm-<versione>-android-arm64-v8a.apk`, la versione più alta.
    public static func parseScummVM(_ html: String) -> Release? {
        guard let re = try? NSRegularExpression(pattern: #"https://downloads\.scummvm\.org/frs/scummvm/[0-9.]+/scummvm-([0-9.]+)-android-arm64-v8a\.apk"#)
        else { return nil }
        var best: (v: [Int], s: String, url: String)?
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r = Range(m.range(at: 1), in: html), let all = Range(m.range, in: html),
                  let v = components(String(html[r])) else { continue }
            if best == nil || best!.v.lexicographicallyPrecedes(v) { best = (v, String(html[r]), String(html[all])) }
        }
        guard let b = best, let u = URL(string: b.url) else { return nil }
        return Release(version: b.s, apk: u, page: URL(string: "https://www.scummvm.org/downloads/"), size: nil)
    }

    /// EasyRPG: `easyrpg.org/downloads/player/<v>/easyrpg-player-<v>-android.apk` (le build «ci.» sono di sviluppo).
    public static func parseEasyRPG(_ html: String) -> Release? {
        guard let re = try? NSRegularExpression(pattern: #"https://easyrpg\.org/downloads/player/([0-9.]+)/easyrpg-player-[0-9.]+-android\.apk"#)
        else { return nil }
        var best: (v: [Int], s: String, url: String)?
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r = Range(m.range(at: 1), in: html), let all = Range(m.range, in: html),
                  let v = components(String(html[r])) else { continue }
            if best == nil || best!.v.lexicographicallyPrecedes(v) { best = (v, String(html[r]), String(html[all])) }
        }
        guard let b = best, let u = URL(string: b.url) else { return nil }
        return Release(version: b.s, apk: u, page: URL(string: "https://easyrpg.org/player/downloads/"), size: nil)
    }

    /// DuckStation Beta: `downloads/duckstation-<versionCode>.apk` con la data accanto; il numero più alto.
    public static func parseDuckStation(_ html: String) -> Release? {
        guard let re = try? NSRegularExpression(pattern: #"href="downloads/duckstation-(\d+)\.apk"(?:><time datetime="(\d{4}-\d{2}-\d{2})")?"#)
        else { return nil }
        var best: (n: Int, date: Date?)?
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"; df.locale = Locale(identifier: "en_US_POSIX")
        df.timeZone = TimeZone(identifier: "UTC")
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            guard let r = Range(m.range(at: 1), in: html), let n = Int(html[r]) else { continue }
            let d = Range(m.range(at: 2), in: html).flatMap { df.date(from: String(html[$0])) }
            if best == nil || n > best!.n { best = (n, d ?? best?.date) }
            else if n == best!.n, best!.date == nil { best!.date = d }
        }
        guard let b = best else { return nil }
        return Release(version: "\(b.n)", apk: URL(string: "https://downloads.duckstation.org/android-testing/downloads/duckstation-\(b.n).apk")!,
                       page: URL(string: "https://downloads.duckstation.org/android-testing/"), size: nil,
                       channel: .beta, date: b.date, versionCode: b.n)
    }

    // MARK: rete

    public enum FetchError: Error, Equatable { case noSource, badResponse(Int), notFound }

    /// Una richiesta per fonte (GitHub: `/releases?per_page=10`), con la cache di `http`.
    public static func releases(for source: Source, http: CachedHTTP, force: Bool = false) async throws -> Releases {
        func get(_ s: String) async throws -> Data {
            do { return try await http.get(URL(string: s)!, force: force) }
            catch CachedHTTP.Failure.status(let c) { throw FetchError.badResponse(c) }
        }
        var r = Releases()
        switch source {
        case .github(let repo, let rule):
            r = parseReleases(try await get("https://api.github.com/repos/\(repo)/releases?per_page=10"), rule: rule)
        case .forgejo(let host, let repo, let rule):
            r = parseReleases(try await get("https://\(host)/api/v1/repos/\(repo)/releases?limit=10"), rule: rule)
        case .ppsspp:
            r.stable = parsePPSSPP(String(decoding: try await get("https://www.ppsspp.org/download/"), as: UTF8.self))
        case .dolphin:
            r.stable = parseDolphin(try await get("https://dolphin-emu.org/update/latest/beta"))
        case .retroarch(let apk):
            r.stable = parseRetroArch(String(decoding: try await get("https://buildbot.libretro.com/stable/"), as: UTF8.self), apk: apk)
        case .scummvm:
            r.stable = parseScummVM(String(decoding: try await get("https://www.scummvm.org/downloads/"), as: UTF8.self))
        case .easyrpg:
            r.stable = parseEasyRPG(String(decoding: try await get("https://easyrpg.org/player/downloads/"), as: UTF8.self))
        case .duckstation:
            r.beta = parseDuckStation(String(decoding: try await get("https://downloads.duckstation.org/android-testing/"), as: UTF8.self))
        case .playStore, .none:
            throw FetchError.noSource
        }
        guard r.stable != nil || r.beta != nil else { throw FetchError.notFound }
        return r
    }

    // MARK: decisione (pura, testata)

    /// Stato dell'app sul Thor.
    public struct Installed: Sendable, Equatable {
        public var version: String
        public var code: Int?
        public var updated: Date?
        public var signatures: [String]
        public init(version: String, code: Int? = nil, updated: Date? = nil, signatures: [String] = []) {
            self.version = version; self.code = code; self.updated = updated; self.signatures = signatures
        }
    }

    /// Una release con quel che si sa del suo APK (letto dal manifest e dal blocco delle firme, senza scaricarlo).
    public struct Candidate: Sendable, Equatable {
        public var release: Release
        public var code: Int?
        public var signature: String?
        public init(_ r: Release, code: Int? = nil, signature: String? = nil) {
            release = r; self.code = code ?? r.versionCode; self.signature = signature
        }
    }

    public enum Outcome: Sendable, Equatable {
        case update(Release)       // più nuova, confronto certo (versionCode o numero di versione)
        case likelyNew(Release)    // solo dalle date: «Probabile novità», mai aggiornamento automatico
        case current
        case ahead                 // installata più nuova
        case unknown
    }

    public struct Verdict: Sendable, Equatable {
        public var stable: Outcome?
        public var beta: Outcome?
        /// Firma diversa: per passare a questa fonte va disinstallata (mai da soli).
        public var otherSource: Release?
        public init(stable: Outcome? = nil, beta: Outcome? = nil, otherSource: Release? = nil) {
            self.stable = stable; self.beta = beta; self.otherSource = otherSource
        }
        /// Qualcosa da installare con un clic.
        public var updates: [Release] {
            [stable, beta].compactMap { if case .update(let r)? = $0 { return r } else { return nil } }
        }
    }

    /// Soglia del confronto per data: la release deve essere più nuova dell'installazione di oltre 2 giorni.
    public static let dateMargin: TimeInterval = 2 * 86_400

    public static func outcome(_ inst: Installed, _ c: Candidate, entry: Entry? = nil) -> Outcome {
        if let a = inst.code, let b = c.code, a > 0, b > 0 {
            return b > a ? .update(c.release) : b == a ? .current : .ahead
        }
        switch compare(installed: installedVersion(inst.version, entry: entry), latest: c.release.version) {
        case .update: return .update(c.release)
        case .current: return .current
        case .newer: return .ahead
        case .devBuild, .unknown:
            guard let rd = c.release.date, let id = inst.updated else { return .unknown }
            return rd.timeIntervalSince(id) > dateMargin ? .likelyNew(c.release) : .unknown
        }
    }

    /// La Beta conta solo se più nuova della Stabile.
    public static func isNewer(_ beta: Candidate, than stable: Candidate) -> Bool {
        if let a = beta.code, let b = stable.code { return a > b }
        if let a = beta.release.date, let b = stable.release.date { return a > b }
        return compare(installed: stable.release.version, latest: beta.release.version) == .update
    }

    /// Stabile di base; Beta solo se l'utente l'ha attivata per quell'emulatore ed è più nuova della Stabile.
    /// Se sul Thor c'è già una Beta più nuova della Stabile, la Stabile non si propone (esito `ahead`).
    public static func verdict(_ inst: Installed, stable: Candidate?, beta: Candidate?, betaOn: Bool, entry: Entry? = nil) -> Verdict {
        var v = Verdict()
        let useBeta: Candidate? = {
            guard betaOn, let b = beta else { return nil }
            if let s = stable, !isNewer(b, than: s) { return nil }
            return b
        }()
        // firma diversa → nessun pulsante, solo la spiegazione
        if !inst.signatures.isEmpty {
            for c in [stable, useBeta].compactMap({ $0 }) {
                if let s = c.signature, !inst.signatures.contains(s) { v.otherSource = c.release; return v }
            }
        }
        if let s = stable { v.stable = outcome(inst, s, entry: entry) }
        if let b = useBeta {
            let o = outcome(inst, b, entry: entry)
            v.beta = o
            // anti-rumore: con la Beta più nuova già installata (o in arrivo) la Stabile vecchia non si propone
            if case .update = v.stable, o == .current || o == .ahead { v.stable = .ahead }
        }
        return v
    }

    /// Messaggio comprensibile per l'esito di `pm install`.
    public static func installMessage(_ output: String) -> (ok: Bool, message: String) {
        if output.contains("Success") { return (true, L("Aggiornato")) }
        if output.contains("UPDATE_INCOMPATIBLE") || output.contains("SIGNATURE") {
            return (false, L("Firma diversa da quella installata: Android non permette di aggiornare da questa fonte (nulla è cambiato)."))
        }
        if output.contains("VERSION_DOWNGRADE") {
            return (false, L("La versione sul Thor è più recente (nulla è cambiato).") + " " + ApkInstall.downgradeExplanation)
        }
        if output.contains("INSUFFICIENT_STORAGE") { return (false, L("Spazio insufficiente sul Thor.")) }
        if output.contains("USER_RESTRICTED") || output.contains("ABORTED") {
            return (false, L("Installazione rifiutata sul Thor: controlla «Installa tramite USB» nelle opzioni sviluppatore."))
        }
        let line = output.split(separator: "\n").last.map(String.init) ?? output
        return (false, L("Installazione non riuscita: \(line)"))
    }
}

extension EmulatorUpdates.System {
    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}
