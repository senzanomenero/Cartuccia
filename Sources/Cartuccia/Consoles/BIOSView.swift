import SwiftUI
import ADBKit
import CartucciaCore

/// Vai → Controllo BIOS: per ogni console, i BIOS che servono e se quelli presenti sul Thor sono giusti.
/// Cartuccia non scarica né fornisce BIOS.
struct BIOSView: View {
    @Environment(\.thorStyle) private var thorStyle
    @ObservedObject var library = ConsoleLibrary.shared
    @EnvironmentObject var device: DeviceManager
    let close: () -> Void

    struct Scan {
        var systemDir = ""
        var files: [String: BIOSCatalog.Found] = [:]   // relativo minuscolo → file
        var all: [BIOSCatalog.Found] = []
        var ps2: [BIOSCatalog.Found] = []
        var edenKeys = false
        var edenFirmware = 0
    }

    @State private var scan: Scan?
    @State private var error: String?
    @State private var showOthers = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Controllo BIOS").thorTitle(thorStyle)
            Text("Cartuccia controlla nomi, dimensioni e impronte (MD5) dei BIOS che hai già sul Thor. Non scarica né fornisce BIOS.")
                .font(.callout).foregroundStyle(.secondary)
            if let scan {
                if !scan.systemDir.isEmpty {
                    Label("Cartella BIOS di RetroArch: \(scan.systemDir)", systemImage: "folder").font(.caption).foregroundStyle(.secondary)
                }
                List {
                    Section("Le tue console") {
                        ForEach(mine) { c in ConsoleBIOSRow(console: c, scan: scan) }
                    }
                    Section {
                        DisclosureGroup("Altre console (\(others.count))", isExpanded: $showOthers) {
                            ForEach(others) { c in ConsoleBIOSRow(console: c, scan: scan) }
                        }
                    }
                }
                .thorList(thorStyle)
            } else if let error {
                Text(error).foregroundStyle(.red)
                Spacer()
            } else {
                ProgressView("Controllo i BIOS sul Thor…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                Spacer()
                if !thorStyle { Button("Chiudi") { close() }.keyboardShortcut(.cancelAction) }
            }
        }
        .padding(20)
        .sectionFrame(thorStyle, width: 680, height: 600)
        .task { await load() }
    }

    var mine: [BIOSCatalog.Console] {
        let have = Set(library.nonEmpty.map { $0.system })
        return BIOSCatalog.consoles.filter { have.contains($0.id) }
    }
    var others: [BIOSCatalog.Console] {
        let ids = Set(mine.map(\.id))
        return BIOSCatalog.consoles.filter { !ids.contains($0.id) }
    }

    func load() async {
        guard let c = device.client else { error = L("Collega il Thor."); return }
        do { scan = try await Self.scanThor(c) }
        catch { self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
    }

    /// BIOS presenti sul Thor (cartella di sistema di RetroArch, NetherSX2, Eden). Usato anche dalla Salute della libreria.
    static func scanThor(_ c: ADBClient) async throws -> Scan {
        let ps2Dir = "/sdcard/Android/data/xyz.aethersx2.android/files/bios"
        let eden = "/sdcard/Android/data/dev.eden.eden_emulator/files"
        let script = """
        sys=$(grep -h '^system_directory' /sdcard/Android/data/com.retroarch*/files/retroarch.cfg 2>/dev/null | head -1 | cut -d'"' -f2)
        case "$sys" in /*) ;; *) sys=/sdcard/RetroArch/system;; esac
        printf 'SYS|%s\\n' "$sys"
        find "$sys" -maxdepth 2 -type f -size -20M \(AndroidShell.skipNewlines) 2>/dev/null | while IFS= read -r f; do
          printf 'F|%s|%s|%s\\n' "$(stat -c %s "$f")" "$(md5sum < "$f" | cut -d' ' -f1)" "$f"; done
        find \(ps2Dir)/ -mindepth 1 -maxdepth 1 -type f \(AndroidShell.skipNewlines) 2>/dev/null | while IFS= read -r f; do printf 'P|%s|%s\\n' "$(stat -c %s "$f")" "$f"; done
        [ -f \(eden)/keys/prod.keys ] && echo "K|1"
        echo "W|$(ls \(eden)/nand/system/Contents/registered 2>/dev/null | wc -l)"
        exit 0
        """
        let out = try await c.background { try $0.run(script) }
        var s = Scan()
        for line in out.split(separator: "\n").map(String.init) {
            let p = line.split(separator: "|", maxSplits: 3, omittingEmptySubsequences: false).map(String.init)
            switch p.first {
            case "SYS": s.systemDir = p[1]
            case "F" where p.count == 4:
                let f = BIOSCatalog.Found(path: p[3], size: Int64(p[1]) ?? 0, md5: p[2])
                var rel = p[3].hasPrefix(s.systemDir + "/") ? String(p[3].dropFirst(s.systemDir.count + 1)) : p[3]
                rel = rel.lowercased()
                s.files[rel] = f
                s.all.append(f)
            case "P" where p.count == 3:
                s.ps2.append(BIOSCatalog.Found(path: p[2], size: Int64(p[1]) ?? 0, md5: nil))
            case "K": s.edenKeys = true
            case "W": s.edenFirmware = Int(p[1].trimmingCharacters(in: .whitespaces)) ?? 0
            default: break
            }
        }
        return s
    }
}

