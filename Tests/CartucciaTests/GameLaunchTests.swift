import Foundation
import Testing
@testable import CartucciaCore

@Suite("Avvio dei giochi")
struct GameLaunchTests {
    static let log = """
    [2026-11-19 14:16:37.746] [INFO] Player: Eden (dev.eden.eden_emulator/org.yuzu.yuzu_emu.activities.EmulationActivity)
    [2026-11-19 14:16:37.750] [INFO] Resolved file: /storage/emulated/0/ROMs/switch/Super Smash.nsp (exists=true, hasRealPath=true)
    [2026-11-19 14:16:37.757] [INFO] Intent: action=android.nfc.action.TECH_DISCOVERED, data=content://x/y, component=ComponentInfo{dev.eden.eden_emulator/org.yuzu.yuzu_emu.activities.EmulationActivity}
    [2026-11-19 14:16:37.757] [INFO] Intent extras: none
    [2026-10-21 01:28:10.396] [INFO] Player: MelonDualDS (me.magnum.melondualds/me.magnum.melonds.ui.emulator.EmulatorActivity)
    [2026-10-21 01:28:10.401] [INFO] Resolved file: /storage/emulated/0/ROMs/nds/Pokemon - Platino (Italy).nds (exists=true, hasRealPath=true)
    [2026-10-21 01:28:10.413] [INFO] Intent: action=me.magnum.melondualds.LAUNCH_ROM, data=null, component=ComponentInfo{me.magnum.melondualds/me.magnum.melonds.ui.emulator.EmulatorActivity}
    [2026-10-21 01:28:10.414] [INFO] Intent extras: uri
    [2026-11-24 20:36:15.715] [INFO] Player: AetherSX2 (xyz.aethersx2.android/.EmulationActivity)
    [2026-11-24 20:36:15.720] [INFO] Resolved file: /storage/emulated/0/ROMs/ps2/GTA SA.iso (exists=true, hasRealPath=true)
    [2026-11-24 20:36:15.736] [INFO] Intent: action=android.intent.action.MAIN, data=null, component=ComponentInfo{xyz.aethersx2.android/xyz.aethersx2.android.EmulationActivity}
    [2026-11-24 20:36:15.737] [INFO] Intent extras: bootPath
    [2026-10-22 23:16:45.292] [INFO] Player: RetroArch (64 bits) - mgba (com.retroarch.aarch64/com.retroarch.browser.retroactivity.RetroActivityFuture)
    [2026-10-22 23:16:45.296] [INFO] Resolved file: /storage/emulated/0/ROMs/gba/Verde.gba (exists=true, hasRealPath=true)
    [2026-10-22 23:16:45.312] [INFO] Intent: action=android.intent.action.VIEW, data=null, component=ComponentInfo{com.retroarch.aarch64/com.retroarch.browser.retroactivity.RetroActivityFuture}
    [2026-10-22 23:16:45.313] [INFO] Intent extras: DATADIR, SDCARD, EXTERNAL, APK, IME, ROM, CONFIGFILE, LIBRETRO
    [2026-11-23 22:53:25.376] [INFO] Player: PokeDaisy (com.pokedaisy.app/com.pokedaisy.app.LaunchActivity)
    [2026-11-23 22:53:25.380] [INFO] Resolved file: /storage/emulated/0/ROMs/gba/Smeraldo.gba (exists=true, hasRealPath=true)
    [2026-11-23 22:53:25.403] [INFO] Intent: action=android.intent.action.VIEW, data=content://x/y, component=ComponentInfo{com.pokedaisy.app/com.pokedaisy.app.LaunchActivity}
    [2026-11-23 22:53:25.407] [INFO] Intent extras: none
    """

    static let grants = """
        UriPermission{8ab63a3 content://com.android.externalstorage.documents/tree/primary%3AROMs%2Fswitch [user 0] [prefix]}
          targetUserId=0 sourcePkg=com.android.externalstorage targetPkg=dev.eden.eden_emulator
          mode=0x1 owned=0x0 global=0x0 persistable=0x1 persisted=0x1 persistedCreate=1794659927980
        UriPermission{51349b8 content://com.android.externalstorage.documents/tree/primary%3AROMs%2Fnds [user 0] [prefix]}
          targetUserId=0 sourcePkg=com.android.externalstorage targetPkg=me.magnum.melondualds
          mode=0x3 owned=0x0 global=0x0 persistable=0x3 persisted=0x3 persistedCreate=1792533768534
        UriPermission{1 content://com.android.externalstorage.documents/tree/primary%3AROMs%2Fps2 [user 0] [prefix]}
          targetUserId=0 sourcePkg=com.android.externalstorage targetPkg=xyz.aethersx2.android
          mode=0x1 owned=0x1 global=0x1 persistable=0x0 persisted=0x0
    """

