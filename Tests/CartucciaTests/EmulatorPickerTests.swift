import Foundation
import Testing
@testable import CartucciaCore

@Suite("Scelta dell'emulatore all'avvio")
struct EmulatorPickerTests {
    let catalog = GameLaunchTests.catalog
    let records = GameLaunch.parseLog(GameLaunchTests.log)
    func q(_ s: String) -> String { "'" + s + "'" }
    func sys(_ folder: String) -> String { folder.lowercased() == "game boy advance" ? "gba" : folder.lowercased() }

    // MARK: elenco degli emulatori

    @Test func onlyInstalledAndCompatible() {
        // PPSSPP e Eden installati: per la PSP c'è solo PPSSPP
        let psp = GameLaunch.options(path: "/sdcard/ROMs/psp/x.iso", log: [], catalog: catalog,
                                     installed: ["org.ppsspp.ppsspp", "dev.eden.eden_emulator"])
        #expect(psp.map(\.package) == ["org.ppsspp.ppsspp"])
        #expect(psp.first?.name == "PPSSPP")
    }

    @Test func retroArchOnceAndLast() {
        let psp = GameLaunch.options(path: "/sdcard/ROMs/psp/x.iso", log: [], catalog: catalog,
                                     installed: ["com.retroarch.aarch64", "org.ppsspp.ppsspp"])
        // ES-DE elenca prima il core di RetroArch, ma in automatico i dedicati vengono prima
        #expect(psp.map(\.package) == ["org.ppsspp.ppsspp", "com.retroarch.aarch64"])
        #expect(psp.last?.name == "RetroArch")
    }

    @Test func dualScreenFirstOnDS() {
        let nds = GameLaunch.options(path: "/sdcard/ROMs/nds/x.nds", log: [], catalog: catalog,
                                     installed: ["com.retroarch.aarch64", "me.magnum.melonds", "me.magnum.melondualds"])
        #expect(nds.map(\.package) == ["me.magnum.melondualds", "me.magnum.melonds", "com.retroarch.aarch64"])
        // stesso pacchetto sotto MELONDS e WATERMELONDS: nome più preciso
        #expect(nds.first?.name == "WatermelonDS")
    }

    @Test func cocoonOnlyEmulatorIsAnOption() {
        // PokeDaisy non è nel catalogo di ES-DE ma Cocoon lo usa per i GBA
        let gba = GameLaunch.options(path: "/sdcard/ROMs/gba/Nuovo.gba", log: records, catalog: catalog,
                                     installed: ["com.pokedaisy.app", "com.retroarch.aarch64"])
        #expect(gba.map(\.package) == ["com.pokedaisy.app", "com.retroarch.aarch64"])
        #expect(gba.first?.name == "PokeDaisy")
    }

    @Test func oneVersusMany() {
        let one = GameLaunch.options(path: "/sdcard/ROMs/switch/x.nsp", log: [], catalog: catalog,
                                     installed: ["dev.eden.eden_emulator"])
        #expect(one.count == 1)   // niente selettore
        let two = GameLaunch.options(path: "/sdcard/ROMs/switch/x.nsp", log: [], catalog: catalog,
                                     installed: ["dev.eden.eden_emulator", "org.kenjinx.android"])
        #expect(two.count == 2)   // selettore «Avvia con:»
    }

    // MARK: priorità di risoluzione

    @Test func preferenceWinsOverCocoon() throws {
        // Cocoon ha aperto Verde.gba con RetroArch; la scelta del gioco dice PokeDaisy
        let installed: Set<String> = ["com.retroarch.aarch64", "com.pokedaisy.app"]
        let auto = try GameLaunch.plan(path: "/sdcard/ROMs/gba/Verde.gba", log: records, grants: [:], quote: q,
                                       catalog: catalog, installed: installed).get()
        #expect(auto.package == "com.retroarch.aarch64")
        #expect(auto.arguments.contains("mgba_libretro_android.so"))   // modo di Cocoon, con il suo core
        let chosen = try GameLaunch.plan(path: "/sdcard/ROMs/gba/Verde.gba", log: records, grants: [:], quote: q,
                                         catalog: catalog, installed: installed, allFiles: ["com.pokedaisy.app"],
                                         preferred: "com.pokedaisy.app").get()
        #expect(chosen.package == "com.pokedaisy.app")
    }

