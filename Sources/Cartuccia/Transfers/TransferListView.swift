import SwiftUI

struct TransferListView: View {
    @EnvironmentObject var queue: TransferQueue
    @AppStorage(Integrity.hashKey) private var verifyHash = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Trasferimenti").font(.headline)
                Spacer()
                Toggle("Verifica impronta", isOn: $verifyHash)
                    .toggleStyle(.cartucciaCheckbox)
                    .font(.callout)
                    .help("Dopo ogni file la dimensione viene sempre controllata. Con questa opzione Cartuccia confronta anche l'impronta SHA-1 di originale e copia: più sicuro, ma più lento.")
                Button("Pulisci completati") { queue.clearFinished() }
                    .disabled(!queue.hasFinished)
            }
            .padding(12)
            Divider()
            if queue.jobs.isEmpty {
                Text("Nessun trasferimento.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(30)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(queue.jobs.reversed()) { job in
                            TransferRow(job: job)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 420)
            }
        }
        .frame(width: 440)
    }
}

struct TransferRow: View {
    @EnvironmentObject var queue: TransferQueue
    @ObservedObject var job: TransferJob

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(iconColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(job.title).lineLimit(1).truncationMode(.middle)
                if job.isActive && job.state != .queued {
                    ProgressView(value: job.fraction)
                    if job.fileTotal > 0 && job.stepsTotal > 1 {
                        ProgressView(value: Double(job.fileDone), total: Double(max(job.fileTotal, 1)))
                            .controlSize(.small)
                            .tint(.secondary)
                    }
                }
                Text(detail).font(.caption).foregroundStyle(job.isFailed ? .red : .secondary)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
            controls
        }
        .padding(12)
    }

    @ViewBuilder var controls: some View {
        HStack(spacing: 4) {
            if job.kind == .apkInstall {
                // installazione: si annulla solo mentre copia i file sul Thor; niente pausa né «Riprova»
                if job.state == .running || job.state == .preparing {
                    Button { queue.cancel(job) } label: { Image(systemName: "xmark.circle") }.iconHelp(L("Annulla"))
                }
            } else {
            switch job.state {
            case .running:
                Button { queue.pause(job) } label: { Image(systemName: "pause.circle") }.iconHelp(L("Pausa"))
                Button { queue.cancel(job) } label: { Image(systemName: "xmark.circle") }.iconHelp(L("Annulla"))
            case .paused:
                Button { queue.resume(job) } label: { Image(systemName: "play.circle") }.iconHelp(L("Riprendi"))
                Button { queue.cancel(job) } label: { Image(systemName: "xmark.circle") }.iconHelp(L("Annulla"))
            case .queued, .preparing:
                Button { queue.cancel(job) } label: { Image(systemName: "xmark.circle") }.iconHelp(L("Annulla"))
            case .failed, .cancelled:
                Button { queue.retry(job) } label: { Image(systemName: "arrow.clockwise.circle") }
                    .iconHelp(L("Riprova dal punto in cui si è fermato"))
            case .done:
                EmptyView()
            }
            }
        }
        .buttonStyle(.borderless)
        .font(.title3)
    }

    var icon: String {
        switch job.kind {
        case .upload: return "arrow.down.to.line.circle"
        case .thorConvert: return "arrow.triangle.2.circlepath.circle"
        case .download: return "arrow.up.to.line.circle"
        case .deviceMove: return "arrow.right.circle"
        case .apkInstall: return "shippingbox.circle"
        default: return "doc.on.doc"
        }
    }

    var iconColor: Color {
        switch job.state {
        case .done: return .green
        case .failed: return .red
        case .cancelled: return .secondary
        default: return Color.cartuccia
        }
    }

    var detail: String {
        switch job.state {
        case .queued: return L("In attesa…")
        case .preparing: return job.kind == .apkInstall && !job.currentName.isEmpty ? job.currentName : L("Preparo l'elenco dei file…")
        case .running, .paused:
            var parts: [String] = []
            if job.bytesTotal > 0 { parts.append(L("\(fmtSize(job.bytesDone)) di \(fmtSize(job.bytesTotal))")) }
            if job.stepsTotal > 1 { parts.append(L("file \(min(job.stepsDone + 1, job.stepsTotal)) di \(job.stepsTotal)")) }
            if job.state == .paused {
                parts.append(L("in pausa"))
            } else {
                if job.speed > 0 { parts.append("\(fmtSize(Int64(job.speed)))/s") }
                if let eta = job.eta { parts.append(L("mancano \(fmtDuration(eta))")) }
            }
            let line = parts.joined(separator: " · ")
            return job.currentName.isEmpty ? line : "\(job.currentName)\n\(line)"
        case .done where job.kind == .apkInstall:
            return L("Installata sul Thor") + (job.bytesTotal > 0 ? " · \(fmtSize(job.bytesTotal))" : "")
        case .done:
            var s = L("Completato")
            if job.bytesTotal > 0 { s += " · \(fmtSize(job.bytesTotal))" }
            if job.activeSeconds > 0.5 && job.bytesTotal > 0 {
                s += L(" in \(fmtDuration(job.activeSeconds)) · media \(fmtSize(Int64(Double(job.bytesTotal - job.bytesAtStart) / job.activeSeconds)))/s")
            }
            if job.skipped > 0 { s += L(" · \(job.skipped) già presenti, saltati") }
            return s
        case .cancelled where job.kind == .apkInstall:
            return L("Annullata: sul Thor non è cambiato nulla")
        case .cancelled:
            return L("Annullato · \(job.stepsDone) di \(job.stepsTotal) completati")
        case .failed(let msg):
            return msg
        }
    }
}

func fmtDuration(_ t: TimeInterval) -> String {
    let s = Int(t.rounded())
    if s < 60 { return "\(s) s" }
    if s < 3600 { return L("\(s / 60) min \(s % 60) s") }
    return L("\(s / 3600) h \(s % 3600 / 60) min")
}
