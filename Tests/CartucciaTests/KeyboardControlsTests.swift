import Testing
import Foundation
@testable import CartucciaCore

@Suite("Tastiera come controller e scrcpy")
struct KeyboardControlsTests {
    @Test func builtInsAreValid() {
        for p in KeyProfile.builtIns { #expect(p.isValid, "\(p.name)") }
        // solo le funzioni rapide si spostano su tasti che un portatile Mac manda davvero (2/4/M → F2/F4/F1)
        #expect(KeyProfile.retroArch.remapTable == [19: 120, 21: 118, 46: 122])
    }

    @Test func wasdRemapsToCanonicalWithoutChains() {
        let t = KeyProfile.wasd.remapTable
        #expect(t[13] == 126)       // W → ↑
        #expect(t[0] == 123)        // A → ←
        #expect(t[40] == 7)         // K → X (= pulsante A)
        #expect(t[14] == 13)        // E → W (= dorsale R)
        #expect(t[36] == nil)       // Invio resta Invio (Start)
        // ogni tasto dell'utente porta a UN solo tasto canonico
        #expect(Set(t.keys).count == t.count)
    }

    @Test func encodeDecode() {
        let t: [UInt16: UInt16] = [13: 126, 0: 123, 40: 7]
        let s = KeyMapEncoding.encode(t)
        #expect(s == "0:123,13:126,40:7")
        #expect(KeyMapEncoding.decode(s) == t)
        #expect(KeyMapEncoding.decode("1:2,x:3,500:1,4") == [1: 2])
    }

    @Test func bindingSwapsNeverDuplicates() {
        var s = KeyProfileStore()
        let p = s.duplicate(KeyProfile.wasd.id, name: "Mio")
        s.bind(.a, to: 13, in: p.id)                     // W era «su»: si scambiano
        let mine = s.profiles.first { $0.id == p.id }!
        #expect(mine.bindings[.a] == 13)
        #expect(mine.bindings[.up] == 40)
        #expect(mine.duplicates.isEmpty && mine.isValid)
        s.bind(.b, to: 53, in: p.id)                     // Esc è riservato
        #expect(s.profiles.first { $0.id == p.id }!.bindings[.b] == 38)
        s.bind(.b, to: 1, in: KeyProfile.wasd.id)        // i profili di serie non cambiano
        #expect(s.profiles.first { $0.id == "wasd" } == KeyProfile.wasd)
    }

    @Test func environmentOnlyWhenEnabledAndValid() {
        var s = KeyProfileStore()
        #expect(s.environmentValue == nil)
        s.enabled = true
        #expect(s.environmentValue == KeyMapEncoding.encode(KeyProfile.wasd.remapTable))
        s.activeID = KeyProfile.retroArch.id
        #expect(s.environmentValue == "19:120,21:118,46:122")
    }

    @Test func storeRoundTripRefreshesBuiltIns() throws {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("keys-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: u) }
        var s = KeyProfileStore(enabled: true)
        let p = s.duplicate("wasd", name: "Mio")
        try s.save(to: u)
        let back = KeyProfileStore.load(from: u)
        #expect(back.enabled && back.activeID == p.id)
        #expect(back.profiles.filter(\.builtIn).map(\.id) == ["retroarch", "wasd"])
        #expect(back.active.name == "Mio")
        #expect(KeyProfileStore.load(from: u.appendingPathExtension("manca")) == KeyProfileStore())
    }

    @Test func names() {
        #expect(KeyNames.name(126) == "↑")
        #expect(KeyNames.name(13) == "W")
        #expect(!KeyNames.isAssignable(55))
    }

    @Test func canonicalKeysAreUniqueAndAssignable() {
        let keys = ThorControl.allCases.map(\.canonicalKey)
        #expect(Set(keys).count == keys.count)
        #expect(keys.allSatisfy { $0 < 128 && !KeyNames.reserved.contains($0) })
        #expect(ThorControl.controls(in: .hotkeys).count == 7)
        #expect(ThorControl.controls(in: .analog).filter(\.isRightStick).count == 4)
        #expect(ThorControl.controls(in: .base).contains(.l2))
    }

    @Test func oldProfilesWithoutNewControlsStayValid() {
        var old = KeyProfile.wasd
        old.builtIn = false
        for c in ThorControl.allCases where !c.isRequired { old.bindings[c] = nil }
        #expect(old.isValid)
        #expect(old.remapTable[13] == 126)
        // un pulsante obbligatorio mancante = non valido
        old.bindings[.start] = nil
        #expect(!old.isValid)
    }

    @Test func editingABuiltInMakesACopy() {
        var s = KeyProfileStore()
        let id = s.editableActive(copyName: "Personale")
        #expect(id != KeyProfile.wasd.id && s.activeID == id && !s.active.builtIn)
        #expect(s.editableActive(copyName: "Personale") == id)      // già modificabile: nessuna nuova copia
        s.activeID = KeyProfile.wasd.id
        let id2 = s.editableActive(copyName: "Personale")
        #expect(s.profiles.first { $0.id == id2 }?.name == "Personale 2")
        // facoltativo: si può togliere; obbligatorio no
        s.unbind(.rewind, in: id2); s.unbind(.a, in: id2)
        #expect(s.active.bindings[.rewind] == nil && s.active.bindings[.a] != nil)
        // assegnare a un facoltativo senza tasto il tasto di un obbligatorio: niente scambio (A non resta senza)
        s.bind(.rewind, to: s.active.bindings[.a]!, in: id2)
        #expect(s.active.bindings[.rewind] == nil && s.active.isValid)
    }

    @Test func functionKeyNames() {
        #expect(KeyNames.name(122) == "F1" && KeyNames.name(118) == "F4")
        #expect(!KeyNames.name(60).isEmpty && !KeyNames.name(60).hasPrefix("#"))
    }

    @Test func scrcpyBundleWins() {
        let res = "/A/Cartuccia.app/Contents/Resources"
        let exe = res + "/scrcpy/scrcpy", server = res + "/scrcpy/scrcpy-server"
        let both: Set = [exe, "/opt/homebrew/bin/scrcpy"]
        let f = ScrcpyLocator.resolve(resources: res, isExecutable: both.contains, exists: { $0 == server })
        #expect(f == .init(executable: exe, server: server, bundled: true))
        // senza il server il pacchetto non basta: Homebrew
        let g = ScrcpyLocator.resolve(resources: res, isExecutable: both.contains, exists: { _ in false })
        #expect(g == .init(executable: "/opt/homebrew/bin/scrcpy", server: nil, bundled: false))
        #expect(ScrcpyLocator.resolve(resources: nil, isExecutable: { _ in false }, exists: { _ in false }) == nil)
    }

    @Test func fastForwardToggleAndHoldAreDistinct() {
        #expect(ThorControl.fastForward.canonicalKey == 49)
        #expect(ThorControl.fastForwardHold.canonicalKey == 37)
        #expect(ThorControl.fastForwardHold.group == .hotkeys && !ThorControl.fastForwardHold.isRequired)
        for p in KeyProfile.builtIns { #expect(p.bindings[.fastForwardHold] != nil, "\(p.name)") }
    }

    @Test func retroArchHotkeyCheck() {
        // configurazione vera del Thor: Select del controller come «abilita scorciatoie» → tastiera bloccata
        let thor = """
        input_enable_hotkey = "nul"
        input_enable_hotkey_btn = "109"
        input_toggle_fast_forward = "space"
        input_hold_fast_forward = "l"
        input_save_state = "f2"
        input_load_state = "f4"
        input_menu_toggle = "f1"
        input_rewind = "r"
        """
        let r = RetroArchHotkeys.check(thor)
        #expect(r.enableBound && r.mismatched.isEmpty && !r.ok)
        let clean = thor.replacingOccurrences(of: "\"109\"", with: "\"nul\"")
        #expect(RetroArchHotkeys.check(clean).ok)
        let moved = clean.replacingOccurrences(of: "input_save_state = \"f2\"", with: "input_save_state = \"f5\"")
        #expect(RetroArchHotkeys.check(moved).mismatched == [.saveState])
    }
}

/// Profili per gioco ed emulatore: gioco specifico > emulatore > predefinito, salvati nello stesso file di Cartuccia.
@Suite("Tastiera: profili per gioco ed emulatore")
struct KeyProfileScopeTests {
    static let retro = "com.retroarch.aarch64", melon = "me.magnum.melondualds"

    @Test func gameKeyIgnoresCaseAccentsAndPunctuation() {
        #expect(KeyProfileStore.gameKey("Pokémon: Platino") == "pokemonplatino")
        #expect(KeyProfileStore.gameKey("  POKEMON platino!! ") == "pokemonplatino")
        #expect(KeyProfileStore.gameKey("Super Mario 64") == "supermario64")
        #expect(KeyProfileStore.gameKey(" - ") == nil)
        #expect(KeyProfileStore.gameKey("") == nil)
    }

    @Test func resolutionOrderIsGameThenEmulatorThenDefault() {
        var s = KeyProfileStore()
        let emu = s.duplicate(KeyProfile.wasd.id, name: "RetroArch mio", makeActive: false)
        let game = s.duplicate(KeyProfile.retroArch.id, name: "Mario", makeActive: false)
        let ctx = KeyContext(package: Self.retro, game: "Super Mario 64")
        #expect(s.resolve(ctx).scope == .standard && s.resolve(ctx).profile.id == KeyProfile.wasd.id)
        s.assign(emu.id, scope: .emulator, ctx)
        #expect(s.resolve(ctx).profile.id == emu.id && s.resolve(ctx).scope == .emulator)
        s.assign(game.id, scope: .game, ctx)
        #expect(s.resolve(ctx).profile.id == game.id && s.resolve(ctx).scope == .game)
        // stesso gioco con un altro emulatore: vince ancora il gioco
        #expect(s.resolve(KeyContext(package: Self.melon, game: "super mario 64")).profile.id == game.id)
        // altro gioco con RetroArch: l'emulatore
        #expect(s.resolve(KeyContext(package: Self.retro, game: "Zelda")).profile.id == emu.id)
        // senza contesto (Cartuccia senza partita): il predefinito
        #expect(s.resolve(nil).profile.id == KeyProfile.wasd.id)
        s.clear(.game, ctx)
        #expect(s.resolve(ctx).profile.id == emu.id)
        s.clear(.emulator, ctx)
        #expect(s.resolve(ctx).scope == .standard)
    }

    @Test func profileShownForAScopeInheritsFromBelow() {
        var s = KeyProfileStore()
        let emu = s.duplicate(KeyProfile.wasd.id, name: "E", makeActive: false)
        let ctx = KeyContext(package: Self.retro, game: "Zelda")
        s.assign(emu.id, scope: .emulator, ctx)
        #expect(s.profile(for: .game, ctx).id == emu.id)          // il gioco eredita dall'emulatore
        #expect(s.assignedID(.game, ctx) == nil)
        #expect(s.profile(for: .emulator, ctx).id == emu.id)
        #expect(s.profile(for: .standard, ctx).id == KeyProfile.wasd.id)
    }

    @Test func editingAGameNeverChangesTheEmulatorOrTheDefault() {
        var s = KeyProfileStore()
        let emu = s.duplicate(KeyProfile.wasd.id, name: "E", makeActive: false)
        let ctx = KeyContext(package: Self.retro, game: "Zelda")
        s.assign(emu.id, scope: .emulator, ctx)
        let id = s.editable(.game, ctx, copyName: "Zelda")
        #expect(id != emu.id && id != KeyProfile.wasd.id)
        #expect(s.assignedID(.game, ctx) == id)
        #expect(s.gameNames[KeyProfileStore.gameKey("Zelda")!] == "Zelda")
        s.bind(.a, to: 13, in: id)
        #expect(s.profiles.first { $0.id == emu.id }?.bindings[.a] == KeyProfile.wasd.bindings[.a])
        #expect(s.activeID == KeyProfile.wasd.id)
        // già suo: nessuna nuova copia
        #expect(s.editable(.game, ctx, copyName: "Zelda") == id)
        // emulatore con profilo di serie: copia assegnata all'emulatore
        let ctx2 = KeyContext(package: Self.melon, game: nil)
        let e2 = s.editable(.emulator, ctx2, copyName: "melonDS")
        #expect(s.byEmulator[Self.melon] == e2 && s.activeID == KeyProfile.wasd.id)
        // gioco senza nome: non si può assegnare, si lavora sul predefinito (comportamento di prima)
        let before = s.profiles.count
        let d = s.editable(.game, KeyContext(package: nil, game: "  "), copyName: "X")
        #expect(d == s.activeID && s.profiles.count == before + 1)
    }

    @Test func environmentUsesTheResolvedProfile() {
        var s = KeyProfileStore()
        s.enabled = true
        let ctx = KeyContext(package: Self.retro, game: "Zelda")
        s.assign(KeyProfile.retroArch.id, scope: .game, ctx)
        #expect(s.environmentValue(for: ctx) == KeyMapEncoding.encode(KeyProfile.retroArch.remapTable))
        #expect(s.environmentValue(for: nil) == KeyMapEncoding.encode(KeyProfile.wasd.remapTable))
        #expect(s.environmentValue == s.environmentValue(for: nil))
        s.enabled = false
        #expect(s.environmentValue(for: ctx) == nil)
    }

    @Test func deletingAProfileRemovesItsAssignments() {
        var s = KeyProfileStore()
        let p = s.duplicate(KeyProfile.wasd.id, name: "P", makeActive: false)
        let ctx = KeyContext(package: Self.retro, game: "Zelda")
        s.assign(p.id, scope: .game, ctx); s.assign(p.id, scope: .emulator, ctx)
        s.delete(p.id)
        #expect(s.byGame.isEmpty && s.byEmulator.isEmpty && s.gameNames.isEmpty)
        #expect(s.resolve(ctx).scope == .standard)
        // un profilo inesistente non si assegna
        s.assign("nessuno", scope: .emulator, ctx)
        #expect(s.byEmulator.isEmpty)
    }

    @Test func savedAndLoadedTogetherWithOldFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("keys-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("comandi-tastiera.json")
        var s = KeyProfileStore()
        let p = s.duplicate(KeyProfile.wasd.id, name: "Mio", makeActive: false)
        let ctx = KeyContext(package: Self.retro, game: "Zelda")
        s.assign(p.id, scope: .game, ctx)
        s.assign(KeyProfile.retroArch.id, scope: .emulator, ctx)
        try s.save(to: url)
        let back = KeyProfileStore.load(from: url)
        #expect(back.byGame == s.byGame && back.byEmulator == s.byEmulator && back.gameNames == s.gameNames)
        #expect(back.resolve(ctx).profile.id == p.id)
        // file di prima (senza le tabelle): i profili personali restano
        let old = #"{"activeID":"\#(p.id)","enabled":true,"profiles":[{"bindings":{},"builtIn":false,"id":"\#(p.id)","name":"Mio"}]}"#
        try Data(old.utf8).write(to: url)
        let legacy = KeyProfileStore.load(from: url)
        #expect(legacy.activeID == p.id && legacy.enabled && legacy.byGame.isEmpty)
        #expect(legacy.profiles.contains { $0.id == p.id })
        // assegnazioni a profili spariti: tolte al caricamento
        var dangling = s
        dangling.byEmulator["x.y"] = "sparito"
        try dangling.save(to: url)
        #expect(KeyProfileStore.load(from: url).byEmulator["x.y"] == nil)
    }
}