    @Test func preferenceOfAnotherEmulatorSkipsCocoon() throws {
        // Cocoon usa Eden per la Switch; il gioco preferisce Kenji-NX
        let installed: Set<String> = ["dev.eden.eden_emulator", "org.kenjinx.android"]
        let grants = ["dev.eden.eden_emulator": ["primary:ROMs/switch"], "org.kenjinx.android": ["primary:ROMs/switch"]]
        let auto = try GameLaunch.plan(path: "/sdcard/ROMs/switch/Smash.nsp", log: records, grants: grants, quote: q,
                                       catalog: catalog, installed: installed).get()
        #expect(auto.package == "dev.eden.eden_emulator")
        let kenji = GameLaunch.plan(path: "/sdcard/ROMs/switch/Smash.nsp", log: records, grants: grants, quote: q,
                                    catalog: catalog, installed: installed, preferred: "org.kenjinx.android")
        if case .success(let p) = kenji { #expect(p.package == "org.kenjinx.android") }
        else if case .failure(let f) = kenji {
            // anche se il comando di ES-DE non si può costruire, mai un altro emulatore al suo posto
            #expect(f != .neverLaunched)
            switch f { case .noFolderPermission(let n, _), .unknownShape(let n): #expect(n.contains("Kenji")); default: break }
        }
    }

    @Test func fallbackWithoutCocoon() throws {
        // nessun avvio di Cocoon: su DS vince l'emulatore per i due schermi, RetroArch per ultimo
        let installed: Set<String> = ["com.retroarch.aarch64", "me.magnum.melonds", "me.magnum.melondualds"]
        let p = try GameLaunch.plan(path: "/sdcard/ROMs/nds/Nuovo.nds", log: [], grants: [:], quote: q,
                                    catalog: catalog, installed: installed,
                                    allFiles: ["me.magnum.melonds", "me.magnum.melondualds"]).get()
        #expect(p.package == "me.magnum.melondualds")
        // solo RetroArch e un dedicato: il dedicato
        let psp = try GameLaunch.plan(path: "/sdcard/ROMs/psp/x.iso", log: [], grants: [:], quote: q,
                                      catalog: catalog, installed: ["com.retroarch.aarch64", "org.ppsspp.ppsspp"]).get()
        #expect(psp.package == "org.ppsspp.ppsspp")
    }

    @Test func uninstalledPreferenceMeansAutomatic() throws {
        // la scelta salvata non è installata: vale «Automatico»
        let p = try GameLaunch.plan(path: "/sdcard/ROMs/psp/x.iso", log: [], grants: [:], quote: q,
                                    catalog: catalog, installed: ["org.ppsspp.ppsspp"],
                                    preferred: "com.retroarch.aarch64").get()
        #expect(p.package == "org.ppsspp.ppsspp")
    }

    // MARK: preferenze per singolo gioco

    @Test func keysAreStable() {
        let k = LaunchPrefs.key(path: "/sdcard/ROMs/gba/Verde.gba", romRoot: "/sdcard/ROMs", system: sys)
        #expect(k == "gba|Verde.gba")
        #expect(LaunchPrefs.key(path: "/storage/emulated/0/ROMs/gba/Verde.gba", romRoot: "/sdcard/ROMs", system: sys) == k)
        #expect(LaunchPrefs.key(path: "/sdcard/roms/gba/Verde.gba", romRoot: "/sdcard/ROMs/", system: sys) == k)
        #expect(LaunchPrefs.key(path: "/sdcard/ROMs/Game Boy Advance/Sub/X.gba", romRoot: "/sdcard/ROMs", system: sys)
                == "gba|Sub/X.gba")
        #expect(LaunchPrefs.key(path: "/sdcard/Download/x.gba", romRoot: "/sdcard/ROMs", system: sys) == "download|x.gba")
    }

    @Test func newGameAsksFirst() {
        let prefs = LaunchPrefs()
        #expect(prefs.decision("gba|Mai visto.gba", available: ["a"]) == .init(emulator: nil, confirm: true, stale: false))
    }

    @Test func choiceTouchesOnlyThatGame() {
        var prefs = LaunchPrefs()
        prefs.setEmulator("com.pokedaisy.app", for: "gba|Verde.gba")
        prefs.setSkipConfirm(true, for: "gba|Verde.gba")
        #expect(prefs.decision("gba|Verde.gba", available: ["com.pokedaisy.app"])
                == .init(emulator: "com.pokedaisy.app", confirm: false, stale: false))
        // gli altri giochi della stessa console restano su «Automatico» con la conferma
        #expect(prefs.decision("gba|Rosso.gba", available: ["com.pokedaisy.app"])
                == .init(emulator: nil, confirm: true, stale: false))
        #expect(prefs.games.count == 1)
        // tornare ad Automatico e riattivare la conferma toglie la voce
        prefs.setEmulator(nil, for: "gba|Verde.gba")
        prefs.setSkipConfirm(false, for: "gba|Verde.gba")
        #expect(prefs.games.isEmpty)
    }

    @Test func uninstalledEmulatorAsksAgain() {
        var prefs = LaunchPrefs()
        prefs.setEmulator("org.kenjinx.android", for: "switch|Smash.nsp")
        prefs.setSkipConfirm(true, for: "switch|Smash.nsp")
        let d = prefs.decision("switch|Smash.nsp", available: ["dev.eden.eden_emulator"])
        #expect(d == .init(emulator: nil, confirm: true, stale: true))
        // emulatori non ancora letti dal Thor: la scelta si prende per buona
        #expect(prefs.decision("switch|Smash.nsp", available: nil).emulator == "org.kenjinx.android")
    }

    @Test func renameMovesTheKeys() {
        var prefs = LaunchPrefs()
        prefs.setEmulator("com.pokedaisy.app", for: "gba|Verde.gba")
        prefs.setSkipConfirm(true, for: "gba|Verde.gba")
        prefs.setSkipConfirm(true, for: "gba|Rosso.gba")
        let moved = prefs.moved(fromKey: "gba|Verde.gba", toKey: "gba|Pokemon Verde.gba")
        #expect(moved)
        #expect(prefs.games["gba|Verde.gba"] == nil)
        #expect(prefs.entry("gba|Pokemon Verde.gba") == .init(emulator: "com.pokedaisy.app", skipConfirm: true))
        #expect(prefs.entry("gba|Rosso.gba").skipConfirm)
        let none = prefs.moved(fromKey: "gba|Assente.gba", toKey: "gba|Altro.gba")
        #expect(!none)
    }

    @Test func folderRenameMovesTheContents() {
        var prefs = LaunchPrefs()
        prefs.setSkipConfirm(true, for: "psx|FF7/Disc 1.chd")
        prefs.setSkipConfirm(true, for: "psx|FF7 bis.chd")
        prefs.moved(fromKey: "psx|FF7", toKey: "psx|Final Fantasy VII")
        #expect(prefs.entry("psx|Final Fantasy VII/Disc 1.chd").skipConfirm)
        #expect(prefs.entry("psx|FF7 bis.chd").skipConfirm)   // stesso inizio, altro file: non si tocca
        // cartella console intera
        prefs.moved(fromKey: "psx|", toKey: "ps1|")
        #expect(prefs.entry("ps1|Final Fantasy VII/Disc 1.chd").skipConfirm)
        #expect(prefs.entry("ps1|FF7 bis.chd").skipConfirm)
    }

    @Test func storedAsJSON() throws {
        var prefs = LaunchPrefs()
        prefs.setEmulator("org.ppsspp.ppsspp", for: "psp|x.iso")
        let back = try JSONDecoder().decode(LaunchPrefs.self, from: JSONEncoder().encode(prefs))
        #expect(back == prefs)
    }
}

