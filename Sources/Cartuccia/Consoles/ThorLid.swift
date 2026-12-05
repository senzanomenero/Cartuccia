import Foundation
import ADBKit

/// Conchiglia del Thor durante «Gioca sul Mac».
///
/// Il Thor ha un sensore Hall (`hall_switch`, SW_LID). Android, con `Settings.Global.lid_behavior = 1` (LID_BEHAVIOR_SLEEP,
/// il valore del Thor), chiudendo la conchiglia manda TUTTO il dispositivo in sospensione: gli schermi virtuali che scrcpy
/// registra si fermano e sul Mac resta un'immagine ferma o nera.
///
/// Opzione FACOLTATIVA (`key`, spenta di base). Durante lo stream, a conchiglia chiusa ENTRAMBI i pannelli fisici sono
/// spenti e lo stream dei due schermi continua; riaprendo si riaccendono.
///
/// Come (verificato sul Thor, Android 13, firmware AYN):
/// - scrcpy («spegni lo schermo», ⌘O mandato da ThorMenu) chiama `SurfaceControl.setDisplayPowerMode(OFF)` su TUTTI i
///   display fisici; il SurfaceFlinger di AYN però rifiuta lo spegnimento del secondo pannello («disable Screen-2 off
///   cause it should be turn on») finché la proprietà `display.power.state` vale 1. Quella proprietà la scrive Android
///   stesso (`PowerGroup`: «1» al risveglio, «0» in sospensione e in doze) ed è scrivibile dalla shell ADB.
/// - conchiglia chiusa: `display.power.state` = 0, poi ⌘O → tutti e due i pannelli spenti (powerMode=Off);
///   aperta: ⇧⌘O → accesi, poi `display.power.state` = 1 (il valore di Android per un Thor sveglio).
/// - la proprietà si rimette SEMPRE come la vuole Android (1 sveglio, 0 addormentato): fine sessione, uscita, ⌘Q,
///   scrcpy chiuso di colpo, Thor scollegato (al collegamento successivo, `restorePending`).
///
/// Ciclo di vita legato allo stream:
/// - `prepare` legge e salva `lid_behavior` e `stay_on_while_plugged_in` PRIMA che parta scrcpy (che con `--stay-awake`
///   cambia il secondo), poi `lid_behavior` = 0;
/// - la conchiglia si segue a EVENTI (`getevent` del sensore, `ShellStream`), niente letture ripetute;
/// - controllo locale (senza ADB) ogni 5 s: senza scrcpy aperto la sessione si chiude da sola;
/// - a conchiglia chiusa, una lettura al minuto: temperature (salvavita: batteria ≥ 46 °C o CPU ≥ 88 °C per due
///   letture di fila → stream chiuso, Thor a dormire, avviso) e, se il Thor si è addormentato con lo stream pronto,
///   risveglio e pannelli rispenti. Mai `KEYCODE_WAKEUP` senza uno stream vivo.
///
/// Guardiano sul Thor (`guardScript`): prima di cambiare qualsiasi impostazione parte una shell che aspetta una riga
/// sullo stdin (bloccata, nessun consumo). Uscita ordinata = Cartuccia manda «end» e il guardiano esce senza toccare
/// nulla; Cartuccia chiusa di colpo o cavo staccato = adbd chiude lo stdin (e manda SIGHUP) e il guardiano rimette da sé
/// i valori originali e, a conchiglia chiusa, addormenta il Thor. Mai due guardiani: il nuovo ferma il vecchio (file del
/// pid + controllo del segno nel comando) con SIGKILL, quindi senza ripristinare (i valori originali li ha il nuovo). Non
/// USR1: la shell del Thor (mksh) tiene in coda le trap finché `read` è bloccata.
@MainActor enum ThorLid {
    static let key = "mirrorLidStream"        // predefinito NO
    static let pendingKey = "mirrorLidRestore" // [seriale: «lid» o «lid|stay» originali («null» = non impostato)]

