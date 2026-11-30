import AppKit
import UserNotifications

/// Avanzamento del trasferimento in corso sull'icona nel Dock (barra in basso, come il Finder).
@MainActor
final class DockProgress {
    static let shared = DockProgress()
    private var view: DockProgressView?

    func show(_ fraction: Double) {
        guard let app = NSApp else { return }   // autotest da riga di comando: niente Dock
        let tile = app.dockTile
        if view == nil {
            let v = DockProgressView(frame: NSRect(origin: .zero, size: tile.size))
            tile.contentView = v
            view = v
        }
        view?.fraction = min(max(fraction, 0), 1)
        tile.display()
    }

    func hide() {
        guard view != nil, NSApp != nil else { return }
        view = nil
        NSApp.dockTile.contentView = nil
        NSApp.dockTile.display()
    }
}

final class DockProgressView: NSView {
    var fraction: Double = 0

    override func draw(_ dirtyRect: NSRect) {
        NSApp.applicationIconImage?.draw(in: bounds)
        let bar = NSRect(x: bounds.width * 0.14, y: bounds.height * 0.1, width: bounds.width * 0.72, height: bounds.height * 0.1)
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: bar, xRadius: bar.height / 2, yRadius: bar.height / 2).fill()
        let inset = bar.insetBy(dx: 2, dy: 2)
        let fill = NSRect(x: inset.minX, y: inset.minY, width: max(inset.height, inset.width * fraction), height: inset.height)
        NSColor(red: 0xB4 / 255, green: 0xAD / 255, blue: 0xDC / 255, alpha: 1).setFill()
        NSBezierPath(roundedRect: fill, xRadius: fill.height / 2, yRadius: fill.height / 2).fill()
    }
}

/// Notifica di macOS quando finisce un trasferimento lungo e Cartuccia non è in primo piano.
@MainActor
enum TransferNotifier {
    static let minimumSeconds: TimeInterval = 15

    /// Chiede il permesso la prima volta che parte un trasferimento (non all'avvio).
    static func prepare() {
        guard Bundle.main.bundlePath.hasSuffix(".app") else { return }      // test e riga di comando: niente notifiche
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func finished(_ job: TransferJob) {
        guard let start = job.startedAt, let end = job.finishedAt, end.timeIntervalSince(start) >= minimumSeconds,
              let app = NSApp, !app.isActive else { return }
        let c = UNMutableNotificationContent()
        switch job.state {
        case .done:
            c.title = L("Trasferimento completato")
            c.body = job.title
        case .failed(let msg):
            c.title = L("Trasferimento non riuscito")
            c.body = "\(job.title): \(msg)"
        default:
            return
        }
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: job.id.uuidString, content: c, trigger: nil))
        NSApp.requestUserAttention(.informationalRequest)
    }
}