struct ConsoleBIOSRow: View {
    let console: BIOSCatalog.Console
    let scan: BIOSView.Scan

    enum Mark { case ok, warn, bad, none }

    struct Line: Identifiable { let id = UUID(); let mark: Mark; let text: String; let detail: String? }

    var lines: [Line] {
        switch console.location {
        case .nothing:
            return [Line(mark: .none, text: L("Non servono BIOS"), detail: nil)]
        case .eden:
            return [Line(mark: scan.edenKeys ? .ok : .bad, text: scan.edenKeys ? L("prod.keys installato in Eden") : L("prod.keys mancante in Eden"), detail: nil),
                    Line(mark: scan.edenFirmware > 0 ? .ok : .bad,
                         text: scan.edenFirmware > 0 ? L("Firmware installato (\(scan.edenFirmware) file)") : L("Firmware non installato in Eden"), detail: nil)]
        case .anyBIN4MB(let dir):
            let bios = scan.ps2.filter { $0.size == 4_194_304 }
            return bios.isEmpty
                ? [Line(mark: .bad, text: L("Nessun BIOS PS2 (.bin da 4 MB)"), detail: dir)]
                : [Line(mark: .ok, text: L("\(bios.count) BIOS PS2 trovati"), detail: dir)]
        case .retroarchSystem, .folder:
            return console.items.map { item in
                let r = BIOSCatalog.evaluate(item, files: scan.files)
                let name = item.names.count == 1 ? item.names[0] : item.names.joined(separator: L(" o "))
                switch r.status {
                case .ok(let v): return Line(mark: .ok, text: "\((r.file?.path as NSString?)?.lastPathComponent ?? name) — \(v)", detail: nil)
                case .unknownVersion:
                    return Line(mark: .warn, text: L("\((r.file?.path as NSString?)?.lastPathComponent ?? name): presente, versione non riconosciuta"), detail: L("Potrebbe funzionare lo stesso; se il gioco non parte prova un altro dump."))
                case .wrongSize(let s):
                    return Line(mark: .bad, text: L("\(name): dimensione sbagliata (\(fmtSize(s)))"), detail: L("Il file è probabilmente danneggiato o non è un BIOS."))
                case .missing:
                    if let h = BIOSCatalog.evaluateByHash(item, all: scan.all) {
                        return Line(mark: .warn, text: L("Trovato con un altro nome: \((h.file?.path as NSString?)?.lastPathComponent ?? "")"),
                                    detail: L("L'emulatore lo cerca come «\(item.names[0])»: rinominalo così."))
                    }
                    return Line(mark: console.need == .required ? .bad : .warn,
                                text: L("\(name): manca") + (console.need == .optional ? L(" (facoltativo)") : ""), detail: nil)
                }
            }
        }
    }

