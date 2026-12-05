import Testing
import Foundation
@testable import CartucciaCore
@testable import Cartuccia

@Suite("Aggiornamenti emulatori")
struct EmulatorUpdatesTests {
    typealias E = EmulatorUpdates

    @Test func versioni() {
        #expect(E.components("v1.20.4") == [1, 20, 4])
        #expect(E.components("1.22.2_GIT") == [1, 22, 2])
        #expect(E.components("2609b") == [2609, 2])
        #expect(E.components("0.8.0.rc3") == [0, 8, 0])
        #expect(E.components("2126.2") == [2126, 2])
        #expect(E.components("v.136.6") == [136, 6])
        #expect(E.components("abc") == nil)
    }

    @Test func buildDiSviluppo() {
        #expect(E.isDevBuild("1f6734c"))
        #expect(E.isDevBuild("cf9068844-vanilla"))
        #expect(!E.isDevBuild("2609b"))
        #expect(!E.isDevBuild("1.22.2_GIT"))
        #expect(!E.isDevBuild("0.1-8969-g611bb8fb4"))
    }

    @Test func confronto() {
        #expect(E.compare(installed: "1.3.0", latest: "v1.4.0") == .update)
        #expect(E.compare(installed: "v1.20.4", latest: "1.20.4") == .current)
        #expect(E.compare(installed: "0.5.2", latest: "0.5") == .newer)
        #expect(E.compare(installed: "2609", latest: "2609b") == .update)
        #expect(E.compare(installed: "2609b", latest: "2609b") == .current)
        #expect(E.compare(installed: "1.22.2_GIT", latest: "1.22.2") == .current)
        #expect(E.compare(installed: "1f6734c", latest: "v0.2.1") == .devBuild)
    }

    // MARK: selezione dell'APK

    @Test func sceltaAPK() {
        // arm64-v8a prima di tutto, scartando x86 e armeabi-v7a
        #expect(E.pickAPK(["app-x86.apk", "app-armeabi-v7a.apk", "app-arm64-v8a.apk", "app-universal.apk"], include: nil) == "app-arm64-v8a.apk")
        // poi universal
        #expect(E.pickAPK(["app-x86_64.apk", "app-universal.apk", "app-armeabi-v7a.apk"], include: nil) == "app-universal.apk")
        // poi l'unico rimasto
        #expect(E.pickAPK(["flycast-2.7.apk", "flycast-2.7.aab", "symbols.zip"], include: nil) == "flycast-2.7.apk")
        // debug, unsigned e .aab scartati
        #expect(E.pickAPK(["app-debug.apk", "app-release-unsigned.apk", "app.aab"], include: nil) == nil)
        // più candidati senza regola: nessuna scelta a caso
        #expect(E.pickAPK(["a.apk", "b.apk"], include: nil) == nil)
        // regola della voce (Eden: variante standard; ScummVM: -nn è armeabi)
        let eden = ["Eden-Android-v0.2.1-chromeos.apk", "Eden-Android-v0.2.1-legacy.apk",
                    "Eden-Android-v0.2.1-optimized.apk", "Eden-Android-v0.2.1-standard.apk"]
        #expect(E.pickAPK(eden, include: #"-standard\.apk$"#) == "Eden-Android-v0.2.1-standard.apk")
        let azplus = ["azaharplus-2126.2-A-android_coexists_with_azahar.apk", "azaharplus-2126.2-A-android_replaces_azahar.apk"]
        #expect(E.pickAPK(azplus, include: #"coexists_with_azahar\.apk$"#) == azplus[0])
        let gn = ["gamenative-v1.4.1-legacy-xr.apk", "gamenative-v1.4.1.apk"]
        #expect(E.pickAPK(gn, include: #"^gamenative-v[0-9.]+(-prerelease)?\.apk$"#) == "gamenative-v1.4.1.apk")
    }

    // MARK: canali

