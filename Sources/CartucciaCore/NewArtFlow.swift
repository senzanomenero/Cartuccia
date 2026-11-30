import Foundation
import Combine
import ADBKit

/// Quali giochi hanno già un'immagine sul frontend (Cocoon o ES-DE): letto dal Thor al momento, in sola lettura.
public enum ArtPresence {
    static let end = "FINE-ELENCO"
    static let extensions: Set<String> = ["png", "jpg", "jpeg", "webp", "gif"]

    public static func key(_ system: String, _ romBase: String) -> String { "\(system.lowercased())/\(romBase.lowercased())" }

    /// Elenca `<radice>/<sistema>/<tipo>/<file>` per i sistemi dati. L'ultima riga dice che l'elenco è arrivato intero.
    public static func command(roots: [String], systems: [String]) -> String {
        var parts: [String] = []
        for r in roots {
            for s in Set(systems.flatMap { [$0, $0.lowercased()] }).sorted() {
                parts.append("find \(AndroidShell.quote("\(r)/\(s)/")) -type f \(AndroidShell.skipNewlines) 2>/dev/null")
            }
        }
        return (parts + ["echo \(end)"]).joined(separator: "; ")
    }

    /// Chiavi dei giochi con almeno un'immagine di qualunque tipo. nil = elenco incompleto: non si può dire nulla.
    public static func parse(_ out: String, roots: [String]) -> Set<String>? {
        let lines = out.split(whereSeparator: \.isNewline).map(String.init)
        guard lines.last == end else { return nil }
        var found: Set<String> = []
        for line in lines.dropLast() {
            guard let root = roots.first(where: { line.hasPrefix($0 + "/") }) else { continue }
            let rel = line.dropFirst(root.count + 1).split(separator: "/").map(String.init)
            guard rel.count == 3, extensions.contains((rel[2] as NSString).pathExtension.lowercased()) else { continue }
            var base = (rel[2] as NSString).deletingPathExtension
            if let r = base.range(of: "__cocoon") { base = String(base[..<r.lowerBound]) }
            found.insert(key(rel[0], base))
        }
        return found
    }
}

/// Immagini dei giochi appena arrivati sul Thor.
/// - Gioco SENZA immagini, automatismo attivo: si scrivono quelle predefinite, poi si chiede se tenerle o cambiarle.
/// - Gioco SENZA immagini, automatismo spento: si chiede soltanto; senza risposta non si cerca e non si scrive nulla.
/// - Gioco SENZA immagini e trovato solo un titolo SIMILE (hack): si chiede sempre, anche con l'automatismo attivo.
/// - Gioco che ha GIÀ immagini (o di cui non si sa): proposta, scritta solo con «Applica».
@MainActor
public final class NewArtFlow<Art>: ObservableObject {
    public struct Game: Sendable, Hashable {
        public let system: String, romBase: String, path: String, serial: String
        public init(system: String, romBase: String, path: String, serial: String) {
            self.system = system; self.romBase = romBase; self.path = path; self.serial = serial
        }
        public var key: String { ArtPresence.key(system, romBase) }
    }
    public enum State: Equatable, Sendable { case checking, offered, searching, proposed, writing, written, failed }
    public struct Entry: Identifiable {
        public let game: Game
        /// Il frontend ha già immagini per questo gioco (o non si è potuto controllare).
        public var hasArt = false
        public var state = State.checking
        public var art: [Art] = []
        /// Immagini davvero arrivate sul Thor.
        public var wrote = 0
        /// Scritta dall'automatismo (non da «Applica»).
        public var automatic = false
        /// Trovate solo immagini di un titolo simile.
        public var similar = false
        public var seen = false
        public var id: String { game.path }
    }
    public enum Banner: Equatable, Sendable { case applied, offer, similar, confirm }

