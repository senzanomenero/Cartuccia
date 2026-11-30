import Testing
import Foundation
@testable import ADBKit
@testable import CartucciaCore

@MainActor
@Suite("Grafiche dei giochi nuovi")
struct NewArtFlowTests {
    typealias Flow = NewArtFlow<String>

    /// Thor finto: conta ricerche e scritture.
    @MainActor final class Thor {
        var auto = true
        var existing: Set<String>? = []
        var found = ["icona", "logo", "sfondo"]
        var similar: [String] = []
        var ok = true
        var searched: [String] = []
        var written: [(path: String, replace: Bool)] = []
        var banners: [Flow.Banner] = []
        var duringSearch: () -> Void = {}
        lazy var flow: Flow = {
            let f = Flow(isAutomatic: { self.auto }, actions: .init(
                existing: { _ in self.existing },
                find: { g, _ in self.searched.append(g.path); self.duringSearch(); return (self.found, self.similar) },
                write: { g, a, r in self.written.append((g.path, r)); return (self.ok ? a.count : 0, self.ok) }))
            f.onBanner = { self.banners.append($0) }
            return f
        }()
        func add(_ names: String...) async {
            flow.add(names.map { .init(system: "gba", romBase: $0, path: "/sdcard/ROMs/gba/\($0).gba", serial: "x") })
            await settle()
        }
        func settle() async { for _ in 0..<400 { await Task.yield() } }
        /// Scadenza con un orologio finto: ritorna il tempo passato.
        func timeout(_ seconds: Double = 20) async -> Double {
            var t = 0.0
            await flow.countdown(seconds: seconds) { t += $0 }
            await settle()
            return t
        }
    }

    // MARK: automatismo attivo

    @Test func automaticWritesAndTimeoutKeeps() async {
        let t = Thor()
        await t.add("Nuovo")
        #expect(t.written.count == 1 && t.written[0].replace == false)
        #expect(t.flow.banner == .applied)
        let passed = await t.timeout()
        #expect(abs(passed - 20) < 0.2)
        #expect(t.flow.banner == nil && t.flow.remaining < 0.01)
        #expect(t.written.count == 1)                       // scadenza: niente tolto, niente riscritto
        #expect(t.flow.entries.first?.state == .written)
    }

    @Test func automaticChangeOpensList() async {
        let t = Thor()
        await t.add("Nuovo")
        t.flow.review()
        #expect(t.flow.banner == nil && t.flow.listVisible && t.flow.proposed.isEmpty)
        await t.settle()
        #expect(t.written.count == 1)
    }

    @Test func automaticNeverTouchesExistingArt() async {
        let t = Thor()
        t.existing = ["gba/vecchio"]
        await t.add("Vecchio")
        #expect(t.written.isEmpty && t.flow.banner == .confirm)
        _ = await t.timeout()
        #expect(t.written.isEmpty && t.flow.entries.isEmpty)
    }

    @Test func existingArtIsReplacedOnlyAfterConfirm() async {
        for auto in [true, false] {
            let t = Thor()
            t.auto = auto
            t.existing = ["gba/vecchio"]
            await t.add("Vecchio")
            #expect(t.flow.banner == .confirm && t.written.isEmpty)
            t.flow.applyProposed()
            await t.settle()
            #expect(t.written.count == 1 && t.written[0].replace)
            #expect(t.flow.banner == nil)
        }
    }

    /// Thor che non risponde al controllo: mai in automatico.
    @Test func failedCheckIsTreatedAsExisting() async {
        let t = Thor()
        t.existing = nil
        await t.add("Boh")
        #expect(t.written.isEmpty && t.flow.banner == .confirm)
    }

    @Test func mixedBatchAsksOneThingAtATime() async {
        let t = Thor()
        t.existing = ["gba/vecchio"]
        await t.add("Nuovo", "Vecchio")
        #expect(t.written.map(\.path) == ["/sdcard/ROMs/gba/Nuovo.gba"])
        #expect(t.flow.banner == .applied)
        _ = await t.timeout()
        #expect(t.flow.banner == .confirm)
        _ = await t.timeout()
        #expect(t.banners == [.applied, .confirm] && t.written.count == 1 && t.flow.banner == nil)
    }

    @Test func nothingFoundMeansNoBanner() async {
        let t = Thor()
        t.found = []
        await t.add("Sconosciuto")
        #expect(t.written.isEmpty && t.flow.banner == nil)
    }

    @Test func failedWriteIsNotAnnouncedAsAdded() async {
        let t = Thor()
        t.ok = false
        await t.add("Nuovo")
        #expect(t.flow.banner == nil && t.flow.entries.first?.state == .failed)
    }

    /// Spento mentre cerca: si chiede invece di scrivere.
    @Test func switchedOffDuringSearch() async {
        let t = Thor()
        t.duringSearch = { t.auto = false }
        await t.add("Nuovo")
        #expect(t.written.isEmpty && t.flow.banner == .offer)
    }

    // MARK: titoli simili (hack)

    @Test func similarTitleIsNeverAutomatic() async {
        let t = Thor()
        t.found = []; t.similar = ["copertina dell'originale"]
        await t.add("Renegade")
        #expect(t.written.isEmpty && t.flow.banner == .similar)
        _ = await t.timeout()
        #expect(t.written.isEmpty && t.flow.entries.isEmpty)
        await t.add("Renegade")
        t.flow.applyProposed()
        await t.settle()
        #expect(t.written.count == 1 && t.written[0].replace == false)
    }