    let records = GameLaunch.parseLog(Self.log)
    let g = GameLaunch.parseGrants(Self.grants)
    func q(_ s: String) -> String { "'" + s + "'" }

    @Test func logIsParsed() {
        #expect(records.count == 5)
        #expect(records[0].player == "Eden")
        #expect(records[0].package == "dev.eden.eden_emulator")
        #expect(records[0].hasData)
        #expect(records[1].extras == ["uri"])
        #expect(records[3].player == "RetroArch (64 bits) - mgba")
    }

    @Test func grantsOnlyPersisted() {
        #expect(g["dev.eden.eden_emulator"] == ["primary:ROMs/switch"])
        #expect(g["me.magnum.melondualds"] == ["primary:ROMs/nds"])
        #expect(g["xyz.aethersx2.android"] == nil)
    }

    @Test func edenUsesItsOwnFolder() throws {
        let plan = try GameLaunch.plan(path: "/sdcard/ROMs/switch/Mario Kart 8 Deluxe [0100152000022000][v0] (6.77 GB).nsp",
                                       log: records, grants: g, quote: q).get()
        #expect(plan.arguments.contains("-d 'content://com.android.externalstorage.documents/tree/primary%3AROMs%2Fswitch/document/primary%3AROMs%2Fswitch%2FMario%20Kart%208%20Deluxe%20%5B0100152000022000%5D%5Bv0%5D%20(6.77%20GB).nsp'"))
        #expect(plan.arguments.contains("-a android.intent.action.VIEW"))
    }

    @Test func melonUsesUriExtra() throws {
        let plan = try GameLaunch.plan(path: "/sdcard/ROMs/nds/Pokemon Mystery Dungeon (En,Fr).nds",
                                       log: records, grants: g, quote: q).get()
        #expect(plan.arguments.hasPrefix("-a 'me.magnum.melondualds.LAUNCH_ROM'"))
        #expect(plan.arguments.contains("--es uri 'content://com.android.externalstorage.documents/tree/primary%3AROMs%2Fnds/document/primary%3AROMs%2Fnds%2FPokemon%20Mystery%20Dungeon%20(En%2CFr).nds'"))
    }

    @Test func pathBasedEmulators() throws {
        let ps2 = try GameLaunch.plan(path: "/sdcard/ROMs/ps2/Altro.iso", log: records, grants: g, quote: q).get()
        #expect(ps2.arguments.contains("--es bootPath '/storage/emulated/0/ROMs/ps2/Altro.iso'"))
        #expect(ps2.untested)
    }

    @Test func sameFileWinsOverFolder() throws {
        // Verde.gba è stato aperto con RetroArch, Smeraldo (dopo) con PokeDaisy
        let ra = try GameLaunch.plan(path: "/sdcard/ROMs/gba/Verde.gba", log: records, grants: g, quote: q).get()
        #expect(ra.arguments.contains("--es LIBRETRO '/data/data/com.retroarch.aarch64/cores/mgba_libretro_android.so'"))
        // un GBA mai aperto prende l'ultimo usato nella cartella: PokeDaisy, che non ha il permesso
        let other = try GameLaunch.plan(path: "/sdcard/ROMs/gba/Nuovo.gba", log: records, grants: g, quote: q).get()
        #expect(other.player == "PokeDaisy" && other.untested)
        // con l'accesso a tutti i file si passa il percorso come file://
        let all = try GameLaunch.plan(path: "/sdcard/ROMs/gba/Nuovo.gba", log: records, grants: g, quote: q,
                                      allFiles: ["com.pokedaisy.app"]).get()
        #expect(all.arguments.contains("-d 'file:///storage/emulated/0/ROMs/gba/Nuovo.gba'"))
    }

    @Test func neverLaunched() {
        #expect(GameLaunch.plan(path: "/sdcard/ROMs/psp/x.iso", log: records, grants: g, quote: q) == .failure(.neverLaunched))
    }

    // MARK: catalogo di ES-DE (file veri in Resources/esde)

    static let catalog: ESDELaunch.Catalog = {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/esde")
        let sys = (try? Data(contentsOf: dir.appendingPathComponent("es_systems.xml"))) ?? Data()
        let rules = (try? Data(contentsOf: dir.appendingPathComponent("es_find_rules.xml"))) ?? Data()
        return ESDELaunch.Catalog.parse(systems: sys, rules: rules)
    }()

    @Test func catalogIsRead() {
        let c = Self.catalog
        #expect(c.systems.count > 150)
        #expect(c.systems["psp"]?.contains { $0.emulator == "PPSSPP" } == true)
        #expect(c.components("PPSSPP").contains { $0.package == "org.ppsspp.ppsspp" })
    }

