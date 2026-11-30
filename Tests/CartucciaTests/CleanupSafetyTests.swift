import Testing
import Foundation
@testable import ADBKit
@testable import CartucciaCore
@testable import Cartuccia

extension AllFakeThorTests {
/// Regressioni del secondo blocco dell'audit (M1–M5, M9, M12, M13, B2–B4, B17, B18) e pulizia dei temporanei orfani.
@Suite("Pulizia, strumenti e temporanei", .serialized)
@MainActor
struct CleanupSafetyTests {
    typealias Item = CleanupModel.Item
    func model(_ items: [(group: String, item: Item)]) -> CleanupModel {
        let m = CleanupModel()
        m.writing = { false }
        var order: [String] = []
        for (g, _) in items where !order.contains(g) { order.append(g) }
        m.groups = order.map { g in
            CleanupModel.Group(id: g, title: g, symbol: "", color: .clear, explanation: "", items: items.filter { $0.group == g }.map(\.item))
        }
        return m
    }
    func file(_ id: String, _ t: FakeThor, _ p: String, dup: String? = nil, of n: Int = 0, _ actions: [CleanupModel.Action] = [.delete, .toMac]) -> Item {
        let size = Int64(t.read(p)?.utf8.count ?? 0)
        return Item(id: "\(id):\(p)", title: RemotePath.name(p), detail: "", size: size, path: p, actions: actions, dupGroup: dup, dupGroupSize: n, exact: size)
    }
    func settle(_ m: CleanupModel, _ t: FakeThor) async { await m.run(client: t.client, root: "/sdcard/ROMs", sounds: false) }

    // MARK: M1 — l'ISO si elimina solo se la copia sul Mac era identica

