import SwiftUI
import AppKit

/// "Mostra informazioni": dimensione, percorso, console, hash su richiesta.
struct InfoView: View {
    let item: FileItem
    @Environment(\.dismiss) private var dismiss
    @State private var folderSize: Int64?
    @State private var hash: String?
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                FileIcon(item: item, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName).font(.title3.bold()).textSelection(.enabled)
                    if item.displayName != item.name {
                        Text("File: \(item.name)").font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                    Text(item.kindLabel).foregroundStyle(.secondary)
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text("Dove").foregroundStyle(.secondary)
                    Text(item.source.isDevice ? "Thor" : "Mac")
                }
                GridRow {
                    Text("Percorso").foregroundStyle(.secondary)
                    Text(item.path).textSelection(.enabled).lineLimit(3)
                }
                GridRow {
                    Text("Dimensione").foregroundStyle(.secondary)
                    if item.isDirectory {
                        if let s = folderSize {
                            Text("\(fmtSize(s)) (\(s.formatted()) byte)")
                        } else {
                            Button("Calcola") { calcSize() }.disabled(working)
                        }
                    } else {
                        Text("\(fmtSize(item.size)) (\(item.size.formatted()) byte)")
                    }
                }
                GridRow {
                    Text("Modificato").foregroundStyle(.secondary)
                    Text(item.modified, format: .dateTime.day().month(.wide).year().hour().minute())
                }
                GridRow {
                    Text("Console").foregroundStyle(.secondary)
                    Text(item.console.isEmpty ? L("non riconosciuta") : item.console)
                }
                if item.isGame == true {
                    let d = GameOriginStore.shared.details(item)
                    if let v = d.versionText {
                        GridRow { Text("Versione").foregroundStyle(.secondary); Text(v).textSelection(.enabled) }
                    }
                    if !d.regions.isEmpty {
                        GridRow { Text("Regione").foregroundStyle(.secondary); Text(d.regions.joined(separator: ", ")) }
                    }
                    if !d.other.isEmpty {
                        GridRow { Text("Altre etichette").foregroundStyle(.secondary); Text(d.other.joined(separator: " · ")).lineLimit(3).textSelection(.enabled) }
                    }
                    if let o = GameOriginStore.shared.original(item) {
                        GridRow { Text("Nome originale").foregroundStyle(.secondary); Text(o).lineLimit(3).textSelection(.enabled) }
                    }
                }
                if !item.isDirectory {
                    GridRow {
                        Text("SHA-1").foregroundStyle(.secondary)
                        if let h = hash {
                            Text(h).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        } else {
                            Button("Calcola") { calcHash() }.disabled(working)
                        }
                    }
                }
            }
            if working { ProgressView().controlSize(.small) }
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Spacer()
                Button("Chiudi") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    func calcSize() {
        working = true
        let i = item
        Task {
            do { folderSize = try await FileOps.run { try FileOps.folderSize(i) } }
            catch { self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
            working = false
        }
    }

    func calcHash() {
        working = true
        let i = item
        Task {
            do { hash = try await FileOps.run { try FileOps.sha1(i) } }
            catch { self.error = (error as? LocalizedError)?.errorDescription ?? "\(error)" }
            working = false
        }
    }
}
