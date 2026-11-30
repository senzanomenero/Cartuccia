import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Quartz
import ADBKit
import CartucciaCore

extension UTType {
    /// Elementi trascinati dentro Cartuccia (solo nello stesso processo).
    static let cartucciaItem = UTType(exportedAs: "com.senzanomenero.cartuccia.item")
}

/// Cosa arriva su una destinazione di rilascio: un elemento dell'esplora file o un file del Finder.
struct DropItem: Codable, Transferable {
    var internalID: String?
    var url: URL?

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .cartucciaItem)
        ProxyRepresentation(importing: { (url: URL) in DropItem(internalID: nil, url: url) })
    }
}

extension ExplorerModel {
    /// Cartella temporanea per i file del Thor trascinati sul Finder o aperti in anteprima.
    nonisolated static var dragTempRoot: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("CartucciaDrag", isDirectory: true)
    }

    nonisolated static func cleanDragTemp() {
        try? FileManager.default.removeItem(at: dragTempRoot)
    }

    // MARK: sorgente del trascinamento

    /// Provider per trascinare un elemento: verso Cartuccia (spostamento/copia) o verso il Finder
    /// (file del Mac: il file stesso; file del Thor: "promessa" che lo scarica al rilascio).
    func dragProvider(for item: FileItem) -> NSItemProvider {
        // Come nel Finder: trascinando un elemento selezionato si trascina tutta la selezione.
        let group = selection.contains(item.id) && selection.count > 1
            ? displayedItems.filter { selection.contains($0.id) } : [item]
        for g in group { dragRegistry[g.id] = g }
        let ids = group.map(\.id).joined(separator: "\n")
        beginInternalDrag(ids)
        let provider = NSItemProvider()
        // PRIMA il file vero (il Finder prende la prima rappresentazione che sa salvare: con l'elemento interno in testa
        // scriveva un file di 94 byte col riferimento al posto della ROM), POI
        // l'elemento interno: dentro Cartuccia `DropItem` lo chiede per nome, quindi nessun file da GB viene scaricato.
        if let url = item.localURL {
            let type = item.isDirectory ? UTType.folder : (UTType(filenameExtension: item.fileExtension) ?? .data)
            provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [.openInPlace],
                                                visibility: .all) { completion in
                completion(url, true, nil)
                return nil
            }
        } else {
            let type = item.isDirectory ? UTType.folder : (UTType(filenameExtension: item.fileExtension) ?? .data)
            provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [],
                                                visibility: .all) { [weak self] completion in
                let progress = Progress(totalUnitCount: 1)
                Task { @MainActor in
                    guard let self else { completion(nil, false, ADBError.cancelled); return }
                    // rilasciato dentro Cartuccia: il file si sposta o si copia sul Thor, qui non serve scaricarlo
                    try? await Task.sleep(for: .milliseconds(350))
                    if self.claimedDrag == ids { completion(nil, false, ADBError.cancelled); return }
                    do {
                        let url = try await self.downloadToTemp(item)
                        progress.completedUnitCount = 1
                        completion(url, false, nil)
                    } catch {
                        completion(nil, false, error)
                    }
                }
                return progress
            }
        }
        if let data = try? JSONEncoder().encode(DropItem(internalID: ids, url: nil)) {
            provider.registerDataRepresentation(forTypeIdentifier: UTType.cartucciaItem.identifier,
                                                visibility: .ownProcess) { completion in
                completion(data, nil)
                return nil
            }
        }
        // Il Finder aggiunge da sé l'estensione del tipo: con il nome intero nasceva «Gioco.gba.gba» (OpenEmu cercava poi
        // «Gioco.gba.sav» e ignorava il salvataggio). Se il tipo è riconosciuto si passa il nome senza estensione.
        let ext = item.fileExtension
        if !item.isDirectory, !ext.isEmpty, UTType(filenameExtension: ext)?.preferredFilenameExtension?.lowercased() == ext.lowercased() {
            provider.suggestedName = (item.name as NSString).deletingPathExtension
        } else {
            provider.suggestedName = item.name
        }
        return provider
    }

    /// Scarica un file del Thor in una cartella temporanea (trascinamento verso il Finder, anteprima rapida).
    func downloadToTemp(_ item: FileItem, purpose: String = L("Trascinamento")) async throws -> URL {
        let dir = Self.dragTempRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let job = TransferJob(kind: .download, title: purpose + ": " + L("«\(item.name)»"), sources: [item],
                              destination: Place(source: .local, path: dir.path), policy: .replace)
        queue.enqueue(job)
        while job.isActive { try await Task.sleep(for: .milliseconds(150)) }
        if case .failed(let msg) = job.state { throw ADBError.failed(msg) }
        guard job.state == .done else { throw ADBError.cancelled }
        return dir.appendingPathComponent(item.name)
    }

    // MARK: destinazione del rilascio

    /// Gestisce un rilascio nella cartella `dest`. Nello stesso posto (Thor→Thor, Mac→Mac) sposta,
    /// con ⌥ copia; tra Mac e Thor copia sempre. I file del Finder vengono sempre copiati.
    @discardableResult
    func handleDrop(_ drops: [DropItem], into dest: Place, copy: Bool? = nil) -> Bool {
        guard !deviceUnavailable || !dest.source.isDevice else { return false }
        let optionHeld = copy ?? NSEvent.modifierFlags.contains(.option)
        var internalItems: [FileItem] = []
        var finderItems: [FileItem] = []
        for d in drops {
            if let ids = d.internalID {
                // Uno o più elementi (selezione multipla: identificativi separati da a capo).
                for id in ids.split(separator: "\n").map(String.init) {
                    if let item = dragRegistry[id], !internalItems.contains(where: { $0.id == id }) { internalItems.append(item) }
                }
            } else if let u = d.url, u.isFileURL, let item = Self.localItem(u) {
                finderItems.append(item)
            }
        }
        // Un elemento rilasciato su sé stesso o nella cartella in cui si trova già: niente da fare.
        internalItems.removeAll { $0.place == dest || $0.parentPlace == dest }
        finderItems.removeAll { $0.place == dest || $0.parentPlace == dest }
        if internalItems.isEmpty && finderItems.isEmpty { return false }

        if !finderItems.isEmpty { transfer(finderItems, to: dest, cut: false) }
        if !internalItems.isEmpty {
            // Raggruppa per sorgente: gli elementi di uno stesso trascinamento arrivano da un solo posto.
            let sameSource = internalItems.allSatisfy { $0.source == dest.source }
            transfer(internalItems, to: dest, cut: sameSource && !optionHeld)
        }
        return true
    }

    // MARK: anteprima rapida

    /// Barra spaziatrice / ⌘Y: apre o chiude l'anteprima del file selezionato.
    func toggleQuickLook() {
        // Il pannello può essere stato chiuso dal suo pulsante: in quel caso si riapre.
        let visible = QLPreviewPanel.sharedPreviewPanelExists() && (QLPreviewPanel.shared()?.isVisible ?? false)
        if quickLookURL != nil {
            quickLookURL = nil
            if visible { return }
        }
        guard let item = selectedItems.first, selectedItems.count == 1 else { return }
        if let u = item.localURL { quickLookURL = u; return }
        if item.isDirectory { infoItem = item; return }
        if item.size > 300_000_000 {
            errorMessage = L("«\(item.name)» è troppo grande per l'anteprima (\(fmtSize(item.size))). Copialo sul Mac per aprirlo.")
            return
        }
        Task {
            do { quickLookURL = try await downloadToTemp(item, purpose: L("Anteprima")) }
            catch { errorMessage = L("Anteprima non disponibile: \(describe(error))") }
        }
    }
}