    public struct Actions {
        /// Giochi con immagini già sul Thor; nil = controllo non riuscito.
        public var existing: @MainActor ([Game]) async -> Set<String>?
        /// `sure`: immagini di un gioco con lo stesso titolo; `similar`: di uno che gli somiglia.
        public var find: @MainActor (Game, _ hasArt: Bool) async -> (sure: [Art], similar: [Art])
        /// Scrive sul Thor; con `replace` falso non tocca MAI un'immagine che c'è già. Ritorna quante ne ha scritte e se
        /// è andato tutto bene.
        public var write: @MainActor (Game, [Art], _ replace: Bool) async -> (wrote: Int, ok: Bool)
        public init(existing: @escaping @MainActor ([Game]) async -> Set<String>?, find: @escaping @MainActor (Game, Bool) async -> (sure: [Art], similar: [Art]),
                    write: @escaping @MainActor (Game, [Art], Bool) async -> (wrote: Int, ok: Bool)) {
            self.existing = existing; self.find = find; self.write = write
        }
    }

    @Published public private(set) var entries: [Entry] = []
    @Published public private(set) var working = false
    @Published public private(set) var banner: Banner?
    /// Cresce a ogni banner: due banner uguali di fila hanno ognuno il suo tempo.
    @Published public private(set) var bannerNumber = 0
    @Published public var listVisible = false
    /// Parte del tempo che resta al banner (1 → 0).
    @Published public private(set) var remaining: Double = 1
    public var hovering = false

    /// Un banner è appena comparso (suono, notifica).
    public var onBanner: @MainActor (Banner) -> Void = { _ in }
    private let isAutomatic: @MainActor () -> Bool
    private let actions: Actions

    public init(isAutomatic: @escaping @MainActor () -> Bool, actions: Actions) {
        self.isAutomatic = isAutomatic
        self.actions = actions
    }

    // MARK: giochi in arrivo

    /// `games` può arrivare sia dallo Smistamento sia dalla coda: lo stesso file una volta sola.
    public func add(_ games: [Game]) {
        var known = Set(entries.map(\.id))
        let fresh = games.filter { known.insert($0.path).inserted }
        guard !fresh.isEmpty else { return }
        entries = fresh.map { Entry(game: $0) } + entries
        run()
    }

    private func run() {
        guard !working else { return }
        working = true
        Task {
            while await step() {}
            working = false
            showNext()
        }
    }

    private func step() async -> Bool {
        let checking = entries.filter { $0.state == .checking }.map(\.game)
        if !checking.isEmpty {
            // Un Thor per volta; se il controllo non riesce si va sul sicuro: come se le immagini ci fossero.
            let batch = checking.filter { $0.serial == checking[0].serial }
            let found = await actions.existing(batch)
            for g in batch {
                update(g.path) {
                    $0.hasArt = found?.contains(g.key) ?? true
                    $0.state = !$0.hasArt && !isAutomatic() ? .offered : .searching
                    $0.automatic = !$0.hasArt && $0.state == .searching
                }
            }
            return true
        }
        guard let e = entries.first(where: { $0.state == .searching }) else { return false }
        let got = await actions.find(e.game, e.hasArt)
        // Da sole vanno solo le immagini sicure; con solo immagini simili si propone, senza scrivere.
        let art = e.automatic && !got.sure.isEmpty ? got.sure : got.sure + got.similar
        let onlySimilar = got.sure.isEmpty
        guard entries.contains(where: { $0.id == e.id }) else { return true }      // tolto nel frattempo
        guard e.automatic else {
            update(e.id) { $0.art = art; $0.state = .proposed }
            return true
        }
        // Interruttore spento durante la ricerca: non si scrive, si chiede.
        guard isAutomatic() else {
            update(e.id) { $0.automatic = false; $0.state = .offered }
            return true
        }
        let goes = !art.isEmpty && !onlySimilar
        update(e.id) { $0.art = art; $0.state = goes ? .writing : .proposed; if !goes { $0.automatic = false; $0.similar = !art.isEmpty } }
        if goes { await write(e.game, art, replace: false) }
        return true
    }

