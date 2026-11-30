import Testing
import Foundation
@testable import ADBKit
@testable import CartucciaCore

/// Nomi ostili verso la shell: i comandi si eseguono davvero in shell POSIX del Mac, in una cartella temporanea.
/// Nessun nome può eseguire codice (file «CANARINO»), troncare il percorso o colpire un altro file.
@Suite("Sicurezza della shell", .serialized)
struct ShellSafetyTests {
    static let names = [
        "Link's Awakening (USA).nsp", "Game \"Test\" (Rev 1) & Bonus.chd", "$(id) `whoami`; rm -rf.rom", "-leading-dash.iso",
        "$(touch CANARINO).gba", "`touch CANARINO`.gba", "'; touch CANARINO; '.gba", "\"; touch CANARINO; \".gba",
        "a\\b\\n\\'c.gba", "spazio finale .gba ", " spazio iniziale.gba", "a\nb.gba", "%s %ROM% %FOO% %BASENAME%.gba", "Pokémon é 日本.gba",
        "* ? [a] {b} ~ #.gba", "|&&>CANARINO.gba",
    ]
    static let shells = ["/bin/dash", "/bin/ksh", "/bin/bash", "/bin/zsh"]

    final class Lab {
        let dir: URL
        init() throws {
            // percorso già risolto (/private/…): i confronti sono byte per byte
            dir = URL(fileURLWithPath: realpath(NSTemporaryDirectory(), nil).map { p in defer { free(p) }; return String(cString: p) }!)
                .appendingPathComponent("cartuccia-shell-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: dir) }
        func path(_ n: String) -> String { dir.path + "/" + n }
        func make(_ n: String, _ text: String = "dati") { FileManager.default.createFile(atPath: path(n), contents: Data(text.utf8)) }
        var content: [String] { (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] }
        var executed: Bool { content.contains { $0.hasPrefix("CANARINO") } }

        /// Lo script arriva dallo standard input, byte per byte come sul Thor (come argomento macOS cambierebbe gli accenti).
        @discardableResult func run(_ shell: String, _ script: String) throws -> String {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: shell)
            p.currentDirectoryURL = dir
            let i = Pipe(), o = Pipe()
            p.standardInput = i; p.standardOutput = o; p.standardError = FileHandle.nullDevice
            try p.run()
            i.fileHandleForWriting.write(Data(script.utf8)); try? i.fileHandleForWriting.close()
            let d = o.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return String(decoding: d, as: UTF8.self)
        }
    }

    @Test(arguments: shells) func quoteKeepsEveryNameLiteral(_ sh: String) throws {
        let lab = try Lab()
        for n in Self.names {
            let p = lab.path(n)
            #expect(try lab.run(sh, "printf %s \(AndroidShell.quote(p))") == p, "\(sh) \(n.debugDescription)")
            #expect(!lab.executed, "\(sh) \(n.debugDescription)")
        }
    }