@Suite("PokeDaisy fuori da Cocoon")
struct PokeDaisyLaunchTests {
    let catalog = GameLaunchTests.catalog
    func q(_ s: String) -> String { "'" + s + "'" }

    @Test func listedForDSAndGameBoy() {
        for sys in ["nds", "gba", "gb", "gbc"] {
            let o = GameLaunch.options(path: "/sdcard/ROMs/\(sys)/x.\(sys)", log: [], catalog: catalog,
                                       installed: ["com.pokedaisy.app"])
            #expect(o.map(\.package) == ["com.pokedaisy.app"], "\(sys)")
            #expect(o.first?.name == "PokeDaisy")
        }
        // non per altre console
        #expect(GameLaunch.options(path: "/sdcard/ROMs/psp/x.iso", log: [], catalog: catalog,
                                   installed: ["com.pokedaisy.app"]).isEmpty)
    }

    @Test func dsOrderWithPokeDaisy() {
        let o = GameLaunch.options(path: "/sdcard/ROMs/nds/x.nds", log: [], catalog: catalog,
                                   installed: ["com.retroarch.aarch64", "me.magnum.melondualds", "com.pokedaisy.app"])
        #expect(o.map(\.package) == ["me.magnum.melondualds", "com.pokedaisy.app", "com.retroarch.aarch64"])
    }

    @Test func launchedLikeTheLiveTest() throws {
        // stesso intent provato dal vivo sul Thor (Platino si apre in PokeDaisy)
        let p = try GameLaunch.plan(path: "/sdcard/ROMs/nds/Pokemon - Versione Platino (Italy).nds", log: [], grants: [:],
                                    quote: q, catalog: catalog, installed: ["com.pokedaisy.app"],
                                    allFiles: ["com.pokedaisy.app"], preferred: "com.pokedaisy.app").get()
        #expect(p.package == "com.pokedaisy.app")
        #expect(p.arguments == "-n 'com.pokedaisy.app/.LibraryActivity' -a 'android.intent.action.VIEW' "
                + "-d 'file:///storage/emulated/0/ROMs/nds/Pokemon%20-%20Versione%20Platino%20(Italy).nds' "
                + "-t 'application/octet-stream'")
    }

    @Test func cocoonRecordUsesTheTestedCommand() throws {
        // il registro di Cocoon ha la vecchia LaunchActivity: con il catalogo vale il comando provato
        let records = GameLaunch.parseLog(GameLaunchTests.log)
        let p = try GameLaunch.plan(path: "/sdcard/ROMs/gba/Smeraldo.gba", log: records, grants: [:], quote: q,
                                    catalog: catalog, installed: ["com.pokedaisy.app", "com.retroarch.aarch64"]).get()
        #expect(p.package == "com.pokedaisy.app")
        #expect(p.arguments.contains("/.LibraryActivity"))
        #expect(!p.arguments.contains("LaunchActivity'"))
    }
}
