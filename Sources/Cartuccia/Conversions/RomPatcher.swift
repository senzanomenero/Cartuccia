import SwiftUI
import AppKit
import UniformTypeIdentifiers
import CartucciaCore

/// File → «Applica una patch a una ROM…»: ROM originale + patch (.ips/.ups/.bps, .xdelta con xdelta3) → file NUOVO
/// accanto (l'originale non cambia). A fine lavoro si può mandare il risultato allo Smistamento.
@MainActor
enum RomPatcher {
    static func run() {
        let romPanel = NSOpenPanel()
        romPanel.message = L("Scegli la ROM originale (non verrà modificata)")
        romPanel.prompt = L("Scegli")
        guard romPanel.runModal() == .OK, let rom = romPanel.url else { return }
        let patchPanel = NSOpenPanel()
        patchPanel.message = L("Scegli la patch (.ips, .ups, .bps o .xdelta)")
        patchPanel.prompt = L("Scegli")
        patchPanel.allowedContentTypes = RomPatch.extensions.compactMap { UTType(filenameExtension: $0) }
        guard patchPanel.runModal() == .OK, let patch = patchPanel.url else { return }
        let save = NSSavePanel()
        save.directoryURL = rom.deletingLastPathComponent()
        save.nameFieldStringValue = RomPatch.outputName(rom: rom.lastPathComponent, patch: patch.lastPathComponent)
        save.message = L("Dove salvare la ROM con la patch")
        guard save.runModal() == .OK, let out = save.url else { return }
        guard out.standardizedFileURL != rom.standardizedFileURL else {
            alert(L("Scegli un nome diverso: la ROM originale non si sovrascrive."))
            return
        }
        Task {
            do {
                try await Task.detached { try apply(rom: rom, patch: patch, out: out) }.value
                DiagnosticLog.shared.info("patch", "applied \(patch.pathExtension) patch")
                let a = NSAlert()
                a.messageText = L("Patch applicata")
                a.informativeText = L("Creato «\(out.lastPathComponent)». La ROM originale è rimasta com'era.")
                a.addButton(withTitle: L("Aggiungi allo Smistamento"))
                a.addButton(withTitle: L("Mostra nel Finder"))
                a.addButton(withTitle: L("OK"))
                switch a.runModal() {
                case .alertFirstButtonReturn: IncomingFiles.shared.receive([out])
                case .alertSecondButtonReturn: NSWorkspace.shared.activateFileViewerSelecting([out])
                default: break
                }
            } catch {
                alert((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            }
        }
    }

    nonisolated static func apply(rom: URL, patch: URL, out: URL) throws {
        let p = try Data(contentsOf: patch)
        if RomPatch.format(of: p, fileExtension: patch.pathExtension) == .xdelta {
            guard let tool = BundledTools.locate(RomPatch.xdeltaNames) else { throw RomPatch.PatchError.needsTool }
            let tmp = out.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString.prefix(8)).partial")
            defer { try? FileManager.default.removeItem(at: tmp) }
            try AppUpdater.run(tool, RomPatch.xdeltaArguments(patch: patch.path, rom: rom.path, output: tmp.path))
            _ = try FileManager.default.replaceItemAt(out, withItemAt: tmp)
            return
        }
        guard (try FileManager.default.attributesOfItem(atPath: rom.path)[.size] as? NSNumber)?.intValue ?? 0 <= 512 << 20 else {
            throw RomPatch.PatchError.corrupt
        }
        let result = try RomPatch.apply(p, to: try Data(contentsOf: rom), fileExtension: patch.pathExtension)
        try result.write(to: out, options: .atomic)
    }

    static func alert(_ text: String) {
        let a = NSAlert()
        a.messageText = L("Patch non applicata")
        a.informativeText = text
        a.runModal()
    }
}
