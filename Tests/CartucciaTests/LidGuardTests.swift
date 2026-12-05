import Testing
import Foundation
@testable import Cartuccia

/// Guardiano della conchiglia: lo script vero eseguito con una shell POSIX e comandi Android finti
/// (`settings`, `dumpsys`, `setprop`, `input` scrivono in un registro). Stdin chiuso = caduta del collegamento.
@Suite("Guardiano della conchiglia", .serialized)
struct LidGuardTests {
    struct Run { let log: [String]; let pidFileLeft: Bool }

    /// `input`: righe mandate allo stdin prima di chiuderlo; `lidClosed`: stato del sensore riportato da `dumpsys window`.
    func run(saved: String = "1|0", input: String, lidClosed: Bool) throws -> Run {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("guard-\(UUID().uuidString)")
        let bin = dir.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let log = dir.appendingPathComponent("log").path
        let lid = lidClosed ? "LID_CLOSED" : "LID_OPEN"
        let fakes = [
            "settings": "echo \"settings $*\" >> \(log)",
            "setprop": "echo \"setprop $*\" >> \(log)",
            "input": "echo \"input $*\" >> \(log)",
            "dumpsys": "if [ \"$1\" = window ]; then echo '  mLidState=\(lid)'; else echo '  mWakefulness=Awake'; fi",
        ]
        for (name, body) in fakes {
            let u = bin.appendingPathComponent(name)
            try ("#!/bin/sh\n" + body + "\n").write(to: u, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: u.path)
        }
        let pidFile = dir.appendingPathComponent("guard.pid").path
        let script = try #require(ThorLid.guardScript(saved: saved))
            .replacingOccurrences(of: ThorLid.guardPidFile, with: pidFile)
            .replacingOccurrences(of: "sleep \(ThorLid.guardSettle)", with: "sleep 0")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "PATH=\(bin.path):/usr/bin:/bin\n" + script]
        let stdin = Pipe(), out = Pipe()
        p.standardInput = stdin
        p.standardOutput = out
        try p.run()
        if !input.isEmpty { stdin.fileHandleForWriting.write(Data(input.utf8)) }
        try stdin.fileHandleForWriting.close()
        p.waitUntilExit()
        let lines = ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        return Run(log: lines, pidFileLeft: FileManager.default.fileExists(atPath: pidFile))
    }

    /// Caduta (Cartuccia chiusa di colpo, cavo staccato): valori originali rimessi, conchiglia chiusa = Thor a dormire.
    @Test func hangupWithLidClosedRestoresAndSleeps() throws {
        let r = try run(input: "", lidClosed: true)
        #expect(r.log.contains("settings put global lid_behavior 1"))
        #expect(r.log.contains("settings put global stay_on_while_plugged_in 0"))
        #expect(r.log.last == "input keyevent KEYCODE_SLEEP")
        #expect(r.log.contains("setprop display.power.state 0"))
        #expect(!r.pidFileLeft)
    }

    /// Caduta a conchiglia aperta: valori rimessi, schermi lasciati accesi (proprietà a 1 come vuole Android).
    @Test func hangupWithLidOpenLeavesScreensOn() throws {
        let r = try run(saved: "null|3", input: "", lidClosed: false)
        #expect(r.log.contains("settings delete global lid_behavior"))
        #expect(r.log.contains("settings put global stay_on_while_plugged_in 3"))
        #expect(!r.log.contains { $0.hasPrefix("input") })
        #expect(r.log.last == "setprop display.power.state 1")
        #expect(!r.pidFileLeft)
    }

    /// Uscita ordinata: «end» = il guardiano esce senza toccare nulla (il ripristino lo fa Cartuccia) e non resta niente.
    @Test func orderlyEndTouchesNothing() throws {
        let r = try run(input: "end\n", lidClosed: true)
        #expect(r.log.isEmpty)
        #expect(!r.pidFileLeft)
    }

    /// Righe diverse da «end» non bastano per uscire senza ripristino.
    @Test func otherInputStillRestores() throws {
        let r = try run(input: "boh\n", lidClosed: false)
        #expect(r.log.contains("settings put global lid_behavior 1"))
    }

    /// Mai testo arbitrario nello script; mai due guardiani (il vecchio fermato con SIGKILL, senza ripristino, solo
    /// se è davvero un guardiano: USR1 resterebbe in coda finché `read` è bloccata).
    @Test func scriptIsSafeAndUnique() throws {
        #expect(ThorLid.guardScript(saved: "1; reboot|0") == nil)
        #expect(ThorLid.guardScript(saved: "1|0 && rm -rf /") == nil)
        let s = try #require(ThorLid.guardScript(saved: "1|0"))
        #expect(s.hasPrefix(": \(ThorLid.guardTag);"))
        #expect(s.contains("grep -q \(ThorLid.guardTag) /proc/$p/cmdline"))
        #expect(s.contains("then kill -9 $p"))
        #expect(!s.contains("USR1"))
        #expect(s.contains("exec >/dev/null 2>&1"))
    }
}