    @Test func pspWithoutCocoon() throws {
        // PPSSPP mai aperto da Cocoon: comando di ES-DE; con la cartella psp concessa → indirizzo del documento
        let plan = try GameLaunch.plan(path: "/sdcard/ROMs/psp/Gioco.iso", log: records,
                                       grants: ["org.ppsspp.ppsspp": ["primary:ROMs/psp"]], quote: q,
                                       catalog: Self.catalog, installed: ["org.ppsspp.ppsspp"]).get()
        #expect(plan.player == "PPSSPP")
        #expect(plan.arguments.contains("-n 'org.ppsspp.ppsspp/.PpssppActivity'"))
        #expect(plan.arguments.contains("-a 'android.intent.action.VIEW'"))
        #expect(plan.arguments.contains("-d 'content://com.android.externalstorage.documents/tree/primary%3AROMs%2Fpsp/document/primary%3AROMs%2Fpsp%2FGioco.iso'"))
        // senza permessi: si prova il percorso diretto (PPSSPP lo apre, provato)
        let none = try GameLaunch.plan(path: "/sdcard/ROMs/psp/Gioco.iso", log: records, grants: [:], quote: q,
                                       catalog: Self.catalog, installed: ["org.ppsspp.ppsspp"]).get()
        #expect(none.arguments.contains("-d 'file:///storage/emulated/0/ROMs/psp/Gioco.iso'"))
        // nessun emulatore installato: si suggeriscono quelli di ES-DE
        let missing = GameLaunch.plan(path: "/sdcard/ROMs/psp/Gioco.iso", log: records, grants: [:], quote: q,
                                      catalog: Self.catalog, installed: [])
        #expect(missing == .failure(.noEmulator("RetroArch · PPSSPP, PPSSPP")))
    }

    @Test func retroArchFromCatalog() throws {
        let plan = try GameLaunch.plan(path: "/sdcard/ROMs/megadrive/Sonic.md", log: [], grants: [:], quote: q,
                                       catalog: Self.catalog, installed: ["com.retroarch.aarch64"]).get()
        #expect(plan.player.hasPrefix("RetroArch · "))
        #expect(plan.arguments.contains("--es 'ROM' '/storage/emulated/0/ROMs/megadrive/Sonic.md'"))
        #expect(plan.arguments.contains("--es 'LIBRETRO' '/data/data/com.retroarch.aarch64/cores/"))
    }

    @Test func extrasAndFlags() throws {
        // DuckStation: booleano e bootPath con l'indirizzo del documento
        let plan = try GameLaunch.plan(path: "/sdcard/ROMs/psx/Gioco.chd", log: [], grants: [:], quote: q,
                                       catalog: Self.catalog, installed: ["com.github.stenzek.duckstation"],
                                       allFiles: ["com.github.stenzek.duckstation"]).get()
        #expect(plan.arguments.contains("--activity-clear-task"))
        #expect(plan.arguments.contains("--ez 'resumeState' 'false'"))
        #expect(plan.arguments.contains("--es 'bootPath' 'file:///storage/emulated/0/ROMs/psx/Gioco.chd'"))
    }
}

@Suite("Cartelle non standard")
struct FolderSystemsTests {
    static let systems: [FolderSystems.Info] = {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Resources/esde")
        let c = ESDELaunch.Catalog.parse(systems: try! Data(contentsOf: dir.appendingPathComponent("es_systems.xml")),
                                         rules: try! Data(contentsOf: dir.appendingPathComponent("es_find_rules.xml")))
        return c.infos
    }()
    func id(_ folder: String, _ exts: [String] = []) -> String? {
        FolderSystems.resolve(folder: folder, fileExtensions: exts, systems: Self.systems,
                              aliases: FolderSystems.ruleAliases(.default))?.id
    }

    @Test func namesAreRead() {
        #expect(Self.systems.count > 100)
        #expect(id("gba") == "gba")
        #expect(id("Game Boy Advance") == "gba")
        #expect(id("Nintendo Game Boy Advance") == "gba")
        #expect(id("PS1") == "psx")
        #expect(id("PlayStation 2") == "ps2")
        #expect(id("Nintendo DS") == "nds")
        #expect(id("3DS") == "n3ds")
        #expect(id("Nintendo Switch") == "switch")
        #expect(id("Mega Drive") == "megadrive")
        #expect(id("SNES") == "snes")
    }

    @Test func extensionsDecideUnknownNames() {
        #expect(id("Pokémon", ["gba", "gba", "sav"]) == "gba")
        #expect(id("Giochi vari", ["nds", "nds", "nds"]) == "nds")
        #expect(id("bios", ["bin", "rom", "keys"]) == nil)       // solo estensioni generiche
        #expect(id("Mix", ["gba", "nds"]) == nil)                // nessuna maggioranza
    }
}

