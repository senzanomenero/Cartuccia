import AppKit
import Testing
@testable import Cartuccia

/// Bordo del riquadro del Play Store: gira piano prima del controllo, svelto durante, mai dopo né con «Riduci movimento».
@Suite @MainActor struct PlayBorderTests {
    @Test func rotation() {
        #expect(PlayBorder.period(.idle, reduceMotion: false, active: true) == 7.5)
        #expect(PlayBorder.period(.idle, reduceMotion: false, active: false) == nil)
        #expect(PlayBorder.period(.scanning, reduceMotion: false, active: false) == 2.8)
        #expect(PlayBorder.period(.still, reduceMotion: false, active: true) == nil)
        for m in [PlayBorder.Mode.idle, .scanning, .still] { #expect(PlayBorder.period(m, reduceMotion: true, active: true) == nil) }
    }

    /// Gira solo quando deve: fermo = nessuna animazione (niente lavoro a vuoto).
    @Test func layerSpinsOnlyWhenNeeded() {
        let v = PlayBorderLayer.Canvas(frame: NSRect(x: 0, y: 0, width: 400, height: 60))
        #expect(v.wheel.animation(forKey: "spin") == nil)
        v.period = 7.5
        #expect(v.wheel.animation(forKey: "spin")?.duration == 7.5)
        v.period = 2.8
        #expect(v.wheel.animation(forKey: "spin")?.duration == 2.8)
        v.period = nil
        #expect(v.wheel.animation(forKey: "spin") == nil)
    }
}
