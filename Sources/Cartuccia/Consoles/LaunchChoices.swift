import SwiftUI
import AppKit
import CartucciaCore
import ADBKit

/// Scelte di avvio per singolo gioco (emulatore e «non mostrare più»), solo sul Mac in
/// `Application Support/Cartuccia/avvio-giochi.json`. Chiave = console + percorso nella sua cartella
/// (`LaunchPrefs.key`): vale anche per i giochi che arriveranno, senza elenchi da tenere aggiornati.
@MainActor
final class LaunchPrefsStore: ObservableObject {
    static let shared = LaunchPrefsStore()
    @Published private(set) var prefs = LaunchPrefs()

    private static var fileURL: URL {
        AppFolders.supportBase.appendingPathComponent(AppFolders.name, isDirectory: true)
            .appendingPathComponent("avvio-giochi.json")
    }

    private init() {
        if let d = try? Data(contentsOf: Self.fileURL), let p = try? JSONDecoder().decode(LaunchPrefs.self, from: d) {
            prefs = p
        }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: Self.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(prefs) { try? d.write(to: Self.fileURL, options: .atomic) }
    }

    func key(_ path: String) -> String {
        LaunchPrefs.key(path: path, romRoot: ConsoleLibrary.shared.root) { ConsoleLibrary.shared.system(forFolder: $0) }
    }

    func entry(for path: String) -> LaunchPrefs.Entry { prefs.entry(key(path)) }

    func decision(for path: String, available: Set<String>?) -> LaunchPrefs.Decision {
        prefs.decision(key(path), available: available)
    }

    func setEmulator(_ emulator: String?, for path: String) {
        var p = prefs; p.setEmulator(emulator, for: key(path))
        if p != prefs { prefs = p; save() }
    }

    func setSkipConfirm(_ skip: Bool, for path: String) {
        var p = prefs; p.setSkipConfirm(skip, for: key(path))
        if p != prefs { prefs = p; save() }
    }

    /// Un gioco (o una cartella) rinominato o spostato da Cartuccia: le scelte seguono il nuovo percorso.
    func moved(from old: String, to new: String) {
        var p = prefs
        if p.moved(fromKey: key(old), toKey: key(new)) { prefs = p; save() }
    }
}

/// Parte aggiunta al dialogo «Giocare a …?»: «Avvia con:» (solo con 2+ emulatori), «Non mostrare più per questo
/// gioco» e una riga che dice dove si cambia.
@MainActor
final class LaunchDialogAccessory {
    let view: NSView
    private let popup: NSPopUpButton?
    private let checkbox: NSButton
    private let options: [GameLaunch.Option]

    init(automatic: String, options: [GameLaunch.Option], selected: String?, skip: Bool) {
        self.options = options
        let width: CGFloat = 300
        var rows: [NSView] = []
        if options.count >= 2 {
            let label = NSTextField(labelWithString: L("Avvia con:"))
            let pop = NSPopUpButton(frame: .zero, pullsDown: false)
            pop.addItem(withTitle: automatic)
            pop.menu?.addItem(.separator())
            for o in options { pop.addItem(withTitle: o.name) }
            if let selected, let i = options.firstIndex(where: { $0.package == selected }) {
                pop.selectItem(at: i + 2)   // dopo «Automatico» e il separatore
            } else {
                pop.selectItem(at: 0)
            }
            pop.setContentHuggingPriority(.defaultLow, for: .horizontal)
            let row = NSStackView(views: [label, pop])
            row.orientation = .horizontal
            row.spacing = 8
            rows.append(row)
            popup = pop
        } else {
            popup = nil
        }
        checkbox = NSButton(checkboxWithTitle: L("Non mostrare più per questo gioco"), target: nil, action: nil)
        checkbox.state = skip ? .on : .off
        rows.append(checkbox)
        let note = NSTextField(wrappingLabelWithString: options.count >= 2
            ? L("Emulatore e avviso si cambiano sempre col tasto destro sul gioco.")
            : L("L'avviso si riattiva sempre col tasto destro sul gioco."))
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        note.preferredMaxLayoutWidth = width
        rows.append(note)
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(2, after: checkbox)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalToConstant: width).isActive = true
        stack.layoutSubtreeIfNeeded()
        stack.frame.size = stack.fittingSize
        view = stack
    }

    /// nil = «Automatico».
    var selectedEmulator: String? {
        guard let popup, popup.indexOfSelectedItem >= 2 else { return nil }
        let i = popup.indexOfSelectedItem - 2
        return options.indices.contains(i) ? options[i].package : nil
    }

    var skip: Bool { checkbox.state == .on }
}

/// Tasto destro su un gioco del Thor: «Avvia con ›» (2+ emulatori; avvia subito e ricorda la scelta per QUESTO
/// gioco) e «Mostra conferma all'avvio» se era stata tolta.
struct LaunchMenu: View {
    @ObservedObject var launcher = GameLauncher.shared
    @ObservedObject var store = LaunchPrefsStore.shared
    let item: FileItem
    /// Passato dal modello (niente EnvironmentObject nei menu contestuali delle tabelle).
    let client: ADBClient?

    var body: some View {
        let opts = launcher.options(for: item.path)
        if opts.count >= 2 {
            let current = launcher.decision(for: item.path).emulator
            Menu("Avvia con") {
                Toggle(launcher.automaticTitle(for: item.path), isOn: binding(current == nil) { start(nil) })
                Divider()
                ForEach(opts) { o in
                    Toggle(o.name, isOn: binding(current == o.package) { start(o.package) })
                }
            }
        }
        if store.entry(for: item.path).skipConfirm {
            Button("Mostra conferma all'avvio") { store.setSkipConfirm(false, for: item.path) }
        }
    }

    /// Spunta = scelta attiva; cliccare una voce avvia sempre (anche quella già spuntata).
    private func binding(_ on: Bool, _ action: @escaping () -> Void) -> Binding<Bool> {
        Binding(get: { on }, set: { _ in action() })
    }

    private func start(_ emulator: String?) {
        guard let c = client else { return }
        store.setEmulator(emulator, for: item.path)
        let item = item
        Task { await launcher.play(item, client: c, stream: true, choice: emulator.map { .emulator($0) } ?? .automatic) }
    }
}
