import Testing
@testable import CartucciaCore

@Suite("Pulizia")
struct CleanupTests {
    @Test func cocoonAndESDEMediaNames() {
        #expect(Cleanup.mediaROMBase("Pokemon - Versione Smeraldo (Italy)__cocoon_edit_14_60bf.png") == "Pokemon - Versione Smeraldo (Italy)")
        #expect(Cleanup.mediaROMBase("Attack on Titan 2.png") == "Attack on Titan 2")
    }

    @Test func orphanOnlyWhenNoFileHasTheName() {
        let bases = Cleanup.romBases(["Pokemon - Versione Smeraldo (Italy).gba", "Crash (Disc 1).cue", "systeminfo.txt"])
        #expect(!Cleanup.isOrphanMedia("Pokemon - Versione Smeraldo (Italy)__cocoon_edit_1_a.png", romBases: bases))
        #expect(!Cleanup.isOrphanMedia("crash (disc 1).png", romBases: bases))
        #expect(Cleanup.isOrphanMedia("Pokemon - Versione Rubino (Italy)__cocoon_edit_2_b.png", romBases: bases))
    }

    @Test func apkStates() {
        #expect(Cleanup.apkState(apkVersion: 13, installedVersion: 13, readable: true) == .installed)
        #expect(Cleanup.apkState(apkVersion: 13, installedVersion: 20, readable: true) == .installed)
        #expect(Cleanup.apkState(apkVersion: 20, installedVersion: 13, readable: true) == .newerThanInstalled)
        #expect(Cleanup.apkState(apkVersion: 20, installedVersion: nil, readable: true) == .notInstalled)
        #expect(Cleanup.apkState(apkVersion: nil, installedVersion: nil, readable: false) == .unreadable)
    }

    @Test func leftovers() {
        let l = Cleanup.leftoverPackages(folders: ["com.a.b", "com.c.d", ".nomedia", "cache"], installed: ["com.a.b"])
        #expect(l == ["com.c.d"])
    }

    @Test func duplicatesKeepOne() {
        #expect(Cleanup.canSelect(0, groupSize: 2))
        #expect(!Cleanup.canSelect(1, groupSize: 2))
    }

    @Test func switchSetupFiles() {
        #expect(Cleanup.isSwitchSetupFile("prod.keys"))
        #expect(Cleanup.isSwitchSetupFile("Firmware.23.5.0.zip"))
        #expect(Cleanup.isSwitchSetupFile("ProdKeys.NET-v22.5.0.zip"))
        #expect(!Cleanup.isSwitchSetupFile("Super Smash Bros 99  DLCs.zip"))
    }
}
