import Testing
import Foundation
import CryptoKit
@testable import CartucciaCore

@Suite("Aggiornamenti dell'app")
struct AppUpdateTests {
    typealias V = AppUpdate.Version

    @Test func versions() {
        #expect(V("0.1 beta")! < V("0.1")!)
        #expect(V("0.1 beta")! < V("v0.2-beta.1")!)
        #expect(V("0.2-beta.1")! < V("0.2-beta.2")!)
        #expect(V("0.2-beta.9")! < V("0.2-rc1")!)
        #expect(V("0.2-rc1")! < V("0.2")!)
        #expect(V("0.2")! < V("0.10")!)
        #expect(V("1.0")! == V("v1.0.0")!)
        #expect(V("Cartuccia") == nil)
    }

    static func json(_ releases: [[String: Any]]) -> Data { try! JSONSerialization.data(withJSONObject: releases) }
    static let hex = String(repeating: "ab", count: 32)

    static var sample: [[String: Any]] { [
        ["tag_name": "v0.3", "name": "Cartuccia 0.3", "draft": true, "prerelease": false, "body": "", "assets": []],
        ["tag_name": "v0.2-beta", "name": "0.2 beta", "draft": false, "prerelease": true, "body": "Novità",
         "assets": [["name": "Cartuccia-0.2-beta.dmg", "browser_download_url": "https://github.com/x/y/releases/download/v0.2-beta/Cartuccia-0.2-beta.dmg", "size": 10],
                    ["name": "Cartuccia-0.2-beta.dmg.sha256", "browser_download_url": "https://github.com/x/y/releases/download/v0.2-beta/Cartuccia-0.2-beta.dmg.sha256", "size": 90]]],
        ["tag_name": "v0.1-beta", "name": "0.1 beta", "draft": false, "prerelease": true, "body": "", "assets": []],
    ] }

    @Test func compactTagIsNotVersionOne() throws {
        // tag reale della prima beta su GitHub: «v01-beta» (nome «v0.1-beta», file Cartuccia-0.1-beta.dmg)
        #expect(V("v01-beta")!.numbers == [0, 1])
        #expect(V("v01-beta")! == V("0.1 beta")!)
        #expect(V("v1.2")!.numbers == [1, 2] && V("v10")!.numbers == [10])
        let real: [[String: Any]] = [["tag_name": "v01-beta", "name": "v0.1-beta", "draft": false, "prerelease": false, "body": "",
            "assets": [["name": "Cartuccia-0.1-beta.dmg", "browser_download_url": "https://github.com/x/y/a.dmg", "size": 10]]]]
        let r = try AppUpdate.parseReleases(Self.json(real))
        #expect(r[0].version?.numbers == [0, 1] && r[0].version?.isPrerelease == true)
        #expect(AppUpdate.check(current: "0.1 beta", releases: r) == .upToDate)
        // solo il nome del .dmg con i punti: vince lui sul tag compatto
        let onlyAsset: [[String: Any]] = [["tag_name": "v02", "name": "", "draft": false, "prerelease": false, "body": "",
            "assets": [["name": "Cartuccia-0.2.dmg", "browser_download_url": "https://github.com/x/y/b.dmg", "size": 10]]]]
        #expect(try AppUpdate.parseReleases(Self.json(onlyAsset))[0].version?.display == "0.2")
        #expect(V("0.2-rc1")!.display == "0.2 rc 1" && V("v0.1-beta")!.display == "0.1 beta")
    }

