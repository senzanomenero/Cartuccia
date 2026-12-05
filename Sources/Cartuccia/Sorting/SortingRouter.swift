import Foundation
import CartucciaCore

/// Un solo punto d'ingresso per tutto quello che va sul Thor: nello Smistamento le ROM si smistano, le app Android
/// (.apk/.apks/.xapk/.apkm) si installano (con la conferma di sempre) e le patch aprono la pagina «Applica patch».
@MainActor
enum SortingRouter {
    /// Ritorna i file da smistare (tolti APK e patch, già presi in carico).
    static func route(_ urls: [URL], model: SortingModel) -> [URL] {
        let apks = urls.filter { ApkInstall.kind(of: $0) != nil }
        if !apks.isEmpty {
            if let c = model.device.client { Task { await ApkManager.shared.install(apks, client: c) } }
            else { ApkManager.shared.message = L("Collega il Thor per installare le app.") }
        }
        var rest = urls.filter { ApkInstall.kind(of: $0) == nil }
        if rest.contains(where: RomPatchModel.isPatch) {
            let forPatch = rest.filter { RomPatchModel.isPatch($0) || RomPatchModel.isROM($0) }
            RomPatchModel.shared.open(with: forPatch, explorer: model.explorer)
            rest.removeAll { forPatch.contains($0) }
        }
        return rest
    }
}