/// Evidenziazione di una cartella mentre ci si trascina sopra.
struct DropHighlight: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content.overlay {
            if active {
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.cartuccia, lineWidth: 2)
                    .background(Color.cartuccia.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }
}

/// Riceve elementi di Cartuccia e file del Finder. Non si usa `dropDestination(for:)`: i file del Thor sono «promesse» col
/// tipo della ROM, e macOS non consegnava più il riferimento interno (spostare in colonne e icone non faceva nulla).
struct ItemDrop: ViewModifier {
    let model: ExplorerModel?
    @Binding var targeted: Bool
    let action: @MainActor ([DropItem]) -> Void

    func body(content: Content) -> some View {
        content.onDrop(of: [.cartucciaItem, .fileURL, .item, .data, .folder], isTargeted: $targeted) { providers in
            let fresh = DragWatch.shared.trust.isFresh(DragWatch.changeCount)
            let urls = fresh ? StatusPanel.fileURLs(NSPasteboard(name: .drag)) : []
            DragWatch.shared.log(providers, fresh: fresh, urls: urls)
            // Elemento di Cartuccia: si sa già cos'è. `claimInternalDrag` ferma anche lo scaricamento della «promessa», che
            // macOS chiede comunque a ogni rilascio (falliva con un messaggio rosso: il file era già stato spostato).
            if let ids = model?.claimInternalDrag() {
                action([DropItem(internalID: ids, url: nil)])
                return true
            }
            if DragWatch.shared.trust.startedHere { return false }      // elemento di Cartuccia non riconosciuto: meglio niente
            // File da fuori: dagli appunti di trascinamento, ma SOLO se li ha scritti questo trascinamento.
            if !urls.isEmpty {
                action(urls.map { DropItem(internalID: nil, url: $0) })
                return true
            }
            // Altrimenti da quello che consegna davvero il rilascio.
            guard !providers.isEmpty else { return false }
            let count = providers.count
            let list = DragWatch.Providers(list: providers)
            Task { @MainActor in
                let got = await DragWatch.files(list)
                if got.count < count {
                    model?.errorMessage = L("macOS non ha consegnato il file trascinato: trascinalo dal Finder o usa «Scegli file…».")
                }
                if !got.isEmpty { action(got.map { DropItem(internalID: nil, url: $0) }) }
            }
            return true
        }
    }
}

