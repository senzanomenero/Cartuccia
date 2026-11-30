import Testing
import Foundation
@testable import ADBKit
@testable import CartucciaCore
@testable import Cartuccia

/// Il Thor finto usa una porta e una cartella dati comuni a tutto il processo: queste prove vanno una alla volta.
@Suite(.serialized) struct AllFakeThorTests {}

extension AllFakeThorTests {
/// Regressioni di sicurezza C1–C6: ogni prova rifà, sul codice vero e con un Thor finto, la perdita di dati trovata
/// dall'audit.
@Suite("Trasferimenti: nessuna perdita di dati", .serialized)
@MainActor
struct TransferSafetyTests {
    func dev(_ t: FakeThor, _ p: String) -> Place { Place(source: .device(t.serial), path: p) }
    func item(_ t: FakeThor, _ p: String, dir: Bool = false) -> FileItem {
        FileItem(source: .device(t.serial), name: RemotePath.name(p), path: p, isDirectory: dir,
                 size: Int64(t.read(p)?.utf8.count ?? 0), modified: .now)
    }
    func model(_ t: FakeThor) -> (ExplorerModel, TransferQueue, DeviceManager) {
        let d = DeviceManager(), q = TransferQueue()
        d.connectForTesting(serial: t.serial)
        return (ExplorerModel(device: d, queue: q), q, d)
    }
    func settle(_ m: ExplorerModel, _ q: TransferQueue) async {
        for _ in 0..<600 where m.startingTransfers > 0 || q.jobs.contains(where: \.isActive) { try? await Task.sleep(for: .milliseconds(20)) }
    }
    func run(_ job: TransferJob) async {
        let q = TransferQueue()
        q.enqueue(job)
        for _ in 0..<600 where job.isActive { try? await Task.sleep(for: .milliseconds(20)) }
    }
    func failed(_ j: TransferJob) -> Bool { j.isFailed }

    // MARK: C1 — mai sostituire un file con sé stesso

    /// Selezione mista (A è già nella destinazione, B è altrove e lì c'è un suo omonimo): ⌘X, ⌘V, «Sostituisci».
    @Test func c1MixedPasteNeverDeletesTheItemAlreadyThere() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/A.gba", "sono A")
        try t.put("/sdcard/ROMs/gba/B.gba", "B vecchio")
        try t.put("/sdcard/Download/B.gba", "B nuovo")
        try t.put("/sdcard/ROMs/gba/Cartella/dentro.gba", "dentro")
        let (m, q, _) = model(t)
        m.transfer([item(t, "/sdcard/ROMs/gba/A.gba"), item(t, "/sdcard/Download/B.gba"),
                    item(t, "/sdcard/ROMs/gba/Cartella", dir: true)], to: dev(t, "/sdcard/ROMs/gba"), cut: true)
        await settle(m, q)
        let c = try #require(m.pendingConflict)
        #expect(c.names == ["B.gba"])
        c.start(.replace)
        await settle(m, q)
        #expect(q.jobs.allSatisfy { $0.state == .done })
        #expect(t.read("/sdcard/ROMs/gba/A.gba") == "sono A")
        #expect(t.read("/sdcard/ROMs/gba/Cartella/dentro.gba") == "dentro")
        #expect(t.read("/sdcard/ROMs/gba/B.gba") == "B nuovo")
        #expect(t.read("/sdcard/Download/B.gba") == nil)
    }