    static var enabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? false }

    private static var session: (serial: String, generation: Int, started: Date)?
    private static var generation = 0
    private static var lidStream: ShellStream?
    private static var guardStream: ShellStream?
    /// Stato della conchiglia (true = chiusa), dagli eventi del sensore.
    private(set) static var closed: Bool?
    /// Comando già applicato (pannelli spenti?) e processo di scrcpy che l'ha ricevuto.
    private static var applied: (off: Bool, pid: pid_t)?
    /// Sessione attiva su quel Thor (solo allora scrcpy riceve `--stay-awake`).
    static func active(_ serial: String) -> Bool { session?.serial == serial }

    // MARK: regole (testate)

    /// Stato del sensore dall'uscita di `dumpsys window`. nil = nessun sensore (o lettura fallita).
    nonisolated static func parseLid(_ out: String) -> Bool? {
        guard let m = out.firstMatch(of: /mLidState=(LID_[A-Z]+)/) else { return nil }
        switch m.1 {
        case "LID_CLOSED": return true
        case "LID_OPEN": return false
        default: return nil
        }
    }

    /// Riga di `getevent -ql` del sensore: «EV_SW  SW_LID  00000001» (1 = chiusa). nil = altra riga.
    nonisolated static func parseLidEvent(_ line: String) -> Bool? {
        guard let m = line.firstMatch(of: /SW_LID\s+([0-9a-fA-F]+)/), let v = Int(m.1, radix: 16) else { return nil }
        return v != 0
    }

    /// Comando che rimette `lid_behavior` com'era. Solo valori numerici o «null» (non impostato): mai testo arbitrario.
    nonisolated static func restoreCommand(original: String) -> String? {
        restore(setting: "lid_behavior", original)
    }

    nonisolated private static func restore(setting: String, _ original: String) -> String? {
        let v = original.trimmingCharacters(in: .whitespacesAndNewlines)
        if v == "null" || v.isEmpty { return "settings delete global \(setting)" }
        guard v.count <= 3, v.allSatisfy(\.isNumber) else { return nil }
        return "settings put global \(setting) \(v)"
    }

    /// `display.power.state` come la scrive Android: 1 con il Thor sveglio, 0 addormentato (o in doze).
    nonisolated static let powerStateRepair =
        "if dumpsys power | grep -q 'mWakefulness=Awake'; then setprop display.power.state 1; else setprop display.power.state 0; fi"

    /// Comandi per i valori salvati («lid» delle versioni precedenti, o «lid|stay», che rimette anche
    /// `display.power.state`). nil = valore non valido.
    nonisolated static func restoreCommands(saved: String) -> String? {
        let parts = saved.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard let lid = parts.first.flatMap(restoreCommand(original:)) else { return nil }
        guard parts.count > 1 else { return lid }
        guard parts.count == 2, let stay = restore(setting: "stay_on_while_plugged_in", parts[1]) else { return nil }
        return lid + "; " + stay + "; " + powerStateRepair
    }

    /// Comando per i pannelli fisici: prima di spegnerli si permette il secondo (proprietà a 0); dopo averli riaccesi la
    /// proprietà torna 1 (Thor sveglio).
    nonisolated static func panelsCommand(off: Bool) -> String {
        off ? "setprop display.power.state 0" : powerStateRepair
    }

    /// true = il Thor è sveglio. nil = lettura fallita.
    nonisolated static func parseAwake(_ out: String) -> Bool? {
        guard let m = out.firstMatch(of: /mWakefulness=([A-Za-z]+)/) else { return nil }
        return m.1 == "Awake"
    }

    /// Temperature in °C: batteria (`dumpsys battery`, decimi) e CPU (zona `cpu-0-1`, millesimi).
    nonisolated static func parseTemps(_ out: String) -> (battery: Double?, cpu: Double?) {
        let b = out.firstMatch(of: /temperature: (\d+)/).flatMap { Double($0.1) }.map { $0 / 10 }
        let c = out.firstMatch(of: /cputemp=(\d+)/).flatMap { Double($0.1) }.map { $0 >= 1000 ? $0 / 1000 : $0 }
        return (b, c)
    }

    /// Salvavita: soglie oltre il normale di un gioco pesante (la CPU del Thor ci arriva solo in difficoltà).
    nonisolated static let maxBattery = 46.0, maxCPU = 88.0
    /// Senza scrcpy aperto per più di così dall'inizio: la sessione si chiude da sola.
    nonisolated static let startGrace: TimeInterval = 20

    nonisolated static func isHot(closed: Bool?, battery: Double?, cpu: Double?) -> Bool {
        closed == true && ((battery ?? 0) >= maxBattery || (cpu ?? 0) >= maxCPU)
    }

    enum Verdict: Equatable { case keep, noStream, tooHot }

    /// Decisione del controllo: niente stream = fine; troppo caldo per due letture di fila = stop.
    nonisolated static func verdict(streamRunning: Bool, elapsed: TimeInterval, hotReadings: Int) -> Verdict {
        if !streamRunning && elapsed > startGrace { return .noStream }
        if hotReadings >= 2 { return .tooHot }
        return .keep
    }

    nonisolated static let readLid = "dumpsys window | grep -oE 'mLidState=LID_(OPEN|CLOSED)' | head -1; "
        + "dumpsys power | grep -m1 -oE 'mWakefulness=[A-Za-z]+'; true"
    nonisolated static let readTemps = "dumpsys battery | grep -m1 -E '^ *temperature'; "
        + "for z in /sys/class/thermal/thermal_zone*; do [ \"$(cat $z/type)\" = cpu-0-1 ] && echo cputemp=$(cat $z/temp); done; "
        + "dumpsys power | grep -m1 -oE 'mWakefulness=[A-Za-z]+'; true"
    /// Eventi del sensore della conchiglia (cercato per tipo SW_LID, non per numero).
    nonisolated static let lidEvents = "for d in /dev/input/event*; do if getevent -pl $d 2>/dev/null | grep -q SW_LID; then "
        + "exec getevent -ql $d; fi; done"

    nonisolated static let guardTag = "cartuccia-lid-guard"
    nonisolated static let guardPidFile = "/data/local/tmp/cartuccia-lid-guard.pid"
    /// Attesa prima del ripristino dopo una caduta: scrcpy, chiuso dalla stessa caduta, intanto riaccende i pannelli.
    nonisolated static let guardSettle = 2

    /// Script del guardiano per i valori salvati (`restoreCommands`: solo numeri o «null»). nil = valori non validi.
    /// Scrive «ready» appena pronto, poi niente più uscita (dopo una caduta stdout non c'è più).
    nonisolated static func guardScript(saved: String) -> String? {
        guard let restore = restoreCommands(saved: saved) else { return nil }
        let f = guardPidFile
        return ": \(guardTag); "
            + "if [ -f \(f) ]; then p=$(cat \(f)); if grep -q \(guardTag) /proc/$p/cmdline 2>/dev/null; then kill -9 $p; fi; fi; "
            + "echo $$ > \(f); "
            + "trap ':' HUP TERM; "
            + "echo ready; exec >/dev/null 2>&1; "
            + "line=; read -r line; "
            + "if [ \"$line\" = end ]; then [ \"$(cat \(f))\" = $$ ] && rm -f \(f); exit 0; fi; "
            + "sleep \(guardSettle); "
            + restore + "; "
            + "if dumpsys window | grep -q 'mLidState=LID_CLOSED'; then setprop display.power.state 0; input keyevent KEYCODE_SLEEP; "
            + "else \(powerStateRepair); fi; "
            + "[ \"$(cat \(f))\" = $$ ] && rm -f \(f); exit 0"
    }

    // MARK: sessione

    /// Da chiamare PRIMA di avviare scrcpy (aspetta la lettura dei valori originali). Non rifà nulla se la sessione è già
    /// attiva su quel Thor (cambio di disposizione).
    nonisolated static func prepare(serial: String) async {
        let gen: Int? = await MainActor.run {
            guard enabled, session?.serial != serial else { return nil }
            generation += 1
            session = (serial, generation, Date())
            closed = nil
            applied = nil
            return generation
        }
        guard let gen else { return }
        let c = ADBClient(serial: serial)
        let out = (try? c.shell("settings get global lid_behavior; settings get global stay_on_while_plugged_in; " + readLid,
                                timeout: 10).stdout) ?? ""
        let lines = out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let lid = lines.first ?? "", stay = lines.count > 1 ? lines[1] : ""
        let saved = lid + "|" + stay
        // senza sensore (o valori illeggibili) non si tocca niente
        guard let initial = parseLid(out), restoreCommands(saved: saved) != nil else {
            await MainActor.run { if session?.generation == gen { session = nil } }
            return
        }
        let original: String = await MainActor.run {
            var pending = UserDefaults.standard.dictionary(forKey: pendingKey) as? [String: String] ?? [:]
            // un valore rimasto da una sessione interrotta è quello vero: mai sovrascriverlo con il nostro 0
            if pending[serial] == nil { pending[serial] = saved }
            UserDefaults.standard.set(pending, forKey: pendingKey)
            closed = initial
            return pending[serial] ?? saved
        }
        // guardiano PRIMA di cambiare le impostazioni: da qui in poi una caduta le rimette a posto sul Thor
        if let script = guardScript(saved: original) {
            let ready = DispatchSemaphore(value: 0)
            let g = ShellStream()
            await MainActor.run { if session?.generation == gen { guardStream = g } }
            Thread.detachNewThread {
                g.run(serial: serial, command: script, keepStdinOpen: true) { if $0 == "ready" { ready.signal() } }
                ready.signal()
            }
            await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
                DispatchQueue.global().async { _ = ready.wait(timeout: .now() + 5); k.resume() }
            }
        }
        _ = try? c.shell("settings put global lid_behavior 0; true", timeout: 10)
        await MainActor.run { if session?.generation == gen { startLidEvents(serial: serial, generation: gen) } }
        Task.detached { await monitor(serial: serial, generation: gen) }
    }

    /// Eventi del sensore in un thread a parte finché dura la sessione.
    private static func startLidEvents(serial: String, generation gen: Int) {
        let stream = ShellStream()
        lidStream = stream
        Thread.detachNewThread {
            stream.run(serial: serial, command: lidEvents) { line in
                guard let v = parseLidEvent(line) else { return }
                Task { @MainActor in
                    guard session?.generation == gen, closed != v else { return }
                    closed = v
                    apply(serial: serial)
                }
            }
        }
    }

    /// Scrcpy pronto (processo nuovo: all'avvio riaccende gli schermi) → stato della conchiglia riapplicato.
    static func streamReady() {
        guard let s = session else { return }
        apply(serial: s.serial)
    }

    /// Pannelli spenti a conchiglia chiusa, accesi a conchiglia aperta (solo con lo stream pronto).
    private static func apply(serial: String) {
        guard let closed, let pid = ScreenMirror.readyPrimaryPID else { return }
        if applied?.pid != pid { applied = (false, pid) }   // scrcpy nuovo = pannelli accesi
        guard applied?.off != closed else { return }
        applied = (closed, pid)
        let off = closed
        Task.detached {
            let c = ADBClient(serial: serial)
            if off { _ = try? c.shell(panelsCommand(off: true) + "; true", timeout: 5) }
            await MainActor.run { ScreenMirror.setThorDisplays(on: !off) }
            if !off {
                // dopo che scrcpy li ha riaccesi: la proprietà torna come la vuole Android
                try? await Task.sleep(for: .milliseconds(600))
                _ = try? c.shell(panelsCommand(off: false) + "; true", timeout: 5)
            }
        }
    }

    /// Controllo leggero: ogni 5 s (locale) che scrcpy sia vivo; a conchiglia chiusa, una lettura al minuto sul Thor.
    nonisolated private static func monitor(serial: String, generation gen: Int) async {
        let c = ADBClient(serial: serial)
        var tick = 0, hot = 0
        while let (started, running, isClosed) = await MainActor.run(body: { () -> (Date, Bool, Bool?)? in
            guard let s = session, s.generation == gen else { return nil }
            return (s.started, ScreenMirror.isRunning, closed)
        }) {
            if isClosed == true, tick % 12 == 11 {
                let out = (try? c.shell(readTemps, timeout: 5).stdout) ?? ""
                let t = parseTemps(out)
                hot = isHot(closed: isClosed, battery: t.battery, cpu: t.cpu) ? hot + 1 : 0
                // addormentato con la conchiglia chiusa (es. a batteria, tempo di inattività) e stream pronto: si sveglia
                if parseAwake(out) == false, await MainActor.run(body: { ScreenMirror.readyPrimaryPID != nil }) {
                    _ = try? c.shell("input keyevent KEYCODE_WAKEUP; true", timeout: 5)
                    try? await Task.sleep(for: .milliseconds(800))
                    await MainActor.run { applied = nil; apply(serial: serial) }
                }
            } else if isClosed != true { hot = 0 }
            tick += 1
            switch verdict(streamRunning: running, elapsed: Date().timeIntervalSince(started), hotReadings: hot) {
            case .noStream:
                await MainActor.run { if session?.generation == gen { end() } }
                return
            case .tooHot:
                await MainActor.run {
                    guard session?.generation == gen else { return }
                    ScreenMirror.stopAll()   // chiude lo stream e chiama `end` (valori rimessi, Thor a dormire)
                    end()
                    ScreenMirror.showAlert(L("Il Thor si stava scaldando a conchiglia chiusa."),
                        L("Lo schermo sul Mac è stato chiuso e il Thor è tornato a dormire. Lascialo raffreddare o gioca a conchiglia aperta."))
                }
                return
            case .keep: break
            }
            try? await Task.sleep(for: .seconds(5))
        }
    }

    /// Fine della sessione: valori originali rimessi; conchiglia chiusa = il Thor si addormenta come avrebbe fatto.
    static func end(wait: Bool = false) {
        guard let s = session else { return }
        session = nil
        closed = nil
        applied = nil
        lidStream?.cancel()
        lidStream = nil
        // uscita ordinata: il guardiano esce senza toccare nulla, il ripristino lo fa Cartuccia
        if let g = guardStream {
            guardStream = nil
            if wait { g.finish("end\n") } else { Thread.detachNewThread { g.finish("end\n") } }
        }
        restore(serial: s.serial, sleepIfClosed: true, wait: wait)
    }

    /// Al collegamento (anche all'avvio di Cartuccia): valori rimasti da una sessione chiusa male.
    static func restorePending(serial: String) {
        guard session?.serial != serial else { return }
        restore(serial: serial, sleepIfClosed: false, wait: false)
    }

    private static func restore(serial: String, sleepIfClosed: Bool, wait: Bool) {
        let pending = UserDefaults.standard.dictionary(forKey: pendingKey) as? [String: String] ?? [:]
        guard let original = pending[serial] else { return }
        guard let cmd = restoreCommands(saved: original) else {
            // valore illeggibile: si scarta (mai mandarlo al Thor)
            var p = pending; p[serial] = nil; UserDefaults.standard.set(p, forKey: pendingKey); return
        }
        // a conchiglia chiusa il Thor si addormenta (Android rimette da sé `display.power.state` a 0)
        let sleep = sleepIfClosed ? "; if dumpsys window | grep -q 'mLidState=LID_CLOSED'; then input keyevent KEYCODE_SLEEP; fi" : ""
        let work: @Sendable () -> Bool = {
            (try? ADBClient(serial: serial).shell(cmd + sleep + "; echo ok", timeout: 10).stdout.contains("ok")) == true
        }
        let done: @MainActor (Bool) -> Void = { ok in
            guard ok else { return }   // Thor non raggiungibile: si riprova al prossimo collegamento
            var p = UserDefaults.standard.dictionary(forKey: pendingKey) as? [String: String] ?? [:]
            p[serial] = nil
            UserDefaults.standard.set(p, forKey: pendingKey)
        }
        if wait { done(work()) } else { Task.detached { let ok = work(); await MainActor.run { done(ok) } } }
    }
}