    @Test func releaseNotesBlocks() {
        let md = "<img src=\"x\" alt=\"y\">\r\n\r\n<p>&nbsp;</p>\r\n\r\nFirst public beta of **Cartuccia**:\r\nmanage it.\r\n\r\n## What's new\r\n- Patch page\r\n* Keyboard & sticks\r\n1. Third\r\n---\r\nEnd"
        #expect(ReleaseNotes.blocks(md) == [
            .paragraph("First public beta of **Cartuccia**: manage it."),
            .heading("What's new"), .bullet("Patch page"), .bullet("Keyboard & sticks"), .bullet("Third"),
            .paragraph("End"),
        ])
    }

    @Test func parsesAndSkipsDrafts() throws {
        let r = try AppUpdate.parseReleases(Self.json(Self.sample))
        #expect(r.map(\.tag) == ["v0.2-beta", "v0.1-beta"])
        #expect(r[0].assets.count == 2)
    }

    @Test func picksNewerWithChecksum() throws {
        let r = try AppUpdate.parseReleases(Self.json(Self.sample))
        guard case .available(let c) = AppUpdate.check(current: "0.1 beta", releases: r) else { Issue.record("niente aggiornamento"); return }
        #expect(c.dmg.name == "Cartuccia-0.2-beta.dmg")
        #expect(c.checksumAsset?.name == "Cartuccia-0.2-beta.dmg.sha256")
        #expect(AppUpdate.check(current: "0.2 beta", releases: r) == .upToDate)
        // da una versione finale le beta non si propongono
        #expect(AppUpdate.check(current: "0.1", releases: r) == .upToDate)
    }

    @Test func noChecksumMeansManual() throws {
        var s = Self.sample
        s[1]["assets"] = [["name": "Cartuccia-0.2-beta.dmg", "browser_download_url": "https://github.com/x/y/a.dmg", "size": 10]]
        let r = try AppUpdate.parseReleases(Self.json(s))
        guard case .manualOnly = AppUpdate.check(current: "0.1 beta", releases: r) else { Issue.record("doveva essere manuale"); return }
        s[1]["body"] = "Note\nSHA-256: \(Self.hex)\n"
        let r2 = try AppUpdate.parseReleases(Self.json(s))
        guard case .available(let c) = AppUpdate.check(current: "0.1 beta", releases: r2) else { Issue.record("niente"); return }
        #expect(c.sha256 == Self.hex)
    }

    @Test func httpAssetsAreIgnored() throws {
        var s = Self.sample
        s[1]["assets"] = [["name": "Cartuccia-0.2-beta.dmg", "browser_download_url": "http://evil.example/a.dmg", "size": 10]]
        let r = try AppUpdate.parseReleases(Self.json(s))
        #expect(r[0].assets.isEmpty)
    }

    @Test func checksumFileFormats() {
        #expect(AppUpdate.sha256(in: "\(Self.hex)  Cartuccia-0.2.dmg\n", for: "Cartuccia-0.2.dmg") == Self.hex)
        #expect(AppUpdate.sha256(in: "\(Self.hex)  Altro-0.2.dmg\n", for: "Cartuccia-0.2.dmg") == nil)
        #expect(AppUpdate.sha256(in: "SHA256: \(Self.hex.uppercased())") == Self.hex)
        #expect(AppUpdate.sha256(in: "niente qui") == nil)
    }

    func tempDir() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("AppUpdateTests-" + UUID().uuidString) }

    func candidate(payload: Data, notes: String) throws -> AppUpdate.Candidate {
        var s = Self.sample
        s[1]["body"] = notes
        s[1]["assets"] = [["name": "Cartuccia-0.2-beta.dmg", "browser_download_url": "https://github.com/x/y/a.dmg", "size": payload.count],
                          ["name": "Cartuccia-0.2-beta.dmg.sha256", "browser_download_url": "https://github.com/x/y/a.dmg.sha256", "size": 90]]
        guard case .available(let c) = AppUpdate.check(current: "0.1 beta", releases: try AppUpdate.parseReleases(Self.json(s))) else {
            throw AppUpdate.UpdateError.noChecksum
        }
        return c
    }

    @Test func downloadIsVerified() async throws {
        let payload = Data("immagine disco finta".utf8)
        let good = SHA256.hash(data: payload).map { String(format: "%02x", $0) }.joined()
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = try candidate(payload: payload, notes: "")
        let url = try await AppUpdate.downloadVerified(c, to: dir,
            fetchText: { _ in "\(good)  Cartuccia-0.2-beta.dmg" },
            download: { _, dst in try payload.write(to: dst) })
        #expect(try Data(contentsOf: url) == payload)
    }

    @Test func wrongDownloadIsDeleted() async throws {
        let payload = Data("immagine disco finta".utf8)
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let c = try candidate(payload: payload, notes: "")
        await #expect(throws: AppUpdate.UpdateError.checksumMismatch) {
            _ = try await AppUpdate.downloadVerified(c, to: dir,
                fetchText: { _ in "\(Self.hex)  Cartuccia-0.2-beta.dmg" },
                download: { _, dst in try payload.write(to: dst) })
        }
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).isEmpty)
        await #expect(throws: AppUpdate.UpdateError.incomplete) {
            _ = try await AppUpdate.downloadVerified(c, to: dir,
                fetchText: { _ in "\(Self.hex)  Cartuccia-0.2-beta.dmg" },
                download: { _, dst in try Data("corto".utf8).write(to: dst) })
        }
    }

    @Test func replaceScriptQuotesAndRollsBack() {
        let s = AppUpdate.replaceScript(pid: 4242, current: "/Applications/Cartuccia.app", staged: "/tmp/it's new/Cartuccia.app",
                                        trashFolder: "/Users/x/.Trash")
        #expect(s.contains("kill -0 4242"))
        #expect(s.contains(#"'/tmp/it'\''s new/Cartuccia.app'"#))
        #expect(s.contains("mv '/Users/x/.Trash/Cartuccia (versione precedente).app' '/Applications/Cartuccia.app'"))
        #expect(!s.contains("rm -rf '/Applications"))
    }
}

