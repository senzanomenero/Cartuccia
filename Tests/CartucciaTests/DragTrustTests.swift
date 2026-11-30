import Testing
@testable import CartucciaCore

@Suite("Trascinamenti")
struct DragTrustTests {
    /// Il difetto trovato: un trascinamento che non scrive gli appunti consegnava i file di quello prima.
    @Test func stalePasteboardIsNeverUsed() {
        var t = DragTrust(changeCount: 10)
        #expect(!t.isFresh(10))                     // app appena aperta: quello che c'è è vecchio
        t.press(changeCount: 10)
        #expect(t.isFresh(11))                      // trascinamento normale dal Finder
        t.press(changeCount: 11)                    // nuova pressione, appunti non riscritti
        #expect(!t.isFresh(11))
        t.press(changeCount: 11)
        #expect(t.isFresh(12))
    }

    @Test func internalDragDiesWithTheNextPress() {
        var t = DragTrust(changeCount: 5)
        t.press(changeCount: 5)
        t.beginInternal("a")
        #expect(t.internalDrag(6) == nil && t.startedHere)   // appunti non ancora annotati
        t.noteInternal("a", changeCount: 6)
        #expect(t.internalDrag(6) == "a")
        #expect(t.internalDrag(7) == nil)           // un'altra app ha trascinato
        t.press(changeCount: 6)                     // pressione fuori dall'app, appunti identici
        #expect(t.internalDrag(6) == nil)
    }

    @Test func internalNeedsItsOwnPasteboard() {
        var t = DragTrust(changeCount: 5)
        t.press(changeCount: 5)
        t.beginInternal("a")
        t.noteInternal("a", changeCount: 5)         // appunti mai cambiati: non sono i suoi
        #expect(t.internalDrag(5) == nil)
        t.beginInternal("b")
        t.noteInternal("a", changeCount: 6)         // annotazione arrivata tardi, di un altro trascinamento
        #expect(t.internalDrag(6) == nil)
    }
}