    private func write(_ g: Game, _ art: [Art], replace: Bool) async {
        let r = await actions.write(g, art, replace)
        update(g.path) { $0.wrote = r.wrote; $0.state = r.ok ? .written : .failed }
    }

    // MARK: banner

    public func members(_ b: Banner) -> [Entry] {
        entries.filter { e in
            switch b {
            case .applied: return e.automatic && e.wrote > 0 && !e.seen && (e.state == .written || e.state == .failed)
            case .offer: return e.state == .offered
            case .similar: return e.similar && e.state == .proposed && !e.seen
            case .confirm: return e.hasArt && e.state == .proposed && !e.art.isEmpty && !e.seen
            }
        }
    }

    private func showNext() {
        guard banner == nil, !listVisible,
              let b = [Banner.applied, .offer, .similar, .confirm].first(where: { !members($0).isEmpty }) else { return }
        remaining = 1
        hovering = false
        bannerNumber += 1
        banner = b
        onBanner(b)
    }

    /// Conto alla rovescia del banner mostrato; col mouse sopra si ferma. `sleep` si sostituisce nei test.
    public func countdown(seconds: Double, step: Double = 0.1,
                          sleep: @MainActor (Double) async -> Void = { try? await Task.sleep(for: .seconds($0)) }) async {
        guard banner != nil else { return }
        let mine = bannerNumber
        var left = seconds
        while left > 0.0001 {
            await sleep(step)
            guard !Task.isCancelled, banner != nil, bannerNumber == mine else { return }
            if !hovering { left -= step }
            remaining = max(0, left / seconds)
        }
        expire()
    }

    /// Tempo scaduto senza risposta (o «No»): le immagini già messe restano; le altre non si scrivono.
    public func expire() {
        guard let b = banner else { return }
        let ids = Set(members(b).map(\.id))
        switch b {
        case .applied: for id in ids { update(id) { $0.seen = true } }
        case .offer, .similar, .confirm: entries.removeAll { ids.contains($0.id) }
        }
        banner = nil
        showNext()
    }

    /// «Cambia…», «Scegli…», «Rivedi…»: apre l'elenco. Per i giochi senza immagini con l'automatismo spento la ricerca
    /// parte solo ora.
    public func review() {
        guard let b = banner else { return }
        for e in members(b) {
            update(e.id) { $0.seen = true; if b == .offer { $0.state = .searching } }
        }
        banner = nil
        listVisible = true
        if b == .offer { run() }
    }

    // MARK: scrittura chiesta dall'utente

    public var proposed: [Entry] { entries.filter { $0.state == .proposed && !$0.art.isEmpty } }

    public func applyProposed() {
        // Dal banner si applica solo ciò che il banner mostra; dall'elenco, tutto ciò che è proposto.
        let shown = banner.map { Set(members($0).map(\.id)) }
        let list = proposed.filter { shown?.contains($0.id) ?? true }
        guard !list.isEmpty else { return }
        if banner == .confirm || banner == .similar { banner = nil }
        for e in list { update(e.id) { $0.state = .writing; $0.seen = true } }
        Task {
            // Senza immagini al momento del controllo: si aggiunge e basta, anche se nel frattempo ne sono comparse.
            for e in list { await write(e.game, e.art, replace: e.hasArt) }
            showNext()
        }
    }

    /// Le proposte non applicate si buttano; sul Thor non cambia nulla.
    public func discardProposed() {
        entries.removeAll { $0.state == .proposed || ($0.state == .searching && !$0.automatic) }
        closeList()
    }

    public func closeList() {
        listVisible = false
        showNext()
    }

    /// L'utente sceglie a mano per quel gioco: la proposta non serve più.
    public func drop(_ path: String) { entries.removeAll { $0.id == path } }

    private func update(_ path: String, _ change: (inout Entry) -> Void) {
        if let i = entries.firstIndex(where: { $0.id == path }) { change(&entries[i]) }
    }
}
