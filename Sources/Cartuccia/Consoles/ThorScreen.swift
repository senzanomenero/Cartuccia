import Foundation
import AppKit
import Vision
import ADBKit

/// Comandi sullo schermo del Thor quando lo strumento di Android per leggere l'interfaccia non funziona
/// (sul Thor, con due schermi, `uiautomator dump` restituisce «null root node»): si fa uno screenshot dello schermo
/// principale, lo si legge con il riconoscimento del testo di macOS e si tocca la voce trovata.
enum ThorScreen {
    struct TextItem { let text: String; let point: CGPoint }

    /// ID di SurfaceFlinger dello schermo principale (quello in alto, dove si aprono le Impostazioni).
    static func mainDisplay(_ c: ADBClient) throws -> String? {
        let out = try c.run("dumpsys SurfaceFlinger --display-id")
        return out.split(separator: "\n").first { $0.contains("HWC display 0") }
            .flatMap { $0.split(separator: " ").dropFirst().first.map(String.init) }
    }

    static func read(_ c: ADBClient, display: String?) throws -> [TextItem] {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-screen-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let remote = "/sdcard/cartuccia-screen.png"
        try c.run("screencap \(display.map { "-d \($0) " } ?? "")-p \(remote)")
        defer { _ = try? c.run("rm -f \(remote)") }
        try c.pull(remote, to: tmp)
        guard let img = NSImage(contentsOf: tmp), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        let req = VNRecognizeTextRequest()
        req.recognitionLanguages = ["it-IT", "en-US"]
        req.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: cg).perform([req])
        return (req.results ?? []).compactMap { o in
            guard let t = o.topCandidates(1).first?.string else { return nil }
            let b = o.boundingBox
            return TextItem(text: t, point: CGPoint(x: b.midX * CGFloat(cg.width), y: (1 - b.midY) * CGFloat(cg.height)))
        }
    }

    static func tap(_ c: ADBClient, _ p: CGPoint) throws {
        try c.run("input tap \(Int(p.x)) \(Int(p.y))")
    }

    /// Cerca una voce (con eventuale scorrimento) e la tocca. `avoid`: testi da non toccare mai.
    static func find(_ c: ADBClient, display: String?, anyOf words: [String], avoid: [String] = [],
                     scrolls: Int = 3) throws -> TextItem? {
        for attempt in 0...scrolls {
            let items = try read(c, display: display)
            if let hit = items.first(where: { i in
                let t = i.text.lowercased()
                return words.contains { t.contains($0) } && !avoid.contains { t.contains($0) }
            }) { return hit }
            if attempt < scrolls { try c.run("input swipe 960 900 960 350 300"); Thread.sleep(forTimeInterval: 0.8) }
        }
        return nil
    }
}

extension CocoonSync {
    enum ApplyError: LocalizedError {
        case unexpected(String)
        var errorDescription: String? {
            switch self {
            case .unexpected(let s):
                return s + L(" Mi sono fermato senza toccare nulla di rischioso. Puoi farlo a mano: Impostazioni → App → Cocoon → Spazio di archiviazione e cache → Svuota cache.")
            }
        }
    }

    nonisolated static func norm(_ s: String) -> String {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil)
            .replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Valore (es. «326 MB») che sta subito sotto un'etichetta («Dati utente», «Cache»).
    nonisolated static func value(below label: [String], in items: [ThorScreen.TextItem]) -> String? {
        guard let l = items.first(where: { i in label.contains { norm(i.text) == $0 } }) else { return nil }
        return items.filter { $0.point.y > l.point.y && $0.point.y < l.point.y + 90 && abs($0.point.x - l.point.x) < 200 }
            .min { $0.point.y < $1.point.y }?.text
    }

