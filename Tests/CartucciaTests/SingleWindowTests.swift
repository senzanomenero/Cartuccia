import Foundation
import Testing

/// La finestra principale è una sola: con `WindowGroup` ogni file aperto da fuori («Apri con», Dock) ne apriva un'altra,
/// con gli avvisi dello Smistamento doppi.
@Suite struct SingleWindowTests {
    @Test func mainSceneIsASingleWindow() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("Sources/Cartuccia/CartucciaApp.swift"), encoding: .utf8)
        let code = app.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        #expect(!code.contains("WindowGroup("))
        #expect(code.contains("Window(L(\"Cartuccia\"), id: MainWindow.sceneID)"))
        // uscita: avviso con un lavoro in corso, poi chiusura dello schermo e di adb
        #expect(code.contains("ActiveWork.confirmQuit()") && code.contains("ADBServer.stopAtQuit()") && code.contains("ScreenMirror.closeForQuit()"))
    }
}