    @Test(arguments: shells) func fileOperationsHitOnlyTheRightFile(_ sh: String) throws {
        for n in Self.names {
            let lab = try Lab(); lab.make(n); lab.make("altro.gba")
            let q = AndroidShell.quote
            try lab.run(sh, "cp \(q(lab.path(n))) \(q(lab.path(n + ".copia")))")
            try lab.run(sh, "mv -n \(q(lab.path(n + ".copia"))) \(q(lab.path(n + ".mosso")))")
            #expect(FileManager.default.fileExists(atPath: lab.path(n + ".mosso")), "\(sh) \(n.debugDescription)")
            try lab.run(sh, ADBClient.removeCommand(lab.path(n)))
            #expect(Set(lab.content.map { $0.precomposedStringWithCanonicalMapping }) == Set([n + ".mosso", "altro.gba"]
                .map { $0.precomposedStringWithCanonicalMapping }), "\(sh) \(n.debugDescription)")
        }
    }

    @Test func removeKeepsTrailingSpaces() throws {
        let lab = try Lab(); lab.make("gioco.gba"); lab.make("gioco.gba "); lab.make(" gioco.gba")
        try lab.run("/bin/dash", ADBClient.removeCommand(lab.path("gioco.gba ")))
        #expect(Set(lab.content) == ["gioco.gba", " gioco.gba"])
    }

    @Test(arguments: shells) func integrityReadsTheRightBytes(_ sh: String) throws {
        let lab = try Lab()
        for n in Self.names {
            lab.make(n, "byte di \(n)")
            let r = RomIntegrity.parseRead(try lab.run(sh, RomIntegrity.readCommand(path: lab.path(n), size: 4, ext: "gba")))
            #expect(r.head == Data("byte di \(n)".utf8), "\(sh) \(n.debugDescription)")
        }
        #expect(!lab.executed)
    }

    /// `md5sum` non c'è su tutti i Mac: una funzione con lo stesso risultato.
    static let md5 = "md5sum() { /sbin/md5 -q | sed 's/$/  -/'; }\n"

    @Test(arguments: shells) func achievementHashesUseIndexes(_ sh: String) throws {
        let lab = try Lab()
        for (i, n) in Self.names.enumerated() { lab.make(n, "rom \(i)") }
        let paths = Self.names.map(lab.path)
        for method in [RetroAchievements.HashMethod.plain, .nesHeader] {
            var got: [Int: String] = [:]
            for s in RetroAchievements.hashScripts(method, paths: paths) {
                got.merge(RetroAchievements.parseHashes(try lab.run(sh, Self.md5 + s))) { $1 }
            }
            #expect(got.count == paths.count, "\(sh)")
            #expect(Set(got.values).count == paths.count, "\(sh)")     // ogni file la sua impronta
        }
        #expect(!lab.executed)
    }

    @Test func hugeLibrariesAreSplit() {
        let paths = (0..<3000).map { "/sdcard/ROMs/gba/Un gioco dal nome piuttosto lungo numero \($0) (Europe) (En,Fr,De,Es,It).gba" }
        let scripts = RetroAchievements.hashScripts(.nesHeader, paths: paths)
        #expect(scripts.count > 1)
        #expect(scripts.allSatisfy { $0.utf8.count < AndroidShell.maxRequestBytes })
        for i in [0, 1, 1499, 2999] { #expect(scripts.filter { $0.contains("\"H|\(i)|") }.count == 1) }
        #expect(AndroidShell.batches([]).isEmpty)
        // un comando da solo troppo lungo resta solo: lo ferma `sendRequest` con un errore, mai troncato
        #expect(AndroidShell.batches(["a", String(repeating: "x", count: 70_000), "b"]).count == 3)
    }

    @Test(arguments: shells) func discListsWithHostileFolders(_ sh: String) throws {
        let lab = try Lab()
        let folders = ["psx", "psx$(touch CANARINO)", "-delete", "con 'apici' e \"virgolette\"", "a\\tb"]
        for f in folders {
            try FileManager.default.createDirectory(atPath: lab.path(f), withIntermediateDirectories: true)
            for n in ["Gioco (Disc 1).cue", "D|0", "a\\nb.cue", "riga\nD|0"] { FileManager.default.createFile(atPath: lab.path(f) + "/" + n, contents: nil) }
        }
        var out = ""
        for s in LibraryHealth.listScripts(root: lab.dir.path, folders: folders) { out += try lab.run(sh, s) }
        let got = LibraryHealth.parseLists(out, folders: folders)
        for f in folders { #expect(Set(got[f] ?? []) == ["Gioco (Disc 1).cue", "D|0", "a\\nb.cue"], "\(sh) \(f)") }   // l'a capo è saltato
        #expect(!lab.executed)
    }

    @Test(arguments: shells) func libraryScanWithHostileFolders(_ sh: String) throws {
        let lab = try Lab()
        let folders = ["gba", "-delete", "-d", "$(touch CANARINO)", "a\\nb", "spazi  doppi"]
        for f in folders {
            try FileManager.default.createDirectory(atPath: lab.path(f), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: lab.path(f) + "/Gioco \\t $(touch CANARINO).gba", contents: Data("12345".utf8))
            FileManager.default.createFile(atPath: lab.path(f) + "/falso\nD|intruso||.gba", contents: nil)
        }
        FileManager.default.createFile(atPath: lab.path("-delete") + "/systeminfo.txt", contents: Data("1\n2\n3\n4\nConsole\n6\n7\n.gba\n".utf8))
        // `stat -c` di Android: qui una versione con lo stesso formato
        let bin = lab.dir.appendingPathComponent(".bin"); try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        let stat = bin.appendingPathComponent("stat")
        try "#!/bin/bash\nshift 2\nfor f; do printf 'regular file|%s|%s\\n' \"$(/usr/bin/stat -f %z -- \"$f\")\" \"$f\"; done\n"
            .write(to: stat, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stat.path)
        let out = try lab.run(sh, "PATH=\(AndroidShell.quote(bin.path)):$PATH\n" + LibraryScan.script(root: lab.dir.path))
        let lines = out.split(separator: "\n").map(String.init)
        for f in folders {
            #expect(lines.contains { $0.hasPrefix("D|\(f)|") }, "\(sh) \(f)")
            #expect(lines.contains { LibraryScan.relative($0.split(separator: "|", maxSplits: 2).last.map(String.init) ?? "")
                == f + "/Gioco \\t $(touch CANARINO).gba" }, "\(sh) \(f)")
        }
        #expect(lines.contains("D|-delete|Console|.gba"), "\(sh)")
        #expect(!lines.contains { $0.contains("intruso") }, "\(sh)")
        #expect(!lab.executed)
        #expect(Set(lab.content).isSuperset(of: folders))      // nessuna cartella eliminata
    }

    @Test func protectedFoldersAreNormalized() {
        for p in ["/sdcard//ROMs", "/sdcard/./ROMs", "/sdcard/ROMs/.", "/sdcard/ROMs/", "/sdcard/ROMs//", "//sdcard///roms/./", "/sdcard/ROMs ",
                  "/SDCARD/roms", "/storage/emulated/0/./ROMs", "/storage/1234-ABCD/", "/storage/./1234-ABCD", "/storage/1234-ABCD//ROMs",
                  "/data/media/0/ROMs", "/mnt/user/0/primary/ROMs", "/sdcard/.", "/.", "//", "", "/sdcard/ROMs/..", "/sdcard/x/../ROMs", "..",
                  "ROMs", "/sdcard/ROMs/*", "/sdcard/Android/./data"] {
            #expect(ADBClient.isProtected(p), "\(p.debugDescription)")
        }
        for p in ["/sdcard/ROMs/switch", "/sdcard//ROMs//gba/Gioco.gba", "/sdcard/ROMs/gba/Gioco.gba ", "/sdcard/ROMs/...", "/sdcard/ROMs/a..b",
                  "/sdcard/Android/data/com.esempio.app/cache", "/storage/1234-ABCD/ROMs/gba"] {
            #expect(!ADBClient.isProtected(p), "\(p.debugDescription)")
        }
    }

    @Test func packageNames() {
        for p in ["com.retroarch.aarch64", "dev.eden.eden_emulator", "a.b", "org.ppsspp.ppsspp", "A.B2_c"] { #expect(AndroidShell.isValidPackage(p), "\(p)") }
        for p in ["", "android", "x'; touch CANARINO; echo '", "com.a;rm -rf /", "com.a$(id)", "com.`id`", "com..a", ".com.a", "com.a.", "com.1a",
                  "com.a b", "com.a\nb", "com.à", "com.a/b", "com.a-b", "-com.a", String(repeating: "a", count: 300) + ".b"] {
            #expect(!AndroidShell.isValidPackage(p), "\(p.debugDescription)")
        }
    }

    @Test(arguments: shells) func maliciousApkPackageNeverReachesTheShell(_ sh: String) throws {
        let lab = try Lab()
        let evil = ["x'; touch CANARINO; echo '", "a.b; touch CANARINO", "a.$(touch CANARINO)"]
        let r = Cleanup.packageVersionScripts(evil + ["com.buona.app"])
        #expect(r.valid == ["com.buona.app"])
        #expect(r.scripts.count == 1)
        #expect(!r.scripts.joined().contains("CANARINO"))
        let out = try lab.run(sh, "dumpsys() { echo \"versionCode=42 $2\"; }\n" + r.scripts.joined())
        #expect(out == "P|0\nversionCode=42 com.buona.app\n")
        #expect(!lab.executed)
    }

    @Test(arguments: shells) func apkWithHostileNames(_ sh: String) throws {
        let lab = try Lab()
        let paths = Self.names.map(lab.path)
        for s in Cleanup.apkManifestScripts(paths: paths) {
            // unzip finto: scrive il nome ricevuto; base64 finto: lo lascia passare
            let out = try lab.run(sh, "unzip() { printf %s \"$2\"; }\nbase64() { cat; }\n" + s)
            for (i, p) in paths.enumerated() where !p.contains("\n") { #expect(out.contains("A|\(i)\n\(p)\n"), "\(sh) \(p.debugDescription)") }
        }
        #expect(!lab.executed)
    }

    @Test(arguments: shells) func launchArgumentsAreLiteral(_ sh: String) throws {
        let lab = try Lab()
        let am = "am() { for x in \"$@\"; do printf '%s\\001' \"$x\"; done; }\nam "
        let cmd = ESDELaunch.Command(label: "X (Standalone)", emulator: "X", template:
            "%EMULATOR_X% %ACTION%=android.intent.action.VIEW %EXTRABOOL_resume%=false %EXTRA_rom%=%ROM% %EXTRA_base%=%BASENAME%")
        for n in Self.names {
            let p = lab.path(n)
            let env = ESDELaunch.Env(path: p, package: "com.x", component: "com.x/.A", trees: [], allFiles: true)
            guard case .success(let a) = ESDELaunch.arguments(cmd, env: env, quote: AndroidShell.quote) else {
                Issue.record("rifiutato: \(n.debugDescription)"); continue
            }
            let got = try lab.run(sh, am + a).components(separatedBy: "\u{1}")
            #expect(got.contains(p), "\(sh) \(n.debugDescription)")
            #expect(got.contains(((n as NSString).lastPathComponent as NSString).deletingPathExtension), "\(sh) \(n.debugDescription)")
        }
        #expect(!lab.executed)
        // un valore non booleano in un posto booleano non passa
        let bad = ESDELaunch.Command(label: "X", emulator: "X", template: "%EMULATOR_X% %EXTRABOOL_a%=%ROM%")
        let env = ESDELaunch.Env(path: "/x; touch CANARINO", package: "com.x", component: "com.x/.A", trees: [], allFiles: true)
        guard case .failure = ESDELaunch.arguments(bad, env: env, quote: AndroidShell.quote) else { Issue.record("accettato"); return }
    }
}