    var overall: Mark {
        let m = lines.map(\.mark)
        if m.contains(.bad) { return .bad }
        if m.contains(.warn) { return console.need == .optional && !m.contains(.ok) ? .none : .warn }
        return m.contains(.ok) ? .ok : .none
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                ConsoleIcon(folderName: console.id, size: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(ConsoleLibrary.shared.folder(named: console.id)?.displayName ?? console.id).font(.headline)
                    Text(console.emulator).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                icon(overall)
            }
            ForEach(lines) { l in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    icon(l.mark).font(.caption)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(l.text).font(.callout)
                        if let d = l.detail { Text(d).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .padding(.leading, 30)
            }
            if !console.note.isEmpty {
                Text(console.note).font(.caption).foregroundStyle(.secondary).padding(.leading, 30)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder func icon(_ m: Mark) -> some View {
        switch m {
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .warn: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        case .bad: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .none: Image(systemName: "minus.circle").foregroundStyle(.secondary)
        }
    }
}

/// «Copia BIOS dal Mac…» nella voce BIOS della Gestione Salute: scegli i file sul Mac, Cartuccia li riconosce (impronta
/// MD5 o nome), mostra dove andranno e li copia solo dopo la conferma. Un file diverso già al suo posto si sostituisce
/// solo se lo dici; file sconosciuti non si copiano. Cartuccia non scarica né fornisce BIOS.
struct BIOSCopyButton: View {
    @EnvironmentObject var device: DeviceManager
    @State private var working = false

    var body: some View {
        Button(working ? L("Copio…") : L("Copia BIOS dal Mac…")) { Task { await run() } }
            .controlSize(.small)
            .disabled(working || device.client == nil)
            .help(L("Scegli i BIOS che hai sul Mac: Cartuccia li riconosce e li mette nella cartella giusta sul Thor"))
    }

    struct Pick { let url: URL; let size: Int64; let md5: String; let decision: BIOSCatalog.CopyDecision }

    func run() async {
        guard let c = device.client else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = L("Scegli i file BIOS da copiare sul Thor")
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        working = true
        defer { working = false }
        let health = HealthModel.shared
        let scan: BIOSView.Scan
        if let s = health.biosScan { scan = s } else {
            guard let s = try? await BIOSView.scanThor(c) else { return }
            scan = s
        }
        let systemDir = scan.systemDir.isEmpty ? "/sdcard/RetroArch/system" : scan.systemDir
        let existing = Dictionary((scan.all + scan.ps2).map { (RemotePath.key($0.path), $0) }, uniquingKeysWith: { a, _ in a })
        let urls = panel.urls
        let picks: [Pick] = await Task.detached {
            urls.compactMap { u -> Pick? in
                guard let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.int64Value,
                      size <= 64 << 20, let md5 = try? BIOSCatalog.md5(of: u) else { return nil }
                let t = BIOSCatalog.copyTarget(fileName: u.lastPathComponent, size: size, md5: md5, systemDir: systemDir)
                let ex = t.flatMap { existing[RemotePath.key($0.remote)] }
                return Pick(url: u, size: size, md5: md5, decision: BIOSCatalog.decide(t, md5: md5, existing: ex))
            }
        }.value
        let lib = ConsoleLibrary.shared
        func console(_ id: String) -> String { lib.folder(named: id)?.displayName ?? id }
        var lines: [String] = [], todo: [(URL, BIOSCatalog.CopyTarget, Bool)] = []
        for p in picks {
            let name = p.url.lastPathComponent
            switch p.decision {
            case .copy(let t):
                todo.append((p.url, t, false))
                lines.append("✓ \(name) → \(console(t.console))\(t.label.map { " (\($0))" } ?? "") · \(RemotePath.friendly(t.remote))")
            case .replace(let t):
                todo.append((p.url, t, true))
                lines.append(L("⚠︎ \(name) → \(console(t.console)) · sostituisce il file diverso in \(RemotePath.friendly(t.remote))"))
            case .alreadyThere(let t):
                lines.append(L("= \(name): già sul Thor (\(console(t.console)))"))
            case .unknown:
                lines.append(L("✗ \(name): non è un BIOS che Cartuccia conosce, non lo copio"))
            }
        }
        let a = NSAlert()
        a.messageText = todo.isEmpty ? L("Niente da copiare") : L("Copiare \(todo.count) BIOS sul Thor?")
        a.informativeText = lines.joined(separator: "\n")
        if todo.isEmpty {
            a.addButton(withTitle: L("OK"))
            a.runModal()
            return
        }
        a.addButton(withTitle: L("Copia sul Thor"))
        a.addButton(withTitle: L("Annulla"))
        guard a.runModal() == .alertFirstButtonReturn else { return }
        var failed: [String] = []
        for (u, t, replace) in todo {
            do {
                try await c.background { cl in
                    try cl.makeDirectory(RemotePath.parent(t.remote))
                    try cl.push(u, to: t.remote, existing: replace ? .replace : .fail)
                }
                DiagnosticLog.shared.info("bios", "copied \(t.console) bios")
            } catch {
                failed.append(u.lastPathComponent)
            }
        }
        await health.refreshBIOS(client: c)
        if !failed.isEmpty {
            let e = NSAlert()
            e.messageText = L("Alcuni BIOS non sono stati copiati")
            e.informativeText = failed.joined(separator: "\n")
            e.runModal()
        }
    }
}
