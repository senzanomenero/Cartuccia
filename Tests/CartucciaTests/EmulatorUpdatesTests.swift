import Testing
import Foundation
@testable import CartucciaCore

@Suite("Aggiornamenti emulatori")
struct EmulatorUpdatesTests {
    typealias E = EmulatorUpdates

    @Test func versioni() {
        #expect(E.components("v1.20.4") == [1, 20, 4])
        #expect(E.components("1.22.2_GIT") == [1, 22, 2])
        #expect(E.components("2609b") == [2609, 2])
        #expect(E.components("0.8.0.rc3") == [0, 8, 0])
        #expect(E.components("2126.2") == [2126, 2])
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

    @Test func releaseGitHub() throws {
        let json = """
        [{"tag_name":"v1.5.0-rc","prerelease":true,"assets":[{"name":"gamenative-v1.5.0.apk","browser_download_url":"https://x/a.apk"}]},
         {"tag_name":"v1.4.0","prerelease":false,"html_url":"https://x/r","assets":[
           {"name":"gamenative-v1.4.0-legacy-xr.apk","browser_download_url":"https://x/legacy.apk"},
           {"name":"gamenative-v1.4.0.apk","browser_download_url":"https://x/ok.apk","size":123}]}]
        """
        let r = try #require(E.parseReleases(Data(json.utf8), asset: #"^gamenative-v[0-9.]+\.apk$"#))
        #expect(r.version == "v1.4.0")
        #expect(r.apk.absoluteString == "https://x/ok.apk")
        #expect(r.size == 123)
    }

    @Test func altreFonti() throws {
        let p = try #require(E.parsePPSSPP(#"<a href="https://www.ppsspp.org/files/1_20_3/ppsspp.apk"> <a href="https://www.ppsspp.org/files/1_20_4/ppsspp.apk">"#))
        #expect(p.version == "1.20.4")
        #expect(p.apk.absoluteString == "https://www.ppsspp.org/files/1_20_4/ppsspp.apk")
        let ra = try #require(E.parseRetroArch(#"href="/stable/1.9.9/" href="/stable/1.22.2/" href="/stable/1.22.1/""#, apk: "RetroArch_aarch64.apk"))
        #expect(ra.version == "1.22.2")
        #expect(ra.apk.absoluteString == "https://buildbot.libretro.com/stable/1.22.2/android/RetroArch_aarch64.apk")
        let d = try #require(E.parseDolphin(Data(#"{"shortrev":"2609b","artifacts":[{"system":"Windows x64","url":"https://w"},{"system":"Android","url":"https://dl/dolphin-2609b.apk"}]}"#.utf8)))
        #expect(d.version == "2609b")
        #expect(d.apk.absoluteString == "https://dl/dolphin-2609b.apk")
    }

    @Test func esitoInstallazione() {
        #expect(E.installMessage("Performing Streamed Install\nSuccess").ok)
        #expect(!E.installMessage("Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: ...]").ok)
        #expect(E.installMessage("Failure [INSTALL_FAILED_VERSION_DOWNGRADE]").message.contains("più recente"))
    }
}