@Suite("Registro diagnostico")
struct DiagnosticLogTests {
    func make(max: Int = 400, keep: Int = 2) -> DiagnosticLog {
        DiagnosticLog(folder: FileManager.default.temporaryDirectory.appendingPathComponent("DiagLog-" + UUID().uuidString), maxBytes: max, keep: keep)
    }

    @Test func redactsPersonalData() {
        let log = make()
        log.addSecret("f00dcafe")
        let t = log.redact("\(NSHomeDirectory())/Documents a 192.168.1.40:5555 da utente@example.com seriale f00dcafe")
        #expect(t == "~/Documents a <ip> da <email> seriale <serial>")
    }

    @Test func redactsApiKeys() {
        let log = make()
        log.addSecret("a1b2c3d4e5f6", label: "api-key")
        let t = log.redact("GET https://retroachievements.org/API/x.php?u=io&y=a1b2c3d4e5f6 failed")
        #expect(t == "GET https://retroachievements.org/API/x.php?u=io&y=<api-key> failed")
    }

    @Test func privateFileIsCreatedWith0600() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PrivateFile-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("chiavi.json")
        func mode() throws -> Int { (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as! NSNumber).intValue }
        try PrivateFile.write(Data("uno".utf8), to: url)
        #expect(try mode() == 0o600)
        // sopra un file vecchio leggibile da tutti: il nuovo prende 0600 e il contenuto cambia
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        try PrivateFile.write(Data("due".utf8), to: url)
        #expect(try mode() == 0o600)
        #expect(try String(contentsOf: url, encoding: .utf8) == "due")
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["chiavi.json"])
    }

    @Test func rotatesAndKeepsAtMostN() throws {
        let log = make(max: 300, keep: 2)
        defer { try? FileManager.default.removeItem(at: log.folder) }
        for i in 0..<40 { log.info("prova", "riga numero \(i) con un po' di testo") }
        let files = log.files().map(\.lastPathComponent)
        #expect(files == ["cartuccia.2.log", "cartuccia.1.log", "cartuccia.log"])
        for f in log.files() { #expect((try FileManager.default.attributesOfItem(atPath: f.path)[.size] as! NSNumber).intValue <= 300) }
        let last = String(decoding: try Data(contentsOf: log.current), as: UTF8.self)
        #expect(last.contains("riga numero 39"))
    }

    @Test func exportsHeaderAndLines() throws {
        let log = make(max: 10_000)
        defer { try? FileManager.default.removeItem(at: log.folder) }
        log.error("adb", "collegamento perso")
        let out = log.folder.appendingPathComponent("export.log")
        try log.export(to: out, header: ["Version": "0.1 beta", "macOS": "26.1"])
        let t = String(decoding: try Data(contentsOf: out), as: UTF8.self)
        #expect(t.hasPrefix("Cartuccia — diagnostic log\nVersion: 0.1 beta\nmacOS: 26.1\n"))
        #expect(t.contains("[ERROR] adb: collegamento perso"))
    }
}
