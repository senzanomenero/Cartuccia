import Foundation

/// Aggiornamenti degli emulatori sul Thor: catalogo delle fonti UFFICIALI (verificate a mano),
/// lettura dell'ultima versione stabile e confronto con quella installata.
/// L'installazione (in Cartuccia) usa `pm install -r`: Android tiene i dati, rifiuta firme diverse e versioni più vecchie.
public enum EmulatorUpdates {

    public enum Source: Sendable, Equatable {
        /// Release di GitHub (solo stabili) con un file .apk il cui nome corrisponde all'espressione.
        case github(repo: String, asset: String)
        /// Release di Forgejo/Gitea (stesso formato JSON di GitHub).
        case forgejo(host: String, repo: String, asset: String)
        /// Pagina di download di PPSSPP (`files/1_20_4/ppsspp.apk`).
        case ppsspp
        /// API ufficiale di Dolphin (`/update/latest/beta`, artefatto «Android»).
        case dolphin
        /// Buildbot di libretro, cartelle `stable/<versione>/android/<apk>`.
        case retroarch(apk: String)
        /// Nessuna fonte che Cartuccia possa controllare (spiegazione per l'utente).
        case none(reason: String)
    }

    public struct Entry: Sendable, Identifiable, Equatable {
        public let package: String
        public let name: String
        public let source: Source
        public var id: String { package }
    }

