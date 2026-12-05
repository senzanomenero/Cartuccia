import Testing
import Foundation
@testable import CartucciaCore

@Suite("Installazione e copie degli APK")
struct ApkInstallTests {
    /// Copia più vecchia di quella installata: si riconosce prima e si spiega come tornare indietro.
    @Test func downgradeIsExplained() {
        #expect(ApkInstall.backupCode("1.4.0 (140)") == 140)
        #expect(ApkInstall.backupCode("v0.2.1 (32873047)") == 32873047)
        #expect(ApkInstall.backupCode("senza codice") == nil)
        #expect(ApkInstall.isDowngrade(backup: 140, installed: 150))
        #expect(!ApkInstall.isDowngrade(backup: 150, installed: 150))
        #expect(!ApkInstall.isDowngrade(backup: 160, installed: 150))
        #expect(!ApkInstall.isDowngrade(backup: 140, installed: nil))   // non installata: si installa
        let m = EmulatorUpdates.installMessage("Failure [INSTALL_FAILED_VERSION_DOWNGRADE: Downgrade detected]").message
        #expect(m.contains("disinstallalo") && m.contains("salvataggi"))
    }

    @Test func kinds() {
        #expect(ApkInstall.kind(of: URL(fileURLWithPath: "/a/App.APKS")) == .apks)
        #expect(ApkInstall.kind(of: URL(fileURLWithPath: "/a/App.xapk")) == .xapk)
        #expect(ApkInstall.kind(of: URL(fileURLWithPath: "/a/App.zip")) == nil)
    }

    @Test func apksBundleBaseFirstAndForeignABIOut() throws {
        let p = try ApkInstall.plan(entries: ["toc.pb", "splits/split_config.it.apk", "splits/base-master.apk",
                                              "splits/split_config.arm64_v8a.apk", "splits/split_config.x86_64.apk",
                                              "splits/split_config.xxhdpi.apk", "__MACOSX/._base.apk"])
        #expect(p.apks == ["splits/base-master.apk", "splits/split_config.arm64_v8a.apk", "splits/split_config.it.apk", "splits/split_config.xxhdpi.apk"])
        #expect(p.obb.isEmpty)
    }

    @Test func xapkWithObb() throws {
        let p = try ApkInstall.plan(entries: ["manifest.json", "icon.png", "com.example.game.apk", "config.arm64_v8a.apk",
                                              "Android/obb/com.example.game/main.42.com.example.game.obb"])
        #expect(p.apks == ["com.example.game.apk", "config.arm64_v8a.apk"])
        #expect(p.obb.map(\.remote) == ["/sdcard/Android/obb/com.example.game/main.42.com.example.game.obb"])
    }

    @Test func obbWithStrangePackageIsIgnored() throws {
        let p = try ApkInstall.plan(entries: ["base.apk", "Android/obb/../evil/main.obb", "Android/obb/x;rm -rf/main.obb"])
        #expect(p.obb.isEmpty)
    }

    @Test func singleAndEmpty() throws {
        #expect(try ApkInstall.plan(entries: ["Emu 1.2.apk"]).apks == ["Emu 1.2.apk"])
        #expect(throws: ApkInstall.InstallError.noApk) { try ApkInstall.plan(entries: ["info.json", "icon.png"]) }
    }

    @Test func sessionCommands() {
        #expect(ApkInstall.sessionID("Success: created install session [1234567]") == 1234567)
        #expect(ApkInstall.sessionID("Failure") == nil)
        let w = ApkInstall.writeCommand(session: 12, index: 0, entry: "splits/base-master (1).apk", size: 100, remote: "/data/local/tmp/.ab12cd34.cartuccia-tmp")
        #expect(w == "pm install-write -S 100 12 '0_base-master__1_.apk' '/data/local/tmp/.ab12cd34.cartuccia-tmp'")
        #expect(ApkInstall.commitCommand(session: 12) == "pm install-commit 12")
    }

    @Test func pmPathAndVersion() {
        let out = "package:/data/app/~~a1==/org.ppsspp.ppsspp-b2==/base.apk\npackage:/data/app/~~a1==/org.ppsspp.ppsspp-b2==/split_config.arm64_v8a.apk\nWARNING: foo\n"
        #expect(ApkInstall.parsePmPath(out).count == 2)
        #expect(ApkInstall.parsePmPath("package:/data/../x.apk").isEmpty)
        #expect(ApkInstall.pmPathCommand("org.ppsspp.ppsspp") == "pm path org.ppsspp.ppsspp")
        #expect(ApkInstall.pmPathCommand("x; rm -rf /") == nil)
        let v = ApkInstall.parseVersion("    versionCode=11900 minSdk=21 targetSdk=34\n    versionName=1.19.3\n")
        #expect(v?.name == "1.19.3" && v?.code == 11900)
        #expect(ApkInstall.backupFolderName(versionName: "2.0/beta", versionCode: 7) == "2.0-beta (7)")
    }

    @Test func backupsSortedByCode() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for (n, apk) in [("1.0 (10)", true), ("1.2 (12)", true), ("vuota (99)", false)] {
            let d = root.appendingPathComponent("org.x.app/\(n)")
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            if apk { try Data("PK".utf8).write(to: d.appendingPathComponent("base.apk")) }
        }
        #expect(ApkInstall.backups(in: root, package: "org.x.app").map(\.lastPathComponent) == ["1.2 (12)", "1.0 (10)"])
    }

    @Test func savedButNotInstalled() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("apk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for (pkg, ver, apk) in [("org.installed.app", "1 (1)", true), ("org.gone.app", "2 (2)", true),
                                ("org.empty.app", "3 (3)", false), (".abcd.partial", "x", true)] {
            let d = root.appendingPathComponent("\(pkg)/\(ver)")
            try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            if apk { try Data("PK".utf8).write(to: d.appendingPathComponent("base.apk")) }
        }
        #expect(ApkInstall.savedNotInstalled(in: root, installed: ["org.installed.app"]) == ["org.gone.app"])
    }
}