    /// La stessa cosa direttamente nella coda (senza il filtro dell'incolla), con maiuscole diverse e percorso alternativo.
    @Test(arguments: ["/sdcard/ROMs/gba", "/sdcard/ROMs/GBA", "/storage/emulated/0/ROMs/gba"])
    func c1PlannerSkipsTheItemItself(_ dest: String) async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/A.gba", "sono A")
        try t.put("/sdcard/ROMs/gba/Cartella/dentro.gba", "dentro")
        try FileManager.default.createSymbolicLink(atPath: t.real("/storage/emulated/0"), withDestinationPath: t.real("/sdcard"))
        let job = TransferJob(kind: .deviceMove, title: "", sources: [item(t, "/sdcard/ROMs/gba/A.gba"), item(t, "/sdcard/ROMs/gba/Cartella", dir: true)],
                              destination: dev(t, dest), policy: .replace)
        await run(job)
        #expect(job.state == .done && job.skipped == 2)
        #expect(t.read("/sdcard/ROMs/gba/A.gba") == "sono A")
        #expect(t.read("/sdcard/ROMs/gba/Cartella/dentro.gba") == "dentro")
    }

    /// Anche chiamando direttamente lo spostamento: un file non sostituisce mai sé stesso.
    @Test func c1MoveRefusesTheSameFile() throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/A.gba", "sono A")
        for to in ["/sdcard/ROMs/gba/A.gba", "/sdcard/ROMs/gba/a.GBA"] {
            #expect(throws: (any Error).self) { try t.client.move("/sdcard/ROMs/gba/A.gba", to: to, existing: .replace) }
            #expect(throws: (any Error).self) { try t.client.copy("/sdcard/ROMs/gba/A.gba", to: to, existing: .replace) }
        }
        #expect(t.read("/sdcard/ROMs/gba/A.gba") == "sono A")
    }

    // MARK: C2 — la pianificazione non tocca nulla

    @Test func c2NotEnoughSpaceLeavesTheOldFile() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Grande.gba", "vecchio")
        try t.put("/sdcard/Download/Grande.gba", "nuovo e più grande")
        t.freeKB = 1000                                        // meno del margine di 500 MB
        let job = TransferJob(kind: .deviceCopy, title: "", sources: [item(t, "/sdcard/Download/Grande.gba")],
                              destination: dev(t, "/sdcard/ROMs/gba"), policy: .replace)
        await run(job)
        #expect(failed(job))
        #expect(t.read("/sdcard/ROMs/gba/Grande.gba") == "vecchio")
        #expect(t.names("/sdcard/ROMs/gba") == ["Grande.gba"])
        #expect(!t.log.contains { $0.contains("rm ") || $0.contains("mv ") || $0.contains("cp ") })
    }

    @Test(arguments: [TransferJob.Kind.deviceCopy, .deviceMove]) func c2PlanningIsReadOnly(_ kind: TransferJob.Kind) throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/A.gba", "vecchio")
        try t.put("/sdcard/Download/A.gba", "nuovo")
        let plan = try TransferPlanner.plan(kind: kind, sources: [item(t, "/sdcard/Download/A.gba")], destination: dev(t, "/sdcard/ROMs/gba"), policy: .replace)
        #expect(plan.steps.count == 1 && plan.steps[0].replaces)
        #expect(t.read("/sdcard/ROMs/gba/A.gba") == "vecchio" && t.read("/sdcard/Download/A.gba") == "nuovo")
        #expect(t.log.isEmpty)                                 // nemmeno un comando di shell
    }

    /// Il cavo si stacca durante la copia: il vecchio file resta, e nella cartella non resta niente a metà col nome vero.
    @Test func c2CopyFailureKeepsTheOldFile() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/A.gba", "vecchio")
        try t.put("/sdcard/Download/A.gba", "nuovo")
        t.failing = "cp -R"
        let job = TransferJob(kind: .deviceCopy, title: "", sources: [item(t, "/sdcard/Download/A.gba")],
                              destination: dev(t, "/sdcard/ROMs/gba"), policy: .replace)
        await run(job)
        #expect(failed(job))
        #expect(t.read("/sdcard/ROMs/gba/A.gba") == "vecchio")
        t.failing = nil
        await run(TransferJob(kind: .deviceCopy, title: "", sources: [item(t, "/sdcard/Download/A.gba")],
                              destination: dev(t, "/sdcard/ROMs/gba"), policy: .replace))
        #expect(t.read("/sdcard/ROMs/gba/A.gba") == "nuovo" && t.read("/sdcard/Download/A.gba") == "nuovo")
        #expect(t.names("/sdcard/ROMs/gba") == ["A.gba"])
    }

    // MARK: C3 — Mac → Thor sempre su un temporaneo

    func big() -> String { String(repeating: "x", count: 3_000_000) }
    func push(_ t: FakeThor, _ u: URL, _ policy: ConflictPolicy = .replace) -> TransferJob {
        TransferJob(kind: .upload, title: "", sources: [ExplorerModel.localItem(u)!], destination: dev(t, "/sdcard/ROMs/gba"), policy: policy)
    }

    /// Sostituisci una ROM grande e annulla al 10%.
    @Test func c3CancelKeepsTheOldFile() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Gioco.gba", "vecchia ROM")
        let u = try t.macFile("Gioco.gba", big())
        #expect(throws: ADBError.cancelled) {
            try t.client.push(u, to: "/sdcard/ROMs/gba/Gioco.gba", existing: .replace) { done, total in done < total / 10 }
        }
        #expect(t.read("/sdcard/ROMs/gba/Gioco.gba") == "vecchia ROM")
        #expect(t.names("/sdcard/ROMs/gba") == ["Gioco.gba"])
        #expect(t.log.filter { $0.contains("rm ") }.allSatisfy { $0.contains(ADBClient.temporarySuffix) })
    }

    @Test func c3CableUnpluggedKeepsTheOldFile() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Gioco.gba", "vecchia ROM")
        let u = try t.macFile("Gioco.gba", big())
        t.dropAfter = 300_000
        t.failing = "rm -rf"                                  // nemmeno la pulizia arriva
        let job = push(t, u)
        await run(job)
        #expect(failed(job))
        #expect(t.read("/sdcard/ROMs/gba/Gioco.gba") == "vecchia ROM")
        // il pezzo rimasto non ha il nome del gioco
        #expect(t.names("/sdcard/ROMs/gba").allSatisfy { $0 == "Gioco.gba" || ($0.hasPrefix(".") && $0.hasSuffix(".cartuccia-tmp")) })
        // Riprova col cavo a posto: tutto bene
        t.dropAfter = nil; t.failing = nil
        await run(push(t, u))
        #expect(t.read("/sdcard/ROMs/gba/Gioco.gba") == big())
    }

    /// File del Mac illeggibile: sul Thor non parte nessun comando.
    @Test func c3UnreadableMacFileTouchesNothing() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Gioco.gba", "vecchia ROM")
        let u = try t.macFile("Gioco.gba", "nuova")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: u.path)
        #expect(throws: (any Error).self) { try t.client.push(u, to: "/sdcard/ROMs/gba/Gioco.gba", existing: .replace) }
        #expect(throws: (any Error).self) { try t.client.push(t.mac.appendingPathComponent("manca.gba"), to: "/sdcard/ROMs/gba/Gioco.gba", existing: .replace) }
        #expect(t.read("/sdcard/ROMs/gba/Gioco.gba") == "vecchia ROM")
        #expect(t.log.isEmpty)
    }

    @Test func c3EveryUploadUsesATemporaryName() async throws {
        let t = try FakeThor(); defer { t.close() }
        let long = String(repeating: "n", count: 250) + ".gba"       // 254 byte: il temporaneo non si allunga
        for n in ["Gioco.gba", "L'isola $(id) «é».gba", long] {
            let job = push(t, try t.macFile(n, "contenuto"))
            await run(job)
            #expect(job.state == .done, "\(n) \(job.state)")
            #expect(t.read("/sdcard/ROMs/gba/" + n) == "contenuto")
        }
        let sends = t.log.filter { $0.hasPrefix("SEND ") }
        #expect(sends.count == 3 && sends.allSatisfy { $0.contains(ADBClient.temporarySuffix + ",") })
        #expect(t.names("/sdcard/ROMs/gba").count == 3)
    }

    // MARK: C4 — mai sovrascrivere senza chiedere

    /// «a.gba» sul Mac, «A.gba» sul Thor: si chiede; «Salta» non tocca niente.
    @Test func c4CaseInsensitiveConflicts() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/A.gba", "originale")
        let u = try t.macFile("a.gba", "altro")
        let (m, q, _) = model(t)
        m.transfer([ExplorerModel.localItem(u)!], to: dev(t, "/sdcard/ROMs/gba"), cut: false)
        await settle(m, q)
        #expect(m.pendingConflict?.names == ["a.gba"])
        let job = push(t, u, .skip)
        await run(job)
        #expect(job.state == .done && job.skipped == 1)
        #expect(t.read("/sdcard/ROMs/gba/A.gba") == "originale")
    }

    /// Un elenco che non si legge ferma tutto: non è una cartella vuota.
    @Test func c4UnreadableListingStops() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Gioco.gba", "originale")
        let u = try t.macFile("Gioco.gba", "altro")
        t.unreadable = ["/sdcard/ROMs/gba"]
        for p in [ConflictPolicy.skip, .replace] {
            let job = push(t, u, p)
            await run(job)
            #expect(failed(job))
        }
        let (m, q, _) = model(t)
        m.transfer([ExplorerModel.localItem(u)!], to: dev(t, "/sdcard/ROMs/gba"), cut: false)
        await settle(m, q)
        #expect(m.errorMessage != nil && q.jobs.isEmpty)
        #expect(t.read("/sdcard/ROMs/gba/Gioco.gba") == "originale")
    }

    /// Il file compare sul Thor tra il controllo e la scrittura: non si sovrascrive.
    @Test func c4RecheckedOnTheThorRightBeforeWriting() async throws {
        let t = try FakeThor(); defer { t.close() }
        let u = try t.macFile("Gioco.gba", "mio")
        t.before = ("mv -n", { try? t.put("/sdcard/ROMs/gba/Gioco.gba", "comparso adesso") })
        let job = push(t, u, .skip)
        await run(job)
        #expect(job.state == .done && job.skipped == 1)
        #expect(t.read("/sdcard/ROMs/gba/Gioco.gba") == "comparso adesso")
        #expect(t.names("/sdcard/ROMs/gba") == ["Gioco.gba"])
    }

    func sorting(_ t: FakeThor) -> SortingModel {
        let d = DeviceManager()
        d.connectForTesting(serial: t.serial)
        let s = SortingModel(device: d, queue: TransferQueue())
        s.destination = .thor(root: "/sdcard/ROMs")
        return s
    }
    func ready(_ s: SortingModel) async {
        for _ in 0..<600 where s.analyzing > 0 || s.checks > 0 { try? await Task.sleep(for: .milliseconds(20)) }
    }
    func zip(_ t: FakeThor, _ name: String, _ files: [String: String]) throws -> URL {
        let src = t.mac.appendingPathComponent("src-" + name)
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        for (n, c) in files { try Data(c.utf8).write(to: src.appendingPathComponent(n)) }
        let out = t.mac.appendingPathComponent(name)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.arguments = ["-q", "-j", out.path] + files.keys.sorted().map { src.appendingPathComponent($0).path }
        try p.run(); p.waitUntilExit()
        try FileManager.default.removeItem(at: src)
        return out
    }

    /// `Gioco.zip` con dentro un `Gioco.gba` diverso da quello già sul Thor: compare tra quelli che verranno sostituiti.
    @Test func c4ArchivesAreListedBeforeReplacing() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/gioco.GBA", "hack dell'utente, dimensione diversa")
        let s = sorting(t)
        s.add([ExplorerModel.localItem(try zip(t, "Gioco.zip", ["Gioco.gba": "originale"]))!])
        #expect(!s.canTransfer)                                // controllo ancora in corso
        await ready(s)
        #expect(s.items.first?.folder == "gba" && s.items.first?.willConvert == true)
        #expect(s.canTransfer)
        #expect(s.summary.overwrites == ["gioco.GBA"])
    }

    @Test func c4MultiFileArchivesAreListedToo() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Uno.gba", "un altro contenuto")
        let s = sorting(t)
        s.add([ExplorerModel.localItem(try zip(t, "Raccolta.zip", ["Uno.gba": "1", "Due.gba": "22"]))!])
        await ready(s)
        #expect(s.summary.overwrites == ["Uno.gba"])
    }

    @Test func c4ConvertedFilesAreListedToo() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/ps2/gioco.chd", "già compresso")
        let s = sorting(t)
        s.skipExisting = false
        s.add([ExplorerModel.localItem(try t.macFile("Gioco.iso", "finto"))!])
        await ready(s)
        s.assign("ps2", to: Set(s.items.map(\.id)))
        s.setConversion(true, for: Set(s.items.map(\.id)))
        await ready(s)
        s.skipExisting = true
        #expect(s.items.first?.outputName == "Gioco.chd")
        s.skipExisting = false
        #expect(s.summary.overwrites == ["gioco.chd"])
        s.skipExisting = true
    }

    /// Non era nel riepilogo (comparso dopo): il lavoro si ferma PRIMA di scrivere.
    @Test func c4OnlyApprovedFilesAreReplaced() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Visto.gba", "visto")
        try t.put("/sdcard/ROMs/gba/Comparso.gba", "comparso dopo")
        let a = try t.macFile("Visto.gba", "nuovo A"), b = try t.macFile("Comparso.gba", "nuovo B")
        let job = TransferJob(kind: .upload, title: "", sources: [ExplorerModel.localItem(a)!, ExplorerModel.localItem(b)!],
                              destination: dev(t, "/sdcard/ROMs/gba"), policy: .replace)
        job.approvedReplacements = [RemotePath.key("/sdcard/ROMs/gba/visto.GBA")]
        await run(job)
        #expect(failed(job))
        #expect(t.read("/sdcard/ROMs/gba/Comparso.gba") == "comparso dopo")
        #expect(t.read("/sdcard/ROMs/gba/Visto.gba") == "visto")       // niente a metà
        job.approvedReplacements?.insert(RemotePath.key("/sdcard/ROMs/gba/Comparso.gba"))
        await run({ let j = TransferJob(kind: .upload, title: "", sources: job.sources, destination: job.destination, policy: .replace)
                    j.approvedReplacements = job.approvedReplacements; return j }())
        #expect(t.read("/sdcard/ROMs/gba/Comparso.gba") == "nuovo B" && t.read("/sdcard/ROMs/gba/Visto.gba") == "nuovo A")
    }

    /// Destinazione illeggibile nello Smistamento: «Trasferisci» resta spento.
    @Test func c4SortingWaitsForAReadableDestination() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Gioco.gba", "originale")
        t.unreadable = ["/sdcard/ROMs/gba"]
        let s = sorting(t)
        s.add([ExplorerModel.localItem(try t.macFile("Gioco.gba", "diverso!"))!])
        await ready(s)
        #expect(s.unreadableFolders == ["gba"] && !s.canTransfer)
        s.transfer()
        #expect(s.items.first?.state == .pending)
        t.unreadable = []
        s.retryCheck()
        #expect(!s.canTransfer)
        await ready(s)
        #expect(s.canTransfer && s.summary.overwrites == ["Gioco.gba"])
    }

    /// Dall'inizio alla fine: archivio estratto, conflitto approvato, sostituito; niente temporanei rimasti.
    @Test(.enabled(if: Detector.sevenZip != nil)) func c4ApprovedArchiveReplaces() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Gioco.gba", "vecchio, dimensione diversa")
        let s = sorting(t)
        s.add([ExplorerModel.localItem(try zip(t, "Gioco.zip", ["Gioco.gba": "nuovo"]))!])
        await ready(s)
        #expect(s.summary.overwrites == ["Gioco.gba"])
        s.transfer()
        for _ in 0..<600 where s.report == nil { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(t.read("/sdcard/ROMs/gba/Gioco.gba") == "nuovo", "\(s.report ?? "-")")
        #expect(t.names("/sdcard/ROMs/gba") == ["Gioco.gba"])
    }

    // MARK: C5 — immagini «senza gioco» con più memorie

    func scan(_ t: FakeThor) async -> (items: [CleanupModel.Item], selected: Set<String>) {
        let m = CleanupModel()
        _ = await m.scan(client: t.client, root: "/sdcard/ROMs", quiet: true)
        return (m.groups.first { $0.id == "media" }?.items ?? [], m.selection.filter { $0.hasPrefix("media:") })
    }

    /// Memoria interna con le cartelle ES-DE vuote (solo systeminfo.txt) e giochi sulla microSD.
    @Test func c5GamesOnTheSDCardAreNotOrphans() async throws {
        let t = try FakeThor(); defer { t.close() }
        for c in ["gba", "ps2", "scummvm"] { try t.put("/sdcard/ROMs/\(c)/systeminfo.txt", "x") }
        try t.put("/storage/1234-ABCD/ROMs/gba/Golden Sun (Italy).gba", "rom")
        try t.put("/storage/1234-ABCD/ROMs/scummvm/Monkey Island.scummvm/monkey.000", "dati")
        try t.put("/sdcard/ES-DE/downloaded_media/gba/covers/Golden Sun (Italy).png", "png")
        try t.put("/sdcard/Cocoon/downloaded_media/gba/icon/golden sun (italy)__cocoon_edit_1_aa.png", "png")
        try t.put("/sdcard/ES-DE/downloaded_media/scummvm/covers/Monkey Island.png", "png")
        try t.put("/sdcard/ES-DE/downloaded_media/ps2/covers/Solo immagini.png", "png")       // console senza giochi: non se ne dice nulla
        try t.put("/sdcard/ES-DE/downloaded_media/gba/covers/Davvero orfana.png", "png")
        let r = await scan(t)
        #expect(r.items.map(\.title) == ["davvero orfana"] || r.items.map(\.title) == ["Davvero orfana"], "\(r.items.map(\.title))")
        #expect(r.selected.isEmpty)                            // due memorie: mai preselezionata
    }

    @Test func c5SingleMemoryStillPreselects() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Golden Sun.gba", "rom")
        try t.put("/sdcard/ES-DE/downloaded_media/gba/covers/Golden Sun.png", "png")
        try t.put("/sdcard/ES-DE/downloaded_media/gba/covers/Orfana.png", "png")
        let r = await scan(t)
        #expect(r.items.map(\.title) == ["Orfana"] && r.selected.count == 1)
    }

    @Test func c5TwoRootsOnOneMemoryAreNotPreselected() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Golden Sun.gba", "rom")
        try t.put("/sdcard/Games/gba/Altro gioco.gba", "rom")
        try t.put("/sdcard/ES-DE/downloaded_media/gba/covers/Altro gioco.png", "png")
        try t.put("/sdcard/ES-DE/downloaded_media/gba/covers/Orfana.png", "png")
        let r = await scan(t)
        #expect(r.items.map(\.title) == ["Orfana"] && r.selected.isEmpty)
    }

    /// Una memoria o una cartella ROM che non si legge: non si propone nulla.
    @Test func c5UnreadableRootProposesNothing() async throws {
        let t = try FakeThor(); defer { t.close() }
        try t.put("/sdcard/ROMs/gba/Golden Sun.gba", "rom")
        try t.put("/storage/1234-ABCD/ROMs/gba/Sulla SD.gba", "rom")
        try t.put("/sdcard/ES-DE/downloaded_media/gba/covers/Sulla SD.png", "png")
        let locked = t.real("/storage/1234-ABCD/ROMs/gba")
        chmod(locked, 0)
        let a = await scan(t)
        chmod(locked, 0o755)
        #expect(a.items.isEmpty && a.selected.isEmpty)
        for u in ["/storage", "/storage/1234-ABCD"] {
            t.unreadable = [u]
            let b = await scan(t)
            #expect(b.items.isEmpty && b.selected.isEmpty, "\(u)")
        }
    }

    // MARK: C6 — NSZ già sul Thor

    @Test func c6NoticeMatchesWhatHappens() {
        for del in [false, true] {
            let n = SortingModel.conversionNotices(onMac: 0, onThor: 2, deleteThorNSZ: del).joined(separator: " ")
            #expect(!n.contains("originali intatti"))
            #expect(n.contains("PER SEMPRE") == del)
            #expect(n.contains("restano sul Thor") == !del)
        }
        let mixed = SortingModel.conversionNotices(onMac: 1, onThor: 1, deleteThorNSZ: true)
        #expect(mixed.filter { $0.contains("originali intatti") }.count == 1 && mixed.contains { $0.contains("PER SEMPRE") })
        #expect(!SortingModel.conversionNotices(onMac: 3, onThor: 0, deleteThorNSZ: false).joined().contains("PER SEMPRE"))
    }

    @Test func c6DeletingIsOffByDefault() throws {
        let t = try FakeThor(); defer { t.close() }
        #expect(sorting(t).deleteThorNSZ == false)
        for del in [false, true] {
            let p = try TransferPlanner.plan(kind: .thorConvert, sources: [item(t, "/sdcard/ROMs/switch/G.nsz")],
                                             destination: dev(t, "/sdcard/ROMs/switch"), policy: .skip, deleteOriginals: del)
            guard case .thorConvert(_, _, _, _, let d) = p.steps[0].action else { Issue.record("passo"); return }
            #expect(d == del)
        }
    }

    @Test func c6OriginalStaysUnlessChosen() throws {
        let t = try FakeThor(); defer { t.close() }
        func prepare() throws {
            try t.put("/sdcard/ROMs/switch/G.nsz", "originale")
            try t.put("/sdcard/CartucciaTmp/j/G.nsp", "convertito")
        }
        try prepare()
        _ = try ThorConverter.finish(t.client, job: "/sdcard/CartucciaTmp/j", input: "/sdcard/ROMs/switch/G.nsz", destDir: "/sdcard/ROMs/switch", deleteOriginal: false)
        #expect(t.read("/sdcard/ROMs/switch/G.nsz") == "originale" && t.read("/sdcard/ROMs/switch/G.nsp") == "convertito")
        // di nuovo: mai sopra un NSP che c'è già, nemmeno «(convertito)»
        for _ in 0..<2 {
            try prepare()
            _ = try ThorConverter.finish(t.client, job: "/sdcard/CartucciaTmp/j", input: "/sdcard/ROMs/switch/G.nsz", destDir: "/sdcard/ROMs/switch", deleteOriginal: false)
        }
        #expect(t.names("/sdcard/ROMs/switch").filter { $0.hasSuffix(".nsp") }.count == 3)
        // la consegna non riesce: l'originale resta anche se si era scelto di eliminarlo
        try prepare()
        t.failing = "mv -n"
        #expect(throws: (any Error).self) {
            try ThorConverter.finish(t.client, job: "/sdcard/CartucciaTmp/j", input: "/sdcard/ROMs/switch/G.nsz", destDir: "/sdcard/ROMs/altra", deleteOriginal: true)
        }
        #expect(t.read("/sdcard/ROMs/switch/G.nsz") == "originale")
        t.failing = nil
        _ = try ThorConverter.finish(t.client, job: "/sdcard/CartucciaTmp/j", input: "/sdcard/ROMs/switch/G.nsz", destDir: "/sdcard/ROMs/altra", deleteOriginal: true)
        #expect(t.read("/sdcard/ROMs/switch/G.nsz") == nil && t.read("/sdcard/ROMs/altra/G.nsp") == "convertito")
    }
}
}
