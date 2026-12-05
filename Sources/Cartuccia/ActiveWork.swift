import AppKit
import CartucciaCore

/// Cosa sta facendo Cartuccia adesso: per chiedere conferma prima di uscire e per non toccare i temporanei di un lavoro vivo.
@MainActor
enum ActiveWork {
    static weak var queue: TransferQueue?
    static weak var sorting: SortingModel?

    enum Kind: Hashable { case transfer, conversion, cleanup, install }

    static var now: Set<Kind> {
        var k = Set<Kind>()
        if (queue?.activeCount ?? 0) > 0 { k.insert(.transfer) }
        if SavesModel.shared.phase == .running || [.restoring, .migrating].contains(SaveBackupModel.shared.phase) { k.insert(.transfer) }
        if (sorting?.convertingCount ?? 0) > 0 || ChdModel.shared.phase == .running { k.insert(.conversion) }
        if CleanupModel.shared.phase == .running || AppsModel.shared.phase == .running { k.insert(.cleanup) }
        if EmulatorUpdater.shared.busy || ToolInstaller.shared.phase == .running { k.insert(.install) }
        return k
    }

    /// Può esserci un file temporaneo in uso (nel dubbio sì).
    static var writing: Bool { !now.subtracting([.cleanup]).isEmpty }

    /// Testo dell'avviso; nil = si può uscire senza chiedere.
    static func question(_ k: Set<Kind>) -> (title: String, text: String)? {
        guard !k.isEmpty else { return nil }
        var what: [String] = []
        if k.contains(.transfer) { what.append(L("un trasferimento")) }
        if k.contains(.conversion) { what.append(L("una conversione")) }
        if k.contains(.cleanup) { what.append(L("una pulizia")) }
        if k.contains(.install) { what.append(L("un'installazione")) }
        return (L("Uscire da Cartuccia?"),
                L("È in corso: \(what.joined(separator: ", ")). Uscendo si interrompe. I file già arrivati restano; quello a metà non prende il posto di nessun altro."))
    }

    /// true = si esce. Senza lavori in corso non chiede nulla.
    static func confirmQuit() -> Bool {
        guard let q = question(now) else { return true }
        let a = NSAlert()
        a.messageText = q.title
        a.informativeText = q.text
        a.addButton(withTitle: L("Continua a lavorare"))
        a.addButton(withTitle: L("Esci comunque")).hasDestructiveAction = true
        return a.runModal() == .alertSecondButtonReturn
    }

    /// Ferma con ordine ciò che si può fermare (così i temporanei si tolgono), al massimo per qualche secondo.
    static func stop() async {
        queue?.cancelAll()
        sorting?.cancelConversions()
        ChdModel.shared.cancelRun()
        for _ in 0..<30 where !now.subtracting([.install, .cleanup]).isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
    }
}