    /// Catalogo: pacchetto Android → fonte. Quando un pacchetto non è qui, l'emulatore non compare.
    public static let catalog: [Entry] = [
        Entry(package: "io.github.lime3ds.android", name: L("Azahar"),
              source: .github(repo: "azahar-emu/azahar", asset: #"^azahar-android-vanilla-.*\.apk$"#)),
        Entry(package: "org.azahar_emu.azahar", name: L("Azahar"),
              source: .github(repo: "azahar-emu/azahar", asset: #"^azahar-android-vanilla-.*\.apk$"#)),
        Entry(package: "dev.eden.eden_emulator", name: L("Eden"),
              source: .forgejo(host: "git.eden-emu.dev", repo: "eden-emu/eden", asset: #"-standard\.apk$"#)),
        Entry(package: "app.gamenative", name: L("GameNative"),
              source: .github(repo: "utkarshdalal/GameNative", asset: #"^gamenative-v[0-9.]+\.apk$"#)),
        Entry(package: "info.cemu.cemu", name: L("Cemu"),
              source: .github(repo: L("SSimco/Cemu"), asset: #"^Cemu-.*\.apk$"#)),
        Entry(package: "org.ppsspp.ppsspp", name: "PPSSPP", source: .ppsspp),
        Entry(package: "org.dolphinemu.dolphinemu", name: L("Dolphin"), source: .dolphin),
        Entry(package: "com.retroarch.aarch64", name: L("RetroArch"), source: .retroarch(apk: "RetroArch_aarch64.apk")),
        Entry(package: "com.retroarch", name: L("RetroArch"), source: .retroarch(apk: "RetroArch.apk")),
        Entry(package: "com.github.stenzek.duckstation", name: L("DuckStation"),
              source: .none(reason: L("Si aggiorna solo dal Play Store"))),
        Entry(package: "me.magnum.melondualds", name: "melonDS", source: .none(reason: L("Nessuna fonte pubblica"))),
        Entry(package: "xyz.aethersx2.android", name: L("NetherSX2"), source: .none(reason: L("Versione modificata"))),
        Entry(package: "com.pokelock.app", name: L("PokeLock"), source: .none(reason: L("La aggiorni tu"))),
    ]

    public struct Release: Sendable, Equatable {
        public let version: String
        public let apk: URL
        public let page: URL?
        public let size: Int64?
    }

    // MARK: versioni

    public enum Comparison: Sendable, Equatable {
        case update        // c'è una versione stabile più nuova
        case current       // installata = ultima
        case newer         // installata più nuova dell'ultima stabile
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
        if isDevBuild(installed) { return .devBuild }
        guard let a = components(installed), let b = components(latest) else { return .unknown }
        let n = max(a.count, b.count)
        for k in 0..<n {
            let x = k < a.count ? a[k] : 0, y = k < b.count ? b[k] : 0
            if x < y { return .update }
            if x > y { return .newer }
        }
        return .current
    }

    // MARK: lettura delle fonti (pura, testata)

    /// Release di GitHub/Forgejo: la più recente non pre-release e non bozza con un .apk adatto.
    public static func parseReleases(_ data: Data, asset: String) -> Release? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let re = try? NSRegularExpression(pattern: asset) else { return nil }
        for r in list {
            if (r["prerelease"] as? Bool) == true || (r["draft"] as? Bool) == true { continue }
            guard let tag = r["tag_name"] as? String else { continue }
            for a in (r["assets"] as? [[String: Any]]) ?? [] {
                guard let name = a["name"] as? String,
                      re.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil,
                      let u = (a["browser_download_url"] as? String).flatMap(URL.init(string:)) else { continue }
                return Release(version: tag, apk: u, page: (r["html_url"] as? String).flatMap(URL.init(string:)),
                               size: (a["size"] as? NSNumber)?.int64Value)
            }
        }
        return nil
    }

    public static func parsePPSSPP(_ html: String) -> Release? {
        guard let re = try? NSRegularExpression(pattern: #"files/(\d+)_(\d+)_(\d+)/ppsspp\.apk"#) else { return nil }
        var best: [Int]?
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            let v = (1...3).compactMap { Range(m.range(at: $0), in: html).flatMap { Int(html[$0]) } }
            guard v.count == 3 else { continue }
            if best == nil || best!.lexicographicallyPrecedes(v) { best = v }
        }
        guard let b = best else { return nil }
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
        return Release(version: v, apk: u, page: URL(string: "https://dolphin-emu.org/download/"), size: nil)
    }

    public static func parseRetroArch(_ html: String, apk: String) -> Release? {
        guard let re = try? NSRegularExpression(pattern: #"/stable/(\d+)\.(\d+)\.(\d+)/"#) else { return nil }
        var best: [Int]?
        for m in re.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
            let v = (1...3).compactMap { Range(m.range(at: $0), in: html).flatMap { Int(html[$0]) } }
            guard v.count == 3 else { continue }
            if best == nil || best!.lexicographicallyPrecedes(v) { best = v }
        }
        guard let b = best else { return nil }
        let ver = b.map(String.init).joined(separator: ".")
        return Release(version: ver, apk: URL(string: "https://buildbot.libretro.com/stable/\(ver)/android/\(apk)")!,
                       page: URL(string: "https://www.retroarch.com/?page=platforms"), size: nil)
    }

    // MARK: rete

    public enum FetchError: Error { case noSource, badResponse(Int), notFound }

    public static func latest(for source: Source) async throws -> Release {
        func get(_ s: String) async throws -> Data {
            var req = URLRequest(url: URL(string: s)!, timeoutInterval: 20)
            req.setValue("Cartuccia", forHTTPHeaderField: "User-Agent")
            let (d, r) = try await URLSession.shared.data(for: req)
            let code = (r as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw FetchError.badResponse(code) }
            return d
        }
        let r: Release?
        switch source {
        case .github(let repo, let asset):
            r = parseReleases(try await get("https://api.github.com/repos/\(repo)/releases?per_page=10"), asset: asset)
        case .forgejo(let host, let repo, let asset):
            r = parseReleases(try await get("https://\(host)/api/v1/repos/\(repo)/releases?limit=10"), asset: asset)
        case .ppsspp:
            r = parsePPSSPP(String(decoding: try await get("https://www.ppsspp.org/download/"), as: UTF8.self))
        case .dolphin:
            r = parseDolphin(try await get("https://dolphin-emu.org/update/latest/beta"))
        case .retroarch(let apk):
            r = parseRetroArch(String(decoding: try await get("https://buildbot.libretro.com/stable/"), as: UTF8.self), apk: apk)
        case .none:
            throw FetchError.noSource
        }
        guard let r else { throw FetchError.notFound }
        return r
    }

    /// Messaggio comprensibile per l'esito di `pm install`.
    public static func installMessage(_ output: String) -> (ok: Bool, message: String) {
        if output.contains("Success") { return (true, L("Aggiornato")) }
        if output.contains("UPDATE_INCOMPATIBLE") || output.contains("SIGNATURE") {
            return (false, L("Firma diversa da quella installata: Android non permette di aggiornare da questa fonte (nulla è cambiato)."))
        }
        if output.contains("VERSION_DOWNGRADE") {
            return (false, L("La versione sul Thor è già più recente (nulla è cambiato)."))
        }
        if output.contains("INSUFFICIENT_STORAGE") { return (false, L("Spazio insufficiente sul Thor.")) }
        if output.contains("USER_RESTRICTED") || output.contains("ABORTED") {
            return (false, L("Installazione rifiutata sul Thor: controlla «Installa tramite USB» nelle opzioni sviluppatore."))
        }
        let line = output.split(separator: "\n").last.map(String.init) ?? output
        return (false, L("Installazione non riuscita: \(line)"))
    }
}
