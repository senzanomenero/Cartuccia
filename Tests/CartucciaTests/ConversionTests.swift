import Foundation
import Testing
@testable import CartucciaCore

@Suite("Conversioni")
struct ConversionTests {
    let config = ConversionConfig.default
    // Estensioni come nei systeminfo.txt di un Thor.
    let switchExts = ["nca", "nro", "nso", "nsp", "xci"]
    let ps2Exts = ["bin", "chd", "ciso", "cso", "elf", "iso", "m3u", "img"]
    let gbaExts = ["gba", "gb", "zip", "7z"]

    @Test func nszIsNecessaryWhenUnsupported() {
        let c = ConversionPlanner.choice(for: "nsz", folder: "switch", supported: switchExts,
                                         config: config, settings: ConversionSettings())
        #expect(c?.rule.id == "switch-nsz")
        #expect(c?.necessary == true && c?.enabled == true)
        #expect(c?.rule.needsKeys == true)
    }

    @Test func nszNotNeededIfSupported() {
        let c = ConversionPlanner.choice(for: "nsz", folder: "switch", supported: switchExts + ["nsz"],
                                         config: config, settings: ConversionSettings())
        #expect(c == nil)
    }

    @Test func necessaryCanBeDisabledPerConsole() {
        var s = ConversionSettings()
        let rule = config.rules.first { $0.id == "switch-nsz" }!
        s.set(rule, folder: "switch", enabled: false)
        let c = ConversionPlanner.choice(for: "nsz", folder: "switch", supported: switchExts, config: config, settings: s)
        #expect(c?.enabled == false)
        s.set(rule, folder: "switch", enabled: true)
        #expect(s.necessaryDisabled.isEmpty)
    }

    @Test func recommendedIsOptIn() {
        var s = ConversionSettings()
        let off = ConversionPlanner.choice(for: "iso", folder: "ps2", supported: ps2Exts, config: config, settings: s)
        #expect(off?.rule.id == "ps2-chd" && off?.necessary == false && off?.enabled == false)
        s.set(off!.rule, folder: "ps2", enabled: true)
        let on = ConversionPlanner.choice(for: "iso", folder: "ps2", supported: ps2Exts, config: config, settings: s)
        #expect(on?.enabled == true)
        // Attiva per ps2 non vuol dire attiva per psp
        let psp = ConversionPlanner.choice(for: "iso", folder: "psp", supported: [], config: config, settings: s)
        #expect(psp?.rule.id == "psp-chd" && psp?.enabled == false)
    }

    /// Archivi: si estraggono sempre, anche se la cartella cita zip/7z; mai per gli arcade.
    @Test func archivesAlwaysExtractedExceptArcade() {
        for ext in ["zip", "7z", "rar"] {
            let gba = ConversionPlanner.choice(for: ext, folder: "gba", supported: gbaExts, config: config, settings: ConversionSettings())
            #expect(gba?.rule.id == "extract-archives" && gba?.necessary == true && gba?.enabled == true)
            let psx = ConversionPlanner.choice(for: ext, folder: "psx", supported: ["cue", "bin", "chd"], config: config, settings: ConversionSettings())
            #expect(psx?.rule.id == "extract-archives")
            for arcade in ["mame", "arcade", "neogeo", "fbneo"] {
                #expect(ConversionPlanner.choice(for: ext, folder: arcade, supported: ["zip"], config: config, settings: ConversionSettings()) == nil)
            }
        }
    }

    /// Dentro zip e 7z si riconosce la console dai nomi dei file (7z solo se c'è 7zz).
    @Test func archiveEntriesAreRead() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(repeating: 7, count: 1000).write(to: dir.appendingPathComponent("Gioco.gba"))
        try Data("ciao".utf8).write(to: dir.appendingPathComponent("leggimi.txt"))
        func run(_ tool: String, _ args: [String]) throws {
            let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args; p.currentDirectoryURL = dir
            p.standardOutput = FileHandle.nullDevice; try p.run(); p.waitUntilExit()
        }
        try run("/usr/bin/zip", ["-q", "a.zip", "Gioco.gba", "leggimi.txt"])
        #expect(Set(Detector.archiveEntries(dir.appendingPathComponent("a.zip")) ?? []) == ["Gioco.gba", "leggimi.txt"])
        if let z = Detector.sevenZip {
            try run(z, ["a", "-bd", "a.7z", "Gioco.gba", "leggimi.txt"])
            #expect(Set(Detector.archiveEntries(dir.appendingPathComponent("a.7z")) ?? []) == ["Gioco.gba", "leggimi.txt"])
        }
    }

    @Test func unknownSupportMeansNoAutomaticConversion() {
        let c = ConversionPlanner.choice(for: "nsz", folder: "switch", supported: [], config: config, settings: ConversionSettings())
        #expect(c == nil)
    }

    @Test func cueToChdForCdSystems() {
        var s = ConversionSettings()
        let r = config.rules.first { $0.id == "cd-chd" }!
        s.set(r, folder: "psx", enabled: true)
        let c = ConversionPlanner.choice(for: "cue", folder: "psx", supported: ["cue", "chd"], config: config, settings: s)
        #expect(c?.enabled == true)
        #expect(ConversionPlanner.outputName(for: "Final Fantasy VII (Disc 1).cue", rule: r) == "Final Fantasy VII (Disc 1).chd")
        #expect(ConversionPlanner.choice(for: "cue", folder: "gba", supported: [], config: config, settings: s) == nil)
    }

    @Test func argumentExpansion() {
        let r = config.rules.first { $0.id == "switch-nsz" }!
        let a = r.expand(r.arguments, input: "/a/Gioco.nsz", output: "/t/Gioco.nsp", outdir: "/t", keys: "/k/prod.keys")
        #expect(a == ["-D", "/a/Gioco.nsz", "-o", "/t", "--keys", "/k/prod.keys"])
    }

    @Test func configRoundTripsAsJSON() throws {
        let d = try JSONEncoder().encode(config)
        let back = try JSONDecoder().decode(ConversionConfig.self, from: d)
        #expect(back.rules == config.rules)
        #expect(String(decoding: d, as: UTF8.self).contains("\"regole\""))
    }
}
