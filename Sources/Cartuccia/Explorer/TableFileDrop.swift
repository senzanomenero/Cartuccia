import AppKit
import SwiftUI

/// Rilasci sull'ELENCO (file del Finder ed elementi di Cartuccia). La Table di SwiftUI si registra per i trascinamenti ma
/// non consegna i file che arrivano dal Finder (e blocca le viste dietro): qui si prendono direttamente dalla NSTableView.
/// Sopra una cartella si va dentro quella cartella, altrove in quella aperta.
@MainActor
enum TableFileDrop {
    static weak var model: ExplorerModel?
    private static var patched = Set<ObjectIdentifier>()
    private static weak var highlight: NSView?

    static func install(on table: NSTableView) {
        let types = table.registeredDraggedTypes
        if !types.contains(.fileURL) { table.registerForDraggedTypes(types + [.fileURL]) }
        let cls: AnyClass = type(of: table)
        guard !patched.contains(ObjectIdentifier(cls)) else { return }
        patched.insert(ObjectIdentifier(cls))
        replaceOperation(cls, "draggingEntered:")
        replaceOperation(cls, "draggingUpdated:")
        replaceBool(cls, "prepareForDragOperation:") { _, _, _ in true }
        replaceBool(cls, "performDragOperation:") { drop($0, $1, $2) }
        replaceVoid(cls, "draggingExited:")
        replaceVoid(cls, "draggingEnded:")
        replaceVoid(cls, "concludeDragOperation:")
    }