    @Test func m1WrongCopyOfTheISOIsRefused() throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/ps2/G.iso", "contenuto vero")
        let same = try t.macFile("ok.iso", "contenuto vero"), other = try t.macFile("no.iso", "contenuto ALTR"), short = try t.macFile("corto.iso", "conten")
        #expect(throws: (any Error).self) { try ChdModel.verifySource(t.client, remote: "/sdcard/ROMs/ps2/G.iso", local: other) }
        #expect(throws: (any Error).self) { try ChdModel.verifySource(t.client, remote: "/sdcard/ROMs/ps2/G.iso", local: short) }
        let src = try ChdModel.verifySource(t.client, remote: "/sdcard/ROMs/ps2/G.iso", local: same)
        #expect(src.size == 14)
        // cambiata durante la conversione: niente scambio, l'ISO resta e il temporaneo si toglie
        let tmp = "/sdcard/ROMs/ps2/.0123abcd.cartuccia-tmp", final = "/sdcard/ROMs/ps2/G.chd", iso = "/sdcard/ROMs/ps2/G.iso"
        try t.put(tmp, "chd")
        try t.put(iso, "un'altra ISO!!")
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(100)], ofItemAtPath: t.real(iso))
        #expect(throws: (any Error).self) { try ChdModel.swap(t.client, tmp: tmp, final: final, iso: iso, source: src) }
        #expect(t.read(iso) == "un'altra ISO!!" && t.read(final) == nil && t.read(tmp) == nil)
        // un CHD comparso nel frattempo non si copre, e l'ISO resta
        let now = try #require(try t.client.stat(iso))
        try t.put(tmp, "chd"); try t.put(final, "di un altro")
        #expect(throws: (any Error).self) { try ChdModel.swap(t.client, tmp: tmp, final: final, iso: iso, source: .init(size: now.size, modified: now.modified)) }
        #expect(t.read(final) == "di un altro" && t.read(iso) != nil)
        // tutto a posto: scambio
        try FileManager.default.removeItem(atPath: t.real(final))
        try t.put(tmp, "chd")
        try ChdModel.swap(t.client, tmp: tmp, final: final, iso: iso, source: .init(size: now.size, modified: now.modified))
        #expect(t.read(final) == "chd" && t.read(iso) == nil)
    }

    // MARK: M2

    @Test func m2ConsoleAndHash() {
        func f(_ p: String, _ s: Int64) -> Duplicates.File { .init(path: "/sdcard/ROMs/" + p, folder: String(p.split(separator: "/")[0]), size: s) }
        #expect(Duplicates.find([f("gb/Tetris.gb", 32), f("nes/Tetris.nes", 32)]).isEmpty)
        let two = [f("gba/Zelda (Europe).gba", 16), f("gba/Zelda (USA).gba", 16)]
        let g = Duplicates.find(two)
        #expect(g.count == 1 && g[0].kind == .sameGame)        // stessa dimensione: non basta
        let a = String(repeating: "a", count: 40), b = String(repeating: "b", count: 40)
        #expect(Duplicates.find(two, sha1: [two[0].path: a, two[1].path: b])[0].kind == .sameGame)
        #expect(Duplicates.find(two, sha1: [two[0].path: a])[0].kind == .sameGame)          // una sola impronta letta
        #expect(Duplicates.find(two, sha1: [two[0].path: a, two[1].path: a.uppercased()])[0].kind == .identical)
        #expect(Duplicates.worthHashing(g).count == 2)
        #expect(Duplicates.worthHashing(Duplicates.find([f("ps2/G.iso", 5), f("ps2/G.chd", 4)])).isEmpty)
    }

    // MARK: M3 — una copia resta sempre, da qualunque sezione

    @Test func m3LastCopyAcrossSections() throws {
        let t = try FakeThor(); defer { t.close() }
        let a = "/sdcard/ROMs/gba/Zelda (Europe).gba", b = "/sdcard/ROMs/gba/Zelda (USA).gba"
        try t.put(a, "europa"); try t.put(b, "usa")
        let m = model([("unplayed", file("unplayed", t, a)), ("unplayed", file("unplayed", t, b)),
                       ("dup", file("dup", t, a, dup: "z", of: 2)), ("dup", file("dup", t, b, dup: "z", of: 2))])
        let un = m.groups[0].items, dup = m.groups[1].items
        m.toggle(dup[0])                                       // A in «Doppi»
        #expect(m.canToggle(un[0]))                            // lo stesso A in «Mai giocati»: è sempre lui
        #expect(!m.canToggle(un[1]) && !m.canToggle(dup[1]))   // B no: resterebbe senza copie
        m.toggle(un[1])
        #expect(m.selectedItems.count == 1)
        m.choose(.all, in: m.groups[0])
        #expect(Set(m.selectedItems.compactMap(\.path)) == [a])
    }

    @Test func m3RecheckedBeforeDeleting() async throws {
        let t = try FakeThor(); defer { t.close() }
        let a = "/sdcard/ROMs/gba/Zelda (Europe).gba", b = "/sdcard/ROMs/gba/Zelda (USA).gba", c = "/sdcard/Download/grande.bin"
        try t.put(a, "europa"); try t.put(b, "usa"); try t.put(c, "vecchio")
        let m = model([("dup", file("dup", t, a, dup: "z", of: 2)), ("dup", file("dup", t, b, dup: "z", of: 2)), ("big", file("big", t, c))])
        m.selection = ["dup:\(a)", "big:\(c)"]
        // dopo il controllo: l'altra copia è stata tolta da fuori, e il file grande è cambiato
        try FileManager.default.removeItem(atPath: t.real(b))
        try t.put(c, "un file nuovo, più lungo")
        await settle(m, t)
        #expect(t.read(a) == "europa" && t.read(c) == "un file nuovo, più lungo")
        #expect(m.phase == .done && m.report.count == 3)
        #expect(!t.log.contains { $0.hasPrefix("rm ") })
    }

    /// Tutte le copie scelte a forza: l'ultima non si tocca comunque.
    @Test func m3NeverTheLastOneEvenIfForced() async throws {
        let t = try FakeThor(); defer { t.close() }
        let a = "/sdcard/ROMs/gba/A.gba", b = "/sdcard/ROMs/gba/B.gba"
        try t.put(a, "1"); try t.put(b, "1")
        let m = model([("unplayed", file("unplayed", t, a, [.delete])), ("unplayed", file("unplayed", t, b, [.delete])),
                       ("dup", file("dup", t, a, dup: "z", of: 2)), ("dup", file("dup", t, b, dup: "z", of: 2))])
        m.selection = ["unplayed:\(a)", "unplayed:\(b)", "dup:\(a)", "dup:\(b)"]
        await settle(m, t)
        #expect([t.read(a), t.read(b)].compactMap { $0 }.count == 1)
    }

    // MARK: M4 — una nuova scansione non cambia ciò che si sta confermando

    @Test(arguments: [CleanupModel.Phase.confirming, .running]) func m4ScanNeverTouchesAConfirmedChoice(_ phase: CleanupModel.Phase) async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/Android/data/com.example.app/cache/x", String(repeating: "x", count: 12_000_000))
        let m = model([("big", file("big", t, "/sdcard/Download/mio.bin"))])
        m.selection = ["big:/sdcard/Download/mio.bin"]
        let before = m.groups
        m.phase = phase
        #expect(await m.scan(client: t.client, root: "/sdcard/ROMs", quiet: true) == false)
        #expect(m.selection == ["big:/sdcard/Download/mio.bin"] && m.groups == before && m.phase == phase)
        // partita prima, finita durante la conferma
        m.phase = .idle
        async let late = m.scan(client: t.client, root: "/sdcard/ROMs", quiet: true)
        while !m.scanning { await Task.yield() }
        m.phase = phase
        #expect(await late == false)
        #expect(m.selection == ["big:/sdcard/Download/mio.bin"] && m.groups == before)
        // di nuovo libera: la scansione vale
        m.phase = .idle
        #expect(await m.scan(client: t.client, root: "/sdcard/ROMs", quiet: true))
        #expect(m.selection.contains("ext:/sdcard/Android/data/com.example.app/cache"))
    }

    // MARK: M5, M9/M10

    @Test func m5SlowCommandsGetLongTimeouts() {
        for c in ["rm -rf -- '/sdcard/x'", "sha1sum < '/sdcard/x'", "echo \"0|$(sha1sum < 'x')\"", "find '/x' -mindepth 1 -delete", "a; rm -f 'b'", "md5sum < 'x'"] {
            #expect(ADBClient.defaultTimeout(c) == ADBClient.longTimeout, "\(c)")
        }
        for c in ["getprop x", "pm list packages", "ls '/sdcard/arm'", "dumpsys battery"] { #expect(ADBClient.defaultTimeout(c) == 60, "\(c)") }
    }

    @Test func m9OnlyOurIdleServerIsStopped() throws {
        let t = try FakeThor(); defer { t.close() }
        #expect(ADBServer.mayStop(startedByUs: true, clients: [10], own: 10))
        #expect(ADBServer.mayStop(startedByUs: true, clients: [], own: 10))
        #expect(!ADBServer.mayStop(startedByUs: true, clients: [10, 77], own: 10))     // Android Studio lo sta usando
        #expect(!ADBServer.mayStop(startedByUs: false, clients: [], own: 10))          // non è nostro
        #expect(ADBServer.parseLsof("p12\nf5\np345\n\n") == [12, 345])
        #expect(!ADBServer.startedByUs)                        // il server finto non l'abbiamo avviato noi
        try? ADBServer.enableMDNS()                            // server di altri: nessun «host:kill»
        #expect(!t.log.contains("host:kill"))
        #expect(ADBServer.environment["ADB_LIBUSB"] == "1" && ADBServer.environment["ADB_MDNS"] != nil)
    }

    // MARK: M7

    @Test func m7QuitQuestion() {
        #expect(ActiveWork.question([]) == nil)
        for k in [ActiveWork.Kind.transfer, .conversion, .cleanup, .install] { #expect(ActiveWork.question([k]) != nil) }
        let q = TransferQueue()
        ActiveWork.queue = q
        #expect(!ActiveWork.now.contains(.transfer))
        q.enqueue(TransferJob(kind: .localCopy, title: "", sources: [], destination: Place(source: .local, path: "/tmp"), policy: .skip))
        #expect(ActiveWork.now.contains(.transfer) && ActiveWork.writing)
        ActiveWork.queue = nil
    }

    // MARK: M12 — Google solo su clic

    @Test func m12PlayStoreOnlyOnClick() async {
        final class Asked: @unchecked Sendable { let l = NSLock(); var v: [String] = []; func add(_ s: String) { l.withLock { v.append(s) } }; var all: [String] { l.withLock { v } } }
        let asked = Asked()
        let m = AppsModel()
        m.fetchPlayPage = { id in asked.add(id); return #"[[["2.0.1"]]"# }
        m.apps = [.init(id: "com.example.play", name: "P", code: 1, data: 1, cache: 1, installer: "com.android.vending", version: "1.0"),
                  .init(id: "com.example.apk", name: "A", code: 1, data: 1, cache: 1, installer: "", version: "1.0")]
        await m.checkUpdates()
        await m.checkUpdates()
        #expect(asked.all.isEmpty)
        if case .unknown? = m.updates["com.example.play"] {} else { Issue.record("stato") }
        await m.checkPlayStore()                               // il clic
        #expect(asked.all == ["com.example.play"])
        #expect(m.updates["com.example.play"] == .available("2.0.1"))
        await m.checkUpdates()                                 // il risultato resta, senza richiederlo
        #expect(asked.all.count == 1 && m.updates["com.example.play"] == .available("2.0.1"))
    }

    @Test func m12HonestUserAgent() {
        let r = PlayStore.request("com.example.app")
        #expect(r.value(forHTTPHeaderField: "User-Agent") == "Cartuccia/0.1")
        #expect(r.url?.host == "play.google.com")
    }

    // MARK: M13

    @Test func m13SmallScreenDoesNotDependOnTheLanguage() throws {
        let d = [ScreenMirror.Display(id: 0, w: 1920, h: 1080), .init(id: 4, w: 1240, h: 1080)]
        #expect(try #require(ScreenMirror.jobs(.small, flipped: false, displays: d)).map(\.nudge) == [true])
        #expect(try #require(ScreenMirror.jobs(.main, flipped: false, displays: d)).map(\.nudge) == [false])
        #expect(try #require(ScreenMirror.jobs(.main, flipped: true, displays: d)).map(\.nudge) == [true])
        #expect(ScreenMirror.Job(display: 4, title: "Ayn Thor — small screen", audio: false, place: [], small: true).nudge)
        #expect(!ScreenMirror.Job(display: 0, title: "Ayn Thor — piccolo", audio: false, place: []).nudge)
    }

    // MARK: B2, B3, B4

    @Test func b2ShaderFolders() {
        let root = "/sdcard/Android/data/dev.eden.eden_emulator/files/shader"
        #expect(Cleanup.isShaderFolder(root + "/0100152000022000", root: root))
        #expect(Cleanup.isShaderFolder(root + "/0100abf008968000", root: root))
        for bad in ["/sdcard/DCIM", root, root + "/", root + "/..", root + "/0100152000022000/x", root + "/010015200002200", root + "/../../0100152000022000",
                    root + "/010015200002200g", root + "/0100152000022000 ", "/altro/0100152000022000"] {
            #expect(!Cleanup.isShaderFolder(bad, root: root), "\(bad)")
        }
    }

    @Test func b3ToolIsCheckedByHash() throws {
        let t = try FakeThor(); defer { t.close() }
        try FileManager.default.createDirectory(at: t.lab.appendingPathComponent("data/local/tmp"), withIntermediateDirectories: true)
        let tool = try t.macFile("nszrs", "binario buono")
        try t.put(ThorConverter.remoteTool, "binario FALSO")                 // stessa lunghezza
        try ThorConverter.install(t.client, tool)
        #expect(t.read(ThorConverter.remoteTool) == "binario buono")
        let sends = t.log.filter { $0.hasPrefix("SEND") }.count
        try ThorConverter.install(t.client, tool)                            // già giusto: non si rimanda
        #expect(t.log.filter { $0.hasPrefix("SEND") }.count == sends)
    }

    @Test func b4AssetNames() {
        #expect(DriverCheck.safeName("turnip_mrpurple-T30-toasted.zip") == "turnip_mrpurple-T30-toasted.zip")
        #expect(DriverCheck.safeName("../../../etc/x.zip") == "x.zip")
        for bad in ["", "..", ".zip", "../.nascosto.zip", "a\nb.zip", "a;b.zip", "$(id).zip", "driver.exe", "a/..", String(repeating: "a", count: 200) + ".zip"] {
            #expect(DriverCheck.safeName(bad) == nil, "\(bad)")
        }
    }

    // MARK: B17, B18

    @Test func b17EnglishTexts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let en = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Resources/Localization/en.json"))) as? [String: String])
        for k in ["Già presente sul Thor", "Già presente come «%@»", "Gioco %@", "Impossibile avviare %@: %@", "Copia interrotta di Cartuccia",
                  "Aggiornamenti dal Play Store", "Uscire da Cartuccia?", "L'icona scelta vale mentre Cartuccia è aperta; nel Finder resta quella standard."] {
            #expect(en[k] != nil && en[k] != k, "\(k)")
        }
        #expect(SortRow.presentLabel(nil) == "Già presente sul Thor")
        #expect(SortRow.presentLabel("X.gba") == "Già presente come «X.gba»")
    }

    @Test func b18AndroidAnswersAreNotTranslated() {
        #expect(GameLauncher.refused(nil))
        #expect(GameLauncher.refused("Error: Activity class {x/y} does not exist."))
        #expect(GameLauncher.refused("java.lang.SecurityException: Permission Denial"))
        #expect(!GameLauncher.refused("Starting: Intent { act=android.intent.action.VIEW }"))
        #expect(!GameLauncher.refused(""))
    }

    // MARK: temporanei orfani

    func age(_ t: FakeThor, _ p: String, hours: Double) throws {
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-hours * 3600)], ofItemAtPath: t.real(p))
    }
    /// Uno orfano per memoria, e tanti file che gli somigliano.
    func prepare(_ t: FakeThor) throws -> (mine: [String], others: [String]) {
        let mine = ["/sdcard/ROMs/gba/.0a1b2c3d.cartuccia-tmp", "/storage/1234-ABCD/ROMs/ps2/.deadbeef.cartuccia-tmp",
                    "/sdcard/RetroArch/saves/mGBA/.00000000.cartuccia-tmp"]
        let others = ["/sdcard/ROMs/gba/Gioco.gba", "/sdcard/ROMs/gba/mio.cartuccia-tmp", "/sdcard/ROMs/gba/.appunti.cartuccia-tmp",
                      "/sdcard/ROMs/gba/.0A1B2C3D.cartuccia-tmp.bak", "/sdcard/ROMs/gba/.0a1b2c3.cartuccia-tmp", "/sdcard/ROMs/gba/.0a1b2c3dd.cartuccia-tmp",
                      "/sdcard/ROMs/gba/0a1b2c3d.cartuccia-tmp", "/sdcard/ROMs/gba/.0a1b2c3z.cartuccia-tmp", "/sdcard/Download/.deadbeef.tmp"]
        for p in mine + others { try t.put(p, "x"); try age(t, p, hours: 5) }
        return (mine, others)
    }
    func temporaries(_ m: CleanupModel) -> [Item] { m.groups.flatMap(\.items).filter { $0.id.hasPrefix("tmp:") } }

    @Test func tmpFoundOnEveryVolumeAndOnlyOurs() async throws {
        let t = try FakeThor(); defer { t.close() }
        let (mine, others) = try prepare(t)
        let m = CleanupModel(); m.writing = { false }
        _ = await m.scan(client: t.client, root: "/sdcard/ROMs", quiet: true)
        #expect(Set(temporaries(m).compactMap(\.path)) == Set(mine))
        m.selection = Set(temporaries(m).map(\.id))
        await settle(m, t)
        for p in mine { #expect(t.read(p) == nil, "\(p)") }
        for p in others { #expect(t.read(p) == "x", "\(p)") }
    }

    /// Una cartella rimasta da una copia interrotta: si toglie intera, e solo lei.
    @Test func tmpFolder() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/.0a1b2c3d.cartuccia-tmp/dentro/x.gba", "x")
        try t.put("/sdcard/ROMs/gba/.0a1b2c3d.cartuccia-tmp/.11111111.cartuccia-tmp", "y")
        try age(t, "/sdcard/ROMs/gba/.0a1b2c3d.cartuccia-tmp", hours: 2)
        let m = CleanupModel(); m.writing = { false }
        _ = await m.scan(client: t.client, root: "/sdcard/ROMs", quiet: true)
        #expect(temporaries(m).map(\.path) == ["/sdcard/ROMs/gba/.0a1b2c3d.cartuccia-tmp"])
        m.selection = Set(temporaries(m).map(\.id))
        await settle(m, t)
        #expect(t.names("/sdcard/ROMs/gba").isEmpty)
    }

    @Test func tmpNeverDuringATransfer() async throws {
        let t = try FakeThor(); defer { t.close() }
        let (mine, _) = try prepare(t)
        let m = CleanupModel(); m.writing = { true }
        _ = await m.scan(client: t.client, root: "/sdcard/ROMs", quiet: true)
        #expect(temporaries(m).isEmpty)                        // nemmeno proposti
        m.writing = { false }
        _ = await m.scan(client: t.client, root: "/sdcard/ROMs", quiet: true)
        m.selection = Set(temporaries(m).map(\.id))
        m.writing = { true }                                   // un trasferimento è partito dopo il controllo
        await settle(m, t)
        for p in mine { #expect(t.read(p) == "x") }
    }

    /// Una copia viva (anche da un altro Mac) ha il file appena scritto: non si propone, e se cambia dopo il controllo non si tocca.
    @Test func tmpRecentOrChangedStays() async throws {
        let t = try FakeThor(); defer { t.close() }
        let old = "/sdcard/ROMs/gba/.0a1b2c3d.cartuccia-tmp", live = "/sdcard/ROMs/gba/.11111111.cartuccia-tmp"
        try t.put(old, "x"); try age(t, old, hours: 3)
        try t.put(live, "x")
        let m = CleanupModel(); m.writing = { false }
        _ = await m.scan(client: t.client, root: "/sdcard/ROMs", quiet: true)
        #expect(temporaries(m).map(\.path) == [old])
        m.selection = Set(temporaries(m).map(\.id))
        try age(t, old, hours: 0)                              // ricominciato a scrivere (stessa dimensione)
        await settle(m, t)
        #expect(t.read(old) == "x" && t.read(live) == "x")
    }

    /// Il giro completo: cavo staccato durante l'invio → il resto si trova e si toglie; il gioco resta.
    @Test func tmpEndToEnd() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Gioco.gba", "vecchia ROM")
        let u = try t.macFile("Gioco.gba", String(repeating: "x", count: 2_000_000))
        t.dropAfter = 200_000; t.failing = "rm -rf"
        #expect(throws: (any Error).self) { try t.client.push(u, to: "/sdcard/ROMs/gba/Gioco.gba", existing: .replace) }
        t.dropAfter = nil; t.failing = nil
        let left = try #require(t.names("/sdcard/ROMs/gba").first { $0 != "Gioco.gba" })
        #expect(ADBClient.isTemporary(left))
        try age(t, "/sdcard/ROMs/gba/" + left, hours: 2)
        let m = CleanupModel(); m.writing = { false }
        _ = await m.scan(client: t.client, root: "/sdcard/ROMs", quiet: true)
        #expect(m.selection.contains("tmp:/sdcard/ROMs/gba/" + left))
        m.selection = Set(temporaries(m).map(\.id))
        await settle(m, t)
        #expect(t.names("/sdcard/ROMs/gba") == ["Gioco.gba"] && t.read("/sdcard/ROMs/gba/Gioco.gba") == "vecchia ROM")
    }
}
}