    @Test func onlySureImagesGoAlone() async {
        let t = Thor()
        t.found = ["icona"]; t.similar = ["logo simile"]
        await t.add("Nuovo")
        #expect(t.flow.banner == .applied && t.flow.entries.first?.art == ["icona"])
    }

    /// «Usa» sul banner dei titoli simili non applica anche le sostituzioni di altri giochi.
    @Test func bannerAppliesOnlyItsGames() async {
        let t = Thor()
        t.found = []; t.similar = ["x"]; t.existing = ["gba/vecchio"]
        await t.add("Renegade", "Vecchio")
        #expect(t.flow.banner == .similar)
        t.flow.applyProposed()
        await t.settle()
        #expect(t.written.map(\.path) == ["/sdcard/ROMs/gba/Renegade.gba"] && t.flow.banner == .confirm)
    }

    // MARK: automatismo spento

    @Test func offTimeoutWritesNothing() async {
        let t = Thor()
        t.auto = false
        await t.add("Nuovo", "Altro")
        #expect(t.flow.banner == .offer && t.flow.members(.offer).count == 2)
        #expect(t.searched.isEmpty)                         // nemmeno la ricerca online
        let passed = await t.timeout()
        #expect(abs(passed - 20) < 0.2)
        #expect(t.written.isEmpty && t.searched.isEmpty && t.flow.entries.isEmpty && t.flow.banner == nil)
    }

    @Test func offNoWritesNothing() async {
        let t = Thor()
        t.auto = false
        await t.add("Nuovo")
        t.flow.expire()
        await t.settle()
        #expect(t.written.isEmpty && t.flow.banner == nil)
    }

    @Test func offClickSearchesThenWaitsForApply() async {
        let t = Thor()
        t.auto = false
        await t.add("Nuovo")
        t.flow.review()
        await t.settle()
        #expect(t.flow.listVisible && t.searched.count == 1 && t.written.isEmpty && t.flow.proposed.count == 1)
        t.flow.applyProposed()
        await t.settle()
        #expect(t.written.count == 1 && t.written[0].replace == false)
    }

    @Test func offClickThenCancelWritesNothing() async {
        let t = Thor()
        t.auto = false
        await t.add("Nuovo")
        t.flow.review()
        await t.settle()
        t.flow.discardProposed()
        await t.settle()
        #expect(t.written.isEmpty && t.flow.entries.isEmpty && !t.flow.listVisible)
    }

    // MARK: timer

    @Test func hoveringStopsTheTimer() async {
        let t = Thor()
        t.auto = false
        await t.add("Nuovo")
        t.flow.hovering = true
        var ticks = 0, shown = false
        await t.flow.countdown(seconds: 1) { _ in
            ticks += 1
            if ticks == 50 { shown = t.flow.banner == .offer; t.flow.hovering = false }
        }
        #expect(shown && ticks >= 59 && t.flow.banner == nil)
    }

    /// Risposta prima della scadenza: il conto vecchio non chiude il banner seguente.
    @Test func answeredTimerDoesNotCloseTheNextBanner() async {
        let t = Thor()
        t.existing = ["gba/vecchio"]
        await t.add("Nuovo", "Vecchio")
        var ticks = 0
        await t.flow.countdown(seconds: 1) { _ in ticks += 1; if ticks == 3 { t.flow.expire() } }
        #expect(t.flow.banner == .confirm && ticks == 3)
    }

    @Test func sameGameOnlyOnce() async {
        let t = Thor()
        await t.add("Nuovo")
        await t.add("Nuovo")
        #expect(t.written.count == 1)
    }
}

@Suite("Grafiche già presenti")
struct ArtPresenceTests {
    @Test(arguments: ["/bin/sh", "/bin/zsh"]) func readsRealFolders(shell: String) throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("cartuccia-art-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: base) }
        let roots = ["Cocoon/downloaded_media", "ES-DE/downloaded_media"].map { base.path + "/" + $0 }
        let files = [roots[0] + "/gba/icon/Verde Foglia (Italy)__cocoon_edit_1_ab.png",
                     roots[1] + "/gba/covers/L'altro $(touch x).jpg",
                     roots[1] + "/gba/videos/Filmato.mp4",
                     roots[1] + "/nds/covers/Fuori.png"]
        for f in files {
            try fm.createDirectory(atPath: (f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            fm.createFile(atPath: f, contents: Data([1]))
        }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: shell)
        p.arguments = ["-c", ArtPresence.command(roots: roots, systems: ["gba", "manca", "x'; touch \(base.path)/rotto; '"])]
        p.standardOutput = pipe
        try p.run()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let found = try #require(ArtPresence.parse(out, roots: roots))
        #expect(found == ["gba/verde foglia (italy)", "gba/l'altro $(touch x)"])
        #expect(!fm.fileExists(atPath: base.path + "/rotto"))
    }

    @Test func incompleteListIsUnknown() {
        #expect(ArtPresence.parse("", roots: ["/r"]) == nil)
        #expect(ArtPresence.parse("/r/gba/icon/A.png\n", roots: ["/r"]) == nil)
        #expect(ArtPresence.parse("FINE-ELENCO\n", roots: ["/r"]) == [])
    }
}
