#if DEBUG
import Foundation
import AppKit
import ADBKit
import CartucciaCore

/// Autotest dal Terminale: `Cartuccia.app/Contents/MacOS/Cartuccia --selftest`
/// Esegue sul Thor collegato, in /sdcard/CartucciaSelfTest (creata e poi rimossa), le operazioni
/// dell'esplora file e della coda: cartelle, rinomina, upload/download di cartelle, pausa, annullamento,
/// ripresa, copia/spostamento sul Thor, conflitti, eliminazione.
@MainActor
enum SelfTest {
    static var failures = 0

    static func check(_ ok: Bool, _ what: String) {
        print(ok ? "  ✔ \(what)" : "  ✘ \(what)")
        if !ok { failures += 1 }
    }

    static func wait(_ job: TransferJob, timeout: TimeInterval = 300) async {
        let t0 = Date()
        while job.isActive && Date().timeIntervalSince(t0) < timeout { try? await Task.sleep(for: .milliseconds(100)) }
    }

    static func run() async -> Int32 {
        setvbuf(stdout, nil, _IOLBF, 0)
        // Il cavo prima del Wi‑Fi (l'autotest trasferisce centinaia di MB).
        let ready = (try? ADBServer.devices().filter({ $0.isReady && $0.mayBeThor() })) ?? []
        guard let d = ready.first(where: { !$0.isWireless }) ?? ready.first else {
            print("Nessun Thor collegato"); return 2
        }
        let serial = d.serial
        let c = ADBClient(serial: serial)
        let root = "/sdcard/CartucciaSelfTest"
        let dev = { (p: String) in Place(source: .device(serial), path: p) }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-selftest-\(UUID().uuidString)")
        let fm = FileManager.default
        defer {
            try? c.remove(root)
            try? fm.removeItem(at: tmp)
        }
        do {
            try? c.remove(root)
            try c.makeDirectory(root)
            // Struttura locale: cartella con sottocartella e file, più un file grande
            let src = tmp.appendingPathComponent("Giochi GBA")
            try fm.createDirectory(at: src.appendingPathComponent("sub dir"), withIntermediateDirectories: true)
            try Data(repeating: 7, count: 1_000_000).write(to: src.appendingPathComponent("Pokémon 'test'.gba"))
            try Data(repeating: 9, count: 3_000).write(to: src.appendingPathComponent("sub dir/save.srm"))
            let big = tmp.appendingPathComponent("grande.iso")
            fm.createFile(atPath: big.path, contents: nil)
            let h = try FileHandle(forWritingTo: big)
            for _ in 0..<300 { h.write(Data(count: 1 << 20)) }  // 300 MB
            try h.close()

            let queue = TransferQueue()

            print("1. Elenco e operazioni base")
            try FileOps.makeDirectory(dev(root + "/nuova cartella"))
            check(try c.exists(root + "/nuova cartella"), "nuova cartella creata")
            check((try? FileOps.makeDirectory(dev(root + "/nuova cartella"))) == nil, "creare una cartella esistente fallisce")
            let item = try FileOps.list(dev(root)).first { $0.name == "nuova cartella" }!
            try FileOps.move(item, to: root + "/rinominata")
            check(try c.exists(root + "/rinominata") && !(try c.exists(root + "/nuova cartella")), "rinomina")

            print("2. Upload di una cartella (con sottocartelle e nomi con apostrofi/accenti)")
            let up = TransferJob(kind: .upload, title: "upload", sources: [MainActorItem.local(src)],
                                 destination: dev(root), policy: .skip)
            queue.enqueue(up)
            await wait(up)
            check(up.state == .done, "stato completato (\(up.state))")
            check(try c.stat(root + "/Giochi GBA/Pokémon 'test'.gba")?.size == 1_000_000, "file da 1 MB presente")
            check(try c.stat(root + "/Giochi GBA/sub dir/save.srm")?.size == 3_000, "file nella sottocartella")
            check(up.bytesDone == 1_003_000, "byte contati (\(up.bytesDone))")

            print("3. Conflitti: salta già presenti")
            let again = TransferJob(kind: .upload, title: "again", sources: [MainActorItem.local(src)],
                                    destination: dev(root), policy: .skip)
            queue.enqueue(again)
            await wait(again)
            check(again.state == .done && again.skipped == 2 && again.stepsTotal == 0, "2 file saltati, nessuna copia")

            print("4. Pausa, annullamento e ripresa di un file grande")
            let bigJob = TransferJob(kind: .upload, title: "big", sources: [MainActorItem.local(big)],
                                     destination: dev(root), policy: .replace)
            queue.enqueue(bigJob)
            while bigJob.bytesDone < 30_000_000 && bigJob.isActive { try? await Task.sleep(for: .milliseconds(50)) }
            queue.pause(bigJob)
            try? await Task.sleep(for: .milliseconds(400))
            let p1 = bigJob.box.snapshot().done
            try? await Task.sleep(for: .seconds(1))
            let p2 = bigJob.box.snapshot().done
            check(bigJob.state == .paused && p2 - p1 < 200_000, "in pausa non avanza (\(p1) → \(p2))")
            queue.resume(bigJob)
            try? await Task.sleep(for: .milliseconds(500))
            check(bigJob.box.snapshot().done > p2, "dopo la ripresa avanza")
            queue.cancel(bigJob)
            await wait(bigJob)
            check(bigJob.state == .cancelled, "annullato")
            check(!(try c.exists(root + "/grande.iso")), "file parziale rimosso dal Thor")
            queue.retry(bigJob)
            await wait(bigJob)
            check(bigJob.state == .done, "riprova completata")
            check(try c.stat(root + "/grande.iso")?.size == 300 << 20, "file grande completo")
            if bigJob.activeSeconds > 0 {
                print("    velocità media: \(fmtSize(Int64(Double(300 << 20) / bigJob.activeSeconds)))/s")
            }

            print("5. Download di una cartella sul Mac")
            let dl = tmp.appendingPathComponent("scaricati")
            try fm.createDirectory(at: dl, withIntermediateDirectories: true)
            let folder = try FileOps.list(dev(root)).first { $0.name == "Giochi GBA" }!
            let down = TransferJob(kind: .download, title: "down", sources: [folder],
                                   destination: Place(source: .local, path: dl.path), policy: .skip)
            queue.enqueue(down)
            await wait(down)
            check(down.state == .done, "stato completato (\(down.state))")
            let got = try? Data(contentsOf: dl.appendingPathComponent("Giochi GBA/Pokémon 'test'.gba"))
            check(got == Data(repeating: 7, count: 1_000_000), "contenuto identico")
            check(fm.fileExists(atPath: dl.appendingPathComponent("Giochi GBA/sub dir/save.srm").path), "sottocartella scaricata")

            print("6. Copia e spostamento sul Thor")
            let copy = TransferJob(kind: .deviceCopy, title: "dup", sources: [folder], destination: dev(root), policy: .skip)
            queue.enqueue(copy)
            await wait(copy)
            check(try c.exists(root + "/Giochi GBA copia/sub dir/save.srm"), "duplicato con nome «copia»")
            let dup = try FileOps.list(dev(root)).first { $0.name == "Giochi GBA copia" }!
            let mv = TransferJob(kind: .deviceMove, title: "mv", sources: [dup], destination: dev(root + "/rinominata"), policy: .skip)
            queue.enqueue(mv)
            await wait(mv)
            check(try c.exists(root + "/rinominata/Giochi GBA copia") && !(try c.exists(root + "/Giochi GBA copia")), "spostato")

            print("7. Ricerca nelle sottocartelle")
            let found = try FileOps.search(dev(root), query: "SAVE", isCancelled: { false })
            check(found.count == 2, "trovati 2 save.srm (\(found.count))")

            print("8. Informazioni")
            let f = try FileOps.list(dev(root + "/Giochi GBA")).first { $0.name.hasSuffix(".gba") }!
            let sha = try FileOps.sha1(f)
            let localSha = try FileOps.sha1(MainActorItem.local(src.appendingPathComponent("Pokémon 'test'.gba")))
            check(sha == localSha && sha.count == 40, "SHA-1 uguale su Thor e Mac")
            check(try FileOps.folderSize(folder) > 1_000_000, "dimensione cartella")

            print("9. Eliminazione")
            try FileOps.delete(f)
            check(!(try c.exists(f.path)), "file eliminato")
            check((try? c.remove("/sdcard")) == nil, "rifiuta di eliminare /sdcard")

            print("10. Velocità elenco: 2.000 file")
            try c.run("mkdir -p \(root)/many && cd \(root)/many && i=0; while [ $i -lt 2000 ]; do : > \"g $i.gba\"; i=$((i+1)); done")
            let t0 = Date()
            let n = try FileOps.list(dev(root + "/many")).count
            let ms = Int(Date().timeIntervalSince(t0) * 1000)
            check(n == 2000 && ms < 2000, "\(n) file in \(ms) ms")

            print("11. Drag & drop (logica di rilascio) e download temporaneo")
            let dm = DeviceManager()
            let q2 = TransferQueue()
            let model = ExplorerModel(device: dm, queue: q2)
            func waitAll() async {
                let t0 = Date()
                while (model.startingTransfers > 0 || q2.jobs.contains(where: \.isActive)) && Date().timeIntervalSince(t0) < 120 {
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            try c.makeDirectory(root + "/drop")
            // Dal Finder (URL di file) → cartella del Thor: copia
            let finderFile = src.appendingPathComponent("Pokémon 'test'.gba")
            check(model.handleDrop([DropItem(internalID: nil, url: finderFile)], into: dev(root + "/drop")), "rilascio dal Finder accettato")
            await waitAll()
            check(try c.stat(root + "/drop/Pokémon 'test'.gba")?.size == 1_000_000, "file dal Finder copiato sul Thor")
            check(fm.fileExists(atPath: finderFile.path), "l'originale sul Mac resta")
            // Interno Thor → Thor: sposta
            let dropped = try FileOps.list(dev(root + "/drop")).first!
            _ = model.dragProvider(for: dropped)
            model.handleDrop([DropItem(internalID: dropped.id, url: nil)], into: dev(root + "/rinominata"), copy: false)
            await waitAll()
            let arrived = try c.exists(root + "/rinominata/Pokémon 'test'.gba"), left = try c.exists(dropped.path)
            check(arrived && !left, "trascinamento interno: spostato")
            // Interno con ⌥: copia
            let moved = try FileOps.list(dev(root + "/rinominata")).first { $0.name.hasSuffix(".gba") }!
            _ = model.dragProvider(for: moved)
            model.handleDrop([DropItem(internalID: moved.id, url: nil)], into: dev(root + "/drop"), copy: true)
            await waitAll()
            let copied = try c.exists(root + "/drop/Pokémon 'test'.gba"), kept = try c.exists(moved.path)
            check(copied && kept, "con ⌥: copiato, l'originale resta")
            // Rilascio nella stessa cartella: ignorato
            check(!model.handleDrop([DropItem(internalID: moved.id, url: nil)], into: dev(root + "/rinominata")), "rilascio nella stessa cartella ignorato")
            // Thor → Mac (es. su Scrivania nella barra laterale): copia, il Thor resta intatto
            let macDest = tmp.appendingPathComponent("dalThor")
            try fm.createDirectory(at: macDest, withIntermediateDirectories: true)
            model.handleDrop([DropItem(internalID: moved.id, url: nil)], into: Place(source: .local, path: macDest.path), copy: false)
            await waitAll()
            let stillOnThor = try c.exists(moved.path)
            check(fm.fileExists(atPath: macDest.appendingPathComponent("Pokémon 'test'.gba").path) && stillOnThor,
                  "Thor → Mac: copiato, sul Thor resta")
            // Promessa di file verso il Finder / anteprima: download in cartella temporanea
            let tempURL = try await model.downloadToTemp(moved)
            check((try? Data(contentsOf: tempURL)) == Data(repeating: 7, count: 1_000_000), "download temporaneo per Finder/anteprima")
            let folderItem = try FileOps.list(dev(root)).first { $0.name == "Giochi GBA" }!
            let tempDir = try await model.downloadToTemp(folderItem)
            check(fm.fileExists(atPath: tempDir.appendingPathComponent("sub dir/save.srm").path), "cartella intera come promessa")
            check(tempURL.path.hasPrefix(ExplorerModel.dragTempRoot.path), "file temporanei nella cartella CartucciaDrag")

            print("12. Smistamento (cartella ROM di prova sul Thor)")
            let romRoot = root + "/ROMs"
            try c.run("mkdir -p \(romRoot)/gba \(romRoot)/psp \(romRoot)/amiga \(AndroidShell.quote(romRoot + "/Nintendo 64")) && "
                      + "printf 'System name:\\ngba\\n\\nFull system name:\\nNintendo Game Boy Advance\\n\\nSupported file extensions:\\n.gba .GBA .zip\\n' > \(romRoot)/gba/systeminfo.txt && "
                      + "printf 'System name:\\npsp\\n\\nFull system name:\\nSony PlayStation Portable\\n\\nSupported file extensions:\\n.iso .cso .pbp\\n' > \(romRoot)/psp/systeminfo.txt && "
                      + "printf 'System name:\\namiga\\n\\nFull system name:\\nCommodore Amiga\\n\\nSupported file extensions:\\n.adf .ADF .hdf\\n' > \(romRoot)/amiga/systeminfo.txt")
            let sortSrc = tmp.appendingPathComponent("da smistare")
            try fm.createDirectory(at: sortSrc.appendingPathComponent("psp"), withIntermediateDirectories: true)
            try Data(repeating: 1, count: 4096).write(to: sortSrc.appendingPathComponent("Zelda.gba"))
            try Data(repeating: 2, count: 8192).write(to: sortSrc.appendingPathComponent("Mario.z64"))
            try Data(repeating: 3, count: 2048).write(to: sortSrc.appendingPathComponent("Disk1.adf"))
            try Data(repeating: 4, count: 1024).write(to: sortSrc.appendingPathComponent("psp/Gioco.pbp"))
            try Data(repeating: 5, count: 100).write(to: sortSrc.appendingPathComponent("misterioso.xyz"))
            try Data(repeating: 6, count: 100).write(to: sortSrc.appendingPathComponent("leggimi.txt"))
            var sat = [UInt8](repeating: 0, count: 4096)
            sat.replaceSubrange(16..<26, with: Array("SEGASATURN".utf8))
            try Data(sat).write(to: sortSrc.appendingPathComponent("Panzer (Track 1).bin"))
            try "FILE \"Panzer (Track 1).bin\" BINARY\n  TRACK 01 MODE1/2352\n".write(
                to: sortSrc.appendingPathComponent("Panzer.cue"), atomically: true, encoding: .utf8)
            // Zelda è già sul Thor con la stessa dimensione
            try c.push(sortSrc.appendingPathComponent("Zelda.gba"), to: romRoot + "/gba/Zelda.gba", existing: .replace)

            let dm2 = DeviceManager()
            dm2.start()
            var waited = 0
            while dm2.volumes.isEmpty && waited < 100 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
            await ConsoleLibrary.shared.load(client: c, root: romRoot)
            check(ConsoleLibrary.shared.folder(named: "n64")?.name == "Nintendo 64", "cartella non standard letta come n64")
            check(ConsoleLibrary.shared.consoles.count == 4, "libreria console di prova letta (\(ConsoleLibrary.shared.consoles.count))")
            let q3 = TransferQueue()
            let sorting = SortingModel(device: dm2, queue: q3)
            sorting.destination = .thor(root: romRoot)
            sorting.add([ExplorerModel.localItem(sortSrc)!])
            try? await Task.sleep(for: .milliseconds(200))
            waited = 0
            while sorting.analyzing > 0 && waited < 200 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
            await sorting.checkPresence()
            func it(_ n: String) -> SortingModel.Item? { sorting.items.first { $0.name == n } }
            check(it("leggimi.txt") == nil, "documenti ignorati")
            check(it("Zelda.gba")?.folder == "gba" && it("Zelda.gba")?.status == .present, "Zelda → gba, già presente")
            check(it("Mario.z64")?.folder == "Nintendo 64" && !sorting.isNewFolder("Nintendo 64"), "Mario → «Nintendo 64» (cartella non standard già presente): \(it("Mario.z64")?.folder ?? "-")")
            check(it("Disk1.adf")?.folder == "amiga", "Disk1.adf → amiga (da systeminfo.txt)")
            check(it("Gioco.pbp")?.folder == "psp" && it("Gioco.pbp")?.status == .check, "Gioco.pbp → psp dalla cartella di origine, da controllare")
            check(it("Panzer.cue")?.folder == "saturn", "Panzer.cue → saturn dal contenuto")
            check(it("Panzer (Track 1).bin")?.folder == "saturn" && it("Panzer (Track 1).bin")?.linkedTo != nil, "traccia .bin segue il .cue")
            check(it("misterioso.xyz")?.folder == "" , "file sconosciuto da assegnare")
            // Correzione manuale (senza memorizzare la scelta)
            if let m = it("misterioso.xyz") { sorting.assign("amiga", to: [m.id]) }
            if let p = it("Panzer.cue") {
                sorting.assign("segacd", to: [p.id])
                // Il .cue finto non è un disco vero: niente CHD anche se l'utente ha acceso «Dischi CD → CHD».
                sorting.setConversion(false, for: [p.id])
            }
            check(it("Panzer (Track 1).bin")?.folder == "segacd", "correggendo il .cue si sposta anche la traccia")
            let sum = sorting.summary
            check(sum.files == 6 && sum.skipped == 1, "riepilogo: 6 da trasferire, 1 saltato (\(sum.files)/\(sum.skipped))")
            check(Set(sum.newFolders) == ["segacd"], "cartelle nuove: \(sum.newFolders)")
            waited = 0
            while !sorting.canTransfer && waited < 200 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
            sorting.transfer()
            waited = 0
            while (sorting.items.contains(where: { $0.state == .queued }) || sorting.report == nil) && waited < 600 {
                try? await Task.sleep(for: .milliseconds(100)); waited += 1
            }
            let ok = try ["Nintendo 64/Mario.z64", "amiga/Disk1.adf", "amiga/misterioso.xyz", "psp/Gioco.pbp",
                          "segacd/Panzer.cue", "segacd/Panzer (Track 1).bin"].allSatisfy { try c.exists(romRoot + "/" + $0) }
            check(ok, "tutti i file nelle cartelle giuste sul Thor")
            // a fine lavoro il pannello si svuota da solo dei file trasferiti e di quelli saltati
            check(sorting.items.isEmpty, "pannello svuotato dei file trasferiti e saltati (\(sorting.items.map(\.name)))")
            check(sorting.report?.hasPrefix("Trasferiti 6 file") == true, "report: \(sorting.report ?? "-")")

            // Nome pulito al trasferimento (solo per i file che arrivano dal Mac)
            let newGame = tmp.appendingPathComponent("Gioco Nuovo (Europe) (En,Fr).gba")
            try Data(repeating: 8, count: 2048).write(to: newGame)
            let sorting3 = SortingModel(device: dm2, queue: q3)
            sorting3.destination = .thor(root: romRoot)
            sorting3.cleanNames = true
            sorting3.add([ExplorerModel.localItem(newGame)!])
            waited = 0
            try? await Task.sleep(for: .milliseconds(200))
            while sorting3.analyzing > 0 && waited < 100 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
            await sorting3.checkPresence()
            check(sorting3.items.first?.cleanTarget == "Gioco Nuovo.gba", "nome pulito proposto: \(sorting3.items.first?.cleanTarget ?? "-")")
            waited = 0   // finché il controllo dei file già presenti non è finito, Trasferisci resta spento
            while !sorting3.canTransfer && waited < 200 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
            check(sorting3.canTransfer, "Trasferisci si accende a controllo finito")
            sorting3.transfer()
            waited = 0
            while sorting3.report == nil && waited < 200 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
            let cleanArrived = try c.stat(romRoot + "/gba/Gioco Nuovo.gba")?.size == 2048
            let oldNameAbsent = !(try c.exists(romRoot + "/gba/Gioco Nuovo (Europe) (En,Fr).gba"))
            check(cleanArrived && oldNameAbsent, "sul Thor arriva «Gioco Nuovo.gba»")

            print("13. Conversioni (con uno strumento finto che imita chdman)")
            let toolDir = tmp.appendingPathComponent("tools")
            try fm.createDirectory(at: toolDir, withIntermediateDirectories: true)
            let fake = toolDir.appendingPathComponent("fakeconv")
            // fakeconv create -i IN -o OUT  → stampa l'avanzamento e copia; "FAIL" nel nome → errore;
            // "SLOW" → lento (per l'annullamento); verify -i OUT → ok
            try """
            #!/bin/sh
            if [ "$1" = verify ]; then exit 0; fi
            IN="$3"; OUT="$5"
            case "$IN" in *FAIL*) echo "Error: bad input" >&2; exit 3;; esac
            for p in 10 35.5 60 85 100; do printf "Compressing, %s%% complete...\\r" "$p"; case "$IN" in *SLOW*) sleep 1;; esac; done
            cp "$IN" "$OUT"
            """.write(to: fake, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.path)
            var cfg = ConversionConfig.default
            cfg.tools.append(ConversionTool(name: "fakeconv", executables: ["fakeconv"], install: "-", extraPaths: [toolDir.path]))
            cfg.rules.insert(ConversionRule(id: "test-fake", name: "Prova: FAKE → OUT", systems: ["gba"], inputs: ["fake"],
                                            output: "out", tool: "fakeconv",
                                            arguments: ["create", "-i", "{input}", "-o", "{output}"],
                                            verify: ["verify", "-i", "{output}"], when: .unsupported), at: 0)
            let center = ConversionCenter.shared
            center.useForTesting(cfg, ConversionSettings())
            check(center.toolPath("fakeconv") == fake.path, "strumento trovato nei percorsi configurati")
            check(center.missingTool(for: cfg.rules.first { $0.id == "ps2-chd" }!) != nil || center.toolPath("chdman") != nil,
                  "strumento mancante riconosciuto")

            // Esecutore: avanzamento, risultato, errore, annullamento
            let convSrc = tmp.appendingPathComponent("conv")
            try fm.createDirectory(at: convSrc, withIntermediateDirectories: true)
            try Data(repeating: 9, count: 3000).write(to: convSrc.appendingPathComponent("Gioco.fake"))
            try Data(repeating: 9, count: 10).write(to: convSrc.appendingPathComponent("FAIL.fake"))
            try Data(repeating: 9, count: 10).write(to: convSrc.appendingPathComponent("SLOW.fake"))
            let rule = cfg.rules[0]
            let prog = ConversionProgress()
            let out = try ConversionExecutor.run(rule: rule, tool: fake.path, input: convSrc.appendingPathComponent("Gioco.fake"),
                                                 workdir: tmp.appendingPathComponent("w1"), keys: nil, progress: prog)
            check(out.map(\.lastPathComponent) == ["Gioco.out"] && prog.fraction == 1, "conversione: file prodotto, avanzamento 100%")
            check(fm.fileExists(atPath: convSrc.appendingPathComponent("Gioco.fake").path), "l'originale resta intatto")
            check(ConversionExecutor.lastPercent(in: "Compressing, 35.5% complete...\r") == 35.5, "lettura percentuale")
            do {
                _ = try ConversionExecutor.run(rule: rule, tool: fake.path, input: convSrc.appendingPathComponent("FAIL.fake"),
                                               workdir: tmp.appendingPathComponent("w2"), keys: nil, progress: ConversionProgress())
                check(false, "errore dello strumento segnalato")
            } catch {
                check((error as? LocalizedError)?.errorDescription?.contains("bad input") == true,
                      "errore dello strumento segnalato con il suo messaggio")
            }
            let slowProg = ConversionProgress()
            let slowTask = Task.detached {
                try? ConversionExecutor.run(rule: rule, tool: fake.path, input: convSrc.appendingPathComponent("SLOW.fake"),
                                            workdir: tmp.appendingPathComponent("w3"), keys: nil, progress: slowProg)
            }
            try? await Task.sleep(for: .milliseconds(1500))
            slowProg.cancel()
            let slowOut = await slowTask.value
            check(slowOut == nil && slowProg.fraction < 1, "annullamento della conversione")
            let nszRule = cfg.rules.first { $0.id == "switch-nsz" }!
            check((try? ConversionExecutor.run(rule: nszRule, tool: fake.path, input: convSrc.appendingPathComponent("Gioco.fake"),
                                               workdir: tmp.appendingPathComponent("w4"), keys: nil, progress: ConversionProgress())) == nil,
                  "senza prod.keys la conversione Switch si ferma con un messaggio")

            // Flusso completo: Smistamento → conversione → Thor
            let sorting2 = SortingModel(device: dm2, queue: q3)
            sorting2.destination = .thor(root: romRoot)
            sorting2.add([ExplorerModel.localItem(convSrc.appendingPathComponent("Gioco.fake"))!])
            waited = 0
            try? await Task.sleep(for: .milliseconds(200))
            while sorting2.analyzing > 0 && waited < 100 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
            // .fake non è nelle regole console: la assegno a gba (che non dichiara .fake → conversione necessaria)
            if let g = sorting2.items.first { sorting2.assign("gba", to: [g.id]) }
            let gi = sorting2.items.first
            check(gi?.conversion?.rule.id == "test-fake" && gi?.willConvert == true && gi?.outputName == "Gioco.out",
                  "conversione necessaria proposta (formato non supportato dalla cartella)")
            check(sorting2.summary.conversions == 1, "riepilogo: 1 da convertire")
            waited = 0   // finché il controllo dei file già presenti non è finito, Trasferisci resta spento
            while !sorting2.canTransfer && waited < 200 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
            check(sorting2.canTransfer, "Trasferisci si accende a controllo finito")
            sorting2.transfer()
            waited = 0
            while sorting2.report == nil && waited < 300 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
            let landed = try c.stat(romRoot + "/gba/Gioco.out")
            let notOriginal = try c.exists(romRoot + "/gba/Gioco.fake")
            check(landed?.size == 3000 && !notOriginal, "sul Thor arriva il file convertito, non l'originale")
            check(sorting2.items.isEmpty && sorting2.report?.contains("1 convertiti") == true,
                  "report: \(sorting2.report ?? "-")")
            // «chd» = cartella di lavoro di «Comprimi in CHD» (vuota quando non lavora): non è un resto dello Smistamento
            let workRoot = ConversionCenter.workRoot
            let leftovers = ((try? fm.contentsOfDirectory(atPath: workRoot.path)) ?? []).filter { n in
                guard !n.hasPrefix(".") else { return false }
                if n == "chd" { return !((try? fm.contentsOfDirectory(atPath: workRoot.appendingPathComponent(n).path)) ?? []).isEmpty }
                return true
            }
            check(leftovers.isEmpty, "file temporanei rimossi dopo il trasferimento \(leftovers)")
            // Disattivata per la console → nessuna conversione
            var off = ConversionSettings()
            off.set(rule, folder: "gba", enabled: false)
            center.useForTesting(cfg, off)
            sorting2.clear()
            sorting2.add([ExplorerModel.localItem(convSrc.appendingPathComponent("Gioco.fake"))!])
            waited = 0
            try? await Task.sleep(for: .milliseconds(200))
            while sorting2.analyzing > 0 && waited < 100 { try? await Task.sleep(for: .milliseconds(100)); waited += 1 }
            if let g = sorting2.items.first { sorting2.assign("gba", to: [g.id]) }
            check(sorting2.items.first?.willConvert == false, "conversione disattivata per la console")

            print("15. Rinomina pulita con salvataggi collegati")
            let rdir = romRoot + "/nds"
            try c.run("mkdir -p \(AndroidShell.quote(rdir + "/pokedaisy-backups"))")
            let rom = rdir + "/4851 - Gioco Prova (Italy) [b].nds"
            try c.run("printf rom > \(AndroidShell.quote(rom)); printf save > \(AndroidShell.quote(rdir + "/4851 - Gioco Prova (Italy) [b].sav")); "
                      + "printf bk > \(AndroidShell.quote(rdir + "/pokedaisy-backups/4851 - Gioco Prova (Italy) [b].backup-20261108-153403.sav")); "
                      + "printf altro > \(AndroidShell.quote(rdir + "/4851 - Gioco Prova (Italy) [b] Extra.sav")); "
                      + "printf gia > \(AndroidShell.quote(rdir + "/Gioco Pulito.nds"))")
            let rlist = try FileOps.list(dev(rdir))
            let rgames = rlist.filter { $0.fileExtension == "nds" }
            let rplan = try CleanRenamePlanner.plan(c, items: rgames, folderListing: rlist)
            check(rplan.count == 1 && rplan[0].newName == "Gioco Prova.nds", "piano: un solo gioco da pulire (\(rplan.map(\.newName)))")
            check(rplan.first?.companions.count == 2, "collegati: .sav e backup di PokeDaisy, non i file con nome solo simile")
            let rres = CleanRenamePlanner.apply(c, rplan)
            check(rres.done == 1 && rres.companions == 2 && rres.errors.isEmpty, "rinomina applicata (\(rres))")
            let okRom = try c.run("cat \(AndroidShell.quote(rdir + "/Gioco Prova.nds"))") == "rom"
            let okSav = try c.run("cat \(AndroidShell.quote(rdir + "/Gioco Prova.sav"))") == "save"
            let okBk = try c.exists(rdir + "/pokedaisy-backups/Gioco Prova.backup-20261108-153403.sav")
            let okOther = try c.exists(rdir + "/4851 - Gioco Prova (Italy) [b] Extra.sav")
            check(okRom && okSav && okBk && okOther, "ROM, salvataggio e backup rinominati insieme; il resto intatto")
            // Conflitto: un gioco con nome che diventerebbe uguale a uno esistente non sovrascrive
            try c.run("printf x > \(AndroidShell.quote(rdir + "/Gioco Pulito (Europe).nds"))")
            let rlist2 = try FileOps.list(dev(rdir))
            let rplan2 = try CleanRenamePlanner.plan(c, items: rlist2.filter { $0.name.hasPrefix("Gioco Pulito (") }, folderListing: rlist2)
            check(rplan2.first?.newName == "Gioco Pulito (2).nds", "nome già usato: \(rplan2.first?.newName ?? "-")")

            print("14. Strumenti veri (solo quelli installati)")
            center.useForTesting(ConversionConfig.default, ConversionSettings())
            let real = tmp.appendingPathComponent("real")
            try fm.createDirectory(at: real, withIntermediateDirectories: true)
            if let chd = center.toolPath("chdman") {
                // CD: .cue + .bin (300 settori raw da 2352 byte)
                try Data(count: 2352 * 300).write(to: real.appendingPathComponent("Disco (Track 1).bin"))
                try "FILE \"Disco (Track 1).bin\" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n".write(
                    to: real.appendingPathComponent("Disco.cue"), atomically: true, encoding: .utf8)
                let r = ConversionConfig.default.rules.first { $0.id == "cd-chd" }!
                let p = ConversionProgress()
                let t0 = Date()
                let outs = try ConversionExecutor.run(rule: r, tool: chd, input: real.appendingPathComponent("Disco.cue"),
                                                      workdir: real.appendingPathComponent("chd-cd"), keys: nil, progress: p)
                check(outs.map(\.lastPathComponent) == ["Disco.chd"], "chdman createcd + verify: Disco.chd (\(Int(Date().timeIntervalSince(t0) * 1000)) ms)")
                let info = Shell(chd, ["info", "-i", outs[0].path])
                check(info.contains("CHT2") || info.contains("CD-ROM") || info.contains("Metadata"), "CHD da CD con i metadati delle tracce")
                // Il motore di riconoscimento legge il CHD appena creato
                let d = Detector(rules: .default).detect(outs[0])
                check(d.note.contains("CHD da CD"), "il riconoscimento legge il CHD creato (\(d.note))")
                // DVD: ISO PS2 finto
                try Data(Fixtures.iso(fileName: "SYSTEM.CNF", content: "BOOT2 = cdrom0:\\SLES_123.45;1\r\n") + [UInt8](repeating: 0, count: 2048 * 200))
                    .write(to: real.appendingPathComponent("Gioco PS2.iso"))
                let r2 = ConversionConfig.default.rules.first { $0.id == "ps2-chd" }!
                let outs2 = try ConversionExecutor.run(rule: r2, tool: chd, input: real.appendingPathComponent("Gioco PS2.iso"),
                                                       workdir: real.appendingPathComponent("chd-dvd"), keys: nil, progress: ConversionProgress())
                check(outs2.first?.lastPathComponent == "Gioco PS2.chd", "chdman createdvd + verify: Gioco PS2.chd")
                check(Detector(rules: .default).detect(outs2[0]).candidates == ["ps2", "psp"], "CHD da DVD riconosciuto come PS2/PSP")
            } else { print("  – chdman non installato: saltato") }
            if let z = center.toolPath("7zz") {
                let arch = real.appendingPathComponent("Pacchetto.7z")
                try Data(repeating: 1, count: 5000).write(to: real.appendingPathComponent("Gioco.gba"))
                _ = Shell(z, ["a", arch.path, real.appendingPathComponent("Gioco.gba").path])
                // «extract-archives» (zip, 7z, RAR) ha preso il posto di «extract-7z»
                if let r = ConversionConfig.default.rules.first(where: { $0.id == "extract-archives" }) {
                    let outs = try ConversionExecutor.run(rule: r, tool: z, input: arch, workdir: real.appendingPathComponent("x7z"),
                                                          keys: nil, progress: ConversionProgress())
                    check(outs.map(\.lastPathComponent) == ["Gioco.gba"], "7zz: archivio estratto")
                } else { check(false, "regola extract-archives presente") }
            } else { print("  – 7zz non installato: saltato") }
            if let n = center.toolPath("nsz") {
                check(Shell(n, ["--help"]).contains("--keys"), "nsz installato e con l'opzione --keys")
            } else { print("  – nsz non installato: saltato") }

            print("16. Playlist .m3u sul Thor (dischi nascosti in sottocartella)")
            let pl = root + "/m3u"
            try c.makeDirectory(pl)
            let discFiles = ["Gioco (Europe) (Disc 1).cue", "Gioco (Europe) (Disc 1).bin",
                             "Gioco (Europe) (Disc 2).cue", "Gioco (Europe) (Disc 2).bin"]
            let dtmp = tmp.appendingPathComponent("dischi")
            try fm.createDirectory(at: dtmp, withIntermediateDirectories: true)
            for f in discFiles {
                try Data("x".utf8).write(to: dtmp.appendingPathComponent(f))
                try c.push(dtmp.appendingPathComponent(f), to: pl + "/" + f, existing: .replace)
            }
            let plans = MultiDisc.plan(files: discFiles)
            check(plans.count == 1 && plans[0].name == "Gioco (Europe).m3u", "playlist pianificata")
            try PlaylistWriter.write(plans[0], in: dev(pl), hideDiscs: true, allFiles: discFiles)
            let text = try c.run("cat " + AndroidShell.quote(pl + "/Gioco (Europe).m3u"))
            check(text == "Gioco (Europe)/Gioco (Europe) (Disc 1).cue\nGioco (Europe)/Gioco (Europe) (Disc 2).cue\n", "contenuto della playlist")
            let inSub = try c.list(pl + "/Gioco (Europe)").map(\.name).sorted()
            check(inSub == discFiles.sorted(), "dischi e tracce spostati nella sottocartella")
            try PlaylistWriter.write(plans[0], in: dev(pl), hideDiscs: false, allFiles: discFiles)
            check(try c.run("cat " + AndroidShell.quote(pl + "/Gioco (Europe).m3u")) == text, "una playlist esistente non viene sovrascritta")

            print("17. Verifica di integrità")
            let hashBefore = UserDefaults.standard.object(forKey: Integrity.hashKey)
            UserDefaults.standard.set(true, forKey: Integrity.hashKey)
            defer { UserDefaults.standard.set(hashBefore, forKey: Integrity.hashKey) }   // nil = tolta
            let vsrc = tmp.appendingPathComponent("verifica.bin")
            try Data((0..<2_000_000).map { UInt8($0 % 251) }).write(to: vsrc)
            let vjob = TransferJob(kind: .upload, title: "verifica", sources: [ExplorerModel.localItem(vsrc)!],
                                   destination: dev(root), policy: .replace)
            queue.enqueue(vjob)
            await wait(vjob)
            if case .done = vjob.state { check(true, "upload con impronta SHA-1 verificata") } else { check(false, "upload con impronta SHA-1 verificata: \(vjob.state)") }
            _ = try c.shell("truncate -s 1000 " + AndroidShell.quote(root + "/verifica.bin"))
            let bad = (try? Integrity.verify(from: Place(source: .local, path: vsrc.path), to: dev(root + "/verifica.bin"), size: 2_000_000)) == nil
            check(bad, "un file troncato viene segnalato")
        } catch {
            print("ERRORE: \((error as? LocalizedError)?.errorDescription ?? "\(error)")")
            failures += 1
        }
        print(failures == 0 ? "\nTutto OK" : "\n\(failures) controlli falliti")
        return failures == 0 ? 0 : 1
    }
}

@MainActor enum MainActorItem {
    static func local(_ u: URL) -> FileItem { ExplorerModel.localItem(u)! }
}

/// Esegue un comando e restituisce l'output (per l'autotest).
@discardableResult
func Shell(_ exe: String, _ args: [String]) -> String {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    try? p.run()
    let d = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: d, as: UTF8.self)
}

/// ISO9660 minimale per l'autotest (come nei test unitari).
enum Fixtures {
    static func iso(fileName: String, content: String) -> [UInt8] {
        let ss = 2048
        var b = [UInt8](repeating: 0, count: ss * 24)
        func le32(_ v: Int, at o: Int) { for i in 0..<4 { b[o + i] = UInt8((v >> (8 * i)) & 0xFF) } }
        let pvd = 16 * ss
        b[pvd] = 1
        b.replaceSubrange((pvd + 1)..<(pvd + 6), with: Array("CD001".utf8))
        le32(20, at: pvd + 158)
        le32(ss, at: pvd + 166)
        let name = Array((fileName + ";1").utf8)
        let rec = 20 * ss
        b[rec] = UInt8(33 + name.count + (name.count % 2 == 0 ? 1 : 0))
        le32(21, at: rec + 2)
        le32(content.utf8.count, at: rec + 10)
        b[rec + 32] = UInt8(name.count)
        b.replaceSubrange((rec + 33)..<(rec + 33 + name.count), with: name)
        let c = Array(content.utf8)
        b.replaceSubrange((21 * ss)..<(21 * ss + c.count), with: c)
        return b
    }
}
#endif
