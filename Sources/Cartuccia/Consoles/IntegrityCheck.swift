import SwiftUI
import ADBKit
import CartucciaCore

/// Controllo d'integrità delle ROM (Salute): SOLO LETTURA, parte col pulsante. Per ogni gioco della cartella
/// ROM legge sul Thor l'inizio del file (e la coda degli zip) e controlla intestazione e completezza (`RomIntegrity`).
@MainActor final class IntegrityModel: ObservableObject {
    static let shared = IntegrityModel()

    struct Result: Identifiable {
        let file: Duplicates.File
        let verdict: RomIntegrity.Verdict
        var id: String { file.path }
    }

    @Published private(set) var running = false
    @Published private(set) var done = 0
    @Published private(set) var total = 0
    @Published private(set) var results: [Result] = []
    @Published private(set) var lastRun: Date?

    var broken: [Result] { results.filter { if case .broken = $0.verdict { return true }; return false } }
    var unknown: [Result] { results.filter { if case .unknown = $0.verdict { return true }; return false } }
    var okCount: Int { results.count - broken.count - unknown.count }

    func run(client c: ADBClient, files: [Duplicates.File]) {
        Task { await runAsync(client: c, files: files) }
    }

    func runAsync(client c: ADBClient, files: [Duplicates.File]) async {
        guard !running else { return }
        running = true; done = 0; total = files.count; results = []
        do {
            var out: [Result] = []
            for f in files {
                let cmd = RomIntegrity.readCommand(path: f.path, size: f.size, ext: f.ext)
                let text = (try? await c.background { try $0.run(cmd) }) ?? ""
                let r = RomIntegrity.parseRead(text)
                out.append(Result(file: f, verdict: RomIntegrity.check(ext: f.ext, head: r.head, tail: r.tail, fileSize: f.size)))
                done += 1
                if done % 5 == 0 { results = out }
            }
            results = out
            lastRun = .now
            running = false
        }
    }
}

/// Voce della scheda Salute (come i BIOS): pulsante «Controlla», avanzamento, risultato con i file rovinati.
struct IntegritySection: View {
    @ObservedObject var model = IntegrityModel.shared
    @ObservedObject var library = ConsoleLibrary.shared
    @EnvironmentObject var device: DeviceManager

    var title: String {
        if model.running { return L("Integrità delle ROM · \(model.done) di \(model.total)…") }
        guard model.lastRun != nil else { return L("Integrità delle ROM · da controllare") }
        let b = model.broken.count
        return b == 0 ? L("Integrità delle ROM · \(model.okCount) integre") : L("Integrità delle ROM · \(b) \(b == 1 ? L("rovinata") : L("rovinate"))")
    }
    var dot: Color {
        if model.lastRun == nil || model.running { return .gray }
        return model.broken.isEmpty ? ThorHome.green : ThorHome.red
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ThorRow(dot: dot, title, tag: model.broken.isEmpty ? nil : L("da sistemare")) {
                if model.running {
                    ProgressView(value: Double(model.done), total: Double(max(model.total, 1))).frame(width: 60).tint(Color.cartuccia)
                } else {
                    Button(model.lastRun == nil ? "Controlla" : "Ricontrolla") {
                        if let c = device.client { model.run(client: c, files: library.gameFiles) }
                    }
                    .font(.caption.weight(.semibold))
                    .disabled(device.client == nil || library.gameFiles.isEmpty)
                    .help("Legge solo l'inizio di ogni file: non cambia nulla sul Thor")
                }
            }
            if model.lastRun != nil || !model.results.isEmpty {
                ThorScroll {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(model.broken) { r in
                            if case .broken(let why) = r.verdict {
                                Text("\(r.file.name) · \(why)").font(.caption).foregroundStyle(Color(hex: 0xFF8A8A)).lineLimit(1)
                                    .help(r.file.path)
                            }
                        }
                        if !model.unknown.isEmpty {
                            Text("\(model.unknown.count) file in formati che non si possono controllare (es. \(model.unknown.prefix(3).map(\.file.ext).joined(separator: ", ")))")
                                .font(.caption).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                        }
                        Text("Controllo dell'intestazione e della dimensione di ogni gioco: trova copie rovinate e trasferimenti interrotti. Un file rovinato va ricopiato dall'originale.")
                            .font(.caption2).foregroundStyle(.white.opacity(0.38)).fixedSize(horizontal: false, vertical: true).padding(.top, 3)
                    }
                    .padding(.leading, 15)
                }
            }
        }
    }
}