/// Tiene d'occhio le pressioni del mouse fuori da Cartuccia per sapere se gli appunti di trascinamento sono di
/// QUESTO trascinamento.
@MainActor
final class DragWatch {
    static let shared = DragWatch()
    static var changeCount: Int { NSPasteboard(name: .drag).changeCount }
    var trust = DragTrust(changeCount: DragWatch.changeCount)
    private var monitors: [Any] = []

    func start() {
        guard monitors.isEmpty else { return }
        // Solo le pressioni FUORI da Cartuccia: un trascinamento interno si riconosce da `beginInternal`, e un controllo
        // locale sulle pressioni toglieva i clic al pannello della barra dei menu.
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.trust.press(changeCount: Self.changeCount) }
        }) { monitors.append(m) }
    }

    /// I file consegnati dal rilascio stesso: indirizzo del file, oppure il file sul posto (o la copia preparata da chi
    /// trascina, messa tra i temporanei).
    struct Providers: @unchecked Sendable { let list: [NSItemProvider] }
    nonisolated static func files(_ providers: Providers) async -> [URL] {
        var out: [URL] = []
        for p in providers.list {
            if let u = await droppedFileURLs([p]).first { out.append(u); continue }
            guard let type = p.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .item) == true || UTType($0)?.conforms(to: .data) == true })
            else { continue }
            let name = p.suggestedName
            let u: URL? = await withCheckedContinuation { c in
                p.loadInPlaceFileRepresentation(forTypeIdentifier: type) { url, inPlace, _ in
                    guard let url else { return c.resume(returning: nil) }
                    if inPlace { return c.resume(returning: url) }
                    let dir = ExplorerModel.dragTempRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    var file = name ?? url.lastPathComponent
                    if (file as NSString).pathExtension.isEmpty, !url.pathExtension.isEmpty { file += "." + url.pathExtension }
                    let to = dir.appendingPathComponent((file as NSString).lastPathComponent)
                    do {
                        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        try FileManager.default.moveItem(at: url, to: to)
                        c.resume(returning: to)
                    } catch { c.resume(returning: nil) }
                }
            }
            if let u { out.append(u) }
        }
        return out
    }

    /// `--diagnosi-rilasci`: cosa arriva a ogni rilascio, in `Caches/…/rilasci-diag.txt` (solo per le prove).
    func log(_ providers: [NSItemProvider], fresh: Bool, urls: [URL]) {
        #if DEBUG
        guard CommandLine.arguments.contains("--diagnosi-rilasci") else { return }
        let pb = NSPasteboard(name: .drag)
        let line = "\(Date()) appunti \(pb.changeCount) freschi=\(fresh) url=\(urls.map(\.lastPathComponent)) tutti=\(StatusPanel.fileURLs(pb).map(\.lastPathComponent)) consegnati=\(providers.map { "\($0.suggestedName ?? "-"): \($0.registeredTypeIdentifiers)" })\n"
        let f = MacStorage.caches.appendingPathComponent("rilasci-diag.txt")
        let old = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
        try? (old + line).write(to: f, atomically: true, encoding: .utf8)
        #endif
    }
}

extension View {
    func itemDrop(_ model: ExplorerModel?, targeted: Binding<Bool>, action: @escaping @MainActor ([DropItem]) -> Void) -> some View {
        modifier(ItemDrop(model: model, targeted: targeted, action: action))
    }
}

/// Rende una vista destinazione di rilascio per la cartella `place`.
struct FolderDropTarget: ViewModifier {
    @ObservedObject var model: ExplorerModel
    let place: Place?
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .itemDrop(model, targeted: $targeted) { items in
                if let p = place ?? model.place { model.handleDrop(items, into: p) }
            }
            .modifier(DropHighlight(active: targeted))
    }
}

extension View {
    /// `place == nil`: rilascio nella cartella corrente.
    func folderDropTarget(_ model: ExplorerModel, _ place: Place?) -> some View {
        modifier(FolderDropTarget(model: model, place: place))
    }
}

/// Pannello Quick Look di sistema (come nel Finder).
@MainActor
final class QuickLookPresenter: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = QuickLookPresenter()
    private var url: URL?
    private var onClose: (() -> Void)?

    func show(_ url: URL?, onClose: @escaping () -> Void) {
        guard let panel = QLPreviewPanel.shared() else { return }
        self.url = url
        self.onClose = onClose
        if url == nil {
            if panel.isVisible { panel.orderOut(nil) }
            return
        }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { url == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { url as NSURL? }
    }

    /// Spazio, Invio o Esc nel pannello lo chiudono.
    nonisolated func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        guard event.type == .keyDown, [49, 53, 36, 76].contains(event.keyCode) else { return false }
        MainActor.assumeIsolated {
            panel.orderOut(nil)
            let close = onClose
            url = nil
            close?()
        }
        return true
    }
}
