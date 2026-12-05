import SwiftUI
import ADBKit
import CartucciaCore

/// Scrive le playlist .m3u (sul Thor o sul Mac). Non sovrascrive mai.
enum PlaylistWriter {
    /// Crea la playlist; con `hideDiscs` sposta i dischi (e le loro tracce) nella sottocartella "<nome>".
    static func write(_ p: MultiDisc.Playlist, in dir: Place, hideDiscs: Bool, allFiles: [String]) throws {
        let m3u = RemotePath.join(dir.path, p.name)
        if try FileOps.exists(Place(source: dir.source, path: m3u)) { return }
        var prefix = ""
        if hideDiscs {
            let sub = (p.name as NSString).deletingPathExtension
            let subPath = RemotePath.join(dir.path, sub)
            if try !FileOps.exists(Place(source: dir.source, path: subPath)) {
                try FileOps.makeDirectory(Place(source: dir.source, path: subPath))
            }
            // Dischi + file con lo stesso nome base (tracce .bin di un .cue, "(Track N)").
            let bases = p.discs.map { ($0 as NSString).deletingPathExtension.lowercased() }
            let related = allFiles.filter { f in
                let b = (f as NSString).deletingPathExtension.lowercased()
                return bases.contains { b == $0 || b.hasPrefix($0 + " (track") }
            }
            for f in related {
                let from = RemotePath.join(dir.path, f), to = RemotePath.join(subPath, f)
                switch dir.source {
                case .device(let s): try ADBClient(serial: s).move(from, to: to)
                case .local:
                    do { try FileManager.default.moveItem(atPath: from, toPath: to) }
                    catch { throw ADBError.localFile(error.localizedDescription) }
                }
            }
            prefix = sub + "/"
        }
        let text = p.text(prefix: prefix)
        switch dir.source {
        case .device(let s):
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("cartuccia-\(UUID().uuidString).m3u")
            defer { try? FileManager.default.removeItem(at: tmp) }
            try text.write(to: tmp, atomically: true, encoding: .utf8)
            try ADBClient(serial: s).push(tmp, to: m3u, existing: .fail)
        case .local:
            do { try text.write(toFile: m3u, atomically: true, encoding: .utf8) }
            catch { throw ADBError.localFile(error.localizedDescription) }
        }
    }
}

/// File → Crea playlist .m3u…: anteprima e creazione per la cartella aperta.
struct PlaylistSheet: View {
    @ObservedObject var model: ExplorerModel
    let close: () -> Void
    @State private var hideDiscs = false
    @State private var working = false
    @State private var message: String?

    var files: [String] { model.items.filter { !$0.isDirectory }.map(\.name) }
    var playlists: [MultiDisc.Playlist] { MultiDisc.plan(files: files) }

    var body: some View {
        let ps = playlists
        VStack(alignment: .leading, spacing: 12) {
            Text("Playlist .m3u per i giochi a più dischi").font(.title3.bold())
            if ps.isEmpty {
                Text("In questa cartella non ci sono giochi a più dischi senza playlist (i dischi vanno chiamati per esempio «Gioco (Disc 1)», «Gioco (Disc 2)»).")
                    .foregroundStyle(.secondary)
            } else {
                List(ps) { p in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(p.name, systemImage: "music.note.list").font(.headline)
                        ForEach(p.discs, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .frame(minHeight: 160)
                Toggle("Sposta i dischi in una sottocartella (nel frontend si vede un solo gioco)", isOn: $hideDiscs)
                    .toggleStyle(.cartucciaCheckbox)
                Text("Con la playlist l'emulatore cambia disco da solo. Attenzione: RetroArch dà ai salvataggi il nome della playlist, quindi un gioco già iniziato dal singolo disco non ritrova il salvataggio. Se i dischi sono già in Cocoon, spostarli li toglie dalla sua libreria.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let message { Text(message).font(.callout) }
            HStack {
                Spacer()
                Button("Annulla", role: .cancel) { close() }.keyboardShortcut(.cancelAction)
                Button(working ? L("Creo…") : L("Crea \(ps.count) playlist")) { Task { await create(ps) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(ps.isEmpty || working)
            }
        }
        .padding(20)
        .frame(width: 560, height: 460)
    }

    func create(_ ps: [MultiDisc.Playlist]) async {
        guard let dir = model.place else { return }
        working = true
        let all = files, hide = hideDiscs
        do {
            try await FileOps.run { for p in ps { try PlaylistWriter.write(p, in: dir, hideDiscs: hide, allFiles: all) } }
            await model.reload()
            close()
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "\(error)"
        }
        working = false
    }
}