    @Test func tagDiProva() {
        #expect(E.isBetaTag("v0.2.0-rc2"))
        #expect(E.isBetaTag("2127.0-alpha4"))
        #expect(E.isBetaTag("2.1.0-pr.2"))
        #expect(E.isBetaTag("v1.4.2-prerelease"))
        #expect(E.isBetaTag("0.8.0.rc4"))
        #expect(!E.isBetaTag("v0.2.1"))
        #expect(!E.isBetaTag("AZAHAR_PLUS_2126_2_A"))
        #expect(!E.isBetaTag("2127.1"))
        #expect(E.isNightlyTag("nightly-release"))
    }

    static let releasesJSON = """
    [{"tag_name":"nightly-release","prerelease":false,"assets":[{"name":"app-nightly.apk","browser_download_url":"https://x/n.apk"}]},
     {"tag_name":"v1.5.0-rc1","prerelease":false,"published_at":"2026-11-20T10:00:00Z","assets":[{"name":"app-1.5.0-rc1.apk","browser_download_url":"https://x/b.apk"}]},
     {"tag_name":"v1.4.0","prerelease":false,"published_at":"2026-11-01T10:00:00Z","html_url":"https://x/r","assets":[
        {"name":"app-1.4.0-x86.apk","browser_download_url":"https://x/x86.apk"},
        {"name":"app-1.4.0.apk","browser_download_url":"https://x/ok.apk","size":123}]},
     {"tag_name":"v1.3.0-beta","prerelease":true,"assets":[{"name":"app-1.3.0.apk","browser_download_url":"https://x/old.apk"}]}]
    """

    @Test func releaseStabileEBeta() throws {
        let r = E.parseReleases(Data(Self.releasesJSON.utf8), rule: .init())
        let s = try #require(r.stable), b = try #require(r.beta)
        #expect(s.version == "v1.4.0" && s.apk.absoluteString == "https://x/ok.apk" && s.size == 123 && s.channel == .stable)
        #expect(b.version == "v1.5.0-rc1" && b.channel == .beta)    // rc senza flag pre-release = Beta
        #expect(r.stable?.date != nil)
    }

    @Test func versioneDalNomeDelFile() throws {
        let json = #"[{"tag_name":"v.136.6","assets":[{"name":"MAME4droid.2026-1.36.6-release.apk","browser_download_url":"https://x/m.apk"}]}]"#
        let r = try #require(E.parseReleases(Data(json.utf8), rule: .init(nil, version: #"-(\d+(?:\.\d+)+)-release\.apk$"#)).stable)
        #expect(r.version == "1.36.6")
    }

    static func cand(_ v: String, code: Int? = nil, sig: String? = nil, ch: E.Channel = .stable, days: Double = 0) -> E.Candidate {
        E.Candidate(E.Release(version: v, apk: URL(string: "https://x/\(v).apk")!, page: nil, size: nil, channel: ch,
                              date: Date(timeIntervalSince1970: 1_800_000_000 + days * 86_400)), code: code, signature: sig)
    }

    @Test func stabileDiBase() {
        let inst = E.Installed(version: "1.3.0")
        let v = E.verdict(inst, stable: Self.cand("1.4.0"), beta: Self.cand("1.5.0-rc1", ch: .beta, days: 5), betaOn: false)
        #expect(v.stable == .update(Self.cand("1.4.0").release))
        #expect(v.beta == nil)                 // Beta spenta: mai proposta
    }

    @Test func betaAttivaDueBadge() {
        let inst = E.Installed(version: "1.3.0")
        let s = Self.cand("1.4.0"), b = Self.cand("1.5.0-rc1", ch: .beta, days: 5)
        let v = E.verdict(inst, stable: s, beta: b, betaOn: true)
        #expect(v.stable == .update(s.release) && v.beta == .update(b.release))
        #expect(v.updates.count == 2)
    }

    @Test func betaPiuVecchiaDellaStabileIgnorata() {
        let inst = E.Installed(version: "1.3.0")
        let v = E.verdict(inst, stable: Self.cand("1.4.0", days: 10), beta: Self.cand("1.4.0-rc1", ch: .beta, days: 2), betaOn: true)
        #expect(v.beta == nil)
        #expect(v.stable == .update(Self.cand("1.4.0", days: 10).release))
    }