    /// Svuota la cache di Cocoon e lo riavvia, con controlli rigidi a ogni passo:
    /// - parte sempre da Impostazioni appena aperte (chiusura forzata di Impostazioni prima);
    /// - tocca solo voci il cui testo è ESATTAMENTE quello atteso, e solo se la pagina è quella di Cocoon;
    /// - prima e dopo legge «Dati utente»: se cambia, o se compare una finestra di conferma, si ferma subito (Indietro).
    /// «Cancella dati archiviati» non viene mai toccato (e in Android chiederebbe comunque una seconda conferma).
    nonisolated static func clearCacheAndRestart(_ c: ADBClient, progress: @escaping @Sendable (String) -> Void) throws {
        let pkg = "rip.moth.cocoonshell"
        let display = try ThorScreen.mainDisplay(c)
        func home() { _ = try? c.run("input keyevent HOME"); _ = try? c.run("am force-stop com.android.settings") }

        progress(L("Apro le impostazioni di Cocoon sul Thor…"))
        _ = try? c.run("am force-stop com.android.settings")
        try c.run("am start -W -a android.settings.APPLICATION_DETAILS_SETTINGS -d package:\(pkg)")
        Thread.sleep(forTimeInterval: 1.5)

        // 1. Pagina «Informazioni app» di Cocoon, poi la voce dello spazio (con scorrimento se serve).
        var storage: ThorScreen.TextItem?
        for attempt in 0..<4 {
            let items = try ThorScreen.read(c, display: display)
            let texts = items.map { norm($0.text) }
            guard texts.contains("cocoon") || attempt > 0 else { home(); throw ApplyError.unexpected(L("Non si è aperta la pagina di Cocoon.")) }
            storage = items.first { ["spazio di archiviazione e cache", "storage & cache", "storage and cache", "spazio di archiviazione"].contains(norm($0.text)) }
            if storage != nil { break }
            try c.run("input swipe 960 900 960 350 300")
            Thread.sleep(forTimeInterval: 0.8)
        }
        guard let storage else { home(); throw ApplyError.unexpected(L("Non trovo «Spazio di archiviazione e cache».")) }
        try ThorScreen.tap(c, storage.point)
        Thread.sleep(forTimeInterval: 1.5)

        // 2. Pagina dello spazio: devono esserci ENTRAMBI i pulsanti e il nome Cocoon; si leggono i numeri.
        progress(L("Controllo la pagina…"))
        var items = try ThorScreen.read(c, display: display)
        let clear = items.first { ["svuota cache", "clear cache"].contains(norm($0.text)) }
        let hasData = items.contains { ["cancella dati archiviati", "clear storage", "clear data", "cancella spazio di archiviazione"].contains(norm($0.text)) }
        guard items.contains(where: { norm($0.text) == "cocoon" }), clear != nil, hasData else {
            home(); throw ApplyError.unexpected(L("La pagina dello spazio non è quella attesa."))
        }
        // I numeri stanno più in basso: scorro e rileggo (i pulsanti restano in alto).
        try c.run("input swipe 960 900 960 400 300")
        Thread.sleep(forTimeInterval: 0.8)
        items = try ThorScreen.read(c, display: display)
        let dataBefore = value(below: ["dati utente", "user data"], in: items)
        // Si tocca solo dove il pulsante si vede ADESSO: la posizione di prima dello scorrimento non vale più.
        guard let dataBefore, let target = items.first(where: { ["svuota cache", "clear cache"].contains(norm($0.text)) }) else {
            home(); throw ApplyError.unexpected(L("Non riesco a leggere lo spazio occupato da Cocoon."))
        }

        // 3. Tocco SOLO «Svuota cache» e verifico.
        progress(L("Svuoto la cache di Cocoon…"))
        try ThorScreen.tap(c, target.point)
        Thread.sleep(forTimeInterval: 1.5)
        items = try ThorScreen.read(c, display: display)
        let dialog = items.contains { t in ["eliminare", "delete", "elimina", "annulla", "cancel", "ok"].contains(norm(t.text)) || norm(t.text).hasPrefix("eliminare i dati") }
        if dialog {
            _ = try? c.run("input keyevent BACK")
            home()
            throw ApplyError.unexpected(L("È comparsa una finestra di conferma inattesa: l'ho chiusa con Indietro."))
        }
        let dataAfter = value(below: ["dati utente", "user data"], in: items)
        let cacheAfter = value(below: ["cache"], in: items).map(norm) ?? ""
        guard dataAfter == dataBefore else {
            home(); throw ApplyError.unexpected(L("I dati di Cocoon risultano \(dataAfter ?? "?") invece di \(dataBefore): controlla Cocoon."))
        }
        guard cacheAfter.hasPrefix("0") else {
            home(); throw ApplyError.unexpected(L("La cache non risulta svuotata (\(cacheAfter.isEmpty ? "?" : cacheAfter))."))
        }

        // 4. Riavvio di Cocoon.
        progress(L("Cache svuotata, dati di Cocoon invariati (\(dataBefore)). Riavvio Cocoon…"))
        home()
        Thread.sleep(forTimeInterval: 1)
        try c.run("am force-stop \(pkg)")
        Thread.sleep(forTimeInterval: 1)
        _ = try? c.run("am start -a android.intent.action.MAIN -c android.intent.category.HOME")
    }

    /// Dopo «Applica ora»: Cocoon ha già riletto tutto, l'elenco in attesa si azzera.
    func markApplied() {
        pending = []
        snoozedCount = 0
        bootID = nil
        save()
    }
}
