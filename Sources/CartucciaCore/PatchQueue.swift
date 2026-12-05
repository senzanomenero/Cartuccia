import Foundation

/// Coda di patch: più patch trascinate insieme si applicano una alla volta alla STESSA ROM base.
/// Ogni passo: «Applica e smista» (`completeCurrent`) o «Salta» (`skip`); la coda finisce dopo l'ultima patch.
/// Ordine stabile: quello dei file ricevuti (patch con lo stesso nome tolte).
public struct PatchQueue: Equatable, Sendable {
    public private(set) var rom: URL?
    public private(set) var patches: [URL]
    public private(set) var index = 0
    /// Patch applicate e saltate (per il riepilogo finale).
    public private(set) var applied: [URL] = []
    public private(set) var skipped: [URL] = []

    /// Divide i file ricevuti: le patch in coda, la PRIMA ROM (se c'è) come base. `isROM` decide cosa è una ROM
    /// (le estensioni delle console sono dell'app); i file né patch né ROM si ignorano.
    public init(files: [URL], isROM: (URL) -> Bool) {
        var seen = Set<String>(), list: [URL] = []
        for u in files where RomPatch.isPatchFile(u.lastPathComponent) {
            if seen.insert(u.standardizedFileURL.path).inserted { list.append(u) }
        }
        patches = list
        rom = files.first { !RomPatch.isPatchFile($0.lastPathComponent) && isROM($0) }
    }

    /// Coda vera solo con 2 o più patch: con una sola si usa la pagina normale.
    public var isQueue: Bool { patches.count >= 2 }
    public var current: URL? { index < patches.count ? patches[index] : nil }
    public var isFinished: Bool { index >= patches.count }
    /// Posizione per «Patch N di M» (da 1).
    public var position: Int { min(index + 1, patches.count) }
    public var count: Int { patches.count }

    /// La ROM base può essere scelta dopo (riquadro vuoto): resta per tutte le patch successive.
    public mutating func setROM(_ u: URL?) { rom = u }

    public mutating func completeCurrent() {
        guard let c = current else { return }
        applied.append(c); index += 1
    }

    public mutating func skip() {
        guard let c = current else { return }
        skipped.append(c); index += 1
    }
}