    @Test func antiRumoreBetaGiaInstallata() {
        // sul Thor la Beta (code 30) più nuova della Stabile (code 20): la Stabile vecchia non si propone
        let inst = E.Installed(version: "1.5.0-rc1", code: 30)
        let off = E.verdict(inst, stable: Self.cand("1.4.0", code: 20), beta: Self.cand("1.5.0-rc1", code: 30, ch: .beta, days: 5), betaOn: false)
        #expect(off.stable == .ahead)
        let on = E.verdict(inst, stable: Self.cand("1.4.0", code: 20), beta: Self.cand("1.5.0-rc1", code: 30, ch: .beta, days: 5), betaOn: true)
        #expect(on.stable == .ahead && on.beta == .current)
        #expect(on.updates.isEmpty)
    }

    @Test func versionCodeRisolveGliHash() {
        // Eden: versionName «1f6734c» uguale nella release v0.2.1 → stesso versionCode = aggiornato
        let inst = E.Installed(version: "1f6734c", code: 32_873_047)
        #expect(E.outcome(inst, Self.cand("v0.2.1", code: 32_873_047)) == .current)
        #expect(E.outcome(inst, Self.cand("v0.2.2", code: 32_900_000)) == .update(Self.cand("v0.2.2").release))
    }

    @Test func probabileNovitaDalleDate() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let inst = E.Installed(version: "75ed75d23-vanilla", updated: base)
        // release 5 giorni dopo l'installazione: «Probabile novità»
        if case .likelyNew = E.outcome(inst, Self.cand("2126.2-A", days: 5)) {} else { Issue.record("atteso likelyNew") }
        // solo 1 giorno dopo: sotto la soglia dei 2 giorni
        #expect(E.outcome(inst, Self.cand("2126.2-A", days: 1)) == .unknown)
    }

    @Test func firmaDiversa() {
        let inst = E.Installed(version: "1.3.0", signatures: ["2bddf5"])
        let v = E.verdict(inst, stable: Self.cand("1.4.0", sig: "2a85b0c"), beta: nil, betaOn: false)
        #expect(v.otherSource != nil && v.stable == nil && v.updates.isEmpty)
        let same = E.verdict(inst, stable: Self.cand("1.4.0", sig: "2bddf5"), beta: nil, betaOn: false)
        #expect(same.otherSource == nil && same.updates.count == 1)
    }

    @Test func impronteInstallate() {
        let one = "    signatures=PackageSignatures{23f4bbc version:2, signatures:[c87e6b1f], past signatures:[]}"
        #expect(ApkInspect.installedSignatures(one) == ["c87e6b1f"])
        let rot = "signatures=PackageSignatures{bbba548 version:3, signatures:[2ec34b7b], past signatures:[9d8668c6 flags: 17, 2ec34b7b flags: 17]}"
        #expect(ApkInspect.installedSignatures(rot) == ["2ec34b7b", "9d8668c6"])
    }

    @Test func improntaDelCertificato() {
        // Arrays.hashCode(byte[]) di Java: 31*h + byte con segno
        #expect(ApkInspect.signatureHash(Data()) == "1")
        #expect(ApkInspect.signatureHash(Data([0x01])) == "20")             // 31*1 + 1 = 32
        #expect(ApkInspect.signatureHash(Data([0xFF])) == "1e")             // 31 - 1 = 30
    }

    @Test func versioneInstallataConRegola() {
        let vita = E.entry("org.vita3k.emulator")
        #expect(E.installedVersion("0.2.0-12", entry: vita) == "12")
        #expect(E.compare(installed: E.installedVersion("0.2.0-12", entry: vita), latest: "12") == .current)
    }

    @Test func altreFonti() throws {
        let p = try #require(E.parsePPSSPP(#"<a href="https://www.ppsspp.org/files/1_20_3/ppsspp.apk"> <a href="https://www.ppsspp.org/files/1_20_4/ppsspp.apk">"#))
        #expect(p.version == "1.20.4")
        let ra = try #require(E.parseRetroArch(#"href="/stable/1.9.9/" href="/stable/1.22.2/""#, apk: "RetroArch_aarch64.apk"))
        #expect(ra.apk.absoluteString == "https://buildbot.libretro.com/stable/1.22.2/android/RetroArch_aarch64.apk")
        let d = try #require(E.parseDolphin(Data(#"{"shortrev":"2609b","date":"2026-11-08T01:30:31.535Z","artifacts":[{"system":"Android","url":"https://dl/d.apk"}]}"#.utf8)))
        #expect(d.version == "2609b" && d.date != nil)
        let sc = try #require(E.parseScummVM("""
            href="https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.1-android-armeabi-v7a.apk"
            href="https://downloads.scummvm.org/frs/scummvm/2026.4.0/scummvm-2026.4.1-android-arm64-v8a.apk"
            href="https://downloads.scummvm.org/frs/scummvm/2.9.0/scummvm-2.9.0-android-arm64-v8a.apk"
            """))
        #expect(sc.version == "2026.4.1" && sc.apk.absoluteString.hasSuffix("arm64-v8a.apk"))
        let er = try #require(E.parseEasyRPG(#"href="https://easyrpg.org/downloads/player/0.8.1.1/easyrpg-player-0.8.1.1-android.apk" href="https://ci.easyrpg.org/downloads/android/EasyRpgPlayerActivity.apk""#))
        #expect(er.version == "0.8.1.1")
        let ds = try #require(E.parseDuckStation(#"<a href="downloads/duckstation-12402.apk"><time datetime="2026-11-29">x</time></a> <a href="downloads/duckstation-12303.apk"><time datetime="2026-11-22">"#))
        #expect(ds.versionCode == 12402 && ds.channel == .beta && ds.date != nil)
    }

    @Test func esitoInstallazione() {
        #expect(E.installMessage("Performing Streamed Install\nSuccess").ok)
        #expect(!E.installMessage("Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: ...]").ok)
        #expect(E.installMessage("Failure [INSTALL_FAILED_VERSION_DOWNGRADE]").message.contains("più recente"))
    }

    // MARK: catalogo e sezioni

    @Test func catalogoCoerente() {
        #expect(Set(E.catalog.map(\.package)).count == E.catalog.count)        // un pacchetto, una voce
        for e in E.catalog where e.listed { #expect(!e.blurb.isEmpty) }
        let dual = Set(E.catalog.filter(\.dualScreen).map(\.product))
        #expect(dual == ["me.magnum.melondualds", "org.azahar_emu.azahar", "azaharplus", "info.cemu.cemu"])
        // nessun mirror: solo fonti ufficiali
        for e in E.catalog { #expect(!(e.origin ?? "").contains("apkmirror") && !(e.origin ?? "").contains("apkpure")) }
    }

    @Test func treSezioni() {
        let inst: Set<String> = ["dev.eden.eden_emulator", "io.github.lime3ds.android", "com.example.gbaemu", "xyz.aethersx2.android", "org.telegram.messenger"]
        let s = E.sections(installed: inst, emulatorLike: ["com.example.gbaemu", "xyz.aethersx2.android", "dev.eden.eden_emulator", "com.pokedaisy.app"])
        #expect(s.installed.map(\.package) == ["dev.eden.eden_emulator", "io.github.lime3ds.android"])     // Switch prima del 3DS
        #expect(s.others == ["com.example.gbaemu", "xyz.aethersx2.android"])                                // installati, fuori catalogo
        let all = s.available.flatMap(\.entries).map(\.package)
        #expect(!all.contains("dev.eden.eden_emulator"))
        #expect(!all.contains("io.github.azaharplus.android"))        // stesso prodotto già installato
        #expect(all.contains("org.azahar_emu.azahar"))
        #expect(!all.contains("com.retroarch"))                        // variante non elencata
        #expect(s.available.first?.system == .nswitch)
        #expect(s.available.map(\.system) == s.available.map(\.system).sorted { $0.order < $1.order })
    }

    /// Nel catalogo mai schede senza azione: Citron e PCE.emu (nessuna fonte verificabile) non ci sono.
    @Test func catalogoSenzaVociMorte() {
        let s = E.sections(installed: [], emulatorLike: [])
        #expect(s.availableEntries.allSatisfy { $0.installable })
        let names = Set(s.availableEntries.map(\.name))
        #expect(!names.contains("Citron") && !names.contains("PCE.emu"))
        #expect(names.contains("GBA.emu") && names.contains("Eden"))
    }

    /// Pillole dei filtri: famiglie con il numero, ordine fisso; «Tutte» = l'elenco intero nello stesso ordine.
    @Test func filtriPerFamiglia() {
        let s = E.sections(installed: ["dev.eden.eden_emulator"], emulatorLike: [])
        let fam = s.families
        #expect(fam.map(\.family) == fam.map(\.family).sorted { E.Family.allCases.firstIndex(of: $0)! < E.Family.allCases.firstIndex(of: $1)! })
        #expect(fam.reduce(0) { $0 + $1.count } == s.availableEntries.count)
        #expect(fam.first?.family == .nintendo)
        #expect(s.available(in: nil) == s.availableEntries)
        let sony = s.available(in: .playstation).map(\.name)
        #expect(sony.contains("PPSSPP") && sony.contains("DuckStation") && !sony.contains("Eden"))
        #expect(!s.available(in: .nintendo).map(\.package).contains("dev.eden.eden_emulator"))   // già installato
        #expect(E.System.wiiu.family == .nintendo && E.System.saturn.family == .sega && E.System.msx.family == .retro)
    }
}

@Suite("Cache HTTP")
struct CachedHTTPTests {
    final class Calls: @unchecked Sendable { var n = 0; var lastEtag: String?; var reply: CachedHTTP.Response = .init(status: 200, headers: [:], body: Data()) }
    final class Clock: @unchecked Sendable { var t = Date(timeIntervalSince1970: 1_800_000_000) }

    func make(_ calls: Calls, _ clock: Clock) -> CachedHTTP {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cache-test-\(UUID().uuidString)")
        return CachedHTTP(directory: dir, now: { clock.t }, transport: { req in
            calls.n += 1; calls.lastEtag = req.value(forHTTPHeaderField: "If-None-Match"); return calls.reply
        })
    }
    let url = URL(string: "https://api.github.com/repos/a/b/releases?per_page=10")!

    @Test func seiOreSenzaRete() async throws {
        let calls = Calls(), clock = Clock(), h = make(calls, clock)
        calls.reply = .init(status: 200, headers: ["ETag": "\"e1\""], body: Data("uno".utf8))
        #expect(try await h.get(url) == Data("uno".utf8))
        clock.t += 5 * 3600
        #expect(try await h.get(url) == Data("uno".utf8))
        #expect(calls.n == 1)
    }

    @Test func etagE304() async throws {
        let calls = Calls(), clock = Clock(), h = make(calls, clock)
        calls.reply = .init(status: 200, headers: ["ETag": "\"e1\""], body: Data("uno".utf8))
        _ = try await h.get(url)
        clock.t += 7 * 3600
        calls.reply = .init(status: 304, headers: [:], body: Data())
        #expect(try await h.get(url) == Data("uno".utf8))
        #expect(calls.lastEtag == "\"e1\"" && calls.n == 2)
        // il 304 rinnova la validità: subito dopo nessuna richiesta
        _ = try await h.get(url)
        #expect(calls.n == 2)
    }

    @Test func limiteRispettato() async throws {
        let calls = Calls(), clock = Clock(), h = make(calls, clock)
        let reset = clock.t.addingTimeInterval(1800)
        calls.reply = .init(status: 403, headers: ["X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "\(Int(reset.timeIntervalSince1970))"], body: Data())
        await #expect(throws: CachedHTTP.Failure.rateLimited(until: reset)) { try await h.get(url) }
        // fino all'ora di sblocco nessuna richiesta, anche su altri indirizzi dello stesso host
        clock.t += 600
        let other = URL(string: "https://api.github.com/repos/c/d/releases?per_page=10")!
        await #expect(throws: CachedHTTP.Failure.self) { try await h.get(other) }
        #expect(calls.n == 1)
        // dopo lo sblocco si riprova
        clock.t = reset.addingTimeInterval(1)
        calls.reply = .init(status: 200, headers: [:], body: Data("ok".utf8))
        #expect(try await h.get(other) == Data("ok".utf8))
        #expect(calls.n == 2)
    }

    @Test func limiteConCopiaVecchia() async throws {
        let calls = Calls(), clock = Clock(), h = make(calls, clock)
        calls.reply = .init(status: 200, headers: [:], body: Data("vecchio".utf8))
        _ = try await h.get(url)
        clock.t += 7 * 3600
        calls.reply = .init(status: 429, headers: ["Retry-After": "60"], body: Data())
        #expect(try await h.get(url) == Data("vecchio".utf8))
    }
}

@Suite("Lettura APK")
struct ApkInspectTests {
    /// Zip minimo con AndroidManifest.xml (memorizzato) e un blocco delle firme v2 con un certificato.
    static func fakeAPK(manifest: Data, cert: Data) -> Data {
        func le32(_ v: Int) -> Data { withUnsafeBytes(of: UInt32(v).littleEndian) { Data($0) } }
        func le16(_ v: Int) -> Data { withUnsafeBytes(of: UInt16(v).littleEndian) { Data($0) } }
        func le64(_ v: Int) -> Data { withUnsafeBytes(of: UInt64(v).littleEndian) { Data($0) } }
        func lp(_ d: Data) -> Data { le32(d.count) + d }
        func cat(_ parts: [Data]) -> Data { parts.reduce(Data(), +) }
        let name = Data("AndroidManifest.xml".utf8)
        var z = Data()
        z += cat([le32(0x04034B50), le16(20), le16(0), le16(0), le16(0), le16(0), le32(0)])
        z += cat([le32(manifest.count), le32(manifest.count), le16(name.count), le16(0), name, manifest])
        // blocco firme: signers → signer → signedData(digests, certificates)
        let signed = cat([lp(Data()), lp(lp(cert))])
        let v2 = lp(lp(lp(signed)))
        let pair = cat([le64(v2.count + 4), le32(0x7109871A), v2])
        let blockSize = pair.count + 24
        z += cat([le64(blockSize), pair, le64(blockSize), Data("APK Sig Block 42".utf8)])
        let cdOffset = z.count
        var cd = cat([le32(0x02014B50), le16(20), le16(20), le16(0), le16(0), le16(0), le16(0), le32(0)])
        cd += cat([le32(manifest.count), le32(manifest.count), le16(name.count), le16(0), le16(0), le16(0), le16(0)])
        cd += cat([le32(0), le32(0), name])
        z += cd
        z += cat([le32(0x06054B50), le16(0), le16(0), le16(1), le16(1), le32(cd.count), le32(cdOffset), le16(0)])
        return z
    }

    @Test func certificatoDalBlocco() async throws {
        let cert = Data([0x30, 0x82, 0x01, 0x02, 0xFF, 0x10])
        let apk = Self.fakeAPK(manifest: Data([0, 1, 2]), cert: cert)
        // il manifest finto non è AXML valido: l'errore arriva dopo aver trovato zip e manifest
        await #expect(throws: ApkInspect.InspectError.badManifest) { try await ApkInspect.inspect(ApkInspect.DataReader(apk)) }
        let i = apk.range(of: Data("APK Sig Block 42".utf8))!.lowerBound
        let size = Int(ApkInspect.u64(apk, i - 8))
        let block = apk.subdata(in: (i + 16 - size - 8)..<(i + 16))
        #expect(ApkInspect.signingCertificates(block: block) == [cert])
    }
}

@Suite("Emulatori installati sul Thor")
@MainActor
struct EmulatorInstalledParseTests {
    @Test func letturaDumpsys() {
        let out = """
        @@me.magnum.melondualds
            versionCode=44 minSdk=24 targetSdk=36
            versionName=0.8.0
            lastUpdateTime=2026-11-27 22:16:35
            signatures=PackageSignatures{351159e version:2, signatures:[92f4ddf6], past signatures:[]}
        @@dev.eden.eden_emulator
            versionCode=32873047 minSdk=24 targetSdk=36
            versionName=1f6734c
        """
        let r = EmulatorUpdater.parseInstalled(out)
        #expect(r["me.magnum.melondualds"]?.code == 44)
        #expect(r["me.magnum.melondualds"]?.signatures == ["92f4ddf6"])
        #expect(r["me.magnum.melondualds"]?.updated != nil)
        #expect(r["dev.eden.eden_emulator"]?.version == "1f6734c")
    }
}