    /// Come nel Finder: premendo sull'icona o sul nome (o su una riga già selezionata) si trascina in OGNI direzione; premendo
    /// altrove e muovendo in verticale si selezionano le righe. Si decide a ogni pressione del mouse.
    static func installPressMonitor() {
        guard pressMonitor == nil else { return }
        pressMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
            MainActor.assumeIsolated {
                for table in TableTuner.findAllTables(in: event.window?.contentView) {
                    let p = table.convert(event.locationInWindow, from: nil)
                    guard table.bounds.contains(p) else { continue }
                    let drags = onName(table, p) || (table.row(at: p) >= 0 && table.selectedRowIndexes.contains(table.row(at: p)))
                    table.verticalMotionCanBeginDrag = drags
                    if !drags, event.clickCount == 1 { Band.start(table, at: p) }
                }
            }
            return event
        }
    }
    private static var pressMonitor: Any?

    private static func onName(_ table: NSTableView, _ p: NSPoint) -> Bool {
        let row = table.row(at: p)
        guard let model, row >= 0, row < model.displayedItems.count, table.column(at: p) == 0 else { return false }
        let text = (model.displayedItems[row].displayName as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: NSFont.systemFontSize)])
        return p.x - table.rect(ofColumn: 0).minX < text.width + 40      // icona + nome
    }

    // MARK: logica

    private enum Payload { case files([URL]), items(String) }

    /// Cosa si sta trascinando sopra l'elenco dei file: file da fuori, o elementi di Cartuccia.
    private static func payload(_ table: NSTableView, _ info: NSDraggingInfo) -> Payload? {
        guard table.numberOfColumns >= 5 else { return nil }
        if info.draggingSource != nil { return model?.internalDrag.map { .items($0) } }
        let u = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return u.isEmpty ? nil : .files(u.map { ($0 as NSURL).filePathURL ?? $0 })
    }

    private static func target(_ table: NSTableView, _ info: NSDraggingInfo) -> (place: Place, row: Int?)? {
        guard let model, let here = model.place else { return nil }
        let row = table.row(at: table.convert(info.draggingLocation, from: nil))
        if row >= 0, row < model.displayedItems.count, model.displayedItems[row].isDirectory {
            return (model.displayedItems[row].place, row)
        }
        return (here, nil)
    }

    private static func update(_ table: NSTableView, _ info: NSDraggingInfo, _ p: Payload) -> NSDragOperation {
        guard let model, let t = target(table, info) else { clear(); return [] }
        switch p {
        case .files:
            show(table, t.row)
            return .copy
        case .items(let ids):
            // su sé stesso o nella cartella in cui si trova già: niente da fare (come nel Finder)
            let items = ids.split(separator: "\n").compactMap { model.dragRegistry[String($0)] }
            guard items.contains(where: { $0.place != t.place && $0.parentPlace != t.place }) else { clear(); return [] }
            show(table, t.row)
            let move = items.allSatisfy { $0.source == t.place.source } && !NSEvent.modifierFlags.contains(.option)
            let allowed = info.draggingSourceOperationMask
            if move { return allowed.contains(.move) ? .move : allowed.contains(.generic) ? .generic : .copy }
            return .copy
        }
    }

    private static func drop(_ table: NSTableView, _ info: NSDraggingInfo, _ p: Payload) -> Bool {
        defer { clear() }
        if case .items = p { _ = model?.claimInternalDrag() }
        guard let t = target(table, info), let model else { return false }
        switch p {
        case .files(let urls): return model.handleDrop(urls.map { DropItem(internalID: nil, url: $0) }, into: t.place, copy: true)
        case .items(let ids): return model.handleDrop([DropItem(internalID: ids, url: nil)], into: t.place)
        }
    }

    // MARK: evidenziazione (cartella sotto il puntatore, oppure tutto l'elenco)

    private static func show(_ table: NSTableView, _ row: Int?) {
        guard let sv = table.enclosingScrollView else { return }
        let box = highlight ?? {
            let v = DropBox()
            v.wantsLayer = true
            v.layer?.cornerRadius = 6
            v.layer?.borderWidth = 2
            v.layer?.borderColor = NSColor(Color.cartuccia).cgColor
            v.layer?.backgroundColor = NSColor(Color.cartuccia).withAlphaComponent(0.12).cgColor
            highlight = v
            return v
        }()
        if box.superview !== sv { box.removeFromSuperview(); sv.addSubview(box) }
        box.frame = row.map { sv.convert(table.rect(ofRow: $0), from: table).insetBy(dx: 2, dy: 1).intersection(sv.bounds) } ?? sv.bounds.insetBy(dx: 2, dy: 2)
        box.isHidden = false
    }

    private static func clear() { highlight?.removeFromSuperview() }

    /// Solo disegno: non riceve clic né trascinamenti.
    private final class DropBox: NSView { override func hitTest(_ p: NSPoint) -> NSView? { nil } }

    // MARK: metodi della tabella sostituiti (per tutto il resto si richiama l'originale)

    private static func original(_ cls: AnyClass, _ sel: Selector) -> IMP? {
        class_getInstanceMethod(cls, sel).map(method_getImplementation)
    }
    private static func add(_ cls: AnyClass, _ sel: Selector, _ block: Any, _ types: String) {
        class_replaceMethod(cls, sel, imp_implementationWithBlock(block), types)
    }

    private static func replaceOperation(_ cls: AnyClass, _ name: String) {
        let sel = NSSelectorFromString(name), old = original(cls, sel)
        let block: @convention(block) (NSTableView, AnyObject) -> UInt = { table, obj in
            MainActor.assumeIsolated {
                if let info = obj as? NSDraggingInfo, let p = payload(table, info) { return update(table, info, p).rawValue }
                guard let old else { return 0 }
                return unsafeBitCast(old, to: (@convention(c) (NSTableView, Selector, AnyObject) -> UInt).self)(table, sel, obj)
            }
        }
        add(cls, sel, block, "Q@:@")
    }
    private static func replaceBool(_ cls: AnyClass, _ name: String, _ mine: @escaping @MainActor (NSTableView, NSDraggingInfo, Payload) -> Bool) {
        let sel = NSSelectorFromString(name), old = original(cls, sel)
        let block: @convention(block) (NSTableView, AnyObject) -> Bool = { table, obj in
            MainActor.assumeIsolated {
                if let info = obj as? NSDraggingInfo, let p = payload(table, info) { return mine(table, info, p) }
                guard let old else { return false }
                return unsafeBitCast(old, to: (@convention(c) (NSTableView, Selector, AnyObject) -> Bool).self)(table, sel, obj)
            }
        }
        add(cls, sel, block, "B@:@")
    }
    private static func replaceVoid(_ cls: AnyClass, _ name: String) {
        let sel = NSSelectorFromString(name), old = original(cls, sel)
        let block: @convention(block) (NSTableView, AnyObject?) -> Void = { table, obj in
            MainActor.assumeIsolated {
                if table.numberOfColumns >= 5 { clear() }
                // alla fine di un rilascio nostro l'originale non sa nulla di questo trascinamento
                if let info = obj as? NSDraggingInfo, payload(table, info) != nil { return }
                guard let old else { return }
                unsafeBitCast(old, to: (@convention(c) (NSTableView, Selector, AnyObject?) -> Void).self)(table, sel, obj)
            }
        }
        add(cls, sel, block, "v@:@")
    }

    // MARK: riquadro di selezione

    /// Il riquadro che si disegna trascinando dallo spazio vuoto, come nelle icone. Sulle righe seleziona già macOS (qui si
    /// disegna soltanto); partendo SOTTO le righe, dove macOS non fa nulla, si selezionano quelle toccate.
    /// Durante il trascinamento gli eventi vanno alla tabella: si segue il mouse con un timer.
    @MainActor
    private enum Band {
        static var timer: Timer?
        static var view: NSView?

        static func start(_ table: NSTableView, at origin: NSPoint) {
            stop()
            let below = table.row(at: origin) < 0
            let base: IndexSet = NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty ? [] : table.selectedRowIndexes
            let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak table] _ in
                MainActor.assumeIsolated {
                    guard let table, let w = table.window, NSEvent.pressedMouseButtons & 1 == 1 else { stop(); return }
                    let p = table.convert(w.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
                    guard view != nil || hypot(p.x - origin.x, p.y - origin.y) > 4 else { return }
                    draw(table, NSRect(x: min(p.x, origin.x), y: min(p.y, origin.y), width: max(1, abs(p.x - origin.x)), height: max(1, abs(p.y - origin.y))))
                    if below {
                        let r = NSRect(x: 0, y: min(p.y, origin.y), width: table.bounds.width, height: abs(p.y - origin.y))
                        let rows = table.rows(in: r)
                        let hit = base.union(rows.length > 0 ? IndexSet(integersIn: rows.location..<(rows.location + rows.length)) : [])
                        if hit != table.selectedRowIndexes { table.selectRowIndexes(hit, byExtendingSelection: false) }
                    }
                }
            }
            RunLoop.main.add(t, forMode: .common)      // anche mentre la tabella segue il mouse
            timer = t
        }

        private static func draw(_ table: NSTableView, _ r: NSRect) {
            guard let sv = table.enclosingScrollView else { return }
            let v = view ?? {
                let v = DropBox()
                v.wantsLayer = true
                v.layer?.borderWidth = 1
                v.layer?.borderColor = NSColor(Color.cartuccia).withAlphaComponent(0.8).cgColor
                v.layer?.backgroundColor = NSColor(Color.cartuccia).withAlphaComponent(0.15).cgColor
                sv.addSubview(v)
                view = v
                return v
            }()
            v.frame = sv.convert(r, from: table).intersection(sv.bounds)
        }

        static func stop() {
            timer?.invalidate(); timer = nil
            view?.removeFromSuperview(); view = nil
        }
    }
}