@Suite("Partita già aperta")
struct ResumeTests {
    @Test func recentsAreRead() {
        let dump = """
          * Recent #0: Task{c06905 #1104 type=standard A=10155:com.pokedaisy.app}
            intent={flg=0x10000000 cmp=com.pokedaisy.app/.PokeDaisyActivity}
          * Recent #2: Task{347e60b #1109 type=standard I=com.pokedaisy.app/.LaunchActivity}
            intent={act=android.intent.action.VIEW dat=file:///storage/emulated/0/ROMs/gba/Pokemon%20-%20Smeraldo.gba flg=0x10800000 cmp=com.pokedaisy.app/.LaunchActivity (has extras)}
          * Recent #1: Task{cf47c39 #1101 type=home A=10124:rip.moth.cocoonshell}
            intent={act=android.intent.action.MAIN cat=[android.intent.category.SECONDARY_HOME] flg=0x10800100 pkg=rip.moth.cocoonshell cmp=rip.moth.cocoonshell/.ExternalDisplayActivity}
        """
        let t = GameLaunch.parseRecents(dump)
        #expect(t.map(\.id) == [1104, 1109, 1101])
        #expect(t[0].action == nil && t[0].component == "com.pokedaisy.app/.PokeDaisyActivity")
        #expect(t[1].data == "file:///storage/emulated/0/ROMs/gba/Pokemon%20-%20Smeraldo.gba")
        #expect(t[1].component == "com.pokedaisy.app/.LaunchActivity")
        #expect(t[2].categories == ["android.intent.category.SECONDARY_HOME"] && t[2].package == "rip.moth.cocoonshell")
        #expect(t[0].resumeArguments(quote: { "'\($0)'" }) == "-n 'com.pokedaisy.app/.PokeDaisyActivity'")
        #expect(t[1].resumeArguments(quote: { "'\($0)'" })
                == "-a 'android.intent.action.VIEW' -d 'file:///storage/emulated/0/ROMs/gba/Pokemon%20-%20Smeraldo.gba' -n 'com.pokedaisy.app/.LaunchActivity'")
    }

    @Test func currentGameIsTheLastLaunchAfterStart() {
        let log = """
        [2026-11-26 22:17:01.855] [INFO] Player: AetherSX2 (xyz.aethersx2.android/.EmulationActivity)
        [2026-11-26 22:17:01.862] [INFO] Resolved file: /storage/emulated/0/ROMs/ps2/Vice City.iso (exists=true, hasRealPath=true)
        [2026-11-26 22:17:01.870] [INFO] Intent: action=android.intent.action.MAIN, data=null, component=ComponentInfo{xyz.aethersx2.android/xyz.aethersx2.android.EmulationActivity}
        [2026-11-26 22:17:01.871] [INFO] Intent extras: bootPath
        [2026-11-26 22:27:11.376] [INFO] Player: AetherSX2 (xyz.aethersx2.android/.EmulationActivity)
        [2026-11-26 22:27:11.379] [INFO] Resolved file: /storage/emulated/0/ROMs/ps2/San Andreas.iso (exists=true, hasRealPath=true)
        [2026-11-26 22:27:11.380] [INFO] Intent: action=android.intent.action.MAIN, data=null, component=ComponentInfo{xyz.aethersx2.android/xyz.aethersx2.android.EmulationActivity}
        [2026-11-26 22:27:11.381] [INFO] Intent extras: bootPath
        """
        let tz = TimeZone(identifier: "Europe/Rome")!
        let r = GameLaunch.parseLog(log, timeZone: tz)
        var c = DateComponents(); c.year = 2026; c.month = 11; c.day = 26; c.hour = 22; c.minute = 0
        var cal = Calendar(identifier: .gregorian); cal.timeZone = tz
        let start = cal.date(from: c)!
        #expect(GameLaunch.currentGame(package: "xyz.aethersx2.android", records: r, cartuccia: nil, processStart: start)
                == "/storage/emulated/0/ROMs/ps2/San Andreas.iso")
        // avvio di Cartuccia più recente
        let later = start.addingTimeInterval(3600)
        #expect(GameLaunch.currentGame(package: "xyz.aethersx2.android", records: r,
                                       cartuccia: ("/sdcard/ROMs/ps2/GTA III.iso", later), processStart: start)
                == "/storage/emulated/0/ROMs/ps2/GTA III.iso")
        // processo ripartito dopo l'ultimo avvio: non si sa cosa c'è aperto
        #expect(GameLaunch.currentGame(package: "xyz.aethersx2.android", records: r, cartuccia: nil,
                                       processStart: later.addingTimeInterval(60)) == nil)
    }
}
